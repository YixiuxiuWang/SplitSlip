import XCTest
@testable import ReceiptSplitterCore

final class OCRRowComposerTests: XCTestCase {
    func testMergesSameRowSegmentsIntoOneLineInReadingOrder() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "E 9900000000 CA REDEMP VA", x: 0.05, y: 0.805, width: 0.5, height: 0.03),
            OCRLine(text: "0.60", x: 0.8, y: 0.8, width: 0.1, height: 0.03),
            OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.755, width: 0.5, height: 0.03),
            OCRLine(text: "5.49", x: 0.8, y: 0.75, width: 0.1, height: 0.03)
        ])

        XCTAssertEqual(rows, [
            "E 9900000000 CA REDEMP VA 0.60",
            "931484 KS WATER GAL 5.49"
        ])
    }

    func testKeepsSingleSegmentRowsAsIs() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "SUBTOTAL 152.90", x: 0.1, y: 0.4, width: 0.7, height: 0.03),
            OCRLine(text: "**** TOTAL 152.90", x: 0.1, y: 0.35, width: 0.7, height: 0.03)
        ])

        XCTAssertEqual(rows, ["SUBTOTAL 152.90", "**** TOTAL 152.90"])
    }

    func testDropsEmptySegmentsAndEmptyRows() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "  ", x: 0.05, y: 0.805, width: 0.1, height: 0.03),
            OCRLine(text: "MILK", x: 0.2, y: 0.8, width: 0.2, height: 0.03),
            OCRLine(text: "5.00", x: 0.8, y: 0.8, width: 0.1, height: 0.03),
            OCRLine(text: "   ", x: 0.1, y: 0.5, width: 0.1, height: 0.03)
        ])

        XCTAssertEqual(rows, ["MILK 5.00"])
    }

    func testDistinctRowsBeyondToleranceStaySeparate() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "BLUEBERRIES", x: 0.05, y: 0.8, width: 0.4, height: 0.03),
            OCRLine(text: "7.89", x: 0.8, y: 0.79, width: 0.1, height: 0.03),
            OCRLine(text: "BLUEBERRIES", x: 0.05, y: 0.76, width: 0.4, height: 0.03),
            OCRLine(text: "7.89", x: 0.8, y: 0.75, width: 0.1, height: 0.03)
        ])

        XCTAssertEqual(rows, ["BLUEBERRIES 7.89", "BLUEBERRIES 7.89"], "重复商品行必须保持为两行，不能被合并")
    }
}
