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

    func testSwiftDataLedgerStateStorePersistsSnapshot() throws {
        let container = try Self.inMemoryContainer()
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), fallbackStore: nil)
        let snapshot = Self.snapshot(merchantName: "Cafe")

        store.saveSnapshot(snapshot)

        let restored = try XCTUnwrap(store.loadSnapshot())
        XCTAssertEqual(restored.receipts.map(\.merchantName), ["Cafe"])
        XCTAssertEqual(restored.people.map(\.name), ["Alice"])
    }

    func testSwiftDataLedgerStateStoreMigratesFromFallbackWhenRecordIsMissing() throws {
        let container = try Self.inMemoryContainer()
        let fallback = InMemoryFallbackLedgerStateStore(snapshot: Self.snapshot(merchantName: "Fallback Cafe"))
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), fallbackStore: fallback)

        let firstLoad = try XCTUnwrap(store.loadSnapshot())
        let secondStore = SwiftDataLedgerStateStore(modelContext: ModelContext(container), fallbackStore: nil)
        let secondLoad = try XCTUnwrap(secondStore.loadSnapshot())

        XCTAssertEqual(firstLoad.receipts.map(\.merchantName), ["Fallback Cafe"])
        XCTAssertEqual(secondLoad.receipts.map(\.merchantName), ["Fallback Cafe"])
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

private struct InMemoryFallbackLedgerStateStore: LedgerStateStoring {
    let snapshot: LedgerSnapshot?

    func loadSnapshot() -> LedgerSnapshot? {
        snapshot
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {}
}
