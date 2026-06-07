import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class OCRLayoutSortingTests: XCTestCase {
    func testLinesSortTopToBottomThenLeftToRight() {
        let lines = [
            OCRLine(text: "TOTAL 9.99", x: 0.7, y: 0.9, width: 0.2, height: 0.04),
            OCRLine(text: "MILK", x: 0.1, y: 0.8, width: 0.2, height: 0.04),
            OCRLine(text: "5.00", x: 0.8, y: 0.8, width: 0.1, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["TOTAL 9.99", "MILK", "5.00"])
    }
}
