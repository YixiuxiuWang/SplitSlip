import ReceiptSplitterCore
import XCTest
@testable import ReceiptSplitterApp

final class ReceiptSplitterAppTests: XCTestCase {
    #if DEBUG && targetEnvironment(simulator)
    @MainActor func testFixtureExportsAreIsolated() {
        let path = SettingsView.exportDirectory(for: .ledger)
        XCTAssertNotEqual(path, SettingsView.exportDirectory(for: nil))
        XCTAssertEqual(path.deletingLastPathComponent().path, FishUIFixture.directory.path)
    }
    #endif

    func testReceiptSplitterCorePackageIsLinked() {
        XCTAssertEqual(ReceiptSplitterCore.version, "0.1.0")
    }

    func testManualEntryAddsItemsAndBuildsParsedReceiptForReview() throws {
        let vm = ManualReceiptEntryViewModel()
        vm.merchantName = "  早市  "
        vm.currency = .rmb
        vm.totalText = "12.50"
        vm.itemName = "  包子  "
        vm.itemAmountText = "7.50"

        XCTAssertTrue(vm.addItem())

        vm.itemName = "豆浆"
        vm.itemAmountText = "5"

        XCTAssertTrue(vm.addItem())

        let receipt = try XCTUnwrap(vm.makeParsedReceipt())
        XCTAssertEqual(receipt.merchantName, "早市")
        XCTAssertEqual(receipt.currency, .rmb)
        XCTAssertEqual(receipt.totalMinor, 1250)
        XCTAssertEqual(receipt.items.map(\.name), ["包子", "豆浆"])
        XCTAssertEqual(receipt.items.map(\.amountMinor), [750, 500])
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testManualEntryUsesTheLocalCalendarDay() throws {
        let vm = ManualReceiptEntryViewModel(currency: .usd)
        vm.totalText = "3"
        vm.itemName = "Bread"
        vm.itemAmountText = "3"
        XCTAssertTrue(vm.addItem())
        var local = Calendar(identifier: .gregorian)
        for zone in ["America/Los_Angeles", "Pacific/Kiritimati", "Asia/Shanghai", "UTC"] {
            local.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            for month in [1, 7, 12] {
                for hour in [0, 9, 16, 23] {
                    let day = month == 12 ? 31 : 1
                    let parts = DateComponents(year: 2026, month: month, day: day, hour: hour, minute: 30)
                    let date = try XCTUnwrap(local.date(from: parts))
                    let parsed = try XCTUnwrap(vm.makeParsedReceipt(date: date, timeZone: local.timeZone))
                    XCTAssertEqual(parsed.dateISO8601, String(format: "2026-%02d-%02d", month, day), "\(zone) \(hour)")
                }
            }
        }
    }

    func testManualEntryRejectsInvalidItemAndTotalAmounts() {
        let vm = ManualReceiptEntryViewModel()
        vm.itemName = "咖啡"
        vm.itemAmountText = "abc"

        XCTAssertFalse(vm.addItem())
        XCTAssertEqual(vm.errorMessage, "请输入有效金额")

        vm.totalText = "abc"
        XCTAssertNil(vm.makeParsedReceipt())
        XCTAssertEqual(vm.errorMessage, "请输入有效总额")
    }

    func testManualEntryInitialCurrencyUsesInjectedDefaultCurrency() {
        let vm = ManualReceiptEntryViewModel(currency: .rmb)

        XCTAssertEqual(vm.currency, .rmb)
    }
}
