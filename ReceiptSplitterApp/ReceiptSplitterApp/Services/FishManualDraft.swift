import Combine
import Foundation
import ReceiptSplitterCore

enum FishDraftIssue: Error, Equatable {
    case unsupported, permission, changed, invalid, notPersisted, alreadyRecorded, conflict, pairing
    case busy, confirmation, older, declined, unreachable, invalidResponse
}

extension FishResult {
    init(rejecting error: Error) throws {
        switch error {
        case FishDraftIssue.changed: self = .changed
        case FishDraftIssue.invalid, is DecodingError: self = .invalid
        default: throw error
        }
    }
}

struct FishGraph: Codable, Equatable, Sendable {
    var receipt: Receipt
    var receiptItems: [ReceiptItem]
    var itemShares: [ItemShare]

    var members: Set<UUID> { Set(itemShares.map(\.personId)).union([receipt.payerPersonId]) }

    static func read(_ id: UUID, in book: LedgerSnapshot) -> Self? {
        guard let receipt = book.receipts.first(where: { $0.id == id }) else { return nil }
        let rows = book.receiptItems.filter { $0.receiptId == id }
        let ids = Set(rows.map(\.id))
        return Self(receipt: receipt, receiptItems: rows, itemShares: book.itemShares
            .filter { ids.contains($0.receiptItemId) }.sorted { $0.id.uuidString < $1.id.uuidString })
    }
}

struct FishEntry: Codable, Equatable, Sendable {
    let id: UUID
    let source: String
    let state: String
    let revision: Int
    let created: Int
}

struct FishDraft: Decodable {
    enum Kind: String, Codable, Sendable { case add, edit, delete, settle }
    struct Member: Decodable, Equatable {
        let id: UUID
        let name: String
        let isSelf: Bool
    }
    // ReceiptItem intentionally tolerates missing legacy fields in backups.
    // A remote before-image must explicitly prove tax, deposit and weight.
    private struct StrictRows: Decodable {
        struct Row: Decodable {
            let taxMinor: Int
            let crvMinor: Int
            let weight: PackSize?
        }
        let receiptItems: [Row]
    }
    struct Duplicates: Decodable { let sameIds: [UUID] }
    struct Payment: Decodable {
        let fromPersonId, toPersonId: UUID
        let currency: Currency
        let amountMinor: Int
        let day: String
    }
    struct Edit: Decodable {
        let mode: String
        let day: String?
        let payerPersonId: UUID?
        let receipt: RawReceipt?
    }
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


    let kind: Kind
    let targetId: UUID
    let people: [Member]
    let before: FishGraph?
    let same: [UUID]?
    let after: RawReceipt?
    let edit: Edit?
    let payment: Payment?

    enum Keys: String, CodingKey { case kind, targetId, people, before, after }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        targetId = try c.decode(UUID.self, forKey: .targetId)
        people = try c.decode([Member].self, forKey: .people)
        let existing = kind == .edit || kind == .delete
        if existing { _ = try c.decode(StrictRows.self, forKey: .before) }
        before = existing ? try c.decode(FishGraph.self, forKey: .before) : nil
        same = existing ? nil : try c.decode(Duplicates.self, forKey: .before).sameIds
        after = kind == .add ? try c.decode(RawReceipt.self, forKey: .after) : nil
        edit = kind == .edit ? try c.decode(Edit.self, forKey: .after) : nil
        payment = kind == .settle ? try c.decode(Payment.self, forKey: .after) : nil
        if kind == .delete {
            guard try c.decodeNil(forKey: .after) else { throw FishDraftIssue.invalid }
        }
    }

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

    private static func validName(_ label: String) -> Bool {
        !label.isEmpty && label.utf16.count <= 24 &&
        label == label.trimmingCharacters(in: .whitespacesAndNewlines) &&
        label.rangeOfCharacter(from: .controlCharacters) == nil &&
        !["税费", "小费", "小费/费用", "优惠 / Coupon", "taxMinor", "tipMinor", "discountMinor"].contains(label)
    }

    private func graph(_ receipt: RawReceipt, replacing old: FishGraph?, revision: Int, now: Date) throws -> FishGraph {
        let label = receipt.merchantName
        let splitPlan = receipt.splitPlan
        guard Self.validName(label),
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
              Set(shares.map(\.personId)).count == shares.count,
              shares.allSatisfy({ (1...line.amountMinor).contains($0.amountMinor) }),
              shares.reduce(0, { $0 + $1.amountMinor }) == line.amountMinor else { throw FishDraftIssue.invalid }
        let day = try Self.day(receipt.dateISO8601, zone: .current)
        var saved = old?.receipt ?? Receipt(id: targetId, merchantName: label, date: day,
            currency: receipt.currency, payerPersonId: splitPlan.payerPersonId, source: .manual,
            rawTotalMinor: receipt.totalMinor, taxMinor: 0, tipMinor: 0, discountMinor: 0,
            rawOCRLayout: nil, createdAt: now, updatedAt: now, category: category, desktopRevision: revision)
        var item = old?.receiptItems.first ?? ReceiptItem(id: UUID(), receiptId: targetId, name: label,
            quantity: 1, amountMinor: line.amountMinor, sourceLineReference: nil)
        if let old {
            let parts = old.itemShares
            guard saved.source == .manual, saved.category != nil, saved.customTip == nil,
                  Self.validName(saved.merchantName), saved.merchantName == item.name,
                  old.receiptItems.count == 1, item.quantity == 1, item.weight == nil,
                  item.crvMinor == 0, item.taxMinor == 0, saved.taxMinor == 0, saved.tipMinor == 0,
                  saved.discountMinor == 0, (1...999_999_999).contains(saved.rawTotalMinor),
                  (1...10).contains(parts.count), parts.allSatisfy({ $0.amountMinor > 0 }),
                  Set(parts.map(\.personId)).count == parts.count else { throw FishDraftIssue.invalid }
            saved.merchantName = label
            saved.currency = receipt.currency
            saved.category = category
            saved.rawTotalMinor = line.amountMinor
            saved.payerPersonId = splitPlan.payerPersonId
            if !Self.sameDay(saved.date, day) { saved.date = day }
            saved.updatedAt = now
            item.name = label
            item.amountMinor = line.amountMinor
        }
        let assigned = shares.map { part in
            ItemShare(id: old?.itemShares.first(where: { $0.personId == part.personId })?.id ?? UUID(),
                      receiptItemId: item.id, personId: part.personId, amountMinor: part.amountMinor, isManualOverride: true)
        }
        return FishGraph(receipt: saved, receiptItems: [item], itemShares: assigned)
    }

    static func sameDay(_ a: Date, _ b: Date) -> Bool {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.isDate(a, inSameDayAs: b)
    }

    func plan(_ entry: FishEntry, in book: LedgerSnapshot, detail: Data, now: Date = .now) throws -> FishIntent {
        func fold(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping.lowercased()
        }
        let owner = book.selfPerson.id
        let old = FishGraph.read(targetId, in: book)
        var next: FishGraph?
        var paid: Settlement?
        var duplicates: [UUID] = []
        var used: Set<UUID> = [owner]
        if var expected = before {
            guard expected.receipt.id == targetId else { throw FishDraftIssue.invalid }
            guard let original = old,
                  let current = FishGraph.read(targetId, in: try LedgerBackup.fishSnapshot(book)),
                  Self.sameDay(expected.receipt.date, current.receipt.date) else { throw FishDraftIssue.changed }
            expected.receipt.date = current.receipt.date
            guard expected == current else { throw FishDraftIssue.changed }
            used.formUnion(current.members)
            if let edit {
                if edit.mode == "fields", let day = edit.day, let payer = edit.payerPersonId, edit.receipt == nil {
                    var revised = original
                    let date = try Self.day(day, zone: .current)
                    if !Self.sameDay(date, original.receipt.date) { revised.receipt.date = date }
                    revised.receipt.payerPersonId = payer
                    revised.receipt.updatedAt = now
                    next = revised
                } else if edit.mode == "line", let line = edit.receipt, edit.day == nil, edit.payerPersonId == nil {
                    next = try graph(line, replacing: original, revision: entry.revision, now: now)
                } else { throw FishDraftIssue.invalid }
            }
        } else {
            guard entry.id == targetId else { throw FishDraftIssue.invalid }
            guard old == nil, !book.settlements.contains(where: { $0.id == targetId }),
                  !(book.retiredFishIDs ?? []).contains(targetId) else { throw FishDraftIssue.changed }
            if let after {
                let added = try graph(after, replacing: nil, revision: entry.revision, now: now)
                duplicates = book.receipts.filter {
                    $0.currency == after.currency && $0.rawTotalMinor == after.totalMinor &&
                    fold($0.merchantName) == fold(after.merchantName) && Self.sameDay($0.date, added.receipt.date)
                }.map(\.id)
                next = added
            } else if let p = payment {
                guard p.fromPersonId != p.toPersonId, p.fromPersonId == owner || p.toPersonId == owner,
                      (1...LedgerBackup.maxFishInteger).contains(p.amountMinor) else { throw FishDraftIssue.invalid }
                used.formUnion([p.fromPersonId, p.toPersonId])
                let date = try Self.day(p.day, zone: .current)
                paid = Settlement(id: targetId, fromPersonId: p.fromPersonId, toPersonId: p.toPersonId,
                    currency: p.currency, amountMinor: p.amountMinor, date: date, note: nil, createdAt: now)
                duplicates = book.settlements.filter {
                    $0.fromPersonId == p.fromPersonId && $0.toPersonId == p.toPersonId &&
                    $0.amountMinor == p.amountMinor && $0.currency == p.currency && Self.sameDay($0.date, date)
                }.map(\.id)
            }
            guard duplicates.sorted(by: { $0.uuidString < $1.uuidString }) == same else { throw FishDraftIssue.changed }
        }
        if let next { used.formUnion(next.members) }
        let roster = [book.selfPerson] + book.people
        let names = Dictionary(grouping: roster) { fold($0.isSelf ? "我" : $0.name) }
        let expected = roster.filter { used.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard used.count == expected.count,
              expected.map({ Member(id: $0.id, name: $0.name, isSelf: $0.isSelf) }) == people,
              expected.allSatisfy({ names[fold($0.isSelf ? "我" : $0.name)]?.count == 1 && !fold($0.name).isEmpty })
        else { throw FishDraftIssue.changed }
        let label = (next ?? old)?.receipt
        let name = label?.merchantName ?? expected.first(where: { !$0.isSelf })?.name ?? "还款"
        guard let amount = label?.rawTotalMinor ?? paid?.amountMinor,
              let currency = label?.currency ?? paid?.currency else { throw FishDraftIssue.invalid }
        let summary = FishArrival(id: entry.id, targetID: targetId, kind: kind, name: name, amountMinor: amount,
                                  currency: currency, receivedAt: now)
        return FishIntent(id: entry.id, revision: entry.revision, detail: detail, before: old,
                          after: next, settlement: paid, summary: summary)
    }
}

@MainActor
final class FishManualSession: ObservableObject {
    enum Phase: Equatable { case unconfirmed, stored, needsReview, synced }
    enum Waiting: Equatable { case unpaired, weChat, resend, offline }
    enum Action: Sendable {
        case startup, automatic, resume
        case savePhoto(FishPhotoReview, receipt: Receipt, items: [ReceiptItem], shares: [ItemShare])
    }

    private struct DetailHeader: Decodable {
        let kind: FishDraft.Kind
        let targetId: UUID
    }

    private struct Inbox: Decodable {
        struct Row: Decodable {
            let entry: FishEntry?
            init(from decoder: Decoder) throws { entry = try? FishEntry(from: decoder) }
        }
        let tickets: [Row]
        let high: Int
        let review: String
    }

    @Published private(set) var recent: [FishArrival] = []
    @Published var received = 0
    @Published private(set) var bookFailure: Int?
    @Published private(set) var lastAligned: Date?
    @Published private(set) var waiting: Waiting? = .unpaired
    @Published private(set) var busy = false
    @Published private(set) var paired = false
    @Published private(set) var phase: Phase = .unconfirmed
    @Published private(set) var issue: FishDraftIssue?
    @Published private(set) var splitHint: String?
    @Published private(set) var lastAdoption: FishLedgerQueue.Adoption?
    private let directory: URL?
    private let configured: @MainActor () -> (any FishLedgerTransport)?
    private weak var boundLedger: LedgerViewModel?
    private var pairingID: String?
    private var dirty = false
    private var pendingPickup = false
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
        let canImport: @MainActor (Bool) -> Bool = { [weak self] review in
            guard let self else { return false }
            guard let client = self.configured() else { return true }
            guard client.isCurrent() else { return false }
            guard let queue = try? FishLedgerQueue(directory: self.directory, pairingID: client.pairingID),
                  !queue.unresolved else { return false }
            return !review || (try? queue.requestReview()) != nil
        }
        ledger.beforeFishImport = { canImport(false) }
        ledger.beforeBackupImport = { canImport(true) }
        ledger.onFishChange = { [weak self, weak ledger] in
            guard let self, let ledger else { return }
            if self.phase == .synced { self.phase = .stored }
            self.schedule(ledger)
        }
    }

    // Called synchronously before any scene or recurring job can write.
    func prepare(_ ledger: LedgerViewModel) {
        do {
            try bind(ledger)
            guard let client = configured(), client.isCurrent() else { return }
            resetPairing(client.pairingID)
            _ = try recover(ledger, client)
        } catch { issue = .notPersisted }
    }

    private func recover(_ ledger: LedgerViewModel, _ client: any FishLedgerTransport) throws -> FishLedgerQueue {
        do {
            let q = try FishLedgerQueue(directory: directory, pairingID: client.pairingID)
            try ledger.reloadFishWrite()
            if try q.recover(ledger) { received += 1 }
            recent = q.recent
            lastAdoption = q.lastAdoption
            lastAligned = q.lastAligned
            return q
        } catch FishReceiptError.invalidDraft {
            // The photo was absent from a verified book and its intent was cleared.
            throw FishDraftIssue.notPersisted
        } catch {
            ledger.freezeFish()
            throw error
        }
    }

    func runForeground(_ ledgerViewModel: LedgerViewModel, pairing fishPairing: FishWeChatPairing) async {
        while !Task.isCancelled {
            start(ledgerViewModel)
            if waiting == .unpaired { fishPairing.requestCheck() }
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
        }
    }

    func start(_ ledger: LedgerViewModel) {
        guard (try? bind(ledger)) != nil else { return }
        let client = configured()
        let current = client?.isCurrent() == true ? client?.pairingID : nil
        if current != pairingID { resetPairing(current) }
        guard current != nil else { issue = .pairing; return }
        schedule(ledger)
    }

    // A renewed health check can leave the credential and pairedEpoch unchanged.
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
        if issue == .pairing { issue = nil; waiting = nil }
    }

    func needsPickup(_ photo: FishPhotoReview) -> Bool {
        photo.pairingID != pairingID
    }

    private func resetPairing(_ id: String?) {
        pairingID = id
        paired = id != nil
        recent = []
        received = 0
        bookFailure = nil
        splitHint = nil
        lastAdoption = nil
        lastAligned = nil
        waiting = id == nil ? .unpaired : nil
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
                self.dirty = false
                try? await self.run(.automatic, on: ledger)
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
        guard let client = configured(), client.isCurrent() else {
            resetPairing(nil)
            issue = .pairing
            throw FishDraftIssue.pairing
        }
        if pairingID != client.pairingID { resetPairing(client.pairingID) }
        if case let .savePhoto(photo, _, _, _) = action, needsPickup(photo) { throw FishDraftIssue.pairing }
        var disputed = false
        do {
            let queue = try recover(ledger, client)
            defer { if pairingID == client.pairingID { bookFailure = queue.failure } }
            let snapshot = try ledger.durableFishSnapshot()
            try checkPairing(client)
            paired = true
            if case let .savePhoto(photo, receipt, items, shares) = action {
                try await decidePhoto(photo, receipt: receipt, items: items, shares: shares,
                                      snapshot: snapshot, ledger: ledger, queue: queue, client: client)
                schedule(ledger)
                return
            }
            if case .resume = action {
                guard queue.stopped != nil else { throw FishDraftIssue.changed }
                try queue.requestReview(resume: true)
            }
            pendingPickup = false
            try await cycle(queue, ledger: ledger, client: client)
            try checkPairing(client)
            try queue.checkDisk()
            disputed = queue.disputed
            if disputed { throw FishDraftIssue.changed }
            issue = nil
            waiting = nil
            splitHint = nil
            phase = pendingPickup || dirty || lastAdoption == nil ? .stored : .synced
            if phase == .synced {
                try queue.markAligned()
                lastAligned = queue.lastAligned
            }
        } catch {
            let reason: FishDraftIssue
            splitHint = nil
            switch error {
            case let value as FishDraftIssue: reason = value
            case let gap as LedgerBackup.SplitGap:
                splitHint = Self.describeSplit(gap, in: ledger.currentSnapshot)
                reason = .invalid
            case FishReceiptError.unauthorized, FishReceiptError.invalidPairing: reason = .pairing
            case is DecodingError: reason = .invalidResponse
            case is URLError, is CancellationError, FishReceiptError.unavailable: reason = .unreachable
            default: reason = .notPersisted
            }
            guard pairingID == client.pairingID else { throw reason }
            issue = reason
            switch reason {
            case .older, .declined: waiting = .resend
            case .confirmation: waiting = .weChat
            case .changed where disputed: waiting = .weChat
            case .pairing, .permission: paired = false; waiting = .unpaired
            case .unreachable: waiting = .offline
            default: waiting = nil
            }
            phase = reason == .unreachable ? .unconfirmed : .needsReview
            throw reason
        }
    }

    private func checkPairing(_ client: any FishLedgerTransport) throws {
        try Task.checkCancellation()
        guard pairingID == client.pairingID, client.isCurrent() else { throw FishDraftIssue.pairing }
    }

    private func request(_ path: String, packet: FishLedgerPacket? = nil, drafts: Bool = true,
                         client: any FishLedgerTransport) async throws -> FishLedgerResponse {
        try checkPairing(client)
        let response = try await client.ledgerRequest(path, body: packet?.body, order: packet?.order,
            drafts: packet?.drafts ?? drafts, review: packet?.reviewID != nil)
        try checkPairing(client)
        guard response.stage != .window else { throw FishDraftIssue.unreachable }
        if response.status == 401 { throw FishDraftIssue.pairing }
        if response.status == 403 { throw FishDraftIssue.permission }
        guard response.stage == .business, !(500...599).contains(response.status) else { throw FishDraftIssue.unreachable }
        if response.status == 406 { throw FishDraftIssue.unsupported }
        struct Refusal: Decodable { let error: String? }
        if packet != nil, response.status == 400,
           (try? JSONDecoder().decode(Refusal.self, from: response.data))?.error == "传输不完整，请重传原包" {
            throw FishDraftIssue.unreachable
        }
        return response
    }

    private func inbox(_ client: any FishLedgerTransport) async throws -> Inbox {
        let reply = try await request("/v1/inbox", client: client)
        guard reply.status == 200 else { throw FishDraftIssue.unsupported }
        let list = try JSONDecoder().decode(Inbox.self, from: reply.data)
        guard (0...LedgerBackup.maxFishInteger).contains(list.high),
              ["none", "declined", "confirmation"].contains(list.review) else { throw FishDraftIssue.invalidResponse }
        return list
    }

    private func cycle(_ q: FishLedgerQueue, ledger: LedgerViewModel, client: any FishLedgerTransport) async throws {
        // Drain a frozen or previously unconfirmed book before reading new work.
        let originalOrder = q.order
        if q.next != nil { try await drain(q, ledger, client) }
        try checkPairing(client)
        if q.order != originalOrder { return } // A collision already published a fresh book.
        if let stop = q.stopped { throw stop == .older ? FishDraftIssue.older : FishDraftIssue.declined }
        if q.needsLookup {
            let list = try await inbox(client)
            try checkPairing(client)
            try q.reconcile(high: list.high, review: list.review)
            if q.needsLookup { throw FishDraftIssue.confirmation }
            if q.stopped != nil { throw FishDraftIssue.declined }
        }
        if q.needsBook || q.failure != nil {
            try q.enqueue(ledger.durableFishSnapshot())
            try await drain(q, ledger, client)
            try checkPairing(client)
            // First publication and restored books precede pickup in the next round.
            return
        }
        let list = try await inbox(client)
        try checkPairing(client)
        try q.checkDisk()
        if list.review == "confirmation" { throw FishDraftIssue.confirmation }
        if list.review == "declined" {
            try q.reconcile(high: list.high, review: list.review)
            throw FishDraftIssue.declined
        }
        let rows = list.tickets.compactMap(\.entry)
        let counts = Dictionary(grouping: rows, by: \.id)
        var skipped = rows.count != list.tickets.count
        for entry in rows where entry.source == "ledger" && entry.state == "ready" {
            if q.contains(entry.id) { continue }
            guard counts[entry.id]?.count == 1, (1...LedgerBackup.maxFishInteger).contains(entry.revision),
                  (0...LedgerBackup.maxFishInteger).contains(entry.created) else { skipped = true; continue }
            let reply = try await request("/v1/receipts/" + entry.id.uuidString.lowercased(), client: client)
            try checkPairing(client)
            try q.checkDisk()
            if reply.status == 409 {
                let status = try await inbox(client)
                try checkPairing(client)
                if status.review == "confirmation" { throw FishDraftIssue.confirmation }
                if status.review == "declined" {
                    try q.reconcile(high: status.high, review: status.review)
                    throw FishDraftIssue.declined
                }
                skipped = true
                break
            }
            if reply.status == 404 { skipped = true; break }
            guard reply.status == 200 else { throw FishDraftIssue.invalidResponse }
            guard (try? JSONDecoder().decode(FishEntry.self, from: reply.data)) == entry,
                  let header = try? JSONDecoder().decode(DetailHeader.self, from: reply.data) else { skipped = true; break }
            if ledger.editingFish.allObjects.contains(where: { $0.id == header.targetId }) { skipped = true; continue }
            let book = try ledger.durableFishSnapshot()
            let plan: FishIntent
            do {
                let draft = try JSONDecoder().decode(FishDraft.self, from: reply.data)
                plan = try draft.plan(entry, in: book, detail: reply.data)
            } catch {
                let result = try FishResult(rejecting: error)
                try q.record(entry.id, revision: entry.revision, result: result)
                continue
            }
            try commit(plan, in: book, ledger: ledger, queue: q)
        }
        try q.enqueue(ledger.durableFishSnapshot())
        try await drain(q, ledger, client)
        pendingPickup = skipped
    }

    private func commit(_ plan: FishIntent, in book: LedgerSnapshot, ledger: LedgerViewModel,
                        queue: FishLedgerQueue) throws {
        let candidate = try plan.candidate(in: book)
        do {
            try queue.begin(plan)
            _ = try ledger.commitFish(candidate)
            try queue.recover(ledger)
            recent = queue.recent
            phase = .stored
            if plan.summary != nil { received += 1 }
        } catch {
            ledger.freezeFish()
            throw error
        }
    }

    private func decidePhoto(_ photo: FishPhotoReview, receipt: Receipt, items: [ReceiptItem], shares: [ItemShare],
                             snapshot: LedgerSnapshot, ledger: LedgerViewModel, queue: FishLedgerQueue,
                             client: any FishLedgerTransport) async throws {
        let ticket = photo.ticket
        guard !queue.contains(ticket.id), !(snapshot.retiredFishIDs ?? []).contains(ticket.id),
              !snapshot.receipts.contains(where: { $0.id == ticket.id }) else { throw FishDraftIssue.alreadyRecorded }
        guard queue.stopped == nil, queue.next == nil else { throw FishDraftIssue.conflict }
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
        let reply = try await request(path, drafts: false, client: client)
        guard reply.status == 200 else { throw FishDraftIssue.changed }
        let bytes = reply.data
        guard try JSONDecoder().decode(FishTicket.self, from: bytes) == photo.ticket,
              try ledger.durableFishSnapshot() == snapshot else { throw FishDraftIssue.changed }
        // The matrix parsed the slip's date at midnight UTC. Use the same
        // calendar day locally and in the portable book, even west of UTC.
        var checked = receipt
        checked.date = try FishDraft.day(original.dateISO8601, zone: .current)
        try checkPairing(client)
        let graph = FishGraph(receipt: checked, receiptItems: items, itemShares: shares)
        let plan = FishIntent(id: ticket.id, revision: ticket.revision, detail: nil, before: nil,
                              after: graph, settlement: nil, summary: nil)
        try commit(plan, in: snapshot, ledger: ledger, queue: queue)
    }

    private func drain(_ q: FishLedgerQueue, _ ledger: LedgerViewModel, _ client: any FishLedgerTransport,
                       retry: Bool = true) async throws {
        try checkPairing(client)
        try q.checkDisk()
        if let packet = q.next, packet.order != nil {
            let response = try await request(packet.path, packet: packet, client: client)
            try checkPairing(client)
            try q.checkDisk()
            _ = try ledger.durableFishSnapshot()
            let code = response.status
            if code == 409 {
                try q.reject(packet, code: code)
                let list = try await inbox(client)
                try checkPairing(client)
                try q.reconcile(high: list.high, review: list.review)
                if q.needsLookup { throw FishDraftIssue.confirmation }
                if q.stopped != nil { throw FishDraftIssue.declined }
                guard retry else { throw FishDraftIssue.invalidResponse }
                try q.enqueue(ledger.durableFishSnapshot())
                try await drain(q, ledger, client, retry: false)
                return
            }
            if [400, 413, 415, 422].contains(code), !q.confirmation {
                try q.reject(packet, code: code)
                throw FishDraftIssue.invalid
            }
            if code == 404 { throw FishDraftIssue.unsupported }
            try accept(response, packet, q)
        }
        while let packet = q.ack {
            let response = try await request(packet.path, packet: packet, client: client)
            try checkPairing(client)
            _ = try ledger.durableFishSnapshot()
            if [400, 404, 409, 413, 415, 422].contains(response.status) {
                try q.complete(packet, dispute: response.status)
                continue
            }
            struct Reply: Decodable { let id: UUID; let state: String; let result: FishResult? }
            guard response.status == 200 else { throw FishDraftIssue.invalidResponse }
            let echo = try JSONDecoder().decode(Reply.self, from: response.data)
            let sent = try JSONDecoder().decode(FishAck.self, from: packet.body)
            guard echo.id == packet.id, echo.state == (packet.drafts ? "acked" : "saved"),
                  echo.result == sent.result else { throw FishDraftIssue.invalidResponse }
            try q.complete(packet)
        }
        if q.confirmation { throw FishDraftIssue.confirmation }
        if q.stopped != nil { throw FishDraftIssue.declined }
    }

    private func accept(_ response: FishLedgerResponse, _ packet: FishLedgerPacket, _ q: FishLedgerQueue) throws {
        struct Reply: Decodable {
            let current: Bool
            let reason: String?
            let digest: String
            let records: Int
        }
        guard [200, 202].contains(response.status) else { throw FishDraftIssue.invalidResponse }
        let reply = try JSONDecoder().decode(Reply.self, from: response.data)
        let book = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: packet.body)
        guard reply.digest.utf8.count == 64, reply.digest.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }), reply.records == book.snapshot.receipts.count + book.snapshot.settlements.count else {
            throw FishDraftIssue.invalidResponse
        }
        switch (response.status, reply.current, reply.reason) {
        case (200, true, nil):
            try q.received(packet, adoption: .init(digest: reply.digest, records: reply.records, exportedAt: book.exportedAt))
            lastAdoption = q.lastAdoption
        case (202, false, "confirmation"): try q.received(packet, adoption: nil)
        case (200, false, "declined"): try q.received(packet, adoption: nil, declined: true)
        case (200, false, "older"):
            try q.reject(packet, code: 200, older: true)
            throw FishDraftIssue.older
        default: throw FishDraftIssue.invalidResponse
        }
    }
}
