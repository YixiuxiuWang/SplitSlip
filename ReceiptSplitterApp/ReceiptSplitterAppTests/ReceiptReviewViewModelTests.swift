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
}
