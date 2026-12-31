import XCTest
import SwiftUI
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class LedgerViewModelTests: XCTestCase {
    func testDeletePersonRemovesUnreferencedMember() throws {
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(people: [], initialBalances: [:], storage: store)
        let carol = try XCTUnwrap(vm.addPerson(name: "Carol"))

        XCTAssertTrue(vm.canDeletePerson(id: carol.id))
        XCTAssertTrue(vm.deletePerson(id: carol.id))
        XCTAssertTrue(vm.people.isEmpty)
        XCTAssertNil(vm.balances[carol.id])
        XCTAssertEqual(store.savedSnapshot?.people.count, 0)
    }

    func testDeletePersonRejectedWhenReferencedByReceiptOrSettlement() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [:])
        let receiptId = UUID()
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "X", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        vm.recordReceipt(
            Self.receipt(id: receiptId, merchantName: "A", currency: .usd, payerPersonId: me.id, totalMinor: 500),
            items: [item],
            shares: [ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 500, isManualOverride: false)]
        )

        // Alice now owes on a receipt — she can't be deleted.
        XCTAssertFalse(vm.canDeletePerson(id: alice.id))
        XCTAssertFalse(vm.deletePerson(id: alice.id))
        XCTAssertEqual(vm.people.map(\.id), [alice.id])

        // Even after settling to zero balance, the history still references her.
        _ = vm.recordSettlement(person: alice, currency: .usd, amountMinor: 500)
        XCTAssertEqual(vm.balances[alice.id]?.usd, 0)
        XCTAssertFalse(vm.canDeletePerson(id: alice.id), "有历史引用的成员即使余额归零也不能删")
    }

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

    func testSettleAllBalancesZeroesEveryoneInOneBatch() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let bob = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Bob")
        let carol = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, name: "Carol")
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice, bob, carol],
            initialBalances: [
                alice.id: .init(usd: 1200, rmb: 0),
                bob.id: .init(usd: -500, rmb: 0),
                carol.id: .init(usd: 0, rmb: 300)
            ],
            storage: store
        )

        // Outstanding sorted by magnitude: Alice 1200, Bob 500, Carol 300.
        XCTAssertEqual(vm.outstandingPeople.map(\.id), [alice.id, bob.id, carol.id])

        let created = vm.settleAllBalances()

        XCTAssertEqual(created, 3, "三笔非零余额各记一笔结清")
        XCTAssertEqual(vm.balances[alice.id], .zero)
        XCTAssertEqual(vm.balances[bob.id], .zero)
        XCTAssertEqual(vm.balances[carol.id], .zero)
        XCTAssertTrue(vm.outstandingPeople.isEmpty)
        XCTAssertEqual(store.savedSnapshot?.settlements.count, 3)
        // Direction: Alice owed me -> she pays me; Bob I owed -> I pay him.
        let aliceSettlement = try XCTUnwrap(vm.settlements.first { $0.currency == .usd && $0.amountMinor == 1200 })
        XCTAssertEqual(aliceSettlement.fromPersonId, alice.id)
        XCTAssertEqual(aliceSettlement.toPersonId, me.id)
        let bobSettlement = try XCTUnwrap(vm.settlements.first { $0.currency == .usd && $0.amountMinor == 500 })
        XCTAssertEqual(bobSettlement.fromPersonId, me.id)
        XCTAssertEqual(bobSettlement.toPersonId, bob.id)
    }

    func testSettleAllBalancesWithNothingOutstandingDoesNothing() {
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(people: [], initialBalances: [:], storage: store)

        XCTAssertEqual(vm.settleAllBalances(), 0)
        XCTAssertNil(store.savedSnapshot, "无待结清时不应写入")
    }

    func testDeleteSettlementRestoresBalanceAndPersists() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let store = InMemoryLedgerStateStore()
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [alice.id: .init(usd: 1200, rmb: 0)], storage: store)
        let settlement = try XCTUnwrap(vm.recordSettlement(person: alice, currency: .usd, amountMinor: 500))
        XCTAssertEqual(vm.balances[alice.id]?.usd, 700)

        let didDelete = vm.deleteSettlement(id: settlement.id)

        XCTAssertTrue(didDelete)
        XCTAssertTrue(vm.settlements.isEmpty)
        XCTAssertEqual(vm.balances[alice.id]?.usd, 1200, "删除结清后余额恢复")
        XCTAssertEqual(store.savedSnapshot?.settlements, [])
        XCTAssertFalse(vm.deleteSettlement(id: UUID()), "删除不存在的结清返回 false")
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

    func testLegacyPaletteResolvesWithoutChangingStoredColors() {
        let old = ["#4AC7A1", "#5C96B1", "#D88090", "#947D99", "#D89161", "#8A9278"]
        XCTAssertEqual(old.map(AppTheme.displayHex), AppTheme.personColorPalette)
        XCTAssertEqual(AppTheme.displayHex("#5b7f75"), AppTheme.primaryHex)
        XCTAssertEqual(AppTheme.displayHex("#AF52DE"), "#AF52DE")
        XCTAssertEqual(Set(AppTheme.personColorPalette).count, 6)
    }

    @MainActor
    func testOceanTextContrastInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            func luminance(_ color: Color) -> CGFloat {
                let resolved = UIColor(color).resolvedColor(with: traits)
                var r, g, b, alpha: CGFloat
                (r, g, b, alpha) = (0, 0, 0, 0)
                XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &alpha))
                func linear(_ value: CGFloat) -> CGFloat {
                    value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
            }
            func check(_ text: Color, _ base: Color) {
                let a = luminance(text), b = luminance(base)
                XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5)
            }
            let labels = [AppTheme.ink, AppTheme.muted, AppTheme.quiet, AppTheme.primary, AppTheme.negative]
            for label in labels + AppTheme.personColorPalette.map(AppTheme.paletteColor) {
                check(label, AppTheme.background)
                check(label, AppTheme.surface)
            }
            check(AppTheme.onAccent, AppTheme.primary)
            check(AppTheme.onHeroMuted, AppTheme.heroTop)
            check(AppTheme.onHeroDebt, AppTheme.heroBottom)
        }
    }

    func testDefaultPeopleUseRMBSciPaletteColors() {
        let vm = LedgerViewModel()

        XCTAssertEqual(vm.selfPerson.themeColorHex, "#264FC2")
        XCTAssertEqual(vm.people.map(\.themeColorHex), ["#3753A4", "#A33776"])
    }

    func testAddedPeopleCycleThroughRMBSciPaletteColors() throws {
        let vm = LedgerViewModel(people: [], initialBalances: [:])

        let first = try XCTUnwrap(vm.addPerson(name: "Alex"))
        let second = try XCTUnwrap(vm.addPerson(name: "Mia"))
        let third = try XCTUnwrap(vm.addPerson(name: "Ben"))

        XCTAssertEqual(first.themeColorHex, "#006681")
        XCTAssertEqual(second.themeColorHex, "#3753A4")
        XCTAssertEqual(third.themeColorHex, "#A33776")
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

    func testRenamingPayerRefreshesCachedActivitySubtitles() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [:])
        let receiptId = UUID()
        // Alice paid and I owe her, so the receipt lands on Alice's activity feed
        // with her name in the subtitle.
        let entree = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Entree", quantity: 1, amountMinor: 700, sourceLineReference: nil)
        vm.recordReceipt(
            Self.receipt(id: receiptId, merchantName: "Dinner", currency: .usd, payerPersonId: alice.id, totalMinor: 700),
            items: [entree],
            shares: [ItemShare(id: UUID(), receiptItemId: entree.id, personId: me.id, amountMinor: 700, isManualOverride: false)]
        )

        XCTAssertEqual(vm.activities(for: alice).first?.subtitle, "Alice 付款")

        XCTAssertTrue(vm.updatePerson(id: alice.id, name: "Alicia", themeColorHex: "#AF52DE"))

        XCTAssertEqual(vm.activities(for: alice).first?.subtitle, "Alicia 付款", "改名后缓存的活动副标题应刷新")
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

    func testMySpendTotalsSumsMyShareWithinIntervalRegardlessOfPayer() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let receiptId = UUID()
        let receipt = Self.receipt(id: receiptId, merchantName: "Cafe", currency: .usd, payerPersonId: alice.id, totalMinor: 1000)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 400, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 600, isManualOverride: false)
        ]
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice],
            initialBalances: [:],
            receipts: [receipt],
            receiptItems: [item],
            itemShares: shares
        )

        let coveringInterval = DateInterval(
            start: Date(timeIntervalSince1970: 0),
            end: Date(timeIntervalSince1970: 200)
        )
        XCTAssertEqual(vm.mySpendTotals(in: coveringInterval), CurrencyBalanceTotals(usd: 400, rmb: 0))

        let laterInterval = DateInterval(
            start: Date(timeIntervalSince1970: 200),
            end: Date(timeIntervalSince1970: 400)
        )
        XCTAssertEqual(vm.mySpendTotals(in: laterInterval), .zero)

        XCTAssertEqual(vm.thisWeekSpend, .zero, "1970 年的收据不属于当前自然周")
        XCTAssertEqual(vm.thisMonthSpend, .zero, "1970 年的收据不属于当前自然月")
    }

    func testNaturalWeekIntervalIsMondayToMondayUTC() throws {
        let formatter = ISO8601DateFormatter()
        let wednesday = try XCTUnwrap(formatter.date(from: "2026-06-10T12:00:00Z"))

        let interval = LedgerViewModel.naturalWeekInterval(containing: wednesday)

        XCTAssertEqual(interval.start, formatter.date(from: "2026-06-08T00:00:00Z"))
        XCTAssertEqual(interval.end, formatter.date(from: "2026-06-15T00:00:00Z"))
    }

    func testNaturalMonthIntervalCoversCalendarMonthUTC() throws {
        let formatter = ISO8601DateFormatter()
        let date = try XCTUnwrap(formatter.date(from: "2026-06-10T12:00:00Z"))

        let interval = LedgerViewModel.naturalMonthInterval(containing: date)

        XCTAssertEqual(interval.start, formatter.date(from: "2026-06-01T00:00:00Z"))
        XCTAssertEqual(interval.end, formatter.date(from: "2026-07-01T00:00:00Z"))
    }

    func testSpendStatsCacheRefreshesWhenReceiptsChange() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let vm = LedgerViewModel(selfPerson: me, people: [alice], initialBalances: [:])
        let interval = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 200))

        XCTAssertEqual(vm.mySpendMinor(in: interval, currency: .usd), 0)

        let receiptId = UUID()
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 600, sourceLineReference: nil)
        vm.recordReceipt(
            Self.receipt(id: receiptId, merchantName: "Cafe", currency: .usd, payerPersonId: me.id, totalMinor: 600),
            items: [item],
            shares: [ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 600, isManualOverride: false)]
        )

        XCTAssertEqual(vm.mySpendMinor(in: interval, currency: .usd), 600, "记账后统计缓存应刷新")
        XCTAssertEqual(vm.merchantSpends(in: interval, currency: .usd).first?.amountMinor, 600)

        XCTAssertTrue(vm.deleteReceipt(id: receiptId))
        XCTAssertEqual(vm.mySpendMinor(in: interval, currency: .usd), 0, "删除账单后统计缓存应清零")
    }

    func testMerchantSpendsAggregateMyShareAndSortDescending() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let costcoId = UUID()
        let costco2Id = UUID()
        let ranchId = UUID()
        let receipts = [
            Self.receipt(id: costcoId, merchantName: "Costco", currency: .usd, payerPersonId: me.id, totalMinor: 1000),
            Self.receipt(id: costco2Id, merchantName: "Costco", currency: .usd, payerPersonId: alice.id, totalMinor: 600),
            Self.receipt(id: ranchId, merchantName: "99 Ranch", currency: .usd, payerPersonId: me.id, totalMinor: 2000)
        ]
        let items = [
            ReceiptItem(id: UUID(), receiptId: costcoId, name: "牛奶", quantity: 1, amountMinor: 1000, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: costco2Id, name: "鸡蛋", quantity: 1, amountMinor: 600, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: ranchId, name: "牛腱子", quantity: 1, amountMinor: 2000, sourceLineReference: nil)
        ]
        let shares = [
            ItemShare(id: UUID(), receiptItemId: items[0].id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: items[0].id, personId: alice.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: items[1].id, personId: me.id, amountMinor: 600, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: items[2].id, personId: alice.id, amountMinor: 2000, isManualOverride: false)
        ]
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice],
            initialBalances: [:],
            receipts: receipts,
            receiptItems: items,
            itemShares: shares
        )
        let interval = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 200))

        let merchants = vm.merchantSpends(in: interval, currency: .usd)

        XCTAssertEqual(merchants, [MerchantSpend(name: "Costco", amountMinor: 1100)], "两张 Costco 票合并；我没参与的 99 Ranch 不出现")

        let stats = vm.myReceiptStats(in: interval, currency: .usd)
        XCTAssertEqual(stats.receiptCount, 2)
        XCTAssertEqual(stats.averageMinor, 550)
    }

    func testCategorySpendsAggregateMyShareByCategoryDefaultingToOther() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        func receipt(_ id: UUID, _ name: String, category: ReceiptCategory?, total: Int) -> Receipt {
            Receipt(
                id: id, merchantName: name, date: Date(timeIntervalSince1970: 100), currency: .usd,
                payerPersonId: me.id, source: .manual, rawTotalMinor: total, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                rawOCRLayout: nil, createdAt: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 100),
                category: category
            )
        }
        let diningId = UUID(), groceriesId = UUID(), uncategorizedId = UUID()
        let receipts = [
            receipt(diningId, "Restaurant", category: .dining, total: 300),
            receipt(groceriesId, "Costco", category: .groceries, total: 1000),
            receipt(uncategorizedId, "Corner Store", category: nil, total: 200)
        ]
        let items = [
            ReceiptItem(id: UUID(), receiptId: diningId, name: "面", quantity: 1, amountMinor: 300, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: groceriesId, name: "牛奶", quantity: 1, amountMinor: 1000, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: uncategorizedId, name: "水", quantity: 1, amountMinor: 200, sourceLineReference: nil)
        ]
        let shares = items.map { ItemShare(id: UUID(), receiptItemId: $0.id, personId: me.id, amountMinor: $0.amountMinor, isManualOverride: false) }
        let vm = LedgerViewModel(selfPerson: me, people: [], initialBalances: [:], receipts: receipts, receiptItems: items, itemShares: shares)
        let interval = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 200))

        let spends = vm.categorySpends(in: interval, currency: .usd)

        XCTAssertEqual(spends.map(\.category), [.groceries, .dining, .other], "按金额倒序，未分类归为 其他")
        XCTAssertEqual(spends.map(\.amountMinor), [1000, 300, 200])
    }

    func testTopItemSpendsCountOnlyMyShares() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let receiptId = UUID()
        let receipt = Self.receipt(id: receiptId, merchantName: "Costco", currency: .usd, payerPersonId: me.id, totalMinor: 1700)
        let items = [
            ReceiptItem(id: UUID(), receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: receiptId, name: "鸡蛋", quantity: 1, amountMinor: 700, sourceLineReference: nil)
        ]
        let shares = [
            ItemShare(id: UUID(), receiptItemId: items[0].id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: items[1].id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: items[2].id, personId: alice.id, amountMinor: 700, isManualOverride: false)
        ]
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice],
            initialBalances: [:],
            receipts: [receipt],
            receiptItems: items,
            itemShares: shares
        )
        let interval = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 200))

        let top = vm.topItemSpends(in: interval, currency: .usd)

        XCTAssertEqual(top, [ItemSpend(name: "牛奶", count: 2, amountMinor: 1000)], "只统计我的份额，Alice 独享的鸡蛋不出现")
    }

    func testRecentNaturalWeeksAreConsecutiveAndEndWithCurrentWeek() throws {
        let formatter = ISO8601DateFormatter()
        let date = try XCTUnwrap(formatter.date(from: "2026-06-10T12:00:00Z"))

        let weeks = LedgerViewModel.recentNaturalWeeks(count: 3, containing: date)

        XCTAssertEqual(weeks.count, 3)
        XCTAssertEqual(weeks[2].start, formatter.date(from: "2026-06-08T00:00:00Z"))
        XCTAssertEqual(weeks[1].start, formatter.date(from: "2026-06-01T00:00:00Z"))
        XCTAssertEqual(weeks[0].start, formatter.date(from: "2026-05-25T00:00:00Z"))
        XCTAssertEqual(weeks[0].end, weeks[1].start, "区间首尾相接")
        XCTAssertEqual(weeks[1].end, weeks[2].start)
    }

    func testReceiptsMatchingFiltersByMerchantAndCurrencyNewestFirst() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        func receipt(_ name: String, _ currency: Currency, day: TimeInterval) -> Receipt {
            Receipt(
                id: UUID(), merchantName: name, date: Date(timeIntervalSince1970: day), currency: currency,
                payerPersonId: me.id, source: .manual, rawTotalMinor: 100, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                rawOCRLayout: nil, createdAt: Date(timeIntervalSince1970: day), updatedAt: Date(timeIntervalSince1970: day)
            )
        }
        let costcoUSD = receipt("Costco", .usd, day: 100)
        let ranchUSD = receipt("99 Ranch", .usd, day: 300)
        let costcoRMB = receipt("Costco", .rmb, day: 200)
        let vm = LedgerViewModel(
            selfPerson: me, people: [], initialBalances: [:],
            receipts: [costcoUSD, ranchUSD, costcoRMB], receiptItems: [], itemShares: []
        )

        XCTAssertEqual(vm.receipts(matching: "", currency: nil).map(\.id), [ranchUSD.id, costcoRMB.id, costcoUSD.id], "全部按日期倒序")
        XCTAssertEqual(vm.receipts(matching: "costco", currency: nil).map(\.id), [costcoRMB.id, costcoUSD.id], "商家搜索大小写不敏感")
        XCTAssertEqual(vm.receipts(matching: "", currency: .usd).map(\.id), [ranchUSD.id, costcoUSD.id], "按币种筛选")
        XCTAssertEqual(vm.receipts(matching: "RANCH", currency: .usd).map(\.id), [ranchUSD.id])
        XCTAssertTrue(vm.receipts(matching: "nope", currency: nil).isEmpty)
    }

    func testActiveAndSettledPeoplePartitionByBalanceAndHistory() {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let bob = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Bob")
        let carol = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, name: "Carol")
        let vm = LedgerViewModel(selfPerson: me, people: [alice, bob, carol], initialBalances: [:])

        // Alice still owes me — open balance, stays active.
        let r1 = UUID()
        let item1 = ReceiptItem(id: UUID(), receiptId: r1, name: "X", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        vm.recordReceipt(
            Self.receipt(id: r1, merchantName: "A", currency: .usd, payerPersonId: me.id, totalMinor: 500),
            items: [item1],
            shares: [ItemShare(id: UUID(), receiptItemId: item1.id, personId: alice.id, amountMinor: 500, isManualOverride: false)]
        )

        // Bob owed me, then settled in full — zero balance but has history, so settled.
        let r2 = UUID()
        let item2 = ReceiptItem(id: UUID(), receiptId: r2, name: "Y", quantity: 1, amountMinor: 300, sourceLineReference: nil)
        vm.recordReceipt(
            Self.receipt(id: r2, merchantName: "B", currency: .usd, payerPersonId: me.id, totalMinor: 300),
            items: [item2],
            shares: [ItemShare(id: UUID(), receiptItemId: item2.id, personId: bob.id, amountMinor: 300, isManualOverride: false)]
        )
        _ = vm.recordSettlement(person: bob, currency: .usd, amountMinor: 300)

        // Carol is brand new with no history — stays active rather than hiding.
        XCTAssertEqual(vm.balances[bob.id]?.usd, 0)
        XCTAssertEqual(vm.activePeople.map(\.id), [alice.id, carol.id])
        XCTAssertEqual(vm.settledPeople.map(\.id), [bob.id])
    }

    func testReceiptBreakdownShowsOtherPersonsItemsWhenIPaid() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let receiptId = UUID()
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 600, sourceLineReference: nil)
        let cake = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Cake", quantity: 1, amountMinor: 400, sourceLineReference: nil)
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice],
            initialBalances: [:],
            receipts: [Self.receipt(id: receiptId, merchantName: "Cafe", currency: .usd, payerPersonId: me.id, totalMinor: 1000)],
            receiptItems: [coffee, cake],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: coffee.id, personId: me.id, amountMinor: 600, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: cake.id, personId: alice.id, amountMinor: 400, isManualOverride: false)
            ]
        )

        let breakdown = try XCTUnwrap(vm.receiptBreakdown(receiptId: receiptId, person: alice))

        XCTAssertEqual(breakdown.owingPersonName, "Alice")
        XCTAssertEqual(breakdown.netMinor, 400, "Alice owes me for her cake")
        XCTAssertEqual(breakdown.lineItems.map(\.name), ["Cake"])
        XCTAssertEqual(breakdown.lineItems.map(\.amountMinor), [400])
        XCTAssertEqual(breakdown.adjustmentMinor, 0)
    }

    func testReceiptBreakdownShowsMyOwnItemsWhenOtherPersonPaid() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let alice = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Alice")
        let receiptId = UUID()
        let entree = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Entree", quantity: 1, amountMinor: 700, sourceLineReference: nil)
        let wine = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Wine", quantity: 1, amountMinor: 300, sourceLineReference: nil)
        let vm = LedgerViewModel(
            selfPerson: me,
            people: [alice],
            initialBalances: [:],
            receipts: [Self.receipt(id: receiptId, merchantName: "Dinner", currency: .usd, payerPersonId: alice.id, totalMinor: 1000)],
            receiptItems: [entree, wine],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: entree.id, personId: me.id, amountMinor: 700, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: wine.id, personId: alice.id, amountMinor: 300, isManualOverride: false)
            ]
        )

        let breakdown = try XCTUnwrap(vm.receiptBreakdown(receiptId: receiptId, person: alice))

        XCTAssertEqual(breakdown.owingPersonName, "我")
        XCTAssertEqual(breakdown.netMinor, -700, "I owe Alice for my entree")
        XCTAssertEqual(breakdown.lineItems.map(\.name), ["Entree"])
        XCTAssertEqual(breakdown.lineItems.map(\.amountMinor), [700])
        XCTAssertEqual(breakdown.adjustmentMinor, 0)
    }

    func testLedgerBackupExportImportRoundTripPreservesLedger() throws {
        let me = Self.person(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "我", isSelf: true)
        let original = LedgerViewModel(selfPerson: me, people: [], initialBalances: [:])
        let alice = try XCTUnwrap(original.addPerson(name: "Alice", createdAt: Date(timeIntervalSince1970: 1)))
        let receiptId = UUID()
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 600, sourceLineReference: nil)
        original.recordReceipt(
            Self.receipt(id: receiptId, merchantName: "Cafe", currency: .usd, payerPersonId: me.id, totalMinor: 600),
            items: [coffee],
            shares: [ItemShare(id: UUID(), receiptItemId: coffee.id, personId: alice.id, amountMinor: 600, isManualOverride: false)]
        )
        _ = original.recordSettlement(person: alice, currency: .usd, amountMinor: 200, date: Date(timeIntervalSince1970: 200))

        // Export → file bytes → decode → import into a fresh ledger.
        let data = try LedgerBackup.makeBackupData(from: original.currentSnapshot)
        let decoded = try LedgerBackup.decodeSnapshot(from: data)
        let restored = LedgerViewModel(people: [], initialBalances: [:])
        restored.replaceLedger(with: decoded)

        XCTAssertEqual(restored.currentSnapshot, original.currentSnapshot, "导出再导入后整本账应完全一致")
        XCTAssertEqual(restored.balances[alice.id]?.usd, original.balances[alice.id]?.usd)
        XCTAssertEqual(restored.activities(for: alice).map(\.kind), [.settlement, .receipt], "导入后派生缓存也应重建")
    }

    func testLedgerBackupRejectsForeignJSON() {
        let foreignJSON = Data(#"{"hello":"world"}"#.utf8)

        XCTAssertThrowsError(try LedgerBackup.decodeSnapshot(from: foreignJSON)) { error in
            XCTAssertTrue(error is LedgerBackupError, "非备份文件应抛出 LedgerBackupError")
        }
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

    /// The store refuses to begin an empty book unless it knows that it is new.
    func fishCanStartEmpty() -> Bool { savedSnapshot == nil }

    func loadSnapshot() -> LedgerSnapshot? {
        savedSnapshot
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        savedSnapshot = snapshot
    }
}

extension LedgerViewModelTests {
    private func mixedManualBook() -> (LedgerViewModel, Person, Receipt, Receipt) {
        let me = Self.person(id: UUID(), name: "Sam", isSelf: true)
        let alex = Self.person(id: UUID(), name: "Alex")
        let day = Date(timeIntervalSince1970: 100)
        func ticket(_ shop: String, _ currency: Currency, _ payer: Person, _ time: TimeInterval,
                    _ total: Int, _ tax: Int, _ discount: Int) -> Receipt {
            let created = Date(timeIntervalSince1970: time)
            let id = UUID(uuidString: "00000000-0000-0000-0000-000000000\(Int(time))")!
            return Receipt(id: id, merchantName: shop, date: day, currency: currency,
                           payerPersonId: payer.id, source: .manual, rawTotalMinor: total,
                           taxMinor: tax, tipMinor: 0, discountMinor: discount, rawOCRLayout: nil,
                           createdAt: created, updatedAt: created)
        }
        func item(_ receipt: Receipt, _ name: String, _ amount: Int) -> ReceiptItem {
            ReceiptItem(id: UUID(), receiptId: receipt.id, name: name, quantity: 1,
                        amountMinor: amount, sourceLineReference: nil)
        }
        func split(_ row: ReceiptItem, _ person: Person, _ amount: Int) -> ItemShare {
            ItemShare(id: UUID(), receiptItemId: row.id, personId: person.id,
                      amountMinor: amount, isManualOverride: true)
        }
        let usd = ticket("Oak", .usd, me, 110, 1100, 150, 50)
        let cny = ticket("Elm", .rmb, alex, 120, 1440, 80, 240)
        let a = item(usd, "Tea", 700), b = item(usd, "Bread", 300)
        let c = item(cny, "Tea", 500), d = item(cny, "Bread", 1100)
        let shares = [
            split(b, alex, 100), split(d, me, 450), split(a, me, 500), split(c, alex, 350),
            split(b, me, 200), split(d, alex, 650), split(a, alex, 200), split(c, me, 150)
        ]
        let vm = LedgerViewModel(selfPerson: me, people: [alex], initialBalances: [:],
                                 receipts: [usd, cny], receiptItems: [a, c, b, d], itemShares: shares)
        return (vm, alex, usd, cny)
    }

    func testSameDateManualSplitsAndMemberActivity() throws {
        let (vm, alex, usd, cny) = mixedManualBook()
        XCTAssertEqual(vm.receipts(matching: "", currency: nil).map(\.id), [cny.id, usd.id])
        XCTAssertEqual(vm.balances[alex.id]?.usd, 330)
        XCTAssertEqual(vm.balances[alex.id]?.rmb, -540)
        XCTAssertEqual(vm.itemShares.map(\.amountMinor), [100, 450, 500, 350, 200, 650, 200, 150])
        let feed = vm.activities(for: alex)
        XCTAssertEqual(feed.map(\.kind), [.receipt, .receipt])
        XCTAssertEqual(feed.map(\.title), ["Oak", "Elm"])
        XCTAssertEqual(feed.map(\.currency), [.usd, .rmb])
        XCTAssertEqual(feed.map(\.amountMinor), [330, -540])

        let incoming = try XCTUnwrap(vm.receiptBreakdown(receiptId: usd.id, person: alex))
        XCTAssertEqual(incoming.owingPersonName, "Alex")
        XCTAssertEqual(incoming.lineItems.map(\.name), ["Tea", "Bread"])
        XCTAssertEqual(incoming.lineItems.map(\.amountMinor), [200, 100])
        XCTAssertEqual(incoming.adjustmentMinor, 30)
        XCTAssertEqual(incoming.netMinor, 330)
        let outgoing = try XCTUnwrap(vm.receiptBreakdown(receiptId: cny.id, person: alex))
        XCTAssertEqual(outgoing.owingPersonName, "Sam")
        XCTAssertEqual(outgoing.lineItems.map(\.name), ["Tea", "Bread"])
        XCTAssertEqual(outgoing.lineItems.map(\.amountMinor), [150, 450])
        XCTAssertEqual(outgoing.adjustmentMinor, -60)
        XCTAssertEqual(outgoing.netMinor, -540)
    }

    func testDeletingEitherManualReceiptKeepsOtherCurrencyStats() {
        let period = DateInterval(start: Date(timeIntervalSince1970: 90), duration: 20)
        for deleteUSD in [true, false] {
            let (vm, alex, usd, cny) = mixedManualBook()
            func check(_ currency: Currency, _ shop: String, _ total: Int, _ rows: [ItemSpend]) {
                XCTAssertEqual(vm.mySpendMinor(in: period, currency: currency), total)
                let stats = vm.myReceiptStats(in: period, currency: currency)
                XCTAssertEqual(stats.receiptCount, total == 0 ? 0 : 1)
                XCTAssertEqual(stats.averageMinor, total)
                XCTAssertEqual(vm.merchantSpends(in: period, currency: currency),
                               total == 0 ? [] : [MerchantSpend(name: shop, amountMinor: total)])
                XCTAssertEqual(vm.categorySpends(in: period, currency: currency).map(\.amountMinor),
                               total == 0 ? [] : [total])
                XCTAssertEqual(vm.topItemSpends(in: period, currency: currency), rows)
            }
            let oak = [ItemSpend(name: "Tea", count: 1, amountMinor: 500),
                       ItemSpend(name: "Bread", count: 1, amountMinor: 200)]
            let elm = [ItemSpend(name: "Bread", count: 1, amountMinor: 450),
                       ItemSpend(name: "Tea", count: 1, amountMinor: 150)]
            check(.usd, "Oak", 770, oak)
            check(.rmb, "Elm", 540, elm)
            XCTAssertEqual(vm.mySpendTotals(in: period), CurrencyBalanceTotals(usd: 770, rmb: 540))
            XCTAssertEqual(vm.activities(for: alex).count, 2)
            XCTAssertTrue(vm.deleteReceipt(id: deleteUSD ? usd.id : cny.id))
            XCTAssertEqual(vm.itemShares.map(\.amountMinor),
                           deleteUSD ? [450, 350, 650, 150] : [100, 500, 200, 200])
            XCTAssertTrue(vm.itemShares.allSatisfy(\.isManualOverride))
            check(.rmb, "Elm", deleteUSD ? 540 : 0, deleteUSD ? elm : [])
            check(.usd, "Oak", deleteUSD ? 0 : 770, deleteUSD ? [] : oak)
            XCTAssertEqual(vm.mySpendTotals(in: period),
                           CurrencyBalanceTotals(usd: deleteUSD ? 0 : 770, rmb: deleteUSD ? 540 : 0))
            XCTAssertEqual(vm.balances[alex.id]?.usd, deleteUSD ? 0 : 330)
            XCTAssertEqual(vm.balances[alex.id]?.rmb, deleteUSD ? -540 : 0)
            XCTAssertEqual(vm.activities(for: alex).map(\.amountMinor), deleteUSD ? [-540] : [330])
            XCTAssertEqual(vm.activities(for: alex).map(\.currency), deleteUSD ? [.rmb] : [.usd])
            XCTAssertEqual(vm.receipts(matching: "", currency: nil).map(\.id), [deleteUSD ? cny.id : usd.id])
        }
    }
}

extension LedgerViewModelTests {
    func testManualSpendAcrossLocalWeekAndMonthBoundary() throws {
        for identifier in ["Asia/Shanghai", "America/Los_Angeles"] {
            var local = Calendar(identifier: .gregorian)
            local.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
            try checkBoundary(local)
        }
    }

    private func checkBoundary(_ local: Calendar) throws {
        let sunday = try XCTUnwrap(local.date(from: DateComponents(
            year: 2026, month: 5, day: 31, hour: 23, minute: 30)))
        let monday = try XCTUnwrap(local.date(from: DateComponents(
            year: 2026, month: 6, day: 1, hour: 0, minute: 30)))

        for (now, expectedDay, otherSide) in [(sunday, "2026-05-31", monday), (monday, "2026-06-01", sunday)] {
            let entry = ManualReceiptEntryViewModel(currency: .usd)
            entry.merchantName = "Oak"
            entry.totalText = "3"
            entry.itemName = "Bread"
            entry.itemAmountText = "3"
            XCTAssertTrue(entry.addItem())
            let parsed = try XCTUnwrap(entry.makeParsedReceipt(date: now, timeZone: local.timeZone))
            XCTAssertEqual(parsed.dateISO8601, expectedDay)
            XCTAssertEqual(parsed.totalMinor, 300)
            let me = Self.person(id: UUID(), name: "Sam", isSelf: true)
            let matrix = SplitMatrixViewModel(parsedReceipt: parsed, payer: me, people: [me], source: .manual)
            let receipt = try XCTUnwrap(matrix.receipt)
            XCTAssertEqual(matrix.totalShareAmount(for: me.id), 300)

            let store = InMemoryLedgerStateStore()
            let ledger = LedgerViewModel(selfPerson: me, people: [], initialBalances: [:], storage: store)
            ledger.recordReceipt(receipt, items: matrix.items, shares: matrix.shares)
            for (stage, book) in [("saved", ledger), ("reloaded", LedgerViewModel(storage: store))] {
                let context = "\(expectedDay) \(stage)"
                XCTAssertEqual(book.receipts.map(\.id), [receipt.id], context)
                let saved = try XCTUnwrap(book.receipts.first)
                let review = ReceiptReviewViewModel(receipt: saved, items: book.receiptItems)
                XCTAssertEqual(review.parsedReceipt.dateISO8601, expectedDay, context)

                let day = LedgerViewModel.receiptClock(now, in: local.timeZone)
                let neighbor = LedgerViewModel.receiptClock(otherSide, in: local.timeZone)
                let weeks = LedgerViewModel.recentNaturalWeeks(count: 2, containing: day)
                let months = LedgerViewModel.recentNaturalMonths(count: 2, containing: day)
                for window in [weeks, months] {
                    XCTAssertEqual(window.count, 2)
                    let current = try XCTUnwrap(window.last)
                    XCTAssertEqual(book.mySpendMinor(in: current, currency: .usd), 300, context)
                    XCTAssertEqual(book.mySpendTotals(in: current).usd, 300, context)
                    XCTAssertEqual(book.mySpendMinor(in: try XCTUnwrap(window.first), currency: .usd), 0, context)
                }
                XCTAssertEqual(book.mySpendMinor(in: LedgerViewModel.naturalWeekInterval(containing: neighbor), currency: .usd), 0, context)
                XCTAssertEqual(book.mySpendMinor(in: LedgerViewModel.naturalMonthInterval(containing: neighbor), currency: .usd), 0, context)
            }
        }
    }
}

extension LedgerViewModelTests {
    @MainActor func testSplitSummaryFollowsPayerAndOwnShare() throws {
        let ledger = LedgerViewModel(storage: InMemoryLedgerStateStore())
        let me = ledger.selfPerson
        let other = try XCTUnwrap(ledger.addPerson(name: "AK"))
        let entry = ManualReceiptEntryViewModel(currency: .usd)
        entry.merchantName = "Market"
        entry.itemName = "Bread"
        entry.itemAmountText = "20"
        entry.totalText = "20"
        XCTAssertTrue(entry.addItem())
        let parsed = try XCTUnwrap(entry.makeParsedReceipt(date: Date()))
        for payer in [me, other] {
            let split = SplitMatrixViewModel(parsedReceipt: parsed, payer: payer, people: [me, other], source: .manual)
            let view = SplitMatrixView(viewModel: split, ledgerViewModel: ledger, onReceiptSaved: {})
            XCTAssertEqual(view.summaryText, payer.id == me.id ? "AK 欠我 $10.00" : "我欠 AK $10.00")
            split.toggle(person: other, for: try XCTUnwrap(split.items.first))
            XCTAssertEqual(view.summaryText, payer.id == me.id ? "" : "我欠 AK $20.00")
        }
    }
}
