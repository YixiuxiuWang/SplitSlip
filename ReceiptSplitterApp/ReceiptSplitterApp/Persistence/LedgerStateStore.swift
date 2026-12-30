import Foundation
import os
import ReceiptSplitterCore
import SwiftData

struct LedgerSnapshot: Codable, Equatable, Sendable {
    var selfPerson: Person
    var people: [Person]
    var balanceBasis: [UUID: CurrencyBalanceTotals]
    var settlements: [Settlement]
    var receipts: [Receipt]
    var receiptItems: [ReceiptItem]
    var itemShares: [ItemShare]
    /// 商品档案：票面给不出、但同一商品永远不变的那些数（单位重量、每 100g 营养）。
    /// 填一次永久复用，见 `PantryProfile`。
    var pantryProfiles: [PantryProfile]
    /// 冰箱库存里用户确认过的结局（什么时候吃完的、扔了多少）。
    /// 这是整套估算里唯一拿不到自动信号的一环，见 `PantryStockRecord`。
    var pantryStockRecords: [PantryStockRecord]
    var recurringBills: [RecurringBill]
    /// 浮动定期账单已到期、但金额还空着的待填条目。水位线已经推进，
    /// 所以必须跟账单同一份 snapshot 落盘，否则下次启动会丢。
    var pendingRecurringAmountEntries: [PendingRecurringAmountEntry]

    /// Local only. Absence denotes a pre-migration store. A new write records
    /// normalized opening balances and any deleted ticket IDs in the same blob.
    var retiredFishIDs: [UUID]?
    var excludedPantryReceiptItemIDs: [UUID]?
    var moveHistory: MoveHistory?

    init(
        selfPerson: Person,
        people: [Person],
        balanceBasis: [UUID: CurrencyBalanceTotals],
        settlements: [Settlement],
        receipts: [Receipt],
        receiptItems: [ReceiptItem],
        itemShares: [ItemShare],
        pantryProfiles: [PantryProfile] = [],
        pantryStockRecords: [PantryStockRecord] = [],
        recurringBills: [RecurringBill] = [],
        pendingRecurringAmountEntries: [PendingRecurringAmountEntry] = []
    ) {
        self.selfPerson = selfPerson
        self.people = people
        self.balanceBasis = balanceBasis
        self.settlements = settlements
        self.receipts = receipts
        self.receiptItems = receiptItems
        self.itemShares = itemShares
        self.pantryProfiles = pantryProfiles
        self.pantryStockRecords = pantryStockRecords
        self.recurringBills = recurringBills
        self.pendingRecurringAmountEntries = pendingRecurringAmountEntries
    }

    // 自定义解码：加 pantryProfiles 之前存的快照没有这个键。合成的解码器
    // 遇到缺键会直接抛错——而账本是一个整块 blob，抛错就是整本打不开。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selfPerson = try c.decode(Person.self, forKey: .selfPerson)
        people = try c.decode([Person].self, forKey: .people)
        balanceBasis = try c.decode([UUID: CurrencyBalanceTotals].self, forKey: .balanceBasis)
        settlements = try c.decode([Settlement].self, forKey: .settlements)
        receipts = try c.decode([Receipt].self, forKey: .receipts)
        receiptItems = try c.decode([ReceiptItem].self, forKey: .receiptItems)
        itemShares = try c.decode([ItemShare].self, forKey: .itemShares)
        excludedPantryReceiptItemIDs = try c.decodeIfPresent([UUID].self, forKey: .excludedPantryReceiptItemIDs)
        moveHistory = try c.decodeIfPresent(MoveHistory.self, forKey: .moveHistory)
        retiredFishIDs = try c.decodeIfPresent([UUID].self, forKey: .retiredFishIDs)
        pantryProfiles = c.contains(.pantryProfiles) ? try c.decode([PantryProfile].self, forKey: .pantryProfiles) : []
        pantryStockRecords = c.contains(.pantryStockRecords) ? try c.decode([PantryStockRecord].self, forKey: .pantryStockRecords) : []
        recurringBills = c.contains(.recurringBills) ? try c.decode([RecurringBill].self, forKey: .recurringBills) : []
        pendingRecurringAmountEntries = c.contains(.pendingRecurringAmountEntries)
            ? try c.decode([PendingRecurringAmountEntry].self, forKey: .pendingRecurringAmountEntries) : []
    }

    static func decodeStored(_ data: Data) throws -> LedgerSnapshot {
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.checkFields(in: JSONSerialization.jsonObject(with: data))
        return value
    }

    /// Some Core decoders deliberately default an unknown category, malformed
    /// weight or nutrition. Refuse any such loss before a write or an export.
    func checkFields(in object: Any?) throws {
        guard var original = object as? [String: Any],
              selfPerson.isSelf, !people.contains(where: \.isSelf),
              Set(([selfPerson] + people).map(\.id)).count == people.count + 1,
              let pairs = original["balanceBasis"] as? [Any], pairs.count == balanceBasis.count * 2 else {
            throw LedgerBackupError.unrecognizedFormat
        }
        // UUID-keyed dictionaries are encoded as alternating keys and values.
        // Their iteration order is unspecified. Decoding already checked types.
        for i in stride(from: 1, to: pairs.count, by: 2) {
            guard let totals = pairs[i] as? [String: Any], Set(totals.keys) == ["usd", "rmb"] else {
                throw LedgerBackupError.unrecognizedFormat
            }
        }
        original["balanceBasis"] = [Any]()
        var copy = self
        copy.balanceBasis = [:]
        let encoded = try JSONEncoder().encode(copy)
        guard let expected = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw LedgerBackupError.unrecognizedFormat
        }
        if retiredFishIDs == nil {
            // The original schema predates these collections and per-line fees.
            guard (original["recurringBills"] != nil) == (original["pendingRecurringAmountEntries"] != nil),
                  (original["pantryProfiles"] != nil) == (original["pantryStockRecords"] != nil) else {
                throw LedgerBackupError.unrecognizedFormat
            }
            for key in ["pantryProfiles", "pantryStockRecords", "recurringBills", "pendingRecurringAmountEntries"]
                where original[key] == nil {
                original[key] = [Any]()
            }
            // Core defaults missing and invalid sources alike. Only a missing legacy key is lossless.
            if var profiles = original["pantryProfiles"] as? [[String: Any]] {
                for i in profiles.indices where profiles[i]["source"] == nil {
                    profiles[i]["source"] = PantryProfileSource.manual.rawValue
                }
                original["pantryProfiles"] = profiles
            }
            if var items = original["receiptItems"] as? [[String: Any]] {
                for i in items.indices {
                    if items[i]["taxMinor"] == nil { items[i]["taxMinor"] = 0 }
                    if items[i]["crvMinor"] == nil { items[i]["crvMinor"] = 0 }
                }
                original["receiptItems"] = items
            }
        }
        // NSNumber equality alone would equate false with a defaulted zero.
        guard try JSONSerialization.data(withJSONObject: original, options: .sortedKeys) ==
                  JSONSerialization.data(withJSONObject: expected, options: .sortedKeys) else {
            throw LedgerBackupError.unrecognizedFormat
        }
    }
}

/// 浮动定期账单的一次到期：金额故意留空，等用户填。
struct PendingRecurringAmountEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let billId: UUID
    let occurrence: Date
}

/// Versioned envelope around a full `LedgerSnapshot` for manual file backups.
/// Import validates the version and rejects lossy decoding. The export does
/// not include the local deletion history.
struct LedgerBackupEnvelope: Codable {
    static let currentFormat = "receipt-splitter.ledger.backup"
    static let currentVersion = 1

    var format: String
    var version: Int
    var exportedAt: Date
    var snapshot: LedgerSnapshot
}

enum LedgerBackupError: LocalizedError {
    case unrecognizedFormat

    var errorDescription: String? {
        switch self {
        case .unrecognizedFormat:
            "这不是有效的账本备份文件"
        }
    }
}

/// The file and the queue share the numeric dates and integer amounts of v1.
enum LedgerBackup {
    private static func checkedMemberIDs(in snapshot: LedgerSnapshot) -> Set<UUID>? {
        let people = Set(snapshot.people.map(\.id)).union([snapshot.selfPerson.id])
        guard people.count == snapshot.people.count + 1,
              snapshot.recurringBills.allSatisfy({ people.contains($0.payerPersonId) }) else { return nil }
        return people
    }

    static func makeBackupData(from snapshot: LedgerSnapshot, exportedAt: Date = .now) throws -> Data {
        guard checkedMemberIDs(in: snapshot) != nil else { throw LedgerBackupError.unrecognizedFormat }
        var portable = snapshot
        portable.retiredFishIDs = nil
        portable.moveHistory = nil
        let envelope = LedgerBackupEnvelope(
            format: LedgerBackupEnvelope.currentFormat,
            version: LedgerBackupEnvelope.currentVersion,
            exportedAt: exportedAt,
            snapshot: portable
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    static func decodeSnapshot(from data: Data) throws -> LedgerSnapshot {
        let envelope: LedgerBackupEnvelope
        do {
            envelope = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: data)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Set(object.keys) == ["format", "version", "exportedAt", "snapshot"],
                  envelope.snapshot.retiredFishIDs == nil, envelope.snapshot.moveHistory == nil else { throw LedgerBackupError.unrecognizedFormat }
            try envelope.snapshot.checkFields(in: object["snapshot"])
        } catch {
            // Not a backup envelope at all (foreign or corrupted file).
            throw LedgerBackupError.unrecognizedFormat
        }
        guard envelope.format == LedgerBackupEnvelope.currentFormat,
              envelope.version == LedgerBackupEnvelope.currentVersion else {
            throw LedgerBackupError.unrecognizedFormat
        }
        return envelope.snapshot
    }

    static func writeBackup(
        snapshot: LedgerSnapshot,
        to directory: URL = FileManager.default.temporaryDirectory,
        exportedAt: Date = .now
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName(for: exportedAt))
        try makeBackupData(from: snapshot, exportedAt: exportedAt).write(to: url, options: [.atomic])
        return url
    }

    private static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "记账备份-\(formatter.string(from: date)).json"
    }
}

extension LedgerBackup {
    static let maxFishInteger = 9_007_199_254_740_991
    private static let adjustmentRows = ["taxMinor", "tipMinor", "discountMinor"]

    // Match LedgerCalculator's receipt-level adjustments in both export and split editing.
    static func isReceiptAdjustmentItem(_ item: ReceiptItem) -> Bool {
        adjustmentRows.contains(item.sourceLineReference ?? "") ||
            ["税费", "小费", "小费/费用", "优惠 / Coupon"].contains(item.name)
    }

    /// The ledger displays receipts and settlements in UTC. Keep the instant
    /// if possible, otherwise match that displayed day in both calendars.
    private static func fishDay(_ date: Date, zone: TimeZone) throws -> Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        var utc = local
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let components: Set<Calendar.Component> = [.year, .month, .day]
        let day = utc.dateComponents(components, from: date)
        if local.dateComponents(components, from: date) == day { return date }
        for hour in [12, 18, 6] {
            var candidate = day
            candidate.hour = hour
            if let adjusted = local.date(from: candidate),
               local.dateComponents(components, from: adjusted) == day,
               utc.dateComponents(components, from: adjusted) == day {
                return adjusted
            }
        }
        throw FishDraftIssue.invalid
    }

    static func checkFishReceipt(_ receipt: Receipt, items: [ReceiptItem], shares: [ItemShare]) throws {
        guard try checkFishRows(receipt, items: items, shares: shares) == nil else {
            throw FishDraftIssue.invalid
        }
    }

    // Positions refer to the verified local book, never to a packet or an ID.
    struct SplitGap: Error, Equatable {
        let receiptIndex: Int
        let rowIndex: Int
        let missing: Int
    }

    private static func checkFishRows(_ receipt: Receipt, items: [ReceiptItem],
                                      shares: [ItemShare]) throws -> (index: Int, missing: Int)? {
        let range = 0...maxFishInteger
        let ids = Set(items.map(\.id))
        guard !items.isEmpty, ids.count == items.count, Set(shares.map(\.id)).count == shares.count,
              shares.allSatisfy({ ids.contains($0.receiptItemId) && range.contains($0.amountMinor) }),
              [receipt.rawTotalMinor, receipt.taxMinor, receipt.tipMinor, receipt.discountMinor,
               receipt.desktopRevision ?? 0].allSatisfy({ range.contains($0) }) else {
            throw FishDraftIssue.invalid
        }
        if let tip = receipt.customTip {
            guard (0...receipt.tipMinor).contains(tip.amountMinor), range.contains(tip.basisPoints ?? 0) else {
                throw FishDraftIssue.invalid
            }
        }
        let byItem = Dictionary(grouping: shares, by: \.receiptItemId)
        var subtotal = 0
        var gap: (index: Int, missing: Int)?
        for (index, item) in items.enumerated() {
            guard item.receiptId == receipt.id, item.quantity > 0, (item.weight?.value ?? 1) > 0,
                  range.contains(item.amountMinor), range.contains(item.taxMinor), range.contains(item.crvMinor) else {
                throw FishDraftIssue.invalid
            }
            if isReceiptAdjustmentItem(item) {
                continue
            }
            var remaining = item.amountMinor
            for share in byItem[item.id, default: []] {
                guard share.amountMinor <= remaining else { throw FishDraftIssue.invalid }
                remaining -= share.amountMinor
            }
            if remaining > 0, gap == nil { gap = (index, remaining) }
            guard subtotal <= maxFishInteger - item.amountMinor else {
                throw FishDraftIssue.invalid
            }
            subtotal += item.amountMinor
        }
        let adjustment = receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        guard subtotal + adjustment == receipt.rawTotalMinor,
              !adjustment.multipliedReportingOverflow(by: subtotal).overflow else {
            throw FishDraftIssue.invalid
        }
        return gap
    }

    /// The ordinary v1 snapshot is the wire schema. Only local bookkeeping,
    /// OCR text/layout and non-accounting source lines stay on the phone.
    static func fishSnapshot(_ snapshot: LedgerSnapshot, zone: TimeZone = .current) throws -> LedgerSnapshot {
        try checkedSnapshot(snapshot, zone: zone, moving: false)
    }

    @discardableResult
    static func validateMove(_ snapshot: LedgerSnapshot) throws -> [Receipt] {
        var incomplete: [Receipt] = []
        _ = try checkedSnapshot(snapshot, zone: .current, moving: true) { incomplete.append($0) }
        return incomplete
    }

    static func validateReferences(_ snapshot: LedgerSnapshot) throws {
        guard let people = checkedMemberIDs(in: snapshot) else { throw FishDraftIssue.invalid }
        let receipts = Set(snapshot.receipts.map(\.id))
        let items = Set(snapshot.receiptItems.map(\.id))
        let bills = Set(snapshot.recurringBills.map(\.id))
        guard snapshot.selfPerson.isSelf, !snapshot.people.contains(where: \.isSelf),
              receipts.count == snapshot.receipts.count, items.count == snapshot.receiptItems.count,
              bills.count == snapshot.recurringBills.count,
              Set(snapshot.itemShares.map(\.id)).count == snapshot.itemShares.count,
              Set(snapshot.settlements.map(\.id)).count == snapshot.settlements.count,
              Set(snapshot.pantryProfiles.map(\.id)).count == snapshot.pantryProfiles.count,
              Set(snapshot.pantryStockRecords.map(\.id)).count == snapshot.pantryStockRecords.count,
              Set(snapshot.pendingRecurringAmountEntries.map(\.id)).count == snapshot.pendingRecurringAmountEntries.count,
              snapshot.pendingRecurringAmountEntries.allSatisfy({ bills.contains($0.billId) }),
              snapshot.balanceBasis.keys.allSatisfy(people.contains),
              snapshot.settlements.allSatisfy({ people.contains($0.fromPersonId) && people.contains($0.toPersonId) }),
              snapshot.receipts.allSatisfy({ people.contains($0.payerPersonId) }),
              snapshot.receiptItems.allSatisfy({ receipts.contains($0.receiptId) }),
              snapshot.itemShares.allSatisfy({ items.contains($0.receiptItemId) && people.contains($0.personId) }) else {
            throw FishDraftIssue.invalid
        }
    }

    private static func checkedSnapshot(_ snapshot: LedgerSnapshot, zone: TimeZone, moving: Bool,
                                        incomplete: ((Receipt) -> Void)? = nil) throws -> LedgerSnapshot {
        try validateReferences(snapshot)
        let signed = -maxFishInteger...maxFishInteger
        let positive = 0...maxFishInteger
        guard snapshot.balanceBasis.values.allSatisfy({ signed.contains($0.usd) && signed.contains($0.rmb) })
        else { throw FishDraftIssue.invalid }
        for bill in snapshot.recurringBills {
            switch bill.schedule {
            case let .monthly(every, anchorDay):
                guard (1...maxFishInteger).contains(every), (1...31).contains(anchorDay),
                      positive.contains(bill.amountMinor ?? 0) else { throw FishDraftIssue.invalid }
            }
        }
        for profile in snapshot.pantryProfiles {
            guard (profile.gramsPerMilliliter ?? 1) > 0,
                  (profile.nutrition?.proteinGramsPer100g ?? 0) >= 0,
                  (profile.nutrition?.kcalPer100g ?? 0) >= 0 else { throw FishDraftIssue.invalid }
        }
        guard snapshot.pantryStockRecords.allSatisfy({ $0.wastedFraction >= 0 && $0.wastedFraction <= 1 }) else {
            throw FishDraftIssue.invalid
        }
        let lines = Dictionary(grouping: snapshot.receiptItems, by: \.receiptId)
        let splits = Dictionary(grouping: snapshot.itemShares, by: \.receiptItemId)
        var book = snapshot
        book.retiredFishIDs = nil
        book.excludedPantryReceiptItemIDs = nil
        book.moveHistory = nil
        var gap: SplitGap?
        var roundedDesktop = false
        for i in book.receipts.indices {
            var receipt = book.receipts[i]
            let rows = lines[receipt.id, default: []]
            if let diff = totalDifference(receipt, rows), moving || canRound(receipt, diff) {
                if receipt.desktopRevision != nil && diff != 0 { roundedDesktop = true }
                receipt.rawTotalMinor += diff
                book.receipts[i] = receipt
            }
            if let row = try checkFishRows(receipt, items: rows, shares: rows.flatMap { splits[$0.id, default: []] }) {
                if moving {
                    incomplete?(snapshot.receipts[i])
                } else {
                    // Never hide an invalid total behind an incomplete split.
                    guard receipt.desktopRevision == nil, receipt.rawTotalMinor == snapshot.receipts[i].rawTotalMinor
                    else { throw FishDraftIssue.invalid }
                    if gap == nil {
                        gap = SplitGap(receiptIndex: i, rowIndex: row.index, missing: row.missing)
                    }
                }
            }
            book.receipts[i].date = try fishDay(receipt.date, zone: zone)
            book.receipts[i].rawOCRLayout = nil
            book.receipts[i].rawTextLines = nil
        }
        for i in book.receiptItems.indices where !adjustmentRows.contains(book.receiptItems[i].sourceLineReference ?? "") {
            book.receiptItems[i].sourceLineReference = nil
        }
        for i in book.settlements.indices {
            let settlement = book.settlements[i]
            guard positive.contains(settlement.amountMinor) else { throw FishDraftIssue.invalid }
            book.settlements[i].date = try fishDay(settlement.date, zone: zone)
        }
        // Only diagnose an otherwise valid book. Never release an incomplete snapshot.
        if let gap {
            // A desktop mismatch must not be hidden by another receipt's split hint.
            if roundedDesktop { throw FishDraftIssue.invalid }
            throw gap
        }
        return book
    }
}

protocol LedgerStateStoring {
    /// A failed decode is not an empty ledger. Unknown stores must opt in explicitly.
    func fishCanStartEmpty() -> Bool
    /// Read back the primary store without triggering legacy recovery during a sync.
    func persistedFishSnapshot() -> LedgerSnapshot?
    func loadSnapshot() -> LedgerSnapshot?
    func saveSnapshot(_ snapshot: LedgerSnapshot)
    /// Block until any debounced/in-flight save has been written to disk. Call
    /// this before the app is suspended so a pending change is never lost.
    func flush()
}

extension LedgerStateStoring {
    func fishCanStartEmpty() -> Bool { false }
    func persistedFishSnapshot() -> LedgerSnapshot? { loadSnapshot() }
    func flush() {}
}

struct UserDefaultsLedgerStateStore: LedgerStateStoring {
    private let key: String
    private let userDefaults: UserDefaults

    init(key: String = "receipt-splitter.ledger.snapshot", userDefaults: UserDefaults = .standard) {
        self.key = key
        self.userDefaults = userDefaults
    }

    func loadSnapshot() -> LedgerSnapshot? {
        guard let data = userDefaults.data(forKey: key) else { return nil }
        return try? LedgerSnapshot.decodeStored(data)
    }

    func fishCanStartEmpty() -> Bool { userDefaults.object(forKey: key) == nil }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        guard fishCanStartEmpty() || loadSnapshot() != nil,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        userDefaults.set(data, forKey: key)
    }
}

/// SwiftData-backed store for the ledger snapshot blob.
///
/// Saves are debounced until an explicit flush (including a paired edit).
/// The queue confines pendingSnapshot, drainScheduled and writeFailed.
///
/// The legacy source is read-only. A missing primary can be migrated. For
/// an unreadable primary the old snapshot is available for local preview only.
final class SwiftDataLedgerStateStore: LedgerStateStoring, @unchecked Sendable {
    private let key: String
    private let container: ModelContainer
    private let migrationStore: LedgerStateStoring?
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "ReceiptSplitterApp",
        category: "LedgerPersistence"
    )

    private static let debounceInterval: TimeInterval = 0.5
    private let queue = DispatchQueue(label: "receipt-splitter.ledger.persistence", qos: .utility)
    private var pendingSnapshot: LedgerSnapshot?  // guarded by `queue`
    private var writeFailed = false
    private var drainScheduled = false            // guarded by `queue`

    init(
        key: String = "receipt-splitter.ledger.snapshot",
        modelContext: ModelContext,
        migratingFrom migrationStore: LedgerStateStoring? = UserDefaultsLedgerStateStore()
    ) {
        self.key = key
        self.container = modelContext.container
        self.migrationStore = migrationStore
    }

    func loadSnapshot() -> LedgerSnapshot? {
        let context = ModelContext(container)
        do {
            if let record = try fetchRecord(in: context) {
                if let snapshot = try? LedgerSnapshot.decodeStored(record.data) { return snapshot }
                // Retain the existing legacy recovery view without overwriting
                // the damaged primary or treating a fallback as uploadable.
                let previewKey = key + ".legacy-preview"
                if let preview = try fetchRecord(in: context, named: previewKey) {
                    return try LedgerSnapshot.decodeStored(preview.data)
                }
                guard let preview = migrationStore?.persistedFishSnapshot() else { return nil }
                context.insert(LedgerSnapshotRecord(key: previewKey, data: try JSONEncoder().encode(preview)))
                try context.save()
                return preview
            }
            guard let migrated = migrationStore?.persistedFishSnapshot() else { return nil }
            queue.sync { write(migrated) }
            return migrated
        } catch {
            return nil
        }
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingSnapshot = snapshot
            guard !self.drainScheduled else { return }
            self.drainScheduled = true
            self.queue.asyncAfter(deadline: .now() + Self.debounceInterval) { [weak self] in
                self?.drainPending()
            }
        }
    }

    func flush() {
        queue.sync {
            guard let snapshot = pendingSnapshot else { return }
            pendingSnapshot = nil
            write(snapshot)
        }
    }

    // MARK: - Private

    private func drainPending() {
        // Runs on `queue`.
        drainScheduled = false
        guard let snapshot = pendingSnapshot else { return }
        pendingSnapshot = nil
        write(snapshot)
    }

    /// Encodes and writes the snapshot synchronously on the calling thread using a
    /// dedicated `ModelContext`, so it never touches the main context. Failures are
    /// logged rather than silently dropped.
    private func write(_ snapshot: LedgerSnapshot) {
        writeFailed = true
        let data: Data
        do {
            data = try JSONEncoder().encode(snapshot)
        } catch {
            logger.error("Failed to encode ledger snapshot: \(error.localizedDescription, privacy: .public)")
            return
        }

        do {
            let context = ModelContext(container)
            if let record = try fetchRecord(in: context) {
                _ = try LedgerSnapshot.decodeStored(record.data)
                record.data = data
                record.updatedAt = .now
            } else {
                context.insert(LedgerSnapshotRecord(key: key, data: data))
            }
            try context.save()
            writeFailed = false
        } catch {
            logger.error("Failed to persist ledger snapshot: \(error.localizedDescription, privacy: .public)")
        }
    }

    func persistedFishSnapshot() -> LedgerSnapshot? {
        guard queue.sync(execute: { !writeFailed }) else { return nil }
        let context = ModelContext(container)
        guard let record = try? fetchRecord(in: context) else { return nil }
        return try? LedgerSnapshot.decodeStored(record.data)
    }

    func fishCanStartEmpty() -> Bool {
        guard queue.sync(execute: { !writeFailed }) else { return false }
        let context = ModelContext(container)
        guard let count = try? context.fetchCount(FetchDescriptor<LedgerSnapshotRecord>()), count == 0 else { return false }
        return migrationStore?.fishCanStartEmpty() ?? true
    }

    private func fetchRecord(in context: ModelContext, named name: String? = nil) throws -> LedgerSnapshotRecord? {
        let descriptor = FetchDescriptor<LedgerSnapshotRecord>()
        let records = try context.fetch(descriptor).filter { $0.key == (name ?? key) }
        guard records.count <= 1 else { throw LedgerBackupError.unrecognizedFormat }
        return records.first
    }
}
