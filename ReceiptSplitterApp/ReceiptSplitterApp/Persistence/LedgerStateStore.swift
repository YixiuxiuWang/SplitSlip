import Foundation
import os
import ReceiptSplitterCore
import SwiftData

struct LedgerSnapshot: Codable, Equatable {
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
        pantryProfiles = (try? c.decodeIfPresent([PantryProfile].self, forKey: .pantryProfiles)) ?? []
        pantryStockRecords = (try? c.decodeIfPresent([PantryStockRecord].self, forKey: .pantryStockRecords)) ?? []
        recurringBills = (try? c.decodeIfPresent([RecurringBill].self, forKey: .recurringBills)) ?? []
        pendingRecurringAmountEntries = (try? c.decodeIfPresent([PendingRecurringAmountEntry].self, forKey: .pendingRecurringAmountEntries)) ?? []
    }
}

/// 浮动定期账单的一次到期：金额故意留空，等用户填。
struct PendingRecurringAmountEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let billId: UUID
    let occurrence: Date
}

/// Versioned envelope around a full `LedgerSnapshot` for manual file backups.
/// The app has no iCloud/account sync, so this is the only way to move a ledger
/// between devices or recover after a reinstall. Unknown keys are ignored on
/// decode, and the `format`/`version` fields let future readers adapt.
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

/// Encodes/decodes the full ledger to a JSON backup file. Dates use the default
/// (numeric) coding so a backup round-trips byte-for-byte with the persisted
/// snapshot — backups are machine artifacts, not meant to be hand-edited.
enum LedgerBackup {
    static func makeBackupData(from snapshot: LedgerSnapshot, exportedAt: Date = .now) throws -> Data {
        let envelope = LedgerBackupEnvelope(
            format: LedgerBackupEnvelope.currentFormat,
            version: LedgerBackupEnvelope.currentVersion,
            exportedAt: exportedAt,
            snapshot: snapshot
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    static func decodeSnapshot(from data: Data) throws -> LedgerSnapshot {
        let envelope: LedgerBackupEnvelope
        do {
            envelope = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: data)
        } catch {
            // Not a backup envelope at all (foreign or corrupted file).
            throw LedgerBackupError.unrecognizedFormat
        }
        guard envelope.format == LedgerBackupEnvelope.currentFormat else {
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

protocol LedgerStateStoring {
    func loadSnapshot() -> LedgerSnapshot?
    func saveSnapshot(_ snapshot: LedgerSnapshot)
    /// Block until any debounced/in-flight save has been written to disk. Call
    /// this before the app is suspended so a pending change is never lost.
    func flush()
}

extension LedgerStateStoring {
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
        return try? JSONDecoder().decode(LedgerSnapshot.self, from: data)
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        userDefaults.set(data, forKey: key)
    }
}

/// SwiftData-backed store for the ledger snapshot blob.
///
/// Saves are debounced and the JSON encode + disk write run on a background
/// queue, so rapid edits no longer block the main thread re-serializing the whole
/// ledger on every change. Mutable state (`pendingSnapshot`, `drainScheduled`) is
/// confined to `queue`, which is why the class is `@unchecked Sendable`.
///
/// UserDefaults is no longer written to: it is read once, on first launch with no
/// SwiftData record, to migrate a legacy snapshot into SwiftData.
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
        if let record = fetchRecord(in: context),
           let snapshot = try? JSONDecoder().decode(LedgerSnapshot.self, from: record.data) {
            return snapshot
        }

        // No usable SwiftData record: migrate once from the legacy UserDefaults
        // store, persisting it into SwiftData so the migration happens only once.
        guard let migrated = migrationStore?.loadSnapshot() else { return nil }
        write(migrated)
        return migrated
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
        let data: Data
        do {
            data = try JSONEncoder().encode(snapshot)
        } catch {
            logger.error("Failed to encode ledger snapshot: \(error.localizedDescription, privacy: .public)")
            return
        }

        do {
            let context = ModelContext(container)
            if let record = fetchRecord(in: context) {
                record.data = data
                record.updatedAt = .now
            } else {
                context.insert(LedgerSnapshotRecord(key: key, data: data))
            }
            try context.save()
        } catch {
            logger.error("Failed to persist ledger snapshot: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func fetchRecord(in context: ModelContext) -> LedgerSnapshotRecord? {
        let descriptor = FetchDescriptor<LedgerSnapshotRecord>()
        guard let records = try? context.fetch(descriptor) else { return nil }
        return records.first { $0.key == key }
    }
}
