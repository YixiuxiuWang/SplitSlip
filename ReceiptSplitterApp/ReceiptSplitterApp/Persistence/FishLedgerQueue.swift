import CryptoKit
import Foundation
import ReceiptSplitterCore

struct FishLedgerPacket: Codable, Equatable, Sendable {
    let path: String
    let body: Data
    let order: Int?
    let drafts: Bool
}

/// One file per pairing, one atomic replacement per transition. A ledger and
/// the acknowledgement citing its order are committed together. Transport
/// decisions (including whether a reply is final) belong to the caller.
@MainActor
final class FishLedgerQueue {
    enum Termination: String, Codable {
        case older, declined
        case restored // Local undo/import of a previously stopped book, never a peer reply.

        var issue: FishDraftIssue {
            switch self {
            case .older: return .older
            case .declined: return .declined
            case .restored: return .changed
            }
        }
    }

    // Evidence only. These packets never enter the sender again, including
    // the ACK whose ledgerOrder names the original, unadopted book.
    struct ReviewRecord: Codable, Equatable {
        let reason: Termination
        let packets: [FishLedgerPacket]
        let replacementOrder: Int
        let stoppedContent: Data
        let replacementContent: Data
    }

    private struct Intent: Codable, Equatable {
        let id: UUID
        let revision: Int
        let fingerprint: Data
    }

    private struct State: Codable, Equatable {
        let version: Int
        let pairingID: String
        var order = 0
        var lastContent: Data?
        var intent: Intent?
        var handled: Set<UUID> = []
        var packets: [FishLedgerPacket] = []
        // Absent in earlier v1 files. A stopped head stays byte-for-byte in
        // packets until an explicit review atomically records its disposition.
        var stopped: Termination?
        var reviewed: [ReviewRecord]?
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
            guard decoded.version == 1, decoded.pairingID == pairingID,
                  (0...LedgerBackup.maxFishInteger).contains(decoded.order),
                  (decoded.order == 0) == (decoded.lastContent == nil) else { throw FishDraftIssue.conflict }
            state = decoded
            diskStamp = stored.stamp
        } else {
            state = State(version: 1, pairingID: pairingID)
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
    private func checkDisk() throws {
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

    private struct Graph: Encodable {
        let receipt: Receipt
        let items: [ReceiptItem]
        let shares: [ItemShare]
    }

    private static func fingerprint<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(value)))
    }

    private static func graph(_ receipt: Receipt, _ items: [ReceiptItem], _ shares: [ItemShare]) throws -> Data {
        try LedgerBackup.checkFishReceipt(receipt, items: items, shares: shares)
        return try fingerprint(Graph(receipt: receipt, items: items,
                                     shares: shares.sorted { $0.id.uuidString < $1.id.uuidString }))
    }

    func begin(id: UUID, revision: Int, receipt: Receipt, items: [ReceiptItem], shares: [ItemShare]) throws {
        guard state.stopped == nil, state.intent == nil else { throw FishDraftIssue.conflict }
        guard !contains(id) else { throw FishDraftIssue.alreadyRecorded }
        guard id == receipt.id, revision == receipt.desktopRevision,
              (1...LedgerBackup.maxFishInteger).contains(revision) else { throw FishDraftIssue.invalid }
        var updated = state
        updated.intent = Intent(id: id, revision: revision, fingerprint: try Self.graph(receipt, items, shares))
        try persist(updated)
    }

    func contains(_ id: UUID) -> Bool { state.handled.contains(id) }

    func recover(_ snapshot: LedgerSnapshot) throws {
        let portable = try LedgerBackup.fishSnapshot(snapshot)
        let retired = Set(snapshot.retiredFishIDs ?? [])
        var missingWrite = false
        var updated = state
        updated.handled.formUnion(retired)
        updated.handled.formUnion(snapshot.receipts.map(\.id))
        if let intent = state.intent {
            if let receipt = snapshot.receipts.first(where: { $0.id == intent.id }) {
                let rows = snapshot.receiptItems.filter { $0.receiptId == receipt.id }
                let ids = Set(rows.map(\.id))
                let splits = snapshot.itemShares.filter { ids.contains($0.receiptItemId) }
                guard !retired.contains(receipt.id), receipt.desktopRevision == intent.revision,
                      try Self.graph(receipt, rows, splits) == intent.fingerprint else {
                    throw FishDraftIssue.conflict
                }
                try Self.appendBook(portable, to: &updated, force: true)
                // Preserve the header with the packet. The receipt may have
                // been edited or deleted by the time this ACK is retried.
                updated.packets.append(try Self.response(id: intent.id, revision: intent.revision, order: updated.order,
                                                         drafts: receipt.source == .manual))
            } else {
                missingWrite = !retired.contains(intent.id)
            }
            // Absent and never saved: release for a fresh explicit attempt.
            // Deleted after save: the durable tombstone above prevents replay.
            // In neither case is an acknowledgement synthesized.
            updated.intent = nil
        }
        try persist(updated)
        if missingWrite { throw FishDraftIssue.notPersisted }
    }

    func decline(id: UUID, revision: Int) throws {
        guard state.stopped == nil, state.intent == nil else { throw FishDraftIssue.conflict }
        guard !contains(id) else { throw FishDraftIssue.alreadyRecorded }
        guard (1...LedgerBackup.maxFishInteger).contains(revision) else { throw FishDraftIssue.invalid }
        var updated = state
        updated.handled.insert(id)
        updated.packets.append(try Self.response(id: id, revision: revision, order: nil, drafts: true))
        try persist(updated)
    }

    private static func response(id: UUID, revision: Int, order: Int?, drafts: Bool) throws -> FishLedgerPacket {
        var fields = ["revision": revision]
        if let order { fields["ledgerOrder"] = order }
        let action = order == nil ? "decline" : "ack"
        let path = "/v1/receipts/\(id.uuidString.lowercased())/\(action)"
        return FishLedgerPacket(path: path, body: try JSONEncoder().encode(fields), order: nil, drafts: drafts)
    }

    func enqueue(_ snapshot: LedgerSnapshot, force: Bool, zone: TimeZone = .current) throws {
        guard state.intent == nil else { throw FishDraftIssue.conflict }
        let portable = try LedgerBackup.fishSnapshot(snapshot, zone: zone)
        var updated = state
        updated.handled.formUnion(snapshot.retiredFishIDs ?? [])
        updated.handled.formUnion(snapshot.receipts.map(\.id))
        try Self.appendBook(portable, to: &updated, force: force)
        try persist(updated)
    }

    private struct Opening: Encodable {
        let id: UUID
        let totals: CurrencyBalanceTotals
    }

    private struct Content: Encodable {
        let snapshot: LedgerSnapshot
        let openings: [Opening]
    }

    private static func contentKey(_ book: LedgerSnapshot, legacy: Bool = false) throws -> Data {
        // Exclude exportedAt from deduplication and impose a stable order on
        // the UUID dictionary. Never re-encode a previously queued packet.
        var copy = book
        copy.balanceBasis = [:]
        // The export may choose a different second after a zone change.
        // Only these two fields represent days in the ledger UI.
        if !legacy {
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
        let digest = try fingerprint(Content(snapshot: copy, openings: openings))
        // Tag day-based keys. Earlier v1 files stored a bare SHA-256 digest.
        return legacy ? digest : Data([1]) + digest
    }

    private static func appendBook(_ book: LedgerSnapshot, to updated: inout State, force: Bool) throws {
        let key = try contentKey(book)
        if (!force || !updated.packets.isEmpty) {
            if updated.lastContent == key { return }
            if updated.lastContent?.count == SHA256.Digest.byteCount {
                if let latest = updated.packets.last(where: { $0.order == updated.order }) {
                    if try contentKey(of: latest) == key { return }
                } else if try contentKey(book, legacy: true) == updated.lastContent {
                    return // Already sent. Only an exact legacy match can be established.
                }
            }
        }
        guard updated.order < LedgerBackup.maxFishInteger else { throw FishDraftIssue.invalid }
        let data = try LedgerBackup.makeBackupData(from: book)
        guard data.count <= 32 * 1024 * 1024 else { throw FishDraftIssue.invalid }
        updated.order += 1
        updated.lastContent = key
        updated.packets.append(FishLedgerPacket(path: "/v1/ledger", body: data, order: updated.order, drafts: false))
    }

    var next: FishLedgerPacket? {
        guard state.intent == nil, (try? checkDisk()) != nil else { return nil }
        return state.packets.first
    }

    var stopped: Termination? { state.stopped }
    var reviewed: [ReviewRecord] { state.reviewed ?? [] }

    // Compare the same portable representation whether this packet is
    // still the latest export or an edit arrived while it awaited a reply.
    private static func contentKey(of packet: FishLedgerPacket) throws -> Data {
        try contentKey(LedgerBackup.decodeSnapshot(from: packet.body))
    }

    // Check only the actual head. A restored backup behind a pending 202
    // must never prevent checking the earlier order with its original bytes.
    func isRestored(_ packet: FishLedgerPacket) throws -> Bool {
        guard let order = packet.order, let last = reviewed.last,
              order > last.replacementOrder else { return false }
        let key = try Self.contentKey(of: packet)
        for record in reviewed.reversed() {
            if record.stoppedContent == key { return true }
            if record.replacementContent == key { return false }
            // Old records retain the stopped packet, but only a seconds-based
            // digest of its replacement. Never infer clearance from that digest.
            if record.stoppedContent.count == SHA256.Digest.byteCount {
                guard let stopped = record.packets.first else { throw FishDraftIssue.conflict }
                if try Self.contentKey(of: stopped) == key { return true }
            }
        }
        return false
    }

    func stop(_ packet: FishLedgerPacket, because reason: Termination) throws {
        guard state.stopped == nil, state.intent == nil, state.packets.first == packet,
              packet.path == "/v1/ledger", packet.order != nil else { throw FishDraftIssue.conflict }
        var updated = state
        updated.stopped = reason
        try persist(updated)
    }

    // Only the most recent local edit can be chosen. An intervening edit
    // followed by undo must not turn the stopped book into a new proposal.
    func reviewableOrder() throws -> Int? {
        guard state.stopped != nil, state.intent == nil,
              let head = state.packets.first, let original = head.order,
              let latest = state.packets.last, let order = latest.order,
              order > original, order == state.order else { return nil }
        for packet in state.packets.dropFirst().dropLast() where packet.path != "/v1/ledger" {
            guard packet.path.hasSuffix("/ack"),
                  try JSONDecoder().decode([String: Int].self, from: packet.body)["ledgerOrder"] == original
            else { throw FishDraftIssue.conflict }
        }
        return try Self.contentKey(of: head) != Self.contentKey(of: latest) ? order : nil
    }

    func resume(reviewing order: Int) throws {
        guard let reason = state.stopped, let head = state.packets.first,
              let latest = state.packets.last,
              try reviewableOrder() == order else { throw FishDraftIssue.changed }
        var updated = state
        updated.reviewed = reviewed + [ReviewRecord(
            reason: reason, packets: Array(state.packets.dropLast()), replacementOrder: order,
            stoppedContent: try Self.contentKey(of: head),
            replacementContent: try Self.contentKey(of: latest))]
        updated.packets = [latest]
        updated.stopped = nil
        try persist(updated)
    }

    func complete(_ packet: FishLedgerPacket) throws {
        guard state.stopped == nil, state.intent == nil, state.packets.first == packet else {
            throw FishDraftIssue.conflict
        }
        var updated = state
        updated.packets.removeFirst()
        try persist(updated)
    }
}
