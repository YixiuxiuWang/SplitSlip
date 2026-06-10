import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class ReceiptReviewViewModelTests: XCTestCase {
    func testShowsMismatchDifference() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "总额差 $1.00")
        XCTAssertFalse(vm.isValid)
    }

    func testConvertUnassignedLineToItemExtractsAmountAndRemovesLine() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: ["BAG FEE 0.25", "MEMBER CARD"]
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.convertUnassignedLineToItem(at: 0)

        XCTAssertEqual(vm.parsedReceipt.unassignedAmountLines, ["MEMBER CARD"])
        XCTAssertEqual(vm.parsedReceipt.items.count, 2)
        XCTAssertEqual(vm.parsedReceipt.items.last?.name, "BAG FEE")
        XCTAssertEqual(vm.parsedReceipt.items.last?.amountMinor, 25)
        XCTAssertEqual(vm.parsedReceipt.items.last?.sourceLine, "BAG FEE 0.25")
    }

    func testConvertUnassignedLineWithoutAmountKeepsLineAsNameWithZeroAmount() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: ["MEMBER CARD"]
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.convertUnassignedLineToItem(at: 0)

        XCTAssertTrue(vm.parsedReceipt.unassignedAmountLines.isEmpty)
        XCTAssertEqual(vm.parsedReceipt.items.first?.name, "MEMBER CARD")
        XCTAssertEqual(vm.parsedReceipt.items.first?.amountMinor, 0)
    }

    func testIgnoreUnassignedLineRemovesOnlyThatLine() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: ["LINE A 1.00", "LINE B 2.00"]
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.ignoreUnassignedLine(at: 0)

        XCTAssertEqual(vm.parsedReceipt.unassignedAmountLines, ["LINE B 2.00"])
        XCTAssertTrue(vm.parsedReceipt.items.isEmpty)
    }

    func testValidReceiptHasNoValidationMessage() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertNil(vm.validationMessage)
        XCTAssertTrue(vm.isValid)
    }

    func testShowsMismatchEvenWhenAnotherIssueComesFirst() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 100,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "总额差 $1.00")
        XCTAssertFalse(vm.isValid)
    }

    func testInvalidReceiptWithoutMismatchIsNotValid() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertNil(vm.validationMessage)
        XCTAssertFalse(vm.isValid)
    }

    func testShowsNegativeAmountValidationMessage() {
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
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "金额不能为负数：总额")
        XCTAssertFalse(vm.isValid)
    }

    func testShowsNegativeItemAmountValidationMessageWithItemName() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Refund", quantity: 1, amountMinor: -500, sourceLine: "Refund -5.00")],
            taxMinor: 500,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "金额不能为负数：Refund")
        XCTAssertFalse(vm.isValid)
    }

    func testShowsNonPositiveQuantityValidationMessage() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 0, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "项目数量需要大于 0：Milk")
        XCTAssertFalse(vm.isValid)
    }

    func testUpdatingItemAmountTextUpdatesParsedReceiptAndValidation() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.updateItemAmount(at: 0, text: "$6.00")

        XCTAssertEqual(vm.parsedReceipt.items[0].amountMinor, 600)
        XCTAssertNil(vm.validationMessage)
        XCTAssertTrue(vm.isValid)
    }

    func testUpdatingSummaryAmountTextsSupportsTaxTipDiscountAndTotal() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 1000, sourceLine: "Milk 10.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1000,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.updateTaxAmount(text: "0.80")
        vm.updateTipAmount(text: "1.20")
        vm.updateDiscountAmount(text: "3")
        vm.updateTotalAmount(text: "9.00")

        XCTAssertEqual(vm.parsedReceipt.taxMinor, 80)
        XCTAssertEqual(vm.parsedReceipt.tipMinor, 120)
        XCTAssertEqual(vm.parsedReceipt.discountMinor, 300)
        XCTAssertEqual(vm.parsedReceipt.totalMinor, 900)
        XCTAssertTrue(vm.isValid)
    }

    func testAddAndRemoveItemsForManualCorrection() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 700,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.addItem()
        vm.updateItemName(at: 1, text: "Bread")
        vm.updateItemAmount(at: 1, text: "2")

        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Milk", "Bread"])
        XCTAssertEqual(vm.parsedReceipt.items.map(\.amountMinor), [500, 200])
        XCTAssertTrue(vm.isValid)

        vm.removeItem(at: 0)

        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Bread"])
        XCTAssertFalse(vm.isValid)
    }

    func testExistingReceiptInitializerBuildsEditableParsedReceipt() {
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
            date: Date(timeIntervalSince1970: 1780876800),
            currency: .usd,
            payerPersonId: UUID(),
            source: .manual,
            rawTotalMinor: 1800,
            taxMinor: 100,
            tipMinor: 200,
            discountMinor: 50,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 1000, sourceLineReference: "Coffee 10.00")
        let toast = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Toast", quantity: 1, amountMinor: 550, sourceLineReference: nil)

        let vm = ReceiptReviewViewModel(receipt: receipt, items: [coffee, toast])

        XCTAssertEqual(vm.parsedReceipt.merchantName, "Cafe")
        XCTAssertEqual(vm.parsedReceipt.dateISO8601, "2026-06-08")
        XCTAssertEqual(vm.parsedReceipt.currency, .usd)
        XCTAssertEqual(vm.parsedReceipt.taxMinor, 100)
        XCTAssertEqual(vm.parsedReceipt.tipMinor, 200)
        XCTAssertEqual(vm.parsedReceipt.discountMinor, 50)
        XCTAssertEqual(vm.parsedReceipt.totalMinor, 1800)
        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Coffee", "Toast"])
        XCTAssertEqual(vm.parsedReceipt.items.map(\.amountMinor), [1000, 550])
        XCTAssertEqual(vm.parsedReceipt.items.map(\.sourceLine), ["Coffee 10.00", "Toast"])
    }
}
