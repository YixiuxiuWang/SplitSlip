import CryptoKit
import Foundation
import ReceiptSplitterCore

struct FishArrival: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let targetID: UUID?
    let kind: FishDraft.Kind
    let name: String
    let amountMinor: Int
    let currency: Currency
    let receivedAt: Date
}

struct FishIntent: Codable, Sendable {
    let id: UUID
    let revision: Int
    let detail: Data?
    let before: FishGraph?
    let after: FishGraph?
    let settlement: Settlement?
    let summary: FishArrival?

    var target: UUID { before?.receipt.id ?? id }

    func applied(in book: LedgerSnapshot) -> Bool {
        if let settlement { return book.settlements.contains(settlement) }
        guard var expected = after else {
            return !book.receipts.contains { $0.id == target } && (book.retiredFishIDs ?? []).contains(target)
        }
        expected.itemShares.sort { $0.id.uuidString < $1.id.uuidString }
        return FishGraph.read(target, in: book) == expected
    }

    func candidate(in book: LedgerSnapshot) throws -> LedgerSnapshot {
        guard FishGraph.read(target, in: book) == before else { throw FishDraftIssue.changed }
        if before == nil {
            guard !book.settlements.contains(where: { $0.id == id }), !(book.retiredFishIDs ?? []).contains(id)
            else { throw FishDraftIssue.changed }
        }
        var result = book
        result.retiredFishIDs = book.retiredFishIDs ?? []
        if let settlement {
            result.settlements.append(settlement)
        } else if let index = book.receipts.firstIndex(where: { $0.id == target }) {
            if let after {
                result.receipts[index] = after.receipt
                if before?.receiptItems != after.receiptItems || before?.itemShares != after.itemShares {
                    guard after.receiptItems.count == 1, let row = after.receiptItems.first,
                          let i = result.receiptItems.firstIndex(where: { $0.id == row.id }) else { throw FishDraftIssue.changed }
                    result.receiptItems[i] = row
                    result.itemShares.removeAll { $0.receiptItemId == row.id }
                    result.itemShares += after.itemShares
                }
            } else {
                result.receipts.remove(at: index)
                let rows = Set(book.receiptItems.filter { $0.receiptId == target }.map(\.id))
                result.receiptItems.removeAll { $0.receiptId == target }
                result.itemShares.removeAll { rows.contains($0.receiptItemId) }
                result.retiredFishIDs = Set((book.retiredFishIDs ?? []) + [target]).sorted { $0.uuidString < $1.uuidString }
            }
        } else if let after {
            result.receipts.append(after.receipt)
            result.receiptItems += after.receiptItems
            result.itemShares += after.itemShares
        }
        _ = try LedgerBackup.fishSnapshot(result)
        return result
    }
}

enum FishResult: String, Codable, Sendable { case applied, changed, invalid }

struct FishAck: Codable, Equatable, Sendable {
    let revision: Int
    let ledgerOrder: Int
    let result: FishResult?
}

struct FishLedgerPacket: Codable, Equatable, Sendable {
    let path: String
    let body: Data
    let order: Int?
    let drafts: Bool
    var reviewID: UUID?
    var id: UUID? { UUID(uuidString: String(path.split(separator: "/").dropFirst(2).first ?? "")) }
}

@MainActor
final class FishLedgerQueue {
    enum Termination: String, Codable { case older, declined }
    struct Outcome: Codable, Equatable {
        let revision: Int
        let result: FishResult? // Photos keep their two-field ACK.
        var dispute: Int?
        var ledgerOrder: Int?
    }
    struct Adoption: Codable, Equatable {
        let digest: String
        let records: Int
        let exportedAt: Date
    }
    private struct State: Codable, Equatable {
        let version: Int
        let pairingID: String
        var order = 0
        var lastContent: Data?
        var intent: Data?
        var fingerprint: Data?
        var handled: [UUID: Outcome] = [:]
        var pending: [UUID] = []
        var packets: [FishLedgerPacket] = []
        var stopped: Termination?
        var reviewID: UUID?
        var confirmation = false
        var lookup = true
        var rejected: Data?
        var failure: Int?
        var failedBuild: String?
        var adopted: Adoption?
        var aligned: Date?
        var recent: [FishArrival] = []
        var resubmitting = false
    }

    private let file: URL
    private var state: State
    private var diskStamp: Data?

    init(directory: URL? = nil, pairingID: String) throws {
        guard !pairingID.isEmpty else { throw FishDraftIssue.pairing }
        let manager = FileManager.default
        let root = try directory ?? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
            .appendingPathComponent("FishLedger", isDirectory: true)
        guard root.isFileURL else { throw FishDraftIssue.notPersisted }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let key = SHA256.hash(data: Data(pairingID.utf8)).map { String(format: "%02x", $0) }.joined()
        file = root.appendingPathComponent("ledger-\(key).bin")
        if let stored = try Self.read(file) {
            let decoded = try PropertyListDecoder().decode(State.self, from: stored.payload)
            guard decoded.version == 2, decoded.pairingID == pairingID,
                  (0...LedgerBackup.maxFishInteger).contains(decoded.order),
                  (decoded.intent == nil) == (decoded.fingerprint == nil) else { throw FishDraftIssue.conflict }
            state = decoded
            diskStamp = stored.stamp
        } else {
            state = State(version: 2, pairingID: pairingID)
        }
    }

    private static func read(_ url: URL) throws -> (stamp: Data, payload: Data)? {
        let bytes: Data
        do {
            bytes = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        let payload = bytes.dropFirst(SHA256.Digest.byteCount)
        let stamp = Data(SHA256.hash(data: payload))
        guard bytes.starts(with: stamp) else { throw FishDraftIssue.notPersisted }
        return (stamp, Data(payload))
    }

    // A second scene may have opened the same pairing. A stale instance must
    // be reopened, never allowed to overwrite another scene's unconfirmed work.
    func checkDisk() throws {
        guard try Self.read(file)?.stamp == diskStamp else { throw FishDraftIssue.conflict }
    }

    private func persist(_ candidate: State) throws {
        try checkDisk()
        guard candidate != state else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payload = try encoder.encode(candidate)
        let stamp = Data(SHA256.hash(data: payload))
        let bytes = stamp + payload
        try bytes.write(to: file, options: .atomic)
        guard try Data(contentsOf: file) == bytes else { throw FishDraftIssue.notPersisted }
        diskStamp = stamp
        state = candidate
    }

    private static func fingerprint<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(value)))
    }

    var order: Int { state.order }
    var stopped: Termination? { state.stopped }
    var recent: [FishArrival] { state.recent }
    var lastAligned: Date? { state.aligned }
    var lastAdoption: Adoption? { state.adopted }
    var needsLookup: Bool { state.lookup }
    var needsBook: Bool { state.reviewID != nil || state.lastContent == nil || !state.pending.isEmpty }
    var confirmation: Bool { state.confirmation }
    var failure: Int? { state.failure }
    var disputed: Bool { state.handled.values.contains { $0.dispute != nil } }
    var unresolved: Bool { state.intent != nil }
    var next: FishLedgerPacket? {
        guard !unresolved, (try? checkDisk()) != nil else { return nil }
        return state.packets.first
    }
    var ack: FishLedgerPacket? {
        if confirmation { return state.packets.first { $0.drafts } }
        return next?.order == nil ? next : nil
    }
    func contains(_ id: UUID) -> Bool { state.handled[id] != nil }

    func begin(_ intent: FishIntent) throws {
        guard !unresolved, state.stopped == nil, state.packets.isEmpty else { throw FishDraftIssue.conflict }
        guard !contains(intent.id) else { throw FishDraftIssue.alreadyRecorded }
        var changed = state
        let bytes = try JSONEncoder().encode(intent)
        changed.intent = bytes
        changed.fingerprint = Data(SHA256.hash(data: bytes))
        try persist(changed)
    }

    func record(_ id: UUID, revision: Int, result: FishResult?, arrival: FishArrival? = nil) throws {
        guard !contains(id) else { throw FishDraftIssue.alreadyRecorded }
        var changed = state
        changed.handled[id] = Outcome(revision: revision, result: result)
        changed.pending.append(id)
        if let arrival { changed.recent = Array(([arrival] + state.recent).prefix(20)) }
        changed.intent = nil
        changed.fingerprint = nil
        try persist(changed)
    }

    // Count only a write made now, not a previous launch's completed write.
    @discardableResult func recover(_ ledger: LedgerViewModel) throws -> Bool {
        try checkDisk()
        guard let bytes = state.intent else { return false }
        guard Data(SHA256.hash(data: bytes)) == state.fingerprint else { throw FishDraftIssue.conflict }
        let intent = try JSONDecoder().decode(FishIntent.self, from: bytes)
        var book = try ledger.durableFishSnapshot()
        let needsWrite = !intent.applied(in: book)
        if needsWrite {
            // Photos still need a fresh, explicit confirmation after a dropped write.
            guard let data = intent.detail else {
                guard FishGraph.read(intent.id, in: book) == nil else { throw FishDraftIssue.conflict }
                var reset = state
                reset.intent = nil
                reset.fingerprint = nil
                try persist(reset)
                throw FishReceiptError.invalidDraft
            }
            do {
                let entry = try JSONDecoder().decode(FishEntry.self, from: data)
                _ = try JSONDecoder().decode(FishDraft.self, from: data).plan(entry, in: book, detail: data)
                book = try ledger.commitFish(intent.candidate(in: book))
            } catch FishDraftIssue.changed {
                try record(intent.id, revision: intent.revision, result: .changed)
                return false
            }
        }
        guard intent.applied(in: book) else { throw FishDraftIssue.notPersisted }
        try record(intent.id, revision: intent.revision, result: intent.detail == nil ? nil : .applied, arrival: intent.summary)
        return needsWrite && intent.summary != nil
    }

    func requestReview(resume: Bool = false) throws {
        guard !unresolved else { throw FishDraftIssue.conflict }
        var changed = state
        changed.reviewID = UUID()
        if resume {
            changed.lookup = true
            changed.resubmitting = true
            changed.stopped = nil
        }
        try persist(changed)
    }

    func reconcile(high: Int, review: String) throws {
        guard state.packets.isEmpty else { throw FishDraftIssue.conflict }
        var changed = state
        if state.order == 0, high > 0, changed.reviewID == nil { changed.reviewID = UUID() }
        if review == "declined", !state.resubmitting { changed.stopped = .declined }
        changed.lookup = review == "confirmation"
        if !changed.lookup { changed.order = high; changed.resubmitting = false }
        try persist(changed)
    }

    private struct Opening: Encodable {
        let id: UUID
        let totals: CurrencyBalanceTotals
    }

    private struct Content: Encodable {
        let snapshot: LedgerSnapshot
        let openings: [Opening]
    }

    private static func contentKey(_ book: LedgerSnapshot) throws -> Data {
        // Exclude exportedAt from deduplication and impose a stable order on
        // the UUID dictionary. Never re-encode a previously queued packet.
        var copy = book
        copy.balanceBasis = [:]
        // The export may choose a different second after a zone change.
        // Only these two fields represent days in the ledger UI.
        do {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            for i in book.receipts.indices {
                copy.receipts[i].date = utc.startOfDay(for: book.receipts[i].date)
            }
            for i in book.settlements.indices {
                copy.settlements[i].date = utc.startOfDay(for: book.settlements[i].date)
            }
        }
        let openings = book.balanceBasis.map { Opening(id: $0.key, totals: $0.value) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        return try fingerprint(Content(snapshot: copy, openings: openings))
    }

    func enqueue(_ snapshot: LedgerSnapshot, force: Bool = false, zone: TimeZone = .current) throws {
        guard !unresolved, state.stopped == nil, state.packets.isEmpty, !state.lookup else { throw FishDraftIssue.conflict }
        let book = try LedgerBackup.fishSnapshot(snapshot, zone: zone)
        let key = try Self.contentKey(book)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if key == state.rejected, state.failedBuild == build { throw FishDraftIssue.invalid }
        if !force, !needsBook, state.lastContent == key { return }
        guard state.order < LedgerBackup.maxFishInteger else { throw FishDraftIssue.invalid }
        var changed = state
        let data = try LedgerBackup.makeBackupData(from: book)
        guard data.count <= 32 * 1024 * 1024 else {
            changed.failure = 413
            changed.failedBuild = build
            changed.rejected = key
            try persist(changed)
            throw FishDraftIssue.invalid
        }
        changed.order += 1
        changed.lastContent = key
        changed.failure = nil
        changed.failedBuild = nil
        changed.rejected = nil
        changed.packets = [FishLedgerPacket(path: "/v1/ledger", body: data, order: changed.order,
                                            drafts: false, reviewID: state.reviewID)]
        for id in state.pending {
            guard let result = state.handled[id] else { throw FishDraftIssue.conflict }
            if result.result == nil, !book.receipts.contains(where: { $0.id == id }) {
                changed.handled[id]?.dispute = 409
                changed.handled[id]?.ledgerOrder = changed.order
                continue
            }
            let body = FishAck(revision: result.revision, ledgerOrder: changed.order, result: result.result)
            changed.packets.append(FishLedgerPacket(path: "/v1/receipts/\(id.uuidString.lowercased())/ack",
                body: try JSONEncoder().encode(body), order: nil, drafts: result.result != nil))
        }
        changed.pending = []
        try persist(changed)
    }

    func reject(_ packet: FishLedgerPacket, code: Int, older: Bool = false) throws {
        guard packet.order != nil, packet == next, !confirmation || older || code == 409 else { throw FishDraftIssue.conflict }
        var changed = state
        changed.pending = state.packets.compactMap(\.id)
        changed.packets = []
        changed.lastContent = nil
        changed.confirmation = false
        if older { changed.stopped = .older }
        else if code == 409 { changed.lookup = true }
        else {
            changed.failedBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            changed.rejected = state.lastContent
            changed.failure = code
        }
        try persist(changed)
    }

    func received(_ packet: FishLedgerPacket, adoption: Adoption?, declined: Bool = false) throws {
        guard packet.order != nil, packet == next else { throw FishDraftIssue.conflict }
        var changed = state
        if packet.reviewID == state.reviewID { changed.reviewID = nil }
        changed.confirmation = adoption == nil && !declined
        if !changed.confirmation {
            changed.packets.removeFirst()
            if declined { changed.stopped = .declined }
            else {
                changed.adopted = adoption
                // A later complete book settles a result the computer refused earlier.
                for (id, old) in changed.handled where (old.ledgerOrder ?? 0) < (packet.order ?? 0) {
                    changed.handled[id]?.dispute = nil
                }
            }
        }
        try persist(changed)
    }

    func markAligned() throws {
        guard !unresolved, state.packets.isEmpty, !needsBook, !disputed, state.stopped == nil else { return }
        var changed = state
        changed.aligned = state.adopted?.exportedAt
        try persist(changed)
    }

    func complete(_ packet: FishLedgerPacket, dispute: Int? = nil) throws {
        guard packet == ack, let id = packet.id else { throw FishDraftIssue.conflict }
        var changed = state
        changed.packets.removeAll { $0 == packet }
        changed.handled[id]?.dispute = dispute
        changed.handled[id]?.ledgerOrder = try JSONDecoder().decode(FishAck.self, from: packet.body).ledgerOrder
        try persist(changed)
    }
}
