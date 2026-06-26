import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore
import SwiftData

final class CoreModelMapperTests: XCTestCase {
    func testPersonMappingPreservesThemeColor() {
        let model = PersonRecord(name: "Alice", themeColorHex: "#FF3B30", isSelf: false)
        let core = CoreModelMapper.person(from: model)
        XCTAssertEqual(core.name, "Alice")
        XCTAssertEqual(core.themeColorHex, "#FF3B30")
    }

    func testSwiftDataLedgerStateStorePersistsSnapshotAfterFlush() throws {
        let container = try Self.inMemoryContainer()
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        let snapshot = Self.snapshot(merchantName: "Cafe")

        store.saveSnapshot(snapshot)
        store.flush()

        let restored = try XCTUnwrap(store.loadSnapshot())
        XCTAssertEqual(restored.receipts.map(\.merchantName), ["Cafe"])
        XCTAssertEqual(restored.people.map(\.name), ["Alice"])
    }

    func testSwiftDataLedgerStateStoreCoalescesRapidSavesAndPersistsLatest() throws {
        let container = try Self.inMemoryContainer()
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)

        store.saveSnapshot(Self.snapshot(merchantName: "First"))
        store.saveSnapshot(Self.snapshot(merchantName: "Second"))
        store.saveSnapshot(Self.snapshot(merchantName: "Third"))
        store.flush()

        XCTAssertEqual(store.loadSnapshot()?.receipts.map(\.merchantName), ["Third"], "debounce 合并连续保存，落盘的是最新快照")
    }

    func testSwiftDataLedgerStateStoreMigratesFromLegacyStoreWhenRecordIsMissing() throws {
        let container = try Self.inMemoryContainer()
        let legacy = RecordingFallbackLedgerStateStore(snapshot: Self.snapshot(merchantName: "Legacy Cafe"))
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: legacy)

        let firstLoad = try XCTUnwrap(store.loadSnapshot())
        let secondStore = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        let secondLoad = try XCTUnwrap(secondStore.loadSnapshot())

        XCTAssertEqual(firstLoad.receipts.map(\.merchantName), ["Legacy Cafe"])
        XCTAssertEqual(secondLoad.receipts.map(\.merchantName), ["Legacy Cafe"], "迁移后快照应已落入 SwiftData")
    }

    func testSwiftDataLedgerStateStoreDoesNotWriteBackToMigrationStore() throws {
        let container = try Self.inMemoryContainer()
        let legacy = RecordingFallbackLedgerStateStore(snapshot: nil)
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: legacy)
        let snapshot = Self.snapshot(merchantName: "SwiftData Only Cafe")

        store.saveSnapshot(snapshot)
        store.flush()

        XCTAssertNil(legacy.savedSnapshot, "正常保存不应再回写 UserDefaults 迁移源（去掉双写）")
        XCTAssertEqual(store.loadSnapshot()?.receipts.map(\.merchantName), ["SwiftData Only Cafe"])
    }

    func testSwiftDataLedgerStateStoreRecoversFromLegacyStoreWhenStoredRecordCannotDecode() throws {
        let container = try Self.inMemoryContainer()
        let context = ModelContext(container)
        context.insert(LedgerSnapshotRecord(key: "receipt-splitter.ledger.snapshot", data: Data("not-json".utf8)))
        try context.save()
        let legacy = RecordingFallbackLedgerStateStore(snapshot: Self.snapshot(merchantName: "Recovered Cafe"))
        let store = SwiftDataLedgerStateStore(modelContext: context, migratingFrom: legacy)

        let restored = try XCTUnwrap(store.loadSnapshot())
        let secondStore = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        let restoredFromSwiftData = try XCTUnwrap(secondStore.loadSnapshot())

        XCTAssertEqual(restored.receipts.map(\.merchantName), ["Recovered Cafe"])
        XCTAssertEqual(restoredFromSwiftData.receipts.map(\.merchantName), ["Recovered Cafe"])
    }

    private static func inMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: PersonRecord.self, LedgerSnapshotRecord.self, configurations: configuration)
    }

    private static func snapshot(merchantName: String) -> LedgerSnapshot {
        let me = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "我",
            themeColorHex: "#5B7F75",
            isSelf: true,
            createdAt: Date(timeIntervalSince1970: 0)
        )
        let alice = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Alice",
            themeColorHex: "#5C96B1",
            isSelf: false,
            createdAt: Date(timeIntervalSince1970: 1)
        )
        let receiptId = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let itemId = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

        return LedgerSnapshot(
            selfPerson: me,
            people: [alice],
            balanceBasis: [:],
            settlements: [],
            receipts: [
                Receipt(
                    id: receiptId,
                    merchantName: merchantName,
                    date: Date(timeIntervalSince1970: 100),
                    currency: .usd,
                    payerPersonId: me.id,
                    source: .manual,
                    rawTotalMinor: 700,
                    taxMinor: 0,
                    tipMinor: 0,
                    discountMinor: 0,
                    rawOCRLayout: nil,
                    createdAt: Date(timeIntervalSince1970: 100),
                    updatedAt: Date(timeIntervalSince1970: 100)
                )
            ],
            receiptItems: [
                ReceiptItem(id: itemId, receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 700, sourceLineReference: nil)
            ],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: itemId, personId: alice.id, amountMinor: 700, isManualOverride: false)
            ]
        )
    }
}

private final class RecordingFallbackLedgerStateStore: LedgerStateStoring {
    private let snapshot: LedgerSnapshot?
    private(set) var savedSnapshot: LedgerSnapshot?

    init(snapshot: LedgerSnapshot?) {
        self.snapshot = snapshot
    }

    func loadSnapshot() -> LedgerSnapshot? {
        savedSnapshot ?? snapshot
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        savedSnapshot = snapshot
    }
}
