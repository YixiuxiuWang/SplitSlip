import Foundation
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

struct SwiftDataLedgerStateStore: LedgerStateStoring {
    private let key: String
    private let modelContext: ModelContext
    private let fallbackStore: LedgerStateStoring?

    init(
        key: String = "receipt-splitter.ledger.snapshot",
        modelContext: ModelContext,
        fallbackStore: LedgerStateStoring? = UserDefaultsLedgerStateStore()
    ) {
        self.key = key
        self.modelContext = modelContext
        self.fallbackStore = fallbackStore
    }

    func loadSnapshot() -> LedgerSnapshot? {
        if let record = existingRecord() {
            if let snapshot = try? JSONDecoder().decode(LedgerSnapshot.self, from: record.data) {
                return snapshot
            }
            guard let fallbackSnapshot = fallbackStore?.loadSnapshot() else { return nil }
            saveSnapshot(fallbackSnapshot)
            return fallbackSnapshot
        }

        guard let fallbackSnapshot = fallbackStore?.loadSnapshot() else { return nil }
        saveSnapshot(fallbackSnapshot)
        return fallbackSnapshot
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }

        if let record = existingRecord() {
            record.data = data
            record.updatedAt = .now
        } else {
            modelContext.insert(LedgerSnapshotRecord(key: key, data: data))
        }
        try? modelContext.save()
        fallbackStore?.saveSnapshot(snapshot)
    }

    private func existingRecord() -> LedgerSnapshotRecord? {
        let descriptor = FetchDescriptor<LedgerSnapshotRecord>()
        guard let records = try? modelContext.fetch(descriptor) else { return nil }
        return records.first { $0.key == key }
    }
}
