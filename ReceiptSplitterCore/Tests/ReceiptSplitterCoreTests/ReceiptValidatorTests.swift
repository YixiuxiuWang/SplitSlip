import XCTest
@testable import ReceiptSplitterCore

final class ReceiptValidatorTests: XCTestCase {
    func testValidReceiptTotalPasses() {
        let result = ReceiptValidator.validateTotal(
            itemTotalMinor: 1000,
            taxMinor: 80,
            tipMinor: 120,
            discountMinor: 100,
            rawTotalMinor: 1100
        )
        XCTAssertEqual(result, .valid)
    }

    func testMismatchReportsDifference() {
        let result = ReceiptValidator.validateTotal(
            itemTotalMinor: 1000,
            taxMinor: 80,
            tipMinor: 0,
            discountMinor: 0,
            rawTotalMinor: 1100
        )
        XCTAssertEqual(result, .mismatch(expectedMinor: 1080, actualMinor: 1100, differenceMinor: 20))
    }
}
