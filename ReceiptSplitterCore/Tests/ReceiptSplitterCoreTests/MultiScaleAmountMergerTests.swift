import XCTest
@testable import ReceiptSplitterCore

/// 多尺度合并的行为约束。夹具沿用 Hawaii 淡墨票真机 dump 里的实际畸形，
/// 并覆盖超长票里货币符号、重复尺度票数和临近行歧义等安全边界。
final class MultiScaleAmountMergerTests: XCTestCase {
    private func amount(_ text: String, y: Double, x: Double = 0.604, slope: Double = 0) -> OCRLine {
        OCRLine(text: text, x: x, y: y, width: 0.0496, height: 0.018, slope: slope)
    }

    func testRepairsMalformedAmountFromAnotherScale() {
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("59", y: 0.576)],
            alternates: [[amount("3.59", y: 0.576)]]
        )
        let nearestRowResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("59", y: 0.507)],
            alternates: [[amount("1.00", y: 0.500), amount("2.00", y: 0.510)]]
        )

        XCTAssertEqual(result.map(\.text), ["3.59"])
        XCTAssertEqual(nearestRowResult.map(\.text), ["2.00"])
    }

    func testRepairsGlyphConfusionFromAnotherScale() {
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("E,99", y: 0.592)],
            alternates: [[amount("6.99", y: 0.592)]]
        )

        XCTAssertEqual(result.map(\.text), ["6.99"])
    }

    func testWellFormedBaseAmountIsNeverOverwritten() {
        let base = [amount("3.99", y: 0.576)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("8.99", y: 0.576)]]
        )

        XCTAssertEqual(result, base)
    }

    func testConflictingScalesLeaveBaseUntouched() {
        let base = [amount("59", y: 0.576)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("3.59", y: 0.576)], [amount("8.59", y: 0.576)]]
        )
        let ambiguousBase = [amount("59", y: 0.500), amount("E,99", y: 0.500, x: 0.65)]
        let ambiguousResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: ambiguousBase,
            alternates: [[amount("3.59", y: 0.500)]]
        )
        let nearConflictBase = [amount("59", y: 0.500)]
        let nearConflictAlternates = [
            [amount("3.59", y: 0.500), amount("8.59", y: 0.504)],
            [amount("3.59", y: 0.500), amount("8.59", y: 0.504)]
        ]
        let nearConflictResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: nearConflictBase,
            alternates: nearConflictAlternates
        )
        let nearConflictInsertion = MultiScaleAmountMerger.repairingAmountTokens(
            base: [],
            alternates: nearConflictAlternates
        )

        XCTAssertEqual(result, base)
        XCTAssertEqual(ambiguousResult, ambiguousBase)
        XCTAssertEqual(nearConflictResult, nearConflictBase)
        XCTAssertTrue(nearConflictInsertion.isEmpty)
    }

    func testInsertsMissingAmountOnlyWithQuorum() {
        let base = [OCRLine(text: "SPINACH", x: 0.20, y: 0.483, width: 0.084, height: 0.020)]
        let oneScale = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("1.29", y: 0.483)]]
        )
        let twoScales = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("1.29", y: 0.483)], [amount("1.29", y: 0.483)]]
        )
        let forwardAlternates = [
            [amount("1.00", y: 0.507), amount("2.00", y: 0.521)],
            [amount("1.00", y: 0.500), amount("2.00", y: 0.514)]
        ]
        let forwardResult = MultiScaleAmountMerger.repairingAmountTokens(base: [], alternates: forwardAlternates)
        let reversedResult = MultiScaleAmountMerger.repairingAmountTokens(base: [], alternates: forwardAlternates.reversed())
        let noiseBase = [
            OCRLine(text: "APPLE", x: 0.20, y: 0.483, width: 0.084, height: 0.020),
            amount("XX", y: 0.483)
        ]
        let noiseResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: noiseBase,
            alternates: [[amount("1.29", y: 0.483)], [amount("1.29", y: 0.483)]]
        )
        let overlapResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("9.99", y: 0.507)],
            alternates: [
                [amount("1.00", y: 0.500), amount("2.00", y: 0.510)],
                [amount("1.00", y: 0.500), amount("2.00", y: 0.510)]
            ]
        )

        XCTAssertEqual(oneScale.count, 1)
        XCTAssertEqual(twoScales.count, 2)
        XCTAssertEqual(twoScales.last?.text, "1.29")
        XCTAssertEqual(forwardResult.count, 2)
        XCTAssertEqual(Set(forwardResult.map(\.text)), Set(["1.00", "2.00"]))
        XCTAssertEqual(reversedResult.count, 2)
        XCTAssertEqual(Set(reversedResult.map(\.text)), Set(["1.00", "2.00"]))
        XCTAssertEqual(noiseResult.count, 3)
        XCTAssertEqual(Array(noiseResult.prefix(2)), noiseBase)
        XCTAssertEqual(noiseResult.last?.text, "1.29")
        XCTAssertEqual(overlapResult.count, 2)
        XCTAssertEqual(Set(overlapResult.map(\.text)), Set(["9.99", "1.00"]))
    }

    func testDuplicateTokensFromOneAlternateScaleDoNotCreateQuorum() {
        let base = [OCRLine(text: "BEEF BANANA SHANK", x: 0.20, y: 0.483, width: 0.30, height: 0.020)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("$16.01", y: 0.483), amount("16,01", y: 0.484)]]
        )
        let duplicateAcrossScales = MultiScaleAmountMerger.repairingAmountTokens(
            base: [],
            alternates: [
                [amount("1.00", y: 0.500), amount("1.00", y: 0.504)],
                [amount("1.00", y: 0.501), amount("1.00", y: 0.505)]
            ]
        )
        let orderedAlternates = [
            [amount("1.00", y: 0.500), amount("1.00", y: 0.507), amount("1.00", y: 0.514)],
            [amount("1.00", y: 0.500), amount("1.00", y: 0.514)]
        ]
        let orderedResult = MultiScaleAmountMerger.repairingAmountTokens(base: [], alternates: orderedAlternates)
        let reorderedResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: [],
            alternates: [
                [amount("1.00", y: 0.507), amount("1.00", y: 0.500), amount("1.00", y: 0.514)],
                [amount("1.00", y: 0.500), amount("1.00", y: 0.514)]
            ]
        )

        XCTAssertEqual(result, base)
        XCTAssertEqual(duplicateAcrossScales.count, 1)
        XCTAssertEqual(duplicateAcrossScales, [amount("1.00", y: 0.500)])
        XCTAssertEqual(orderedResult.count, 2)
        XCTAssertEqual(orderedResult.map(\.text), ["1.00", "1.00"])
        XCTAssertEqual(orderedResult.map(\.y), [0.500, 0.514])
        XCTAssertEqual(reorderedResult.count, 2)
        XCTAssertEqual(reorderedResult.map(\.text), ["1.00", "1.00"])
    }

    func testTokensOutsideAmountColumnAreIgnored() {
        let base = [amount("0.64", y: 0.504, x: 0.26)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("9.99", y: 0.504, x: 0.26)]]
        )

        XCTAssertEqual(result, base)
    }

    func testNoAlternatesIsANoOp() {
        let base = [amount("59", y: 0.576)]

        XCTAssertEqual(
            MultiScaleAmountMerger.repairingAmountTokens(base: base, alternates: []),
            base
        )
    }

    func testCurrencyAndDecimalSeparatorVariantsShareSemanticValue() {
        XCTAssertEqual(MultiScaleAmountMerger.canonicalAmount("16.01"), "16.01")
        XCTAssertEqual(MultiScaleAmountMerger.canonicalAmount("16,01"), "16.01")
        XCTAssertEqual(MultiScaleAmountMerger.canonicalAmount("$16.01"), "16.01")
        XCTAssertEqual(MultiScaleAmountMerger.canonicalAmount("$16,01"), "16.01")
        XCTAssertNil(MultiScaleAmountMerger.canonicalAmount("59"))
        XCTAssertNil(MultiScaleAmountMerger.canonicalAmount("16.1"))
        XCTAssertNil(MultiScaleAmountMerger.canonicalAmount("E,99"))
    }

    func testCurrencyRepairPreservesBaseStyleGeometryAndSlope() {
        let base = [amount("$16.1", y: 0.417, x: 0.612, slope: -0.031)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("$16.01", y: 0.417)], [amount("16,01", y: 0.417)]]
        )
        let expected = [amount("$16.01", y: 0.417, x: 0.612, slope: -0.031)]
        let longBase = [amount("$123.4O", y: 0.430, x: 0.612, slope: -0.031)]
        let longResult = MultiScaleAmountMerger.repairingAmountTokens(
            base: longBase,
            alternates: [[amount("$123.40", y: 0.430)]]
        )
        let longExpected = [amount("$123.40", y: 0.430, x: 0.612, slope: -0.031)]

        XCTAssertEqual(result, expected)
        XCTAssertEqual(longResult, longExpected)
    }

    func testMixedStyleQuorumInsertionPreservesFirstSampleVerbatim() {
        let base = [OCRLine(text: "BEEF BANANA SHANK", x: 0.20, y: 0.483, width: 0.30, height: 0.020)]
        let firstSample = amount("$16,01", y: 0.483, x: 0.611, slope: 0.024)
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[firstSample], [amount("16.01", y: 0.480)]]
        )

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.last, firstSample)
    }

    func testWellFormedCurrencyBaseAmountIsNeverOverwritten() {
        let base = [amount("$8.05", y: 0.630, slope: -0.018)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("$0.05", y: 0.630)]]
        )

        XCTAssertEqual(result, base)
    }

    func testConflictingCurrencyStylesLeaveMalformedBaseUntouched() {
        let base = [amount("$16.1", y: 0.417)]
        let result = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("$16.01", y: 0.417)], [amount("18,01", y: 0.417)]]
        )

        XCTAssertEqual(result, base)
    }

    func testHawaiiReceiptRepairedEndToEnd() {
        let base = [
            amount("3.99", y: 0.630), amount("2.99", y: 0.611),
            amount("E,99", y: 0.592), amount("59", y: 0.576),
            amount("2.99", y: 0.555), amount("3.59", y: 0.536),
            amount("0.38", y: 0.518), amount("1.29", y: 0.480),
            amount("0,49", y: 0.461)
        ]
        let alternate = [
            amount("3.99", y: 0.630), amount("2.99", y: 0.611),
            amount("6.99", y: 0.592), amount("3.59", y: 0.576),
            amount("2.99", y: 0.555), amount("3.59", y: 0.536),
            amount("0.38", y: 0.518), amount("1.29", y: 0.480),
            amount("0.49", y: 0.461)
        ]
        let result = MultiScaleAmountMerger.repairingAmountTokens(base: base, alternates: [alternate])
        let total = result.compactMap { MultiScaleAmountMerger.canonicalAmount($0.text) }
            .compactMap(Double.init)
            .reduce(0, +)

        XCTAssertEqual(result.map(\.text), ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0,49"])
        XCTAssertEqual(total, 26.30, accuracy: 0.001)
    }
}
