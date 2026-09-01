import XCTest
@testable import ReceiptSplitterCore

final class ReceiptTaxAndCRVTests: XCTestCase {
    private func item(_ name: String, _ amount: Int, taxable: Bool = false) -> ParsedReceiptItem {
        ParsedReceiptItem(name: name, quantity: 1, amountMinor: amount, sourceLine: name, isTaxable: taxable)
    }

    func testMergesCRVIntoPrecedingBeverageAndAttributesTax() {
        let receipt = ParsedReceipt(
            merchantName: "HAWAII", dateISO8601: "2026-06-27", currency: .usd,
            items: [
                item("KSF ICE BLK TEA", 79),
                item("CRV BEVERAGES", 5),
                item("WAXIE NITRILE GLOVE", 449, taxable: true)
            ],
            taxMinor: 47, tipMinor: 0, discountMinor: 0, totalMinor: 580,
            unassignedAmountLines: [],
            taxRateBasisPoints: 1050, taxableBaseMinor: 449
        )
        let out = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(receipt)

        // CRV folded into the tea it belongs to.
        XCTAssertEqual(out.items.count, 2)
        let tea = out.items[0]
        XCTAssertEqual(tea.name, "KSF ICE BLK TEA")
        XCTAssertEqual(tea.amountMinor, 84)   // 79 + 5
        XCTAssertEqual(tea.crvMinor, 5)
        XCTAssertEqual(tea.taxMinor, 0)

        // Sales tax attributed entirely to the (only) taxable item and folded
        // into its price; the receipt-level tax bucket empties.
        let gloves = out.items[1]
        XCTAssertEqual(gloves.amountMinor, 496)   // 449 + 47
        XCTAssertEqual(gloves.taxMinor, 47)
        XCTAssertTrue(gloves.isTaxable)
        XCTAssertEqual(out.taxMinor, 0)

        // Receipt math is unchanged: items + tax == total.
        XCTAssertEqual(out.items.reduce(0) { $0 + $1.amountMinor } + out.taxMinor, 580)
    }

    // MARK: - foldingDroppedCRVLines
    // Real Hawaii composed rows: DeepSeek filed "CRV BEVERAGES 0.05 F" as a fee
    // (tipMinor), so it never reached the item-based CRV merge. Note the tax
    // flag after the price — the strict trailing-amount parser rejects it.

    private let hawaiiTeaRow = "KSF ICE BLK TEA DR. 500ML 0.79 FA"
    private let hawaiiCRVRow = "CRV BEVERAGES 0.05 F"
    private var hawaiiRows: [String] {
        [
            "WAXIE NITRILE GLOVE 100PC 4.49 T_A",
            "SPINACH 1.29 F",
            "1.36 LB @ $0.79/LB",
            hawaiiTeaRow,
            hawaiiCRVRow,
            "SUBTOTAL 32.84"
        ]
    }

    private var teaGlovesSpinach: [ParsedReceiptItem] {
        [
            ParsedReceiptItem(name: "WAXIE NITRILE GLOVE", quantity: 1, amountMinor: 449, sourceLine: "WAXIE NITRILE GLOVE 100PC 4.49 T_A", isTaxable: true),
            ParsedReceiptItem(name: "SPINACH", quantity: 1, amountMinor: 129, sourceLine: "SPINACH 1.29 F"),
            ParsedReceiptItem(name: "KSF ICE BLK TEA", quantity: 1, amountMinor: 79, sourceLine: hawaiiTeaRow)
        ]
    }

    private func hawaiiReceipt(items: [ParsedReceiptItem], tipMinor: Int, totalMinor: Int) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "HAWAII", dateISO8601: "2026-06-27", currency: .usd,
            items: items,
            taxMinor: 47, tipMinor: tipMinor, discountMinor: 0, totalMinor: totalMinor,
            unassignedAmountLines: []
        )
    }

    func testMovesCRVMisfiledAsTipBackIntoTheBeverage() {
        // items 657 + tax 47 + tip 5 = total 709: reconciled, deposit hiding in the tip.
        let receipt = hawaiiReceipt(items: teaGlovesSpinach, tipMinor: 5, totalMinor: 709)
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(receipt, ocrTextLines: hawaiiRows)

        XCTAssertEqual(out.tipMinor, 0)
        let tea = out.items[2]
        XCTAssertEqual(tea.amountMinor, 84)
        XCTAssertEqual(tea.crvMinor, 5)
        XCTAssertEqual(out.items.reduce(0) { $0 + $1.amountMinor } + out.taxMinor, out.totalMinor)
    }

    func testFoldsCRVDroppedOutrightIntoTheBeverage() {
        // items 657 + tax 47 = 704, total 709: short by exactly the printed deposit.
        let receipt = hawaiiReceipt(items: teaGlovesSpinach, tipMinor: 0, totalMinor: 709)
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(receipt, ocrTextLines: hawaiiRows)

        XCTAssertEqual(out.tipMinor, 0)
        XCTAssertEqual(out.items[2].amountMinor, 84)
        XCTAssertEqual(out.items[2].crvMinor, 5)
    }

    func testLeavesCRVAloneWhenModelReturnedItAsAnItem() {
        // Model behaved: CRV is an item (662 + 47 = 709). The fold must not double-count.
        var items = teaGlovesSpinach
        items.append(ParsedReceiptItem(name: "CRV BEVERAGES", quantity: 1, amountMinor: 5, sourceLine: hawaiiCRVRow))
        let receipt = hawaiiReceipt(items: items, tipMinor: 0, totalMinor: 709)
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(receipt, ocrTextLines: hawaiiRows)

        XCTAssertEqual(out.items.count, 4, "CRV item is merged later by applyingPerItemTaxAndCRV, not here")
        XCTAssertEqual(out.items[2].amountMinor, 79)
        XCTAssertEqual(out.items[2].crvMinor, 0)
    }

    func testDoesNotTouchCRVWhenTipHoldsAGenuineFee() {
        // Tip is 1.00 (a real fee, not the 0.05 deposit) and the total already
        // reconciles: ambiguous, so leave everything untouched.
        let receipt = hawaiiReceipt(items: teaGlovesSpinach, tipMinor: 100, totalMinor: 804)
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(receipt, ocrTextLines: hawaiiRows)

        XCTAssertEqual(out.items[2].amountMinor, 79)
        XCTAssertEqual(out.items[2].crvMinor, 0)
        XCTAssertEqual(out.tipMinor, 100)
    }

    // MARK: - Rate-only attribution + printed tax line fallback

    func testAttributesTaxFromRateAloneDespiteMissingFlags() {
        // Model returned no taxable flags; only the printed rate is known. The
        // true base 449 rounds to 47¢ at 10.5%, but the naive derived target
        // (47/0.105 = 448) misses it — the window search must find it.
        let receipt = ParsedReceipt(
            merchantName: "HAWAII", dateISO8601: "2026-06-27", currency: .usd,
            items: [item("SPINACH", 129), item("WAXIE NITRILE GLOVE", 449), item("KSF ICE BLK TEA", 84)],
            taxMinor: 47, tipMinor: 0, discountMinor: 0, totalMinor: 709,
            unassignedAmountLines: [],
            taxRateBasisPoints: 1050, taxableBaseMinor: nil
        )
        let out = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(receipt)
        XCTAssertEqual(out.items.map(\.taxMinor), [0, 47, 0])
        XCTAssertEqual(out.items.map(\.amountMinor), [129, 496, 84], "Attributed tax folds into the price")
        XCTAssertEqual(out.taxMinor, 0)
    }

    func testRecoversRateAndBaseFromPrintedTaxLine() {
        // Model returned neither flags nor rate/base; the printed tax line
        // ("4.49 SALES TAX10.50 0.47", glued rate, trailing amount anchor)
        // carries everything needed.
        let receipt = ParsedReceipt(
            merchantName: "HAWAII", dateISO8601: "2026-06-27", currency: .usd,
            items: [item("SPINACH", 129), item("WAXIE NITRILE GLOVE", 449), item("KSF ICE BLK TEA", 84)],
            taxMinor: 47, tipMinor: 0, discountMinor: 0, totalMinor: 709,
            unassignedAmountLines: []
        )
        let out = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(receipt, ocrTextLines: [
            "SPINACH 1.29 F",
            "4.49 SALES TAX10.50 0.47",
            "TOTAL 7.09"
        ])
        XCTAssertEqual(out.items.map(\.taxMinor), [0, 47, 0])
        XCTAssertTrue(out.items[1].isTaxable)
        XCTAssertEqual(out.items[1].amountMinor, 496)
        XCTAssertEqual(out.taxMinor, 0)
    }

    func testDoesNotMisreadBareTaxAmountAsARate() {
        // Costco prints just "TAX 3.75" (the amount, no rate). Reading 3.75 as
        // a 3.75% rate would misattribute wildly; the single-token line must be
        // ignored and the tax stay lumped.
        let receipt = ParsedReceipt(
            merchantName: "Costco", dateISO8601: "2026-04-18", currency: .usd,
            items: [item("CHUCK STEAK", 3922), item("KS WATER GAL", 549)],
            taxMinor: 375, tipMinor: 0, discountMinor: 0, totalMinor: 4846,
            unassignedAmountLines: []
        )
        let out = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(receipt, ocrTextLines: [
            "34182 CHUCK STEAK 39.22",
            "TAX 3.75",
            "**** TOTAL 48.46"
        ])
        XCTAssertEqual(out.items.map(\.taxMinor), [0, 0])
        XCTAssertEqual(out.taxMinor, 375)
    }

    func testKeepsTaxLumpedWhenItCannotReconcile() {
        let receipt = ParsedReceipt(
            merchantName: "Store", dateISO8601: "2026-01-01", currency: .usd,
            items: [item("A", 100), item("B", 200)],
            taxMinor: 15, tipMinor: 0, discountMinor: 0, totalMinor: 315,
            unassignedAmountLines: [],
            taxRateBasisPoints: nil, taxableBaseMinor: 150   // unreachable from {100, 200}
        )
        let out = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(receipt)
        XCTAssertEqual(out.items.map(\.taxMinor), [0, 0])
        XCTAssertEqual(out.taxMinor, 15, "Tax stays lumped on the receipt when it can't be attributed")
    }
}
