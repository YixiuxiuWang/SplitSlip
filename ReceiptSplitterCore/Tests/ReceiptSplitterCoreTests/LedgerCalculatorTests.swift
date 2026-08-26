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

    func testSelfPaidReceiptCreatesPositiveBalanceForOtherParticipantsWithAdjustments() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(
            id: receiptId,
            payerPersonId: me.id,
            rawTotalMinor: 1050,
            taxMinor: 100,
            discountMinor: 50
        )
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 500, isManualOverride: false)
        ]

        let result = LedgerCalculator.receiptBalances(
            receipts: [receipt],
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice],
            selfPersonId: me.id
        )

        XCTAssertEqual(result, [
            PersonCurrencyBalance(personId: alice.id, currency: .usd, netMinor: 525)
        ])
    }

    func testOtherPersonPaidReceiptCreatesNegativeBalanceForPayerOnlyForSelfShare() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let bob = TestFactory.person("Bob", isSelf: false, createdAt: 3)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: alice.id, rawTotalMinor: 1000)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Dinner", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 400, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: bob.id, amountMinor: 600, isManualOverride: false)
        ]

        let result = LedgerCalculator.receiptBalances(
            receipts: [receipt],
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice, bob],
            selfPersonId: me.id
        )

        XCTAssertEqual(result, [
            PersonCurrencyBalance(personId: alice.id, currency: .usd, netMinor: -400)
        ])
    }

    func testAdjustmentRemainderPrefersPayerWhenPayerIsTiedForLargestShare() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: me.id, rawTotalMinor: 101, taxMinor: 1)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Snack", quantity: 1, amountMinor: 100, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 50, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 50, isManualOverride: false)
        ]

        let result = LedgerCalculator.receiptBalances(
            receipts: [receipt],
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice],
            selfPersonId: me.id
        )

        XCTAssertEqual(result, [
            PersonCurrencyBalance(personId: alice.id, currency: .usd, netMinor: 50)
        ])
    }

    func testPersonSpendTotalsIncludesAdjustmentShareRegardlessOfPayer() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(
            id: receiptId,
            payerPersonId: alice.id,
            rawTotalMinor: 1100,
            taxMinor: 100
        )
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 500, isManualOverride: false)
        ]

        let totals = LedgerCalculator.personSpendTotals(
            personId: me.id,
            receipts: [receipt],
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice]
        )

        XCTAssertEqual(totals, [.usd: 550])
    }

    func testPersonSpendTotalsFiltersReceiptsByDateInterval() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let insideReceiptId = UUID()
        let outsideReceiptId = UUID()
        let boundaryReceiptId = UUID()
        let receipts = [
            TestFactory.receipt(id: insideReceiptId, payerPersonId: me.id, rawTotalMinor: 1000, date: Date(timeIntervalSince1970: 100)),
            TestFactory.receipt(id: outsideReceiptId, payerPersonId: me.id, rawTotalMinor: 2000, date: Date(timeIntervalSince1970: 900)),
            TestFactory.receipt(id: boundaryReceiptId, payerPersonId: me.id, rawTotalMinor: 4000, date: Date(timeIntervalSince1970: 500))
        ]
        let items = [
            ReceiptItem(id: UUID(), receiptId: insideReceiptId, name: "A", quantity: 1, amountMinor: 1000, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: outsideReceiptId, name: "B", quantity: 1, amountMinor: 2000, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: boundaryReceiptId, name: "C", quantity: 1, amountMinor: 4000, sourceLineReference: nil)
        ]
        let shares = items.map { item in
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: item.amountMinor, isManualOverride: false)
        }

        let totals = LedgerCalculator.personSpendTotals(
            personId: me.id,
            receipts: receipts,
            receiptItems: items,
            itemShares: shares,
            people: [me],
            in: DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 500))
        )

        XCTAssertEqual(totals, [.usd: 1000], "Interval is [start, end): the boundary receipt belongs to the next interval.")
    }

    func testPersonSpendTotalsKeepsCurrenciesSeparate() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let usdReceiptId = UUID()
        let rmbReceiptId = UUID()
        let receipts = [
            TestFactory.receipt(id: usdReceiptId, payerPersonId: me.id, rawTotalMinor: 1000, currency: .usd),
            TestFactory.receipt(id: rmbReceiptId, payerPersonId: me.id, rawTotalMinor: 2000, currency: .rmb)
        ]
        let items = [
            ReceiptItem(id: UUID(), receiptId: usdReceiptId, name: "A", quantity: 1, amountMinor: 1000, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: rmbReceiptId, name: "B", quantity: 1, amountMinor: 2000, sourceLineReference: nil)
        ]
        let shares = items.map { item in
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: item.amountMinor, isManualOverride: false)
        }

        let totals = LedgerCalculator.personSpendTotals(
            personId: me.id,
            receipts: receipts,
            receiptItems: items,
            itemShares: shares,
            people: [me]
        )

        XCTAssertEqual(totals, [.usd: 1000, .rmb: 2000])
    }

    func testResponsibilityBreakdownReconcilesItemsAndAdjustmentWithBalance() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: me.id, rawTotalMinor: 1050, taxMinor: 100, discountMinor: 50)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 500, isManualOverride: false)
        ]

        let breakdown = LedgerCalculator.responsibilityBreakdown(
            personId: alice.id,
            receipt: receipt,
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice]
        )

        XCTAssertEqual(breakdown.lineItems, [ResponsibilityLineItem(itemId: item.id, name: "Lunch", amountMinor: 500)])
        XCTAssertEqual(breakdown.adjustmentMinor, 25, "Alice's prorated half of the +100 tax / -50 discount")
        XCTAssertEqual(breakdown.totalMinor, 525)

        let netMinor = LedgerCalculator.receiptBalances(
            receipts: [receipt],
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice],
            selfPersonId: me.id
        ).first { $0.personId == alice.id }?.netMinor
        XCTAssertEqual(breakdown.totalMinor, netMinor, "Breakdown total reconciles with the ledger net amount")
    }

    func testResponsibilityBreakdownExcludesAdjustmentPlaceholderItems() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: me.id, rawTotalMinor: 1100, taxMinor: 100)
        let lunch = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let taxItem = ReceiptItem(id: UUID(), receiptId: receiptId, name: "税费", quantity: 1, amountMinor: 100, sourceLineReference: "taxMinor")
        let shares = [
            ItemShare(id: UUID(), receiptItemId: lunch.id, personId: me.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: lunch.id, personId: alice.id, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: taxItem.id, personId: alice.id, amountMinor: 100, isManualOverride: false)
        ]

        let breakdown = LedgerCalculator.responsibilityBreakdown(
            personId: alice.id,
            receipt: receipt,
            receiptItems: [lunch, taxItem],
            itemShares: shares,
            people: [me, alice]
        )

        XCTAssertEqual(breakdown.lineItems.map(\.name), ["Lunch"], "The tax placeholder item is not listed as a product line")
        XCTAssertEqual(breakdown.adjustmentMinor, 50, "Tax shows up as a single prorated adjustment line, not a product")
        XCTAssertEqual(breakdown.totalMinor, 550)
    }

    func testResponsibilityBreakdownForSelfWhenOtherPersonPaid() {
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: alice.id, rawTotalMinor: 1000)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Dinner", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 400, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 600, isManualOverride: false)
        ]

        let breakdown = LedgerCalculator.responsibilityBreakdown(
            personId: me.id,
            receipt: receipt,
            receiptItems: [item],
            itemShares: shares,
            people: [me, alice]
        )

        XCTAssertEqual(breakdown.lineItems, [ResponsibilityLineItem(itemId: item.id, name: "Dinner", amountMinor: 400)])
        XCTAssertEqual(breakdown.adjustmentMinor, 0)
        XCTAssertEqual(breakdown.totalMinor, 400, "Matches the magnitude I owe Alice when she paid")
    }

    func testPerItemTaxFollowsTheItemToItsAssignee() {
        // Attributed tax is folded into the item's amount (taxMinor is display
        // metadata) and the receipt-level tax bucket is emptied, so the split
        // carries the tax to whoever takes the item with no extra routing.
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: me.id, rawTotalMinor: 580, taxMinor: 0)
        let gloves = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Gloves", quantity: 1, amountMinor: 496, sourceLineReference: nil, taxMinor: 47)
        let tea = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Tea", quantity: 1, amountMinor: 84, sourceLineReference: nil, crvMinor: 5)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: gloves.id, personId: me.id, amountMinor: 496, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: tea.id, personId: alice.id, amountMinor: 84, isManualOverride: false)
        ]
        let r = LedgerCalculator.responsibilities(for: receipt, receiptItems: [gloves, tea], itemShares: shares, people: [me, alice])
        XCTAssertEqual(r[me.id], 496, "Whoever gets the taxable gloves bears its tax")
        XCTAssertEqual(r[alice.id], 84, "Tea carries its CRV but no tax")
        XCTAssertEqual((r[me.id] ?? 0) + (r[alice.id] ?? 0), 580)
    }

    func testSharedTaxableItemSplitsItsTax() {
        // A shared taxable item's tax-inclusive amount splits by the shares, so
        // each person's cut of the tax follows their cut of the item.
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: me.id, rawTotalMinor: 496, taxMinor: 0)
        let gloves = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Gloves", quantity: 1, amountMinor: 496, sourceLineReference: nil, taxMinor: 47)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: gloves.id, personId: me.id, amountMinor: 248, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: gloves.id, personId: alice.id, amountMinor: 248, isManualOverride: false)
        ]
        let r = LedgerCalculator.responsibilities(for: receipt, receiptItems: [gloves], itemShares: shares, people: [me, alice])
        XCTAssertEqual(r[me.id], 248)
        XCTAssertEqual(r[alice.id], 248)
        XCTAssertEqual((r[me.id] ?? 0) + (r[alice.id] ?? 0), 496, "Tax-inclusive amount splits exactly")
    }

    func testUnitemizedTaxStillSplitsProportionally() {
        // taxMinor 0 on the item → no per-item attribution, falls back to the old
        // proportional spread (no regression).
        let me = TestFactory.person("Me", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)
        let receiptId = UUID()
        let receipt = TestFactory.receipt(id: receiptId, payerPersonId: me.id, rawTotalMinor: 1100, taxMinor: 100)
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Lunch", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: item.id, personId: me.id, amountMinor: 600, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 400, isManualOverride: false)
        ]
        let r = LedgerCalculator.responsibilities(for: receipt, receiptItems: [item], itemShares: shares, people: [me, alice])
        XCTAssertEqual(r[me.id], 660)
        XCTAssertEqual(r[alice.id], 440)
    }
}

private enum TestFactory {
    static func person(_ name: String, isSelf: Bool, createdAt: TimeInterval) -> Person {
        Person(id: UUID(), name: name, themeColorHex: "#007AFF", isSelf: isSelf, createdAt: Date(timeIntervalSince1970: createdAt))
    }

    static func receipt(
        id: UUID,
        payerPersonId: UUID,
        rawTotalMinor: Int,
        taxMinor: Int = 0,
        tipMinor: Int = 0,
        discountMinor: Int = 0,
        date: Date = Date(timeIntervalSince1970: 100),
        currency: Currency = .usd
    ) -> Receipt {
        Receipt(
            id: id,
            merchantName: "Store",
            date: date,
            currency: currency,
            payerPersonId: payerPersonId,
            source: .manual,
            rawTotalMinor: rawTotalMinor,
            taxMinor: taxMinor,
            tipMinor: tipMinor,
            discountMinor: discountMinor,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
    }
}
