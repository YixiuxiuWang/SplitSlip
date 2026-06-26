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
