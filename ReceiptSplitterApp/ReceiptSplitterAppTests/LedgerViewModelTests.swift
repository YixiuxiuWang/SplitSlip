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

    func testUpdatePersonChangesNameAndThemeColor() {
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(people: [alice], initialBalances: [alice.id: .zero])

        XCTAssertTrue(vm.updatePerson(id: alice.id, name: "  Alicia  ", themeColorHex: "#AF52DE"))

        XCTAssertEqual(vm.people.first?.name, "Alicia")
        XCTAssertEqual(vm.people.first?.themeColorHex, "#AF52DE")
    }

    func testUpdatePersonRejectsBlankNameAndUnknownPerson() {
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(people: [alice], initialBalances: [alice.id: .zero])

        XCTAssertFalse(vm.updatePerson(id: alice.id, name: "   ", themeColorHex: "#AF52DE"))
        XCTAssertFalse(vm.updatePerson(id: UUID(), name: "Bob", themeColorHex: "#AF52DE"))
        XCTAssertEqual(vm.people.first?.name, "Alice")
    }

    func testDefaultPeopleUseRMBSciPaletteColors() {
        let vm = LedgerViewModel()

        XCTAssertEqual(vm.selfPerson.themeColorHex, "#5B7F75")
        XCTAssertEqual(vm.people.map(\.themeColorHex), ["#5C96B1", "#D88090"])
    }

    func testAddedPeopleCycleThroughRMBSciPaletteColors() throws {
        let vm = LedgerViewModel(people: [], initialBalances: [:])

        let first = try XCTUnwrap(vm.addPerson(name: "Alex"))
        let second = try XCTUnwrap(vm.addPerson(name: "Mia"))
        let third = try XCTUnwrap(vm.addPerson(name: "Ben"))

        XCTAssertEqual(first.themeColorHex, "#4AC7A1")
        XCTAssertEqual(second.themeColorHex, "#5C96B1")
        XCTAssertEqual(third.themeColorHex, "#D88090")
    }

    func testRecordReceiptAddsNonSelfSharesToBalancesAndPersistsSnapshot() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let bob = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Bob")
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(selfPerson: me, people: [alice, bob], initialBalances: [:], storage: store)
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "早市",
            date: Date(timeIntervalSince1970: 100),
            currency: .rmb,
            payerPersonId: me.id,
            source: .manual,
            rawTotalMinor: 1400,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let baozi = ReceiptItem(id: UUID(), receiptId: receiptId, name: "包子", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "咖啡", quantity: 1, amountMinor: 900, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: baozi.id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: coffee.id, personId: alice.id, amountMinor: 450, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: coffee.id, personId: bob.id, amountMinor: 450, isManualOverride: false)
        ]

        vm.recordReceipt(receipt, items: [baozi, coffee], shares: shares)

        XCTAssertEqual(vm.balances[alice.id]?.rmb, 450)
        XCTAssertEqual(vm.balances[bob.id]?.rmb, 450)
        XCTAssertEqual(vm.balances[me.id]?.rmb, nil)
        XCTAssertEqual(vm.receipts.map(\.id), [receiptId])
        XCTAssertEqual(store.savedSnapshot?.receipts.map(\.id), [receiptId])

        let restored = LedgerViewModel(storage: store)
        XCTAssertEqual(restored.people.map(\.id), [alice.id, bob.id])
        XCTAssertEqual(restored.balances[alice.id]?.rmb, 450)
        XCTAssertEqual(restored.balances[bob.id]?.rmb, 450)
        XCTAssertEqual(restored.receipts.map(\.merchantName), ["早市"])
    }

    func testRecordReceiptAutomaticallyAppliesReceiptDiscountToBalances() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [:])
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Coffee Shop",
            date: Date(timeIntervalSince1970: 100),
            currency: .usd,
            payerPersonId: me.id,
            source: .upload,
            rawTotalMinor: 700,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 300,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let latte = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Latte", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: latte.id, personId: alice.id, amountMinor: 1000, isManualOverride: false)
        ]

        vm.recordReceipt(receipt, items: [latte], shares: shares)

        XCTAssertEqual(vm.balances[alice.id]?.usd, 700)
    }

    func testRecordReceiptForOtherPayerCreatesNegativeBalanceForThatPayer() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let bob = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Bob")
        let vm = LedgerViewModel(selfPerson: me, people: [alice, bob], initialBalances: [:])
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Dinner",
            date: Date(timeIntervalSince1970: 100),
            currency: .usd,
            payerPersonId: alice.id,
            source: .manual,
            rawTotalMinor: 2000,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let entree = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Entree", quantity: 1, amountMinor: 2000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: entree.id, personId: me.id, amountMinor: 1200, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: entree.id, personId: bob.id, amountMinor: 800, isManualOverride: false)
        ]

        vm.recordReceipt(receipt, items: [entree], shares: shares)

        XCTAssertEqual(vm.balances[alice.id]?.usd, -1200)
        XCTAssertEqual(vm.balances[bob.id]?.usd, 0)
    }

    func testUpdateReceiptReplacesStoredItemsSharesAndRecalculatesBalances() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let bob = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Bob")
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(selfPerson: me, people: [alice, bob], initialBalances: [:], storage: store)
        let receiptId = UUID()
        let originalReceipt = Self.receipt(id: receiptId, merchantName: "Cafe", currency: .usd, payerPersonId: me.id, totalMinor: 1000)
        let originalItem = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        vm.recordReceipt(
            originalReceipt,
            items: [originalItem],
            shares: [ItemShare(id: UUID(), receiptItemId: originalItem.id, personId: alice.id, amountMinor: 1000, isManualOverride: false)]
        )

        let updatedReceipt = Self.receipt(id: receiptId, merchantName: "Brunch", currency: .usd, payerPersonId: me.id, totalMinor: 1800)
        let updatedItem = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Toast", quantity: 1, amountMinor: 1800, sourceLineReference: nil)
        let didUpdate = vm.updateReceipt(
            updatedReceipt,
            items: [updatedItem],
            shares: [ItemShare(id: UUID(), receiptItemId: updatedItem.id, personId: bob.id, amountMinor: 1800, isManualOverride: true)]
        )

        XCTAssertTrue(didUpdate)
        XCTAssertEqual(vm.receipts.map(\.merchantName), ["Brunch"])
        XCTAssertEqual(vm.receiptItems.map(\.id), [updatedItem.id])
        XCTAssertEqual(vm.itemShares.map(\.receiptItemId), [updatedItem.id])
        XCTAssertEqual(vm.balances[alice.id]?.usd, 0)
        XCTAssertEqual(vm.balances[bob.id]?.usd, 1800)
        XCTAssertEqual(store.savedSnapshot?.receipts.map(\.merchantName), ["Brunch"])
        XCTAssertEqual(store.savedSnapshot?.receiptItems.map(\.id), [updatedItem.id])
    }

    func testDeleteReceiptRemovesReceiptGraphRecalculatesBalancesAndPersistsSnapshot() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [:], storage: store)
        let receiptId = UUID()
        let receipt = Self.receipt(id: receiptId, merchantName: "Cafe", currency: .usd, payerPersonId: me.id, totalMinor: 700)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 700, sourceLineReference: nil)
        vm.recordReceipt(
            receipt,
            items: [item],
            shares: [ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 700, isManualOverride: false)]
        )

        let didDelete = vm.deleteReceipt(id: receiptId)

        XCTAssertTrue(didDelete)
        XCTAssertTrue(vm.receipts.isEmpty)
        XCTAssertTrue(vm.receiptItems.isEmpty)
        XCTAssertTrue(vm.itemShares.isEmpty)
        XCTAssertEqual(vm.balances[alice.id]?.usd, 0)
        XCTAssertEqual(store.savedSnapshot?.receipts, [])
        XCTAssertEqual(store.savedSnapshot?.receiptItems, [])
        XCTAssertEqual(store.savedSnapshot?.itemShares, [])
    }

    func testDeleteMissingReceiptReturnsFalseWithoutPersisting() {
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(people: [], initialBalances: [:], storage: store)

        let didDelete = vm.deleteReceipt(id: UUID())

        XCTAssertFalse(didDelete)
        XCTAssertNil(store.savedSnapshot)
    }

    func testActivitiesForPersonIncludeReceiptAndSettlementDeltasNewestFirst() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [:])
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
            date: Date(timeIntervalSince1970: 100),
            currency: .usd,
            payerPersonId: me.id,
            source: .manual,
            rawTotalMinor: 600,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 600, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: coffee.id, personId: alice.id, amountMinor: 600, isManualOverride: false)
        ]
        vm.recordReceipt(receipt, items: [coffee], shares: shares)
        _ = vm.recordSettlement(person: alice, currency: .usd, amountMinor: 200, date: Date(timeIntervalSince1970: 200))

        let activities = vm.activities(for: alice)

        XCTAssertEqual(activities.map(\.kind), [.settlement, .receipt])
        XCTAssertEqual(activities.map(\.title), ["结清", "Cafe"])
        XCTAssertEqual(activities.map(\.amountMinor), [-200, 600])
        XCTAssertEqual(activities.map(\.currency), [.usd, .usd])
    }

    func testRestoringLegacySnapshotDoesNotDoubleCountReceiptBalances() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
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
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 700, sourceLineReference: nil)
        let share = ItemShare(id: UUID(), receiptItemId: coffee.id, personId: alice.id, amountMinor: 700, isManualOverride: false)
        let store = InMemoryLedgerStateStore()
        store.savedSnapshot = LedgerSnapshot(
            selfPerson: me,
            people: [alice],
            balanceBasis: [alice.id: CurrencyBalanceTotals(usd: 700, rmb: 0)],
            settlements: [],
            receipts: [receipt],
            receiptItems: [coffee],
            itemShares: [share]
        )

        let restored = LedgerViewModel(storage: store)

        XCTAssertEqual(restored.balances[alice.id]?.usd, 700)
    }

    private static func person(id: UUID, name: String, isSelf: Bool = false) -> Person {
        Person(id: id, name: name, themeColorHex: "#007AFF", isSelf: isSelf, createdAt: Date(timeIntervalSince1970: 1))
    }

    private static func receipt(id: UUID, merchantName: String, currency: Currency, payerPersonId: UUID, totalMinor: Int) -> Receipt {
        Receipt(
            id: id,
            merchantName: merchantName,
            date: Date(timeIntervalSince1970: 100),
            currency: currency,
            payerPersonId: payerPersonId,
            source: .manual,
            rawTotalMinor: totalMinor,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
    }
}

private final class InMemoryLedgerStateStore: LedgerStateStoring {
    var savedSnapshot: LedgerSnapshot?

    func loadSnapshot() -> LedgerSnapshot? {
        savedSnapshot
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        savedSnapshot = snapshot
    }
}
