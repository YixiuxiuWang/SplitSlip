import XCTest
@testable import ReceiptSplitterCore

final class MoneyTests: XCTestCase {
    func testMoneyRejectsCurrencyMismatchOnAddition() {
        let usd = Money(minorUnits: 100, currency: .usd)
        let rmb = Money(minorUnits: 100, currency: .rmb)
        XCTAssertThrowsError(try usd.adding(rmb))
    }

    func testMoneyFormatsUSDAndRMB() {
        XCTAssertEqual(Money(minorUnits: 12345, currency: .usd).displayString, "$123.45")
        XCTAssertEqual(Money(minorUnits: 12345, currency: .rmb).displayString, "¥123.45")
    }

    func testMoneyFormatsLargeAmountsExactly() {
        XCTAssertEqual(Money(minorUnits: 9_007_199_254_740_993, currency: .usd).displayString, "$90071992547409.93")
    }
}
