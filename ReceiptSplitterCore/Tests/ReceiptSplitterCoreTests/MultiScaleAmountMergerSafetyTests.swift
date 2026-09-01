import XCTest
@testable import ReceiptSplitterCore

/// Executable guards for the four safety rules documented in
/// `docs/A-preprocessing-experiments.md`.
final class MultiScaleAmountMergerSafetyTests: XCTestCase {
    private func amount(
        _ text: String,
        x: Double = 0.604,
        y: Double = 0.500,
        slope: Double = 0
    ) -> OCRLine {
        OCRLine(
            text: text,
            x: x,
            y: y,
            width: 0.0496,
            height: 0.018,
            slope: slope
        )
    }

    // MARK: - 1. A canonical base amount is authoritative

    func testCanonicalBaseSurvivesUnanimousWrongAlternateConsensusVerbatim() {
        let base = amount("$123,45", x: 0.612, y: 0.417, slope: -0.031)
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [base],
            alternates: [
                [amount("999.99", y: 0.417)],
                [amount("$999,99", x: 0.618, y: 0.420)],
                [amount("999.99", x: 0.621, y: 0.423)]
            ]
        )

        XCTAssertEqual(result, [base])
    }

    func testCanonicalBaseShapeBoundariesRemainByteForByteUnchanged() {
        let canonicalTexts = ["0.00", "999.99", "$7,05", " 12.34\n"]

        for (index, text) in canonicalTexts.enumerated() {
            let base = amount(text, x: 0.61, y: 0.400 + Double(index) * 0.02, slope: 0.017)
            let result = MultiScaleAmountMerger.repairingAmountTokens(
                base: [base],
                alternates: [
                    [amount("8.88", y: base.y)],
                    [amount("8.88", y: base.y)]
                ]
            )

            XCTAssertEqual(result, [base], "canonical base token: \(text.debugDescription)")
        }
    }

    // MARK: - 2. Any semantic disagreement is a conflict

    func testMinorityConflictDefeatsMajorityWhenRepairingMalformedBase() {
        let base = amount("59")
        let alternates = [
            [amount("3.59", y: 0.497)],
            [amount("$3,59", y: 0.499)],
            [amount("3.59", y: 0.501)],
            [amount("8.59", y: 0.503)]
        ]

        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [base],
            alternates: alternates
        )

        XCTAssertEqual(result, [base])
    }

    func testMinorityConflictDefeatsMajorityWhenBaseCellIsMissing() {
        let product = OCRLine(
            text: "SPINACH",
            x: 0.20,
            y: 0.500,
            width: 0.084,
            height: 0.020
        )
        let alternates = [
            [amount("1.29", y: 0.497)],
            [amount("$1,29", y: 0.499)],
            [amount("1.29", y: 0.501)],
            [amount("7.29", y: 0.503)]
        ]

        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [product],
            alternates: alternates
        )

        XCTAssertEqual(result, [product])
    }

    // MARK: - 3. A missing cell requires two independent scales

    func testEmptyScalesAndDuplicateTokensFromOneScaleDoNotCreateQuorum() {
        let product = OCRLine(
            text: "BEEF BANANA SHANK",
            x: 0.20,
            y: 0.500,
            width: 0.30,
            height: 0.020
        )

        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [product],
            alternates: [
                [],
                [amount("$16.01"), amount("16,01", y: 0.501)],
                []
            ]
        )

        XCTAssertEqual(result, [product])
    }

    func testExactlyTwoScalesAgreeingInsideRowToleranceInsertOnce() {
        let product = OCRLine(
            text: "SPINACH",
            x: 0.20,
            y: 0.504,
            width: 0.084,
            height: 0.020
        )
        let firstVote = amount("$1,29", x: 0.611, y: 0.500, slope: 0.024)

        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [product],
            alternates: [
                [firstVote],
                [amount("1.29", y: 0.507_999)]
            ]
        )

        XCTAssertEqual(result, [product, firstVote])
    }

    // MARK: - 4. Only x > 0.5 belongs to the amount column

    func testAmountColumnBoundaryIsStrictAndNextRepresentableXIsIncluded() {
        let boundaryX = 0.5
        let amountColumnX = boundaryX.nextUp
        let boundaryBase = amount("59", x: boundaryX)

        let boundaryBaseResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: [boundaryBase],
            alternates: [[amount("3.59", x: amountColumnX)]]
        )
        let boundaryAlternateResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: [],
            alternates: [
                [amount("3.59", x: boundaryX)],
                [amount("3.59", x: boundaryX)]
            ]
        )
        let amountColumnResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("59", x: amountColumnX)],
            alternates: [[amount("3.59", x: amountColumnX)]]
        )

        XCTAssertEqual(boundaryBaseResult, [boundaryBase])
        XCTAssertTrue(boundaryAlternateResult.isEmpty)
        XCTAssertEqual(amountColumnResult.map(\.text), ["3.59"])
    }

    func testLeftColumnNumberStaysVerbatimWhileRightColumnAmountIsInserted() {
        let weightSubline = amount("0.64", x: 0.26, y: 0.504, slope: -0.019)
        let firstPriceVote = amount("$1,91", x: 0.614, y: 0.504, slope: 0.022)

        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [weightSubline],
            alternates: [
                [firstPriceVote],
                [amount("1.91", x: 0.608, y: 0.506)]
            ]
        )

        XCTAssertEqual(result, [weightSubline, firstPriceVote])
    }
}
