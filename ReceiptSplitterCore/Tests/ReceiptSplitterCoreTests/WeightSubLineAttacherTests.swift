import XCTest
@testable import ReceiptSplitterCore

/// 副行文本取自真实小票（Hawaii Supermarket 的 composed rows）。
final class WeightSubLineAttacherTests: XCTestCase {

    // MARK: - 副行识别

    /// Hawaii 实测版式：没有 @，单价直接跟在重量后面。
    func testHawaiiFormatWithoutAtSign() {
        XCTAssertEqual(WeightSubLineAttacher.weight(inSubLine: "0.64 LB $0.59/LB"),
                       PackSize(value: 0.64, unit: .lb))
    }

    /// Costco / Safeway 版式：带 @，小写单位。
    func testCostcoFormatWithAtSign() {
        XCTAssertEqual(WeightSubLineAttacher.weight(inSubLine: "2.35 lb @ $1.99/lb"),
                       PackSize(value: 2.35, unit: .lb))
        XCTAssertEqual(WeightSubLineAttacher.weight(inSubLine: "1.24 LB @ 3.99 / LB"),
                       PackSize(value: 1.24, unit: .lb))
    }

    func testKilogramSubLine() {
        XCTAssertEqual(WeightSubLineAttacher.weight(inSubLine: "1.5 KG @ $8.00/KG"),
                       PackSize(value: 1.5, unit: .kg))
    }

    /// OCR 把小数点读成逗号是常态（实测 `CILANTRO 0,49`）。
    func testCommaDecimalSeparator() {
        XCTAssertEqual(WeightSubLineAttacher.weight(inSubLine: "0,64 LB $0,59/LB"),
                       PackSize(value: 0.64, unit: .lb))
    }

    // MARK: - 不能误伤商品行

    /// 判据的支点：没有「/单位」这个结构，就不是副行。
    func testProductLineWithTwoNumbersIsNotASubLine() {
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "JAPAN NOODLE 25.39 OZ 6.99"))
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "KK SODIUM SOY SAUCE 3.99 A"))
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "BEEF BANANA SHANK $28.27 F"))
    }

    /// 重量单位和单价分母必须一致，否则这行是别的东西。
    func testMismatchedUnitsRejected() {
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "0.64 LB $0.59/KG"))
    }

    func testVolumeAndCountUnitsRejected() {
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "2 CT @ $1.50/CT"))
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "1.5 L @ $2.00/L"))
    }

    func testZeroWeightRejected() {
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "0 LB @ $0.59/LB"))
    }

    func testEmptyAndNoiseLines() {
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: ""))
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "   "))
        XCTAssertNil(WeightSubLineAttacher.weight(inSubLine: "SUBTOTAL 26.30"))
    }

    // MARK: - 配对

    private func item(_ name: String, _ line: String, _ amount: Int) -> ParsedReceiptItem {
        ParsedReceiptItem(name: name, quantity: 1, amountMinor: amount, sourceLine: line)
    }

    /// Hawaii 真实片段：黄瓜的重量在它的下一行。
    func testWeightAttachedToPrecedingItem() {
        let rows = ["<ON JAK GREEN PEPPER SAUCE 3.59 -A",
                    "ERSIAN CUCUMBER 0.38 -A",
                    "0.64 LB $0.59/LB",
                    "SPINACH 1.29"]
        let receipt = ParsedReceipt(
            merchantName: "HAWAII SUPERMARKET", dateISO8601: "2026-07-18", currency: .usd,
            items: [item("绿胡椒酱", rows[0], 359), item("波斯黄瓜", rows[1], 38), item("菠菜", rows[3], 129)],
            taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 526, unassignedAmountLines: []
        )

        let result = WeightSubLineAttacher.attaching(receipt, ocrTextLines: rows)
        XCTAssertNil(result.items[0].weight, "副行只归紧挨着的上一行商品")
        XCTAssertEqual(result.items[1].weight, PackSize(value: 0.64, unit: .lb))
        XCTAssertNil(result.items[2].weight)
    }

    /// 克数是这套东西最终要的数：0.64 lb ≈ 290g。
    func testAttachedWeightConvertsToGrams() {
        let rows = ["ERSIAN CUCUMBER 0.38 -A", "0.64 LB $0.59/LB"]
        let receipt = ParsedReceipt(
            merchantName: "H", dateISO8601: "2026-07-18", currency: .usd,
            items: [item("波斯黄瓜", rows[0], 38)],
            taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 38, unassignedAmountLines: []
        )
        let grams = WeightSubLineAttacher.attaching(receipt, ocrTextLines: rows).items[0].weight?.grams
        XCTAssertEqual(grams.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0, 290.30, accuracy: 0.01)
    }

    /// 同一张票上买两条一样的东西，第二条不能去抢第一条的副行。
    func testDuplicateItemsDoNotStealEachOthersSubLine() {
        let rows = ["BEEF SHANK 28.27", "1.00 LB @ $28.27/LB",
                    "BEEF SHANK 35.40", "2.00 LB @ $17.70/LB"]
        let receipt = ParsedReceipt(
            merchantName: "99", dateISO8601: "2026-07-24", currency: .usd,
            items: [item("牛腱", rows[0], 2827), item("牛腱", rows[2], 3540)],
            taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 6367, unassignedAmountLines: []
        )
        let result = WeightSubLineAttacher.attaching(receipt, ocrTextLines: rows)
        XCTAssertEqual(result.items[0].weight, PackSize(value: 1, unit: .lb))
        XCTAssertEqual(result.items[1].weight, PackSize(value: 2, unit: .lb))
    }

    func testNoSubLineLeavesReceiptUntouched() {
        let rows = ["SPINACH 1.29", "CILANTRO 0,49"]
        let receipt = ParsedReceipt(
            merchantName: "H", dateISO8601: "2026-07-18", currency: .usd,
            items: [item("菠菜", rows[0], 129), item("香菜", rows[1], 49)],
            taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 178, unassignedAmountLines: []
        )
        XCTAssertEqual(WeightSubLineAttacher.attaching(receipt, ocrTextLines: rows), receipt)
    }

    func testEmptyOCRLinesIsSafe() {
        let receipt = ParsedReceipt(
            merchantName: "H", dateISO8601: "2026-07-18", currency: .usd,
            items: [item("菠菜", "SPINACH 1.29", 129)],
            taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 129, unassignedAmountLines: []
        )
        XCTAssertEqual(WeightSubLineAttacher.attaching(receipt, ocrTextLines: []), receipt)
    }

    /// 已经有重量的项不被覆盖。
    func testExistingWeightPreserved() {
        let rows = ["PORK LOIN 9.63", "3.00 LB @ $3.21/LB"]
        var seeded = item("猪里脊", rows[0], 963)
        seeded.weight = PackSize(value: 5, unit: .lb)
        let receipt = ParsedReceipt(
            merchantName: "99", dateISO8601: "2026-07-24", currency: .usd,
            items: [seeded], taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 963,
            unassignedAmountLines: []
        )
        XCTAssertEqual(WeightSubLineAttacher.attaching(receipt, ocrTextLines: rows).items[0].weight,
                       PackSize(value: 5, unit: .lb))
    }
}
