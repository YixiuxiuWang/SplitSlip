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

final class OCRRecognitionScalePlannerTests: XCTestCase {
    func testAdaptiveActivationBoundaryIsStrictlyBelowOneThousandPixels() throws {
        let boundary = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_000, sourceHeight: 3_000)
        XCTAssertFalse(boundary.isAdaptive)
        XCTAssertEqual(boundary.primary.targetSize, OCRPixelSize(width: 1_000, height: 3_000))
        XCTAssertFalse(boundary.primary.shouldResample)

        let nearBoundary = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_000, sourceHeight: 2_990)
        XCTAssertFalse(nearBoundary.isAdaptive)
        XCTAssertFalse(nearBoundary.primary.shouldResample)
        XCTAssertEqual(nearBoundary.primary.targetSize, OCRPixelSize(width: 1_000, height: 2_990))

        let belowBoundary = try OCRRecognitionScalePlanner.plan(sourceWidth: 999, sourceHeight: 3_000)
        XCTAssertTrue(belowBoundary.isAdaptive)
        XCTAssertEqual(belowBoundary.primary.targetSize.shortEdge, 1_200)
    }

    func testGreatWallUsesAdaptiveShortEdgesAndInwardRounding() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        XCTAssertTrue(plan.isAdaptive)
        XCTAssertEqual(plan.decisions.map(\.minimumShortEdge), [1_200, 1_000, 1_400])
        XCTAssertEqual(try decision(.primary, in: plan).targetSize, OCRPixelSize(width: 1_200, height: 5_596))
        XCTAssertEqual(try decision(.repairLow, in: plan).targetSize, OCRPixelSize(width: 1_000, height: 4_663))
        XCTAssertEqual(try decision(.repairHigh, in: plan).targetSize, OCRPixelSize(width: 1_309, height: 6_108))
    }

    func testEveryAdaptiveTargetStaysAtOrBelowEightMillionPixels() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        for decision in plan.decisions {
            XCTAssertLessThanOrEqual(decision.targetSize.pixelCount, 8_000_000, "\(decision.role) exceeded the hard cap")
        }
        let high = try decision(.repairHigh, in: plan)
        XCTAssertTrue(high.wasPixelCapped)
        XCTAssertEqual(high.targetSize.pixelCount, 7_995_372)
        XCTAssertFalse(high.meetsMinimumShortEdge)
    }

    func testCostcoKeepsLegacyFixedLongEdgeRasterDimensions() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_841, sourceHeight: 5_452)
        XCTAssertFalse(plan.isAdaptive)
        XCTAssertEqual(try decision(.primary, in: plan).targetSize, OCRPixelSize(width: 1_014, height: 3_000))
        XCTAssertEqual(try decision(.repairLow, in: plan).targetSize, OCRPixelSize(width: 845, height: 2_500))
        XCTAssertEqual(try decision(.repairHigh, in: plan).targetSize, OCRPixelSize(width: 1_182, height: 3_500))
        XCTAssertFalse(plan.decisions.contains { $0.wasPixelCapped })
    }

    func testRotatedSourceProducesRotatedTargets() throws {
        let portrait = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        let landscape = try OCRRecognitionScalePlanner.plan(sourceWidth: 6_385, sourceHeight: 1_369)
        for role in [OCRRecognitionScaleRole.primary, .repairLow, .repairHigh] {
            let portraitSize = try decision(role, in: portrait).targetSize
            let landscapeSize = try decision(role, in: landscape).targetSize
            XCTAssertEqual(landscapeSize.width, portraitSize.height)
            XCTAssertEqual(landscapeSize.height, portraitSize.width)
        }
    }

    func testPixelCapCannotBeBypassedByTwoPercentTolerance() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 999, sourceHeight: 8_100)
        let primary = plan.primary
        XCTAssertTrue(plan.isAdaptive)
        XCTAssertTrue(primary.wasPixelCapped)
        XCTAssertTrue(primary.shouldResample)
        XCTAssertNotEqual(primary.targetSize, plan.sourceSize)
        XCTAssertLessThanOrEqual(primary.targetSize.pixelCount, 8_000_000)
    }

    func testUncappedScaleWithinTwoPercentKeepsOriginalPixels() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 990, sourceHeight: 3_000)
        let low = try decision(.repairLow, in: plan)
        XCTAssertTrue(plan.isAdaptive)
        XCTAssertFalse(low.wasPixelCapped)
        XCTAssertFalse(low.shouldResample)
        XCTAssertEqual(low.targetSize, plan.sourceSize)
    }

    func testDuplicateCappedDimensionsAreRecognizedOnlyOnce() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_000, sourceHeight: 20_000)
        let repeated = OCRPixelSize(width: 632, height: 12_649)
        XCTAssertEqual(plan.decisions.map(\.targetSize), [repeated, repeated, repeated])
        XCTAssertEqual(plan.uniqueTargets.count, 1)
        XCTAssertEqual(plan.uniqueTargets.map(\.role), [.primary])
        XCTAssertTrue(plan.alternates.isEmpty)
    }

    func testDiagnosticNoteReportsTargetAdaptiveCapAndShortfall() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        let note = plan.diagnosticNote
        XCTAssertTrue(note.contains("primary=1200×5596"), note)
        XCTAssertTrue(note.contains("自适应=是"), note)
        XCTAssertTrue(note.contains("8MP上限=repair-high"), note)
        XCTAssertTrue(note.contains("唯一尺度=3/3"), note)
        XCTAssertTrue(note.contains("未达最低短边=repair-high"), note)
    }

    func testInvalidSourceDimensionsFailDeterministically() throws {
        XCTAssertThrowsError(try OCRRecognitionScalePlanner.plan(sourceWidth: 0, sourceHeight: 6_385)) { error in
            XCTAssertEqual(error as? OCRRecognitionScalePlanningError, .invalidSourceSize(width: 0, height: 6_385))
        }

        let extremeAspect = try OCRRecognitionScalePlanner.plan(sourceWidth: 1, sourceHeight: Int.max)
        XCTAssertTrue(extremeAspect.isAdaptive)
        for decision in extremeAspect.decisions {
            XCTAssertGreaterThan(decision.targetSize.width, 0)
            XCTAssertGreaterThan(decision.targetSize.height, 0)
            XCTAssertLessThanOrEqual(decision.targetSize.pixelCount, 8_000_000)
        }

        XCTAssertThrowsError(try OCRRecognitionScalePlanner.plan(sourceWidth: 3_100_000_000, sourceHeight: 10_000_000_000)) { error in
            XCTAssertEqual(
                error as? OCRRecognitionScalePlanningError,
                .invalidSourceSize(width: 3_100_000_000, height: 10_000_000_000)
            )
        }
    }

    fileprivate func decision(_ role: OCRRecognitionScaleRole, in plan: OCRRecognitionScalePlan) throws -> OCRRecognitionScaleDecision {
        try XCTUnwrap(plan.decisions.first { $0.role == role })
    }
}
