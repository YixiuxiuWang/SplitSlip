import XCTest
@testable import ReceiptSplitterCore

final class SuspectAmountDetectorTests: XCTestCase {
    // MARK: - 规格数字识别

    /// 真实场景：Hawaii Supermarket 淡墨小票，`JAPAN NOODLE 25.39 OZ  6.99`
    /// 这一行的 6.99 首位被印虚整个没读到，行里只剩规格数字 25.39。
    func testTrailingSizeNumberFoundWhenPriceMissing() {
        XCTAssertEqual(
            SuspectAmountDetector.trailingSizeNumberMinor(in: "JAPAN NO0DLE 25.39 OZ"),
            2539,
            "价格缺失时行尾的规格数字应被识别出来"
        )
    }

    func testTrailingSizeNumberIgnoredWhenRealPriceFollows() {
        XCTAssertNil(
            SuspectAmountDetector.trailingSizeNumberMinor(in: "JAPAN NOODLE 25.39 OZ 6.99"),
            "规格数字后面还有价格时不能判定为规格冒充价格"
        )
    }

    /// 按磅副行天然带 @ 和单价，绝不能被当成"规格数字冒充价格"。
    func testWeightSubLineIsNotSizeNumber() {
        XCTAssertNil(SuspectAmountDetector.trailingSizeNumberMinor(in: "0.64 LB @ $0.59/LB"))
    }

    /// 税标字母（A/F/T/X）不是规格单位，"3.59 A" 必须原样放行。
    func testTaxFlagLetterIsNotASizeUnit() {
        XCTAssertNil(SuspectAmountDetector.trailingSizeNumberMinor(in: "KK SODIUM SOY SAUCE 3.99 A"))
        XCTAssertNil(SuspectAmountDetector.trailingSizeNumberMinor(in: "SPINACH 1.29 F"))
    }

    func testSizeUnitMustNotBeAPrefixOfALongerWord() {
        XCTAssertNil(
            SuspectAmountDetector.trailingSizeNumberMinor(in: "GIFT CARD 25 PTSREWARD"),
            "单位后面还接着字母说明那不是单位"
        )
    }

    func testIntegerSizeNumberConvertsToMinorUnits() {
        XCTAssertEqual(SuspectAmountDetector.trailingSizeNumberMinor(in: "MILK 1 GAL"), 100)
        XCTAssertEqual(SuspectAmountDetector.trailingSizeNumberMinor(in: "CHIPS 16 OZ"), 1600)
    }

    // MARK: - 裸小数（首位数字缺失）

    func testBareDecimalTokenDetected() {
        XCTAssertTrue(SuspectAmountDetector.containsBareDecimalToken(in: "GRILLED PEPPER SAUCE .59"))
    }

    func testNormalAmountIsNotABareDecimal() {
        XCTAssertFalse(SuspectAmountDetector.containsBareDecimalToken(in: "GRILLED PEPPER SAUCE 3.59"))
        XCTAssertFalse(SuspectAmountDetector.containsBareDecimalToken(in: "JAPAN NOODLE 25.39 OZ"))
        XCTAssertFalse(SuspectAmountDetector.containsBareDecimalToken(in: "PERSIAN CUCUMBER 0.38"))
    }

    // MARK: - reasons(for:)

    func testReasonsAreSilentWhenReceiptReconciles() {
        let item = ParsedReceiptItem(name: "日本面条", quantity: 1, amountMinor: 2539, sourceLine: "JAPAN NO0DLE 25.39 OZ")
        XCTAssertTrue(
            SuspectAmountDetector.reasons(for: item, isReceiptReconciled: true).isEmpty,
            "账平的时候不该打扰用户"
        )
    }

    func testSizeNumberAmountIsFlagged() {
        let item = ParsedReceiptItem(name: "日本面条", quantity: 1, amountMinor: 2539, sourceLine: "JAPAN NO0DLE 25.39 OZ")
        XCTAssertEqual(
            SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false),
            [.sizeNumberAsAmount]
        )
    }

    func testMissingLeadingDigitIsFlagged() {
        let item = ParsedReceiptItem(name: "辣椒酱", quantity: 1, amountMinor: 59, sourceLine: "RILED PEPPER SAUCE .59")
        XCTAssertEqual(
            SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false),
            [.missingLeadingDigit]
        )
    }

    /// 本地兜底正则曾把裸小数 ".59" 错读成 "59" 算成 $59.00——比漏识更糟的
    /// 静默错值，判定必须认得出这种放大 100 倍的形态。
    func testBareDecimalInflatedByHundredIsFlagged() {
        let item = ParsedReceiptItem(name: "辣椒酱", quantity: 1, amountMinor: 5900, sourceLine: "RILED PEPPER SAUCE .59")
        XCTAssertEqual(
            SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false),
            [.missingLeadingDigit]
        )
    }

    /// 裸小数存在、但金额和它对不上时不报——那说明金额另有来源，不是首位缺失。
    func testUnrelatedAmountWithBareDecimalIsNotFlagged() {
        let item = ParsedReceiptItem(name: "辣椒酱", quantity: 1, amountMinor: 359, sourceLine: "RILED PEPPER SAUCE .59 3.59")
        XCTAssertTrue(SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false).isEmpty)
    }

    func testBareDecimalMinorParsing() {
        XCTAssertEqual(SuspectAmountDetector.bareDecimalMinor(in: "SAUCE .59"), 59)
        XCTAssertEqual(SuspectAmountDetector.bareDecimalMinor(in: "SAUCE .5"), 50)
        XCTAssertNil(SuspectAmountDetector.bareDecimalMinor(in: "SAUCE 3.59"))
    }

    // MARK: - 单位独占一行（卷曲票拆行）

    func testSizeUnitOnlyDetection() {
        XCTAssertTrue(SuspectAmountDetector.isSizeUnitOnly("OZ"))
        XCTAssertTrue(SuspectAmountDetector.isSizeUnitOnly(" lb "))
        XCTAssertTrue(SuspectAmountDetector.isSizeUnitOnly("OZ."))
        XCTAssertFalse(SuspectAmountDetector.isSizeUnitOnly("A"))
        XCTAssertFalse(SuspectAmountDetector.isSizeUnitOnly("OZONE"))
        XCTAssertFalse(SuspectAmountDetector.isSizeUnitOnly("3.59"))
    }

    /// 黄瓜真就是 0.38、香菜真就是 0.49——票面印全了整数位，不能标红。
    func testGenuineSubDollarItemIsNotFlagged() {
        let item = ParsedReceiptItem(name: "黄瓜", quantity: 1, amountMinor: 38, sourceLine: "PERSIAN CUCUMBER 0.38 A")
        XCTAssertTrue(SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false).isEmpty)
    }

    func testZeroAmountIsFlaggedAsMissing() {
        let item = ParsedReceiptItem(name: "香菇酱", quantity: 1, amountMinor: 0, sourceLine: "SHII -TAKE MUASHROOM SAUC")
        XCTAssertEqual(
            SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false),
            [.missingAmount]
        )
    }

    func testNormalItemIsNotFlagged() {
        let item = ParsedReceiptItem(name: "酱油", quantity: 1, amountMinor: 399, sourceLine: "KK SODIUM SOY SAUCE 3.99 A")
        XCTAssertTrue(SuspectAmountDetector.reasons(for: item, isReceiptReconciled: false).isEmpty)
    }
}
