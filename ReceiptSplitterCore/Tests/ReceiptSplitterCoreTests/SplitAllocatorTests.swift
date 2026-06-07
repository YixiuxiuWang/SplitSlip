import XCTest
@testable import ReceiptSplitterCore

final class SplitAllocatorTests: XCTestCase {
    func testEqualSplitAssignsRemainderToEarliestPerson() {
        let people = [
            Person(id: UUID(), name: "A", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "B", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ]
        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: 999, people: people)
        XCTAssertEqual(shares.map(\.amountMinor), [500, 499])
    }

    func testManualOverridesArePreserved() {
        let itemId = UUID()
        let a = UUID()
        let b = UUID()
        let shares = SplitAllocator.applyManualAmount(itemId: itemId, personId: a, amountMinor: 700, existing: [
            ItemShare(id: UUID(), receiptItemId: itemId, personId: a, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: itemId, personId: b, amountMinor: 500, isManualOverride: false)
        ])
        XCTAssertEqual(shares.first { $0.personId == a }?.amountMinor, 700)
        XCTAssertEqual(shares.first { $0.personId == a }?.isManualOverride, true)
    }
}
