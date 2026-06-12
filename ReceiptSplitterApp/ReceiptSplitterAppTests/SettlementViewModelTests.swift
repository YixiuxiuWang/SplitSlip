import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class SettlementViewModelTests: XCTestCase {
    func testCannotSettleMoreThanUnsettledAmount() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200)
        vm.amountText = "13.00"
        XCTAssertFalse(vm.canSave)
        vm.amountText = "12.00"
        XCTAssertTrue(vm.canSave)
    }

    func testZeroNegativeAndNonNumericAmountsCannotSave() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200)

        vm.amountText = "0"
        XCTAssertFalse(vm.canSave)

        vm.amountText = "-1.00"
        XCTAssertFalse(vm.canSave)

        vm.amountText = "abc"
        XCTAssertFalse(vm.canSave)
    }

    func testAmountMinorParsesValidDecimal() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200)

        vm.amountText = "10.25"

        XCTAssertEqual(vm.amountMinor, 1025)
    }

    func testOverflowingAmountCannotSave() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200)

        vm.amountText = "\(Int.max).00"

        XCTAssertEqual(vm.amountMinor, 0)
        XCTAssertFalse(vm.canSave)
    }

    func testNegativeBalanceUsesAbsoluteSettlementLimit() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: -1200)

        XCTAssertEqual(vm.amountText, "12.00")
        XCTAssertEqual(vm.maxAmountMinor, 1200)
        XCTAssertTrue(vm.canSave)

        vm.amountText = "12.01"
        XCTAssertFalse(vm.canSave)
    }

    func testSaveCallsHandlerWithParsedAmountWhenValid() {
        var savedAmountMinor: Int?
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200) { amountMinor in
            savedAmountMinor = amountMinor
        }

        vm.amountText = "7.50"

        XCTAssertTrue(vm.save())
        XCTAssertEqual(savedAmountMinor, 750)
    }

    func testSaveDoesNotCallHandlerWhenInvalid() {
        var didSave = false
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200) { _ in
            didSave = true
        }

        vm.amountText = "12.01"

        XCTAssertFalse(vm.save())
        XCTAssertFalse(didSave)
    }

    func testQuickAmountsAndPartialSettlementState() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1201)

        XCTAssertTrue(vm.isFullSettlement, "默认预填全额")
        XCTAssertEqual(vm.remainingAfterSaveMinor, 0)

        vm.applyHalfAmount()
        XCTAssertEqual(vm.amountMinor, 600, "奇数分按向下取整折半")
        XCTAssertFalse(vm.isFullSettlement)
        XCTAssertEqual(vm.remainingAfterSaveMinor, 601)
        XCTAssertTrue(vm.canSave)

        vm.applyFullAmount()
        XCTAssertEqual(vm.amountMinor, 1201)
        XCTAssertTrue(vm.isFullSettlement)

        vm.amountText = "13.00"
        XCTAssertTrue(vm.exceedsMaxAmount)
        XCTAssertFalse(vm.canSave)
    }

    func testHalfAmountOfTinyBalanceStaysAtLeastOneCent() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1)

        vm.applyHalfAmount()

        XCTAssertEqual(vm.amountMinor, 1)
        XCTAssertTrue(vm.canSave)
    }
}
