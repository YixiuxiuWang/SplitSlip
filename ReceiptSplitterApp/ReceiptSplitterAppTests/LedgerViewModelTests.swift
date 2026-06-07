import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class LedgerViewModelTests: XCTestCase {
    func testRecordSettlementForPositiveBalanceCreatesIncomingPaymentAndReducesBalance() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice],
            initialBalances: [alice.id: .init(usd: 1200, rmb: 0)]
        )

        let settlement = vm.recordSettlement(person: alice, currency: .usd, amountMinor: 500)

        XCTAssertEqual(settlement?.fromPersonId, alice.id)
        XCTAssertEqual(settlement?.toPersonId, me.id)
        XCTAssertEqual(settlement?.amountMinor, 500)
        XCTAssertEqual(vm.balances[alice.id]?.usd, 700)
    }

    func testRecordSettlementForNegativeBalanceCreatesPaymentFromSelfAndMovesTowardZero() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let bob = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Bob")
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [bob],
            initialBalances: [bob.id: .init(usd: -1200, rmb: 0)]
        )

        let settlement = vm.recordSettlement(person: bob, currency: .usd, amountMinor: 500)

        XCTAssertEqual(settlement?.fromPersonId, me.id)
        XCTAssertEqual(settlement?.toPersonId, bob.id)
        XCTAssertEqual(settlement?.amountMinor, 500)
        XCTAssertEqual(vm.balances[bob.id]?.usd, -700)
    }

    func testAddPersonTrimsNameAndStartsWithZeroBalances() throws {
        let vm = LedgerViewModel(people: [], initialBalances: [:])

        let person = vm.addPerson(name: "  Carol  ", themeColorHex: "#AF52DE", createdAt: Date(timeIntervalSince1970: 10))
        let addedPerson = try XCTUnwrap(person)

        XCTAssertEqual(addedPerson.name, "Carol")
        XCTAssertEqual(addedPerson.themeColorHex, "#AF52DE")
        XCTAssertEqual(vm.people.map(\.name), ["Carol"])
        XCTAssertEqual(vm.balances[addedPerson.id], .zero)
    }

    func testAddPersonRejectsBlankName() {
        let vm = LedgerViewModel(people: [], initialBalances: [:])

        let person = vm.addPerson(name: "   ")

        XCTAssertNil(person)
        XCTAssertTrue(vm.people.isEmpty)
        XCTAssertTrue(vm.balances.isEmpty)
    }

    private static func person(id: UUID, name: String, isSelf: Bool = false) -> Person {
        Person(id: id, name: name, themeColorHex: "#007AFF", isSelf: isSelf, createdAt: Date(timeIntervalSince1970: 1))
    }
}
