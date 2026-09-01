import XCTest
@testable import ReceiptSplitterCore

final class ReceiptTaxAllocatorTests: XCTestCase {
    // Real Hawaii receipt: only the gloves (4.49) are taxable; tax 0.47 at 10.50%,
    // printed taxable base 4.49. Tax should land entirely on the gloves.
    private let hawaii = [267, 335, 328, 359, 49, 299, 449, 129, 107, 79, 5, 699, 179]
    private let glovesIndex = 6

    func testAttributesTaxToTheSingleTaxableItem() {
        var flags = Array(repeating: false, count: hawaii.count)
        flags[glovesIndex] = true
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: hawaii, taxableFlags: flags,
            printedTaxMinor: 47, taxRateBasisPoints: 1050, printedTaxableBaseMinor: 449
        )
        XCTAssertEqual(a.confidence, .reconciled)
        XCTAssertEqual(a.perItemTaxMinor[glovesIndex], 47)
        XCTAssertEqual(a.perItemTaxMinor.reduce(0, +), 47)
        for i in hawaii.indices where i != glovesIndex {
            XCTAssertEqual(a.perItemTaxMinor[i], 0)
        }
    }

    func testApportionsProportionallyAcrossTaxableItems() {
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: [100, 200], taxableFlags: [true, true],
            printedTaxMinor: 30, printedTaxableBaseMinor: 300
        )
        XCTAssertEqual(a.confidence, .reconciled)
        XCTAssertEqual(a.perItemTaxMinor, [10, 20])
    }

    func testLargestRemainderSumsExactlyToPrintedTax() {
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: [100, 100, 100], taxableFlags: [true, true, true],
            printedTaxMinor: 10, printedTaxableBaseMinor: 300
        )
        XCTAssertEqual(a.perItemTaxMinor.reduce(0, +), 10, "per-item tax must sum to the printed tax")
        XCTAssertEqual(a.perItemTaxMinor.filter { $0 == 4 }.count, 1)
        XCTAssertEqual(a.perItemTaxMinor.filter { $0 == 3 }.count, 2)
    }

    func testCorrectsMisreadFlagsUsingPrintedBase() {
        // Gloves NOT flagged (OCR miss) and item 0 wrongly flagged. The printed
        // base 4.49 is reachable only as {gloves}, so it should self-correct.
        var flags = Array(repeating: false, count: hawaii.count)
        flags[0] = true
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: hawaii, taxableFlags: flags,
            printedTaxMinor: 47, taxRateBasisPoints: 1050, printedTaxableBaseMinor: 449
        )
        XCTAssertEqual(a.confidence, .reconciled)
        XCTAssertEqual(a.perItemTaxMinor[glovesIndex], 47)
        XCTAssertEqual(a.perItemTaxMinor[0], 0)
    }

    func testReconcilesViaRateWhenNoPrintedBase() {
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: [100, 200], taxableFlags: [false, true],
            printedTaxMinor: 20, taxRateBasisPoints: 1000   // 10%
        )
        XCTAssertEqual(a.confidence, .reconciled)
        XCTAssertEqual(a.perItemTaxMinor, [0, 20])
    }

    func testTrustsFlagsWhenNothingToVerifyAgainst() {
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: [100, 200], taxableFlags: [false, true],
            printedTaxMinor: 20
        )
        XCTAssertEqual(a.confidence, .flagsOnly)
        XCTAssertEqual(a.perItemTaxMinor, [0, 20])
    }

    func testUnattributedWhenNoSubsetMatchesPrintedBase() {
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: [100, 200], taxableFlags: [false, false],
            printedTaxMinor: 15, printedTaxableBaseMinor: 150   // unreachable from {100,200}
        )
        XCTAssertEqual(a.confidence, .unattributed)
        XCTAssertEqual(a.perItemTaxMinor, [0, 0])
    }

    func testZeroTaxIsTriviallyReconciled() {
        let a = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: [100, 200], taxableFlags: [true, false],
            printedTaxMinor: 0
        )
        XCTAssertEqual(a.confidence, .reconciled)
        XCTAssertEqual(a.perItemTaxMinor, [0, 0])
    }
}
