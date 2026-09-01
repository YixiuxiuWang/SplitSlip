import XCTest
@testable import ReceiptSplitterCore

/// 这一组测试跑的是**真机导出的 OCR 几何数据**（Hawaii Supermarket 2026-07-18
/// 那张淡墨小票，ocr-HAWAII-SUPERMARKET dump 的原始框坐标，逐位照抄）。
///
/// 那张票上 ML Kit 把 `3.59` 框得和 `3.99`、`0,49` 一样宽（0.605→0.654），却只
/// 认出了 `59` 两个字符——每字符宽度是全票基准的 2 倍。金额因此变成 $0.59，
/// 非零、看着合理、票面也没有裸小数可查，纯文本规则一个都抓不到它。
final class DroppedAmountCharacterTests: XCTestCase {
    func testRealHawaiiReceiptFlagsOnlyTheTruncatedAmountRow() {
        let suspects = SuspectAmountDetector.rowTextsWithDroppedAmountCharacters(in: Self.hawaiiLayout)

        XCTAssertEqual(suspects.count, 1, "只有被截断的那一行该被标出来")
        XCTAssertEqual(
            suspects.first,
            "RILED PEPPER SAUCE 59",
            "3.59 被读成 59 的那行应被几何判定命中"
        )
    }

    /// 同一张票上正常的 4 字符金额、被拆成 "2" + ".99" 的金额、以及汇总行，
    /// 都不能被误报——否则用户会被一屏红字淹没。
    func testNormalAmountsOnTheSameReceiptAreNotFlagged() {
        let suspects = SuspectAmountDetector.rowTextsWithDroppedAmountCharacters(in: Self.hawaiiLayout)

        for row in ["KK SODIUM SOY SAUCE 3.99 A", "SHI! -TAKE MUASHROOM SAUC 2 .99",
                    "CILANTRO 0,49", "SUBTOTAL 26.30", "TOTAL 26.30"] {
            XCTAssertFalse(suspects.contains(row), "\(row) 不该被判为丢字符")
        }
    }

    func testTruncatedAmountItemGetsFlaggedThroughReasons() {
        let suspects = SuspectAmountDetector.rowTextsWithDroppedAmountCharacters(in: Self.hawaiiLayout)
        let item = ParsedReceiptItem(
            name: "辣椒酱",
            quantity: 1,
            amountMinor: 59,
            sourceLine: "RILED PEPPER SAUCE 59"
        )

        XCTAssertEqual(
            SuspectAmountDetector.reasons(
                for: item,
                isReceiptReconciled: false,
                droppedCharacterRowTexts: suspects
            ),
            [.droppedAmountCharacters]
        )
    }

    /// 样本不足时不做几何判定——校准不出基准字宽，宁可不报也不能瞎报。
    func testTooFewSamplesYieldsNoGeometryVerdict() {
        let layout = OCRLayout(lines: [
            OCRLine(text: "SPINACH", x: 0.20073, y: 0.48363, width: 0.08399, height: 0.02034),
            OCRLine(text: "59", x: 0.60450, y: 0.48065, width: 0.04960, height: 0.01637),
        ])
        XCTAssertTrue(SuspectAmountDetector.rowTextsWithDroppedAmountCharacters(in: layout).isEmpty)
    }

    /// 真机 dump 的原始框坐标（`ocr-HAWAII-SUPERMARKET-1784452537.txt`，
    /// 商品行 + 汇总行部分），逐位照抄，不要"整理"这些数字。
    private static let hawaiiLayout = OCRLayout(lines: [
        OCRLine(text: "KK", x: 0.20238, y: 0.63666, width: 0.03307, height: 0.01687),
        OCRLine(text: "SODIUM", x: 0.24967, y: 0.63467, width: 0.07639, height: 0.01811),
        OCRLine(text: "SOY", x: 0.34061, y: 0.63343, width: 0.03538, height: 0.01711),
        OCRLine(text: "SAUCE", x: 0.39153, y: 0.63170, width: 0.06151, height: 0.01786),
        OCRLine(text: "3.99", x: 0.60516, y: 0.63046, width: 0.05026, height: 0.01786),
        OCRLine(text: "A", x: 0.68618, y: 0.63145, width: 0.01653, height: 0.01711),
        OCRLine(text: "EE", x: 0.20337, y: 0.61806, width: 0.03042, height: 0.01711),
        OCRLine(text: "KUM", x: 0.24934, y: 0.61731, width: 0.03803, height: 0.01736),
        OCRLine(text: "KEE", x: 0.30159, y: 0.61582, width: 0.03671, height: 0.01711),
        OCRLine(text: "SOY", x: 0.35251, y: 0.61434, width: 0.03704, height: 0.01811),
        OCRLine(text: "SCE", x: 0.39881, y: 0.61384, width: 0.03935, height: 0.01984),
        OCRLine(text: "SEAFD", x: 0.45437, y: 0.61285, width: 0.06184, height: 0.01761),
        OCRLine(text: "2.99", x: 0.60516, y: 0.61161, width: 0.04960, height: 0.01786),
        OCRLine(text: "JAPAN", x: 0.20172, y: 0.59896, width: 0.05952, height: 0.02034),
        OCRLine(text: "NO0DLE", x: 0.26753, y: 0.59697, width: 0.08201, height: 0.02059),
        OCRLine(text: "25.39", x: 0.36475, y: 0.59474, width: 0.06349, height: 0.01935),
        OCRLine(text: "02", x: 0.44081, y: 0.59573, width: 0.02414, height: 0.01637),
        OCRLine(text: "E,99", x: 0.60450, y: 0.59251, width: 0.05026, height: 0.01910),
        OCRLine(text: "\"A", x: 0.68519, y: 0.59325, width: 0.01984, height: 0.01562),
        OCRLine(text: "RILED", x: 0.20073, y: 0.57912, width: 0.08532, height: 0.01959),
        OCRLine(text: "PEPPER", x: 0.29398, y: 0.57837, width: 0.08168, height: 0.01935),
        OCRLine(text: "SAUCE", x: 0.38492, y: 0.57788, width: 0.06515, height: 0.01885),
        OCRLine(text: "59", x: 0.60450, y: 0.57614, width: 0.04960, height: 0.01637),
        OCRLine(text: "SHI!", x: 0.20040, y: 0.56027, width: 0.04398, height: 0.01786),
        OCRLine(text: "-TAKE", x: 0.26356, y: 0.55928, width: 0.06052, height: 0.01786),
        OCRLine(text: "MUASHROOM", x: 0.33829, y: 0.55754, width: 0.11376, height: 0.01885),
        OCRLine(text: "SAUC", x: 0.46627, y: 0.55506, width: 0.04828, height: 0.01959),
        OCRLine(text: "2", x: 0.59722, y: 0.55630, width: 0.01620, height: 0.01711),
        OCRLine(text: ".99", x: 0.61078, y: 0.55481, width: 0.04365, height: 0.01885),
        OCRLine(text: "<ON", x: 0.20040, y: 0.54216, width: 0.03340, height: 0.01662),
        OCRLine(text: "JAK", x: 0.23876, y: 0.54142, width: 0.03340, height: 0.01687),
        OCRLine(text: "GREEN", x: 0.28638, y: 0.54018, width: 0.06283, height: 0.01786),
        OCRLine(text: "PEPPER", x: 0.36409, y: 0.53894, width: 0.07440, height: 0.01835),
        OCRLine(text: "SAUCE", x: 0.45304, y: 0.53894, width: 0.06118, height: 0.01736),
        OCRLine(text: "3.59", x: 0.60284, y: 0.53646, width: 0.05192, height: 0.02083),
        OCRLine(text: "-A", x: 0.68419, y: 0.53720, width: 0.01984, height: 0.01562),
        OCRLine(text: "ERSIAN", x: 0.20073, y: 0.52257, width: 0.08366, height: 0.01736),
        OCRLine(text: "CUCUMBER", x: 0.29332, y: 0.52083, width: 0.10582, height: 0.01984),
        OCRLine(text: "0.38", x: 0.60417, y: 0.51835, width: 0.04894, height: 0.01984),
        OCRLine(text: "-A", x: 0.68254, y: 0.51835, width: 0.02149, height: 0.01587),
        OCRLine(text: "0.64", x: 0.26157, y: 0.50422, width: 0.04927, height: 0.01562),
        OCRLine(text: "LB", x: 0.31779, y: 0.50149, width: 0.02811, height: 0.01910),
        OCRLine(text: "$0.59/LB", x: 0.38955, y: 0.50124, width: 0.09888, height: 0.01761),
        OCRLine(text: "SPINACH", x: 0.20073, y: 0.48363, width: 0.08399, height: 0.02034),
        OCRLine(text: "1.29", x: 0.60648, y: 0.48065, width: 0.04630, height: 0.01761),
        OCRLine(text: "CILANTRO", x: 0.19974, y: 0.46429, width: 0.09821, height: 0.02059),
        OCRLine(text: "0,49", x: 0.60351, y: 0.46156, width: 0.04960, height: 0.01860),
        OCRLine(text: "SUBTOTAL", x: 0.19841, y: 0.40947, width: 0.09821, height: 0.02207),
        OCRLine(text: "26.30", x: 0.54233, y: 0.40451, width: 0.06878, height: 0.02083),
        OCRLine(text: "TOTAL", x: 0.19974, y: 0.39187, width: 0.05787, height: 0.01811),
        OCRLine(text: "26.30", x: 0.55192, y: 0.38492, width: 0.06151, height: 0.02034),
        OCRLine(text: "CREIT", x: 0.19775, y: 0.37153, width: 0.07275, height: 0.01885),
        OCRLine(text: "26.30", x: 0.54067, y: 0.36632, width: 0.07143, height: 0.02232),
        OCRLine(text: "HA", x: 0.19676, y: 0.35317, width: 0.03373, height: 0.01786),
        OCRLine(text: "VGE", x: 0.23611, y: 0.35218, width: 0.03274, height: 0.02034),
        OCRLine(text: "0.00", x: 0.56382, y: 0.34896, width: 0.04927, height: 0.01786),
    ])
}
