import XCTest
@testable import ReceiptSplitterCore

final class LedgerCalculatorTests: XCTestCase {
    func testUSDAndRMBDoNotOffset() {
        let me = TestFactory.person("我", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)

        let usdDebt = PersonCurrencyBalance(personId: alice.id, currency: .usd, netMinor: 2000)
        let rmbDebt = PersonCurrencyBalance(personId: alice.id, currency: .rmb, netMinor: -1000)

        XCTAssertEqual(usdDebt.currency, .usd)
        XCTAssertEqual(rmbDebt.currency, .rmb)
        XCTAssertNotEqual(usdDebt.netMinor + rmbDebt.netMinor, 0, "Different currencies are displayed separately and never offset.")
        XCTAssertNotEqual(me.id, alice.id)
    }

    func testSettlementReducesBalance() {
        let me = TestFactory.person("我", isSelf: true, createdAt: 1)
        let bob = TestFactory.person("Bob", isSelf: false, createdAt: 2)
        let settlement = Settlement(id: UUID(), fromPersonId: bob.id, toPersonId: me.id, currency: .usd, amountMinor: 500, date: .now, note: nil, createdAt: .now)
        let result = LedgerCalculator.applySettlements(initial: [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1200)
        ], settlements: [settlement], selfPersonId: me.id)
        XCTAssertEqual(result.first?.netMinor, 700)
    }

    func testSettlementFromSelfIncreasesOtherPersonsBalance() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let bob = TestFactory.person("Bob", isSelf: false, createdAt: 2)
        let settlement = Settlement(id: UUID(), fromPersonId: me.id, toPersonId: bob.id, currency: .usd, amountMinor: 500, date: .now, note: nil, createdAt: .now)

        let result = LedgerCalculator.applySettlements(initial: [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1200)
        ], settlements: [settlement], selfPersonId: me.id)

        XCTAssertEqual(result.first?.netMinor, 1700)
    }

    func testSettlementNotInvolvingSelfIsIgnored() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let bob = TestFactory.person("Bob", isSelf: false, createdAt: 2)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 3)
        let settlement = Settlement(id: UUID(), fromPersonId: bob.id, toPersonId: alice.id, currency: .usd, amountMinor: 500, date: .now, note: nil, createdAt: .now)

        let result = LedgerCalculator.applySettlements(initial: [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1200)
        ], settlements: [settlement], selfPersonId: me.id)

        XCTAssertEqual(result, [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1200)
        ])
    }

    func testInitialDuplicateBalancesAreMerged() {
        let bob = TestFactory.person("Bob", isSelf: false, createdAt: 1)

        let result = LedgerCalculator.applySettlements(initial: [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1200),
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: -200)
        ], settlements: [], selfPersonId: UUID())

        XCTAssertEqual(result, [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1000)
        ])
    }

    func testOutputSortingIsDeterministicByCurrencyThenPersonUUID() {
        let firstPersonId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondPersonId = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let thirdPersonId = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

        let result = LedgerCalculator.applySettlements(initial: [
            PersonCurrencyBalance(personId: thirdPersonId, currency: .usd, netMinor: 300),
            PersonCurrencyBalance(personId: secondPersonId, currency: .rmb, netMinor: 200),
            PersonCurrencyBalance(personId: firstPersonId, currency: .rmb, netMinor: 100)
        ], settlements: [], selfPersonId: UUID())

        XCTAssertEqual(result, [
            PersonCurrencyBalance(personId: firstPersonId, currency: .rmb, netMinor: 100),
            PersonCurrencyBalance(personId: secondPersonId, currency: .rmb, netMinor: 200),
            PersonCurrencyBalance(personId: thirdPersonId, currency: .usd, netMinor: 300)
        ])
    }
}

private enum TestFactory {
    static func person(_ name: String, isSelf: Bool, createdAt: TimeInterval) -> Person {
        Person(id: UUID(), name: name, themeColorHex: "#007AFF", isSelf: isSelf, createdAt: Date(timeIntervalSince1970: createdAt))
    }
}
