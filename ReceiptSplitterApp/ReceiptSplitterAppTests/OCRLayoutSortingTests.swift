import XCTest
@testable import ReceiptSplitterApp
import ImageIO
import ReceiptSplitterCore
import UIKit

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

    func testSameVisualRowWithinToleranceSortsLeftToRight() {
        let lines = [
            OCRLine(text: "right", x: 0.7, y: 0.801, width: 0.2, height: 0.04),
            OCRLine(text: "left", x: 0.1, y: 0.819, width: 0.2, height: 0.04),
            OCRLine(text: "middle", x: 0.4, y: 0.81, width: 0.2, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["left", "middle", "right"])
    }

    func testExactCoordinateTiesPreserveOriginalOrder() {
        let lines = [
            OCRLine(text: "first", x: 0.4, y: 0.6, width: 0.2, height: 0.04),
            OCRLine(text: "second", x: 0.4, y: 0.6, width: 0.2, height: 0.04),
            OCRLine(text: "third", x: 0.4, y: 0.6, width: 0.2, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["first", "second", "third"])
    }

    func testStaggeredRowsAroundToleranceSortDeterministicallyTopToBottomByRow() {
        let lines = [
            OCRLine(text: "bottom", x: 0.1, y: 0.87, width: 0.2, height: 0.04),
            OCRLine(text: "top-right", x: 0.8, y: 0.9, width: 0.2, height: 0.04),
            OCRLine(text: "top-left", x: 0.5, y: 0.885, width: 0.2, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["top-left", "top-right", "bottom"])
    }

    func testImageOrientationMapsToCGImagePropertyOrientation() {
        XCTAssertEqual(UIImage.Orientation.up.cgImagePropertyOrientation, .up)
        XCTAssertEqual(UIImage.Orientation.upMirrored.cgImagePropertyOrientation, .upMirrored)
        XCTAssertEqual(UIImage.Orientation.down.cgImagePropertyOrientation, .down)
        XCTAssertEqual(UIImage.Orientation.downMirrored.cgImagePropertyOrientation, .downMirrored)
        XCTAssertEqual(UIImage.Orientation.left.cgImagePropertyOrientation, .left)
        XCTAssertEqual(UIImage.Orientation.leftMirrored.cgImagePropertyOrientation, .leftMirrored)
        XCTAssertEqual(UIImage.Orientation.right.cgImagePropertyOrientation, .right)
        XCTAssertEqual(UIImage.Orientation.rightMirrored.cgImagePropertyOrientation, .rightMirrored)
    }
}
