import XCTest
@testable import ReceiptSplitterCore

final class SplitAllocatorTests: XCTestCase {
    func testEqualSplitWithEmptyPeopleReturnsEmpty() {
        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: 999, people: [])
        XCTAssertEqual(shares, [])
    }

    func testEqualSplitWithZeroAmountAssignsZeroShares() {
        let people = [
            Person(id: UUID(), name: "A", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "B", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ]
        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: 0, people: people)
        XCTAssertEqual(shares.map(\.amountMinor), [0, 0])
    }

    func testEqualSplitAssignsRemainderToEarliestPerson() {
        let people = [
            Person(id: UUID(), name: "A", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "B", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ]
        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: 999, people: people)
        XCTAssertEqual(shares.map(\.amountMinor), [500, 499])
    }

    func testEqualSplitUsesUUIDStringAsDeterministicTieBreaker() {
        let earlierUUIDString = "00000000-0000-0000-0000-000000000001"
        let laterUUIDString = "00000000-0000-0000-0000-000000000002"
        let earlier = UUID(uuidString: earlierUUIDString)!
        let later = UUID(uuidString: laterUUIDString)!
        let createdAt = Date(timeIntervalSince1970: 1)
        let people = [
            Person(id: later, name: "B", themeColorHex: "#34C759", isSelf: false, createdAt: createdAt),
            Person(id: earlier, name: "A", themeColorHex: "#FF3B30", isSelf: false, createdAt: createdAt)
        ]

        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: 999, people: people)

        XCTAssertEqual(shares.map(\.personId), [earlier, later])
        XCTAssertEqual(shares.map(\.amountMinor), [500, 499])
    }

    func testEqualSplitWithNegativeAmountPreservesTotal() {
        let people = [
            Person(id: UUID(), name: "A", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "B", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ]

        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: -999, people: people)

        XCTAssertEqual(shares.map(\.amountMinor), [-500, -499])
        XCTAssertEqual(shares.reduce(0) { $0 + $1.amountMinor }, -999)
    }

    func testManualOverridesArePreserved() {
        let itemId = UUID()
        let a = UUID()
        let b = UUID()
        let targetShare = ItemShare(id: UUID(), receiptItemId: itemId, personId: a, amountMinor: 500, isManualOverride: false)
        let nonTargetShare = ItemShare(id: UUID(), receiptItemId: itemId, personId: b, amountMinor: 500, isManualOverride: false)
        let shares = SplitAllocator.applyManualAmount(itemId: itemId, personId: a, amountMinor: 700, existing: [
            targetShare,
            nonTargetShare
        ])
        XCTAssertEqual(shares.first { $0.personId == a }?.amountMinor, 700)
        XCTAssertEqual(shares.first { $0.personId == a }?.isManualOverride, true)
        XCTAssertEqual(shares.first { $0.personId == a }?.id, targetShare.id)
        XCTAssertEqual(shares.first { $0.personId == b }, nonTargetShare)
    }
}
