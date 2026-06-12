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

    func testDenseLongReceiptRowsStaySeparateWithAdaptiveTolerance() {
        // 长票一张照片 50+ 行，行距 ~0.012 与固定容差 0.02 同量级；
        // 自适应容差按字高缩小，相邻打印行不能被并成一行
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.500, width: 0.5, height: 0.010),
            OCRLine(text: "5.49", x: 0.8, y: 0.499, width: 0.1, height: 0.010),
            OCRLine(text: "9900000000 CA REDEMP VA", x: 0.05, y: 0.488, width: 0.5, height: 0.010),
            OCRLine(text: "0.60", x: 0.8, y: 0.487, width: 0.1, height: 0.010),
            OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.476, width: 0.5, height: 0.010),
            OCRLine(text: "5.49", x: 0.8, y: 0.475, width: 0.1, height: 0.010)
        ])

        XCTAssertEqual(rows, [
            "931484 KS WATER GAL 5.49",
            "9900000000 CA REDEMP VA 0.60",
            "931484 KS WATER GAL 5.49"
        ])
    }

    func testTiltedRowSegmentsWithPartialOverlapStillMerge() {
        // 纸面卷曲：同一打印行的名字和价格盒子上下错位约半个行高，
        // 但竖直区间仍有过半重叠，应判为同一行
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "E 521456 KS D-GRN TEA", x: 0.05, y: 0.500, width: 0.5, height: 0.010),
            OCRLine(text: "10.79", x: 0.8, y: 0.495, width: 0.1, height: 0.010),
            OCRLine(text: "6600000000 CA REDEMP VA", x: 0.05, y: 0.488, width: 0.5, height: 0.010),
            OCRLine(text: "1.75", x: 0.8, y: 0.484, width: 0.1, height: 0.010)
        ])

        XCTAssertEqual(rows, [
            "E 521456 KS D-GRN TEA 10.79",
            "6600000000 CA REDEMP VA 1.75"
        ])
    }

    func testStitchesOrphanAmountRowIntoNeighborMissingPrice() {
        // 倾斜太大时价格整行掉出：纯金额行应缝合回相邻缺价格的文字行
        let stitched = OCRRowComposer.stitchingOrphanAmounts(into: [
            "E 521456 KS D-GRN TEA",
            "10.79",
            "6600000000 CA REDEMP VA 1.75"
        ])
        XCTAssertEqual(stitched, [
            "E 521456 KS D-GRN TEA 10.79",
            "6600000000 CA REDEMP VA 1.75"
        ])

        let stitchedForward = OCRRowComposer.stitchingOrphanAmounts(into: [
            "931484 KS WATER GAL 5.49",
            "0.60",
            "9900000000 CA REDEMP VA"
        ])
        XCTAssertEqual(stitchedForward, [
            "931484 KS WATER GAL 5.49",
            "9900000000 CA REDEMP VA 0.60"
        ], "上一行已有价格时缝合到下一行")

        let untouched = OCRRowComposer.stitchingOrphanAmounts(into: [
            "SUBTOTAL 152.90",
            "152.90"
        ])
        XCTAssertEqual(untouched, ["SUBTOTAL 152.90", "152.90"], "两侧都不缺价格时保持原样")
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
