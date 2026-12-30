import Combine
import Foundation
import ReceiptSplitterCore

enum FishDraftIssue: Error, Equatable {
    case unsupported, changed, invalid, notPersisted, alreadyRecorded, conflict, pairing, noUsableEntry
    case busy, confirmation, older, declined, unreachable, invalidResponse

    static func fromHTTP(_ code: Int) -> FishDraftIssue? {
        switch code {
        case 200: return nil
        case 202: return .confirmation
        case 401, 403: return .pairing
        case 404, 409: return .changed
        case 406: return .unsupported
        case 400, 413, 415, 422: return .invalid
        case 500...599: return .unreachable
        default: return .invalidResponse
        }
    }
}

/// The original ledger ticket. Do not decode as ParsedReceipt: that decoder
/// tolerates missing accounting fields and has no authoritative split plan.
struct FishDraft: Decodable, Equatable, Sendable, Identifiable {
    struct Share: Decodable, Equatable, Sendable {
        let personId: UUID
        let amountMinor: Int
    }

    struct SplitPlan: Decodable, Equatable, Sendable {
        struct Row: Decodable, Equatable, Sendable { let shares: [Share] }
        let version: Int
        let payerPersonId: UUID
        let items: [Row]
    }

    struct RawReceipt: Decodable, Equatable, Sendable {
        struct Line: Decodable, Equatable, Sendable {
            let name: String
            let quantity: Int
            let amountMinor: Int
            let taxMinor: Int
            let crvMinor: Int
            let isTaxable: Bool
            let sourceLine: String?
        }

        let merchantName: String
        let dateISO8601: String
        let currency: Currency
        let category: String
        let items: [Line]
        let taxMinor: Int
        let tipMinor: Int
        let discountMinor: Int
        let totalMinor: Int
        let unassignedAmountLines: [String]
        let splitPlan: SplitPlan
    }

    let id: UUID
    let source: String
    let state: String
    let revision: Int
    let created: Int
    let receipt: RawReceipt

    // Both the phone's local calendar and the desktop's UTC day must denote the
    // day the owner approved. Never silently slide a receipt across midnight.
    static func day(_ value: String, zone: TimeZone) throws -> Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2],
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (2000...2100).contains(y), String(format: "%04d-%02d-%02d", y, m, d) == value
        else { throw FishDraftIssue.invalid }
        for hour in [12, 18, 6] {
            let requested = DateComponents(year: y, month: m, day: d, hour: hour)
            guard let at = local.date(from: requested) else { continue }
            let matches = [local, utc].allSatisfy {
                let c = $0.dateComponents([.year, .month, .day], from: at)
                return c.year == y && c.month == m && c.day == d
            }
            if matches { return at }
        }
        throw FishDraftIssue.invalid
    }

    struct Graph: Sendable {
        let receipt: Receipt
        let item: ReceiptItem
        let shares: [ItemShare]
        let names: [UUID: String]
    }

    func graph(in snapshot: LedgerSnapshot, zone: TimeZone = .current, now: Date = .now) throws -> Graph {
        let label = receipt.merchantName
        let splitPlan = receipt.splitPlan
        guard source == "ledger", state == "ready",
              (1...LedgerBackup.maxFishInteger).contains(revision),
              (0...LedgerBackup.maxFishInteger).contains(created),
              !label.isEmpty, label.utf16.count <= 24,
              label == label.trimmingCharacters(in: .whitespacesAndNewlines),
              label.rangeOfCharacter(from: .controlCharacters) == nil,
              !["税费", "小费", "小费/费用", "优惠 / Coupon", "taxMinor", "tipMinor", "discountMinor"].contains(label),
              let category = ReceiptCategory(rawValue: receipt.category),
              receipt.items.count == 1, let line = receipt.items.first,
              line.name == label, line.quantity == 1, !line.isTaxable,
              !["taxMinor", "tipMinor", "discountMinor"].contains(line.sourceLine ?? ""),
              line.taxMinor == 0, line.crvMinor == 0,
              receipt.taxMinor == 0, receipt.tipMinor == 0, receipt.discountMinor == 0,
              receipt.unassignedAmountLines.isEmpty,
              (1...999_999_999).contains(receipt.totalMinor), line.amountMinor == receipt.totalMinor,
              splitPlan.version == 1, splitPlan.items.count == 1,
              let shares = splitPlan.items.first?.shares, (1...10).contains(shares.count),
              shares.count <= line.amountMinor else { throw FishDraftIssue.invalid }

        guard !snapshot.receipts.contains(where: { $0.id == id }),
              !(snapshot.retiredFishIDs ?? []).contains(id) else { throw FishDraftIssue.alreadyRecorded }

        let participants = Set(shares.map(\.personId))
        let people = [snapshot.selfPerson] + snapshot.people
        guard participants.count == shares.count, participants.contains(snapshot.selfPerson.id),
              snapshot.selfPerson.isSelf, !snapshot.people.contains(where: \.isSelf),
              Set(people.map(\.id)).count == people.count else { throw FishDraftIssue.invalid }
        let used = participants.union([splitPlan.payerPersonId])
        func displayName(_ person: Person) -> String {
            person.isSelf ? "我" : person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let roster = people.reduce(into: [String: Int]()) { counts, person in
            counts[displayName(person).precomposedStringWithCompatibilityMapping.lowercased(), default: 0] += 1
        }
        var names: [UUID: String] = [:]
        for person in people where used.contains(person.id) {
            let name = displayName(person)
            let display = name.precomposedStringWithCompatibilityMapping.lowercased()
            guard !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil, roster[display] == 1
            else { throw FishDraftIssue.invalid }
            names[person.id] = name
        }
        guard Set(names.keys) == used else { throw FishDraftIssue.changed }

        let item = ReceiptItem(id: UUID(), receiptId: id, name: label, quantity: 1,
                               amountMinor: line.amountMinor, sourceLineReference: nil)
        // The phone allocates the remainder itself by creation date and UUID.
        var expected = SplitAllocator.equalSplit(itemId: item.id, amountMinor: line.amountMinor,
                                                 people: people.filter { participants.contains($0.id) })
        guard expected.count == shares.count,
              expected.allSatisfy({ part in
                  shares.contains { $0.personId == part.personId && $0.amountMinor == part.amountMinor }
              }),
              expected.reduce(0, { $0 + $1.amountMinor }) == receipt.totalMinor
        else { throw FishDraftIssue.invalid }
        for index in expected.indices { expected[index].isManualOverride = true }
        let saved = Receipt(id: id, merchantName: label, date: try Self.day(receipt.dateISO8601, zone: zone),
                            currency: receipt.currency, payerPersonId: splitPlan.payerPersonId, source: .manual,
                            rawTotalMinor: receipt.totalMinor, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                            rawOCRLayout: nil, createdAt: now, updatedAt: now, category: category,
                            desktopRevision: revision)
        return Graph(receipt: saved, item: item, shares: expected, names: names)
    }
}

/// One owner for launch, durable edits, manual sync and decisions. A sheet
/// never owns the sender. Only the pairing-specific queue survives relaunch.
@MainActor
final class FishManualSession: ObservableObject {
    enum Phase: Equatable, Sendable { case unconfirmed, stored, needsReview, synced }
    enum Decision: Equatable, Sendable { case saved, declined }
    enum Action: Sendable {
        case startup, automatic, sync, refresh
        case resume(UUID)
        case save(UUID), decline(UUID)
        case savePhoto(FishPhotoReview, receipt: Receipt, items: [ReceiptItem], shares: [ItemShare])
    }

    struct Review: Identifiable, Sendable {
        let id = UUID()
        let order: Int
    }

    struct Offer: Identifiable, Sendable {
        let id = UUID() // single-use UI token, independent of the durable ticket ID
        let pairingID: String
        let base: LedgerSnapshot
        let draft: FishDraft
        let graph: FishDraft.Graph
        let skipped: Int
    }

    struct Adoption: Sendable {
        let digest: String
        let records: Int
        let exportedAt: Date
    }

    private struct Entry: Decodable {
        let id: UUID
        let source: String
        let state: String
        let revision: Int
        let created: Int
    }

    private struct Inbox: Decodable {
        // A malformed listing must not hide the next usable ticket.
        struct Row: Decodable {
            let entry: Entry?
            init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
        }
        let tickets: [Row]
    }

    @Published private(set) var offer: Offer?
    @Published private(set) var review: Review?
    @Published private(set) var stopped: FishLedgerQueue.Termination?
    var canSync: Bool { paired && offer == nil && stopped == nil }
    @Published private(set) var busy = false
    @Published private(set) var paired = false
    @Published private(set) var phase: Phase = .unconfirmed
    @Published private(set) var issue: FishDraftIssue?
    @Published private(set) var splitHint: String?
    @Published private(set) var decision: Decision?
    @Published private(set) var lastAdoption: Adoption?
    @Published private(set) var checkedInbox = false

    private let directory: URL?
    private let configured: @MainActor () -> (any FishLedgerTransport)?
    private weak var boundLedger: LedgerViewModel?
    private var pairingID: String?
    private var paused = false
    private var dirty = false
    private var launchPending = false
    private(set) var automatic: Task<Void, Never>?

    init(directory: URL? = nil,
         configured: @escaping @MainActor () -> (any FishLedgerTransport)? = { FishReceiptClient.configured() }) {
        self.directory = directory
        self.configured = configured
    }

    private func bind(_ ledger: LedgerViewModel) throws {
        if let boundLedger {
            guard boundLedger === ledger else { throw FishDraftIssue.changed }
            return
        }
        boundLedger = ledger
        ledger.onFishChange = { [weak self, weak ledger] in
            guard let self, let ledger, self.boundLedger === ledger else { return }
            self.schedule(ledger)
        }
    }

    // Record is the initial tab and receives the actual RootTabView ledger.
    // Its callback stays attached through tab changes, edits and imports.
    func start(_ ledger: LedgerViewModel, renewed: Bool = false) {
        guard (try? bind(ledger)) != nil else { return }
        let client = configured()
        let current = client?.isCurrent() == true ? client?.pairingID : nil
        guard renewed || current != pairingID || !paired else { return }
        if current != pairingID { resetPairing(current) }
        guard current != nil else { issue = .pairing; return }
        launchPending = true
        schedule(ledger)
    }

    // An unchanged credential has no pairedEpoch change. A paused queue still
    // needs an actual health check, independent of any ledger transmission.
    func runPairing(_ pairing: FishWeChatPairing) async {
        // Only the foreground loop's owner observes expiry, before its next wait.
        if !pairing.running, !Task.isCancelled {
            pairing.onExpiry = { [weak self] expiredID in
                guard let self, self.pairingID == expiredID else { return }
                self.resetPairing(nil)
                self.issue = .pairing
            }
        }
        guard let verified = await pairing.run(), !Task.isCancelled,
              pairingID == verified, let client = configured(),
              client.pairingID == verified, client.isCurrent() else { return }
        paired = true
        if issue == .pairing { issue = nil }
    }

    func needsPickup(_ photo: FishPhotoReview) -> Bool {
        photo.pairingID != pairingID
    }

    private func resetPairing(_ id: String?) {
        pairingID = id
        paired = id != nil
        offer = nil
        review = nil
        stopped = nil
        decision = nil
        lastAdoption = nil
        checkedInbox = false
        paused = false
        splitHint = nil
        issue = nil
        phase = .unconfirmed
    }

    private func schedule(_ ledger: LedgerViewModel) {
        dirty = true
        guard !busy, automatic == nil else { return }
        automatic = Task { @MainActor [weak self, weak ledger] in
            guard let self else { return }
            defer { self.automatic = nil }
            guard let ledger else { return }
            while self.dirty && !self.busy {
                let launch = self.launchPending
                self.launchPending = false
                self.dirty = false
                try? await self.run(launch ? .startup : .automatic, on: ledger)
            }
        }
    }

    // Use the original receipt date shown in 账本, before export shifts the day.
    private static func describeSplit(_ gap: LedgerBackup.SplitGap, in book: LedgerSnapshot) -> String {
        let receipt = book.receipts[gap.receiptIndex]
        let item = book.receiptItems.filter { $0.receiptId == receipt.id }[gap.rowIndex]
        func label(_ value: String, fallback: String) -> String {
            let text = value.replacingOccurrences(of: "(?i)[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}",
                                                  with: "", options: .regularExpression)
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            return text.isEmpty ? fallback : String(text.prefix(12))
        }
        func money(_ cents: Int) -> String {
            String(cents / 100) + String(format: ".%02d", cents % 100)
        }
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        let shop = label(receipt.merchantName, fallback: "未命名店铺")
        let name = label(item.name, fallback: "未命名商品")
        return "\(day.string(from: receipt.date)) \(shop)（\(receipt.currency.rawValue) \(money(receipt.rawTotalMinor))）"
            + "第\(gap.rowIndex + 1)行「\(name)」还有 \(money(gap.missing)) 没分完。"
    }

    func run(_ action: Action, on ledger: LedgerViewModel) async throws {
        guard !busy else { throw FishDraftIssue.busy }
        try bind(ledger)
        busy = true
        defer {
            busy = false
            if dirty { schedule(ledger) }
        }
        let preview = offer
        guard let client = configured(), client.isCurrent() else {
            resetPairing(nil)
            issue = .pairing
            phase = .needsReview
            throw FishDraftIssue.pairing
        }
        if pairingID != client.pairingID { resetPairing(client.pairingID) }
        // A stale tap belongs to the old screen. Leave the current offer,
        // pairing and queue alone, even when the two peers list the same ID.
        switch action {
        case .savePhoto(let photo, _, _, _):
            guard !needsPickup(photo) else { throw FishDraftIssue.pairing }
        case .save(let token), .decline(let token):
            guard preview?.id == token else { throw FishDraftIssue.changed }
            guard preview?.pairingID == client.pairingID else { throw FishDraftIssue.pairing }
        default: break
        }
        offer = nil
        checkedInbox = false
        splitHint = nil
        do {
            let queue = try FishLedgerQueue(directory: directory, pairingID: client.pairingID)
            let snapshot: LedgerSnapshot
            do {
                snapshot = try ledger.durableFishSnapshot()
            } catch let gap as LedgerBackup.SplitGap {
                switch action {
                case .startup, .automatic, .sync, .refresh, .resume:
                    splitHint = Self.describeSplit(gap, in: ledger.currentSnapshot)
                case .save, .decline, .savePhoto: break
                }
                // Recovery has not run. A stopped head still wins, even on relaunch.
                if let stop = queue.stopped {
                    stopped = stop
                    paused = true
                    lastAdoption = nil
                    review = nil
                    throw stop.issue
                }
                if paused, let issue, issue == .confirmation || issue == .unreachable { throw issue }
                throw FishDraftIssue.invalid
            }
            try queue.recover(snapshot)
            if let stop = queue.stopped {
                // Recheck the current book even on a confirmation tap. A later
                // edit invalidates the token while the dialog is still open.
                try queue.enqueue(snapshot, force: false)
                try showReview(stop, queue: queue)
                switch action {
                case .automatic, .startup: return
                case .resume(let token):
                    guard let review, review.id == token else { throw FishDraftIssue.changed }
                    try checkPairing(client)
                    try queue.resume(reviewing: review.order)
                    stopped = nil
                    self.review = nil
                default: throw stop.issue
                }
            } else {
                stopped = nil
                review = nil
                switch action {
                case .resume: throw FishDraftIssue.changed
                case .automatic, .startup:
                    // An unknown outcome or 202 keeps the original head.
                    if paused {
                        try queue.enqueue(snapshot, force: false)
                        return
                    }
                default: break
                }
            }
            issue = nil
            decision = nil
            phase = .unconfirmed
            switch action {
            case .save, .decline:
                guard let preview else { throw FishDraftIssue.changed }
                let save: Bool
                if case .save = action { save = true } else { save = false }
                try await decide(preview, save: save, ledger: ledger, queue: queue, client: client)
            case .savePhoto(let photo, let receipt, let items, let shares):
                try await decidePhoto(photo, receipt: receipt, items: items, shares: shares,
                                      snapshot: snapshot, ledger: ledger, queue: queue, client: client)
                // The local save and its ordered packets are durable. Leave the
                // network work to the same sender that survives leaving this view.
                schedule(ledger)
            case .sync, .startup, .automatic, .refresh, .resume:
                switch action {
                case .resume: break // The reviewed bytes are already at the head.
                case .startup, .sync: try queue.enqueue(snapshot, force: true)
                default: try queue.enqueue(snapshot, force: false)
                }
                try await drain(queue, ledger: ledger, expected: snapshot, client: client)
                if case .refresh = action {
                    let next = try await receive(snapshot, queue: queue, client: client)
                    guard try ledger.durableFishSnapshot() == snapshot else { throw FishDraftIssue.changed }
                    offer = next
                    checkedInbox = true
                    if next != nil { phase = .unconfirmed }
                }
            }
        } catch {
            let reason: FishDraftIssue
            switch error {
            case let value as FishDraftIssue: reason = value
            case is LedgerBackup.SplitGap: reason = .invalid
            case FishReceiptError.unauthorized, FishReceiptError.invalidPairing: reason = .pairing
            case is DecodingError: reason = .invalidResponse
            case is URLError, is CancellationError, FishReceiptError.unavailable: reason = .unreachable
            default: reason = .notPersisted
            }
            // start(_:renewed:) may already have bound the replacement while we awaited a reply.
            guard pairingID == client.pairingID else { throw reason }
            issue = reason
            if reason == .pairing, !client.isCurrent() { paired = false }
            phase = decision == .saved && reason == .unreachable ? .stored : .needsReview
            throw reason
        }
    }

    private func checkPairing(_ client: any FishLedgerTransport) throws {
        try Task.checkCancellation()
        guard pairingID == client.pairingID, client.isCurrent() else { throw FishDraftIssue.pairing }
    }

    private func request(_ path: String, body: Data? = nil, order: Int? = nil, drafts: Bool = true,
                         client: any FishLedgerTransport) async throws -> Data {
        try checkPairing(client)
        // A window probe has no credentials. Business authorization can be
        // refused even after health accepted this pairing.
        let response = try await client.ledgerRequest(path, body: body, order: order, drafts: drafts)
        try checkPairing(client)
        switch response.stage {
        case .window:
            throw FishDraftIssue.unreachable
        case .health:
            guard response.status == 401 else { throw FishDraftIssue.unreachable }
            paired = false
            throw FishDraftIssue.pairing
        case .business: break
        }
        if response.status == 202 {
            struct Hold: Decodable { let current: Bool; let reason: String }
            guard path == "/v1/ledger", let hold = try? JSONDecoder().decode(Hold.self, from: response.data),
                  !hold.current, hold.reason == "confirmation" else { throw FishDraftIssue.invalidResponse }
        }
        if let issue = FishDraftIssue.fromHTTP(response.status) { throw issue }
        return response.data
    }

    private func fetch(_ id: UUID, client: any FishLedgerTransport) async throws -> FishDraft {
        let bytes = try await request("/v1/receipts/" + id.uuidString.lowercased(), client: client)
        return try JSONDecoder().decode(FishDraft.self, from: bytes)
    }

    private func receive(_ snapshot: LedgerSnapshot, queue: FishLedgerQueue,
                         client: any FishLedgerTransport) async throws -> Offer? {
        let bytes = try await request("/v1/inbox", client: client)
        let inbox = try JSONDecoder().decode(Inbox.self, from: bytes)
        let entries = inbox.tickets.compactMap(\.entry)
        let counts = Dictionary(grouping: entries, by: \.id)
        var skipped = inbox.tickets.count - entries.count
        for entry in entries where entry.source == "ledger" && entry.state == "ready" {
            if queue.contains(entry.id) { continue }
            guard counts[entry.id]?.count == 1,
                  (1...LedgerBackup.maxFishInteger).contains(entry.revision),
                  (0...LedgerBackup.maxFishInteger).contains(entry.created) else {
                skipped += 1
                continue
            }
            let draft: FishDraft
            do {
                draft = try await fetch(entry.id, client: client)
            } catch is DecodingError {
                skipped += 1
                continue
            }
            guard draft.id == entry.id, draft.revision == entry.revision, draft.created == entry.created,
                  draft.source == entry.source, draft.state == entry.state,
                  let graph = try? draft.graph(in: snapshot) else {
                skipped += 1
                continue
            }
            return Offer(pairingID: client.pairingID, base: snapshot, draft: draft, graph: graph, skipped: skipped)
        }
        if skipped > 0 { throw FishDraftIssue.noUsableEntry }
        return nil
    }

    private func decide(_ offer: Offer, save: Bool, ledger: LedgerViewModel, queue: FishLedgerQueue,
                        client: any FishLedgerTransport) async throws {
        let draft = offer.draft
        guard !paused, queue.next == nil, !queue.contains(draft.id),
              try await fetch(draft.id, client: client) == offer.draft,
              try ledger.durableFishSnapshot() == offer.base else { throw FishDraftIssue.changed }
        let graph = try draft.graph(in: offer.base)
        guard graph.receipt.date == offer.graph.receipt.date else { throw FishDraftIssue.changed }

        // No suspension between the final check, intent and verified local write.
        try checkPairing(client)
        let expected: LedgerSnapshot
        if save {
            expected = try commit(id: draft.id, revision: draft.revision, receipt: graph.receipt,
                                  items: [graph.item], shares: graph.shares, ledger: ledger, queue: queue)
        } else {
            expected = offer.base
            try queue.decline(id: draft.id, revision: draft.revision)
            decision = .declined
        }
        try await drain(queue, ledger: ledger, expected: expected, client: client)
    }

    private func decidePhoto(_ photo: FishPhotoReview, receipt: Receipt, items: [ReceiptItem], shares: [ItemShare],
                             snapshot: LedgerSnapshot, ledger: LedgerViewModel, queue: FishLedgerQueue,
                             client: any FishLedgerTransport) async throws {
        let ticket = photo.ticket
        guard !queue.contains(ticket.id) else { throw FishDraftIssue.alreadyRecorded }
        guard !paused, queue.next == nil else { throw FishDraftIssue.conflict }
        guard ticket.isReadyPhoto, let original = ticket.receipt,
              receipt.id == ticket.id, receipt.desktopRevision == ticket.revision,
              receipt.source == .photo || receipt.source == .upload,
              receipt.merchantName == original.merchantName, receipt.currency == original.currency,
              receipt.rawTotalMinor == original.payableTotalMinor, receipt.taxMinor == original.taxMinor,
              receipt.tipMinor == original.payableTipMinor, receipt.discountMinor == original.discountMinor,
              items.count == original.items.count else { throw FishDraftIssue.changed }
        for (item, row) in zip(items, original.items) {
            guard item.name == ReceiptItemNameLocalizer.displayName(for: row.name, sourceLine: row.sourceLine),
                  item.quantity == row.quantity, item.amountMinor == row.amountMinor,
                  item.taxMinor == row.taxMinor, item.crvMinor == row.crvMinor, item.weight == row.weight
            else { throw FishDraftIssue.changed }
        }
        let members = Set(snapshot.people.map(\.id)).union([snapshot.selfPerson.id])
        guard members.contains(receipt.payerPersonId), shares.allSatisfy({ members.contains($0.personId) }),
              Set(shares.map(\.receiptItemId)) == Set(items.map(\.id)) else { throw FishDraftIssue.invalid }
        let path = "/v1/receipts/" + ticket.id.uuidString.lowercased()
        let bytes = try await request(path, drafts: false, client: client)
        guard try JSONDecoder().decode(FishTicket.self, from: bytes) == photo.ticket,
              try ledger.durableFishSnapshot() == snapshot else { throw FishDraftIssue.changed }
        // The matrix parsed the slip's date at midnight UTC. Use the same
        // calendar day locally and in the portable book, even west of UTC.
        var checked = receipt
        checked.date = try FishDraft.day(original.dateISO8601, zone: .current)
        try checkPairing(client)
        _ = try commit(id: ticket.id, revision: ticket.revision, receipt: checked,
                       items: items, shares: shares, ledger: ledger, queue: queue)
    }

    private func commit(id: UUID, revision: Int, receipt: Receipt, items: [ReceiptItem], shares: [ItemShare],
                        ledger: LedgerViewModel, queue: FishLedgerQueue) throws -> LedgerSnapshot {
        try queue.begin(id: id, revision: revision, receipt: receipt, items: items, shares: shares)
        let stored = try ledger.commitFish(receipt: receipt, items: items, shares: shares)
        decision = .saved
        phase = .stored
        try queue.recover(stored)
        return stored
    }

    private func drain(_ queue: FishLedgerQueue, ledger: LedgerViewModel, expected: LedgerSnapshot,
                       client: any FishLedgerTransport) async throws {
        var confirmedSave = false
        var current = expected
        while let packet = queue.next {
            if try queue.isRestored(packet) {
                try queue.stop(packet, because: .restored)
                try showReview(.restored, queue: queue)
                throw FishDraftIssue.changed
            }
            // A cancellation, lost response, rejection or incomplete proof keeps
            // this exact head in place, including its original order and timestamp.
            paused = true
            let bytes = try await request(packet.path, body: packet.body, order: packet.order,
                                          drafts: packet.drafts, client: client)
            let adopted: Adoption?
            if packet.path == "/v1/ledger" {
                adopted = try adoption(bytes, for: packet, queue: queue)
            } else {
                try checkReceipt(bytes, for: packet)
                confirmedSave = confirmedSave || packet.path.hasSuffix("/ack")
                adopted = nil
            }
            try checkPairing(client)
            try queue.complete(packet)
            if let adopted { lastAdoption = adopted }
            // A local edit may have landed while awaiting the peer. Never send
            // the next packet from an unreadable book or report a stale success.
            current = try ledger.durableFishSnapshot()
            if current != expected { dirty = true }
        }
        // next also returns nil on a stale/unreadable queue. recover checks
        // the on-disk generation even when there is nothing to append.
        try queue.recover(current)
        try checkPairing(client)
        paused = false
        if dirty {
            phase = decision == .declined ? .needsReview : .stored
        } else if lastAdoption != nil {
            phase = .synced
        } else if confirmedSave {
            // After a restart an ACK proves receipt, not current adoption.
            phase = .stored
        }
    }

    private func showReview(_ stop: FishLedgerQueue.Termination, queue: FishLedgerQueue) throws {
        stopped = stop
        paused = true
        lastAdoption = nil
        phase = .needsReview
        issue = stop.issue
        if let order = try queue.reviewableOrder() {
            if review?.order != order { review = Review(order: order) }
        } else {
            review = nil
        }
    }

    private func adoption(_ bytes: Data, for packet: FishLedgerPacket, queue: FishLedgerQueue) throws -> Adoption {
        struct Reply: Decodable {
            let current: Bool
            let reason: String?
            let digest: String
            let records: Int
        }
        let reply = try JSONDecoder().decode(Reply.self, from: bytes)
        let book = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: packet.body)
        guard reply.digest.utf8.count == 64, reply.digest.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }), reply.records == book.snapshot.receipts.count + book.snapshot.settlements.count else {
            throw FishDraftIssue.invalidResponse
        }
        // request() returns data only on 200. Contradictory or incomplete
        // evidence cannot authorize moving past an unconfirmed head.
        if !reply.current, let reason = reply.reason,
           let stop = FishLedgerQueue.Termination(rawValue: reason), stop != .restored {
            try queue.stop(packet, because: stop)
            try showReview(stop, queue: queue)
            throw stop.issue
        }
        guard reply.current, reply.reason == nil else { throw FishDraftIssue.invalidResponse }
        // The digest describes the peer's normalized book, not the wire bytes.
        return Adoption(digest: reply.digest, records: reply.records, exportedAt: book.exportedAt)
    }

    private func checkReceipt(_ bytes: Data, for packet: FishLedgerPacket) throws {
        struct Reply: Decodable { let id: UUID; let state: String }
        let parts = packet.path.split(separator: "/")
        let reply = try JSONDecoder().decode(Reply.self, from: bytes)
        guard parts.count == 4, parts[0] == "v1", parts[1] == "receipts",
              let id = UUID(uuidString: String(parts[2])), reply.id == id,
              (packet.path.hasSuffix("/ack") && reply.state == "saved") ||
              (packet.path.hasSuffix("/decline") && reply.state == "declined")
        else { throw FishDraftIssue.invalidResponse }
    }
}
