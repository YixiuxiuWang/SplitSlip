import XCTest
@testable import ReceiptSplitterCore

final class ParsedReceiptValidatorTests: XCTestCase {
    func testParserRejectsEmptyItemList() {
        let parsed = ParsedReceipt(merchantName: "Store", dateISO8601: "2026-06-07", currency: .usd, items: [], taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 0, unassignedAmountLines: [])
        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [.emptyItems])
    }

    func testParserReportsTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 50,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [.totalMismatch(expectedMinor: 550, actualMinor: 600)])
    }

    func testTotalWithinRoundingToleranceIsAccepted() {
        // items + tax = 272.73 vs printed total 272.63 — off by 10 cents (OCR noise).
        let parsed = ParsedReceipt(
            merchantName: "COSTCO",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Groceries", quantity: 1, amountMinor: 26008, sourceLine: "")],
            taxMinor: 1265,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 27263,
            unassignedAmountLines: []
        )
        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [], "10 分以内的残差当作对平")
    }

    func testTotalBeyondToleranceIsStillFlagged() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Thing", quantity: 1, amountMinor: 1000, sourceLine: "")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1011,
            unassignedAmountLines: []
        )
        XCTAssertEqual(
            ParsedReceiptValidator.validate(parsed),
            [.totalMismatch(expectedMinor: 1000, actualMinor: 1011)],
            "超过容差仍要报错"
        )
    }

    func testParserReportsNegativeSummaryAmounts() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 100, sourceLine: "Milk 1.00")],
            taxMinor: -1,
            tipMinor: -2,
            discountMinor: -3,
            totalMinor: 100,
            unassignedAmountLines: []
        )

        XCTAssertEqual(
            ParsedReceiptValidator.validate(parsed),
            [
                .negativeAmount(field: "taxMinor"),
                .negativeAmount(field: "tipMinor"),
                .negativeAmount(field: "discountMinor")
            ]
        )
    }

    func testParserReportsNegativeTotalAmount() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Discounted Item", quantity: 1, amountMinor: 100, sourceLine: "Discounted Item 1.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 101,
            totalMinor: -1,
            unassignedAmountLines: []
        )

        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [.negativeAmount(field: "totalMinor")])
    }

    func testParserReportsNegativeItemAmounts() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Refund", quantity: 1, amountMinor: -500, sourceLine: "Refund -5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: -500,
            unassignedAmountLines: []
        )

        XCTAssertEqual(
            ParsedReceiptValidator.validate(parsed),
            [
                .negativeAmount(field: "totalMinor"),
                .negativeAmount(field: "items[0].amountMinor")
            ]
        )
    }

    func testParserReportsNonPositiveItemQuantities() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Milk", quantity: 0, amountMinor: 500, sourceLine: "Milk 5.00"),
                ParsedReceiptItem(name: "Bread", quantity: -1, amountMinor: 700, sourceLine: "Bread 7.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1200,
            unassignedAmountLines: []
        )

        XCTAssertEqual(
            ParsedReceiptValidator.validate(parsed),
            [
                .nonPositiveQuantity(itemName: "Milk"),
                .nonPositiveQuantity(itemName: "Bread")
            ]
        )
    }

    func testParserAcceptsValidReceipt() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00"),
                ParsedReceiptItem(name: "Bread", quantity: 2, amountMinor: 700, sourceLine: "Bread 7.00")
            ],
            taxMinor: 120,
            tipMinor: 200,
            discountMinor: 100,
            totalMinor: 1420,
            unassignedAmountLines: []
        )

        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [])
    }
}
