import XCTest
@testable import ReceiptSplitterCore

/// 测试用例里的行文本全部取自真实小票的 composed rows
/// （`ocr-HAWAII-SUPERMARKET-*.txt` / `ocr-99-Ranch-Market-208-*.txt`），
/// 包括 OCR 的错字。别"修好"它们——那些错字正是要防的东西。
final class PantryItemKeyTests: XCTestCase {

    private func key(_ line: String) -> PantryItemKey {
        PantryItemKeyBuilder.make(sourceLine: line, fallbackName: "")
    }

    // MARK: - 规格提取

    /// Hawaii 淡墨票原样：`OZ` 的 O 被读成数字 0，价格那截也糊了。
    func testPackSizeSurvivesOCRNoiseInUnit() {
        let result = key("JAPAN NO0DLE 25.39 02 E,99 \"A")
        XCTAssertEqual(result.packSize, PackSize(value: 25.39, unit: .oz), "02 是 OZ 的 OCR 变体，规格必须认出来")
        XCTAssertEqual(result.strict, "JAPAN NOODLE", "价格、税标、乱码都不该留在身份键里")
    }

    func testPackSizeAttachedToNumber() {
        XCTAssertEqual(key("KS ORG CHKN BRST 3 LB").packSize, PackSize(value: 3, unit: .lb))
        XCTAssertEqual(key("CHIPS 16OZ").packSize, PackSize(value: 16, unit: .oz), "数字和单位连写也要认")
        XCTAssertEqual(key("MILK 1 GAL").packSize, PackSize(value: 1, unit: .gal))
    }

    /// 按磅副行本身就是重量行，认出来是对的。
    func testWeightSubLineYieldsPoundage() {
        XCTAssertEqual(key("0.64 LB $0.59/LB").packSize, PackSize(value: 0.64, unit: .lb))
    }

    func testNoPackSizeWhenLineHasNone() {
        XCTAssertNil(key("BEEF BANANA SHANK $28.27 F").packSize)
        XCTAssertNil(key("SPINACH 1.29").packSize, "1.29 是价格，不能当规格")
    }

    // MARK: - 换算

    func testMassUnitsConvertToGrams() {
        let grams = try? XCTUnwrap(PackSize(value: 25.39, unit: .oz).grams)
        XCTAssertEqual(NSDecimalNumber(decimal: grams ?? 0).doubleValue, 719.79, accuracy: 0.01)
        XCTAssertEqual(PackSize(value: 3, unit: .lb).grams.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0,
                       1360.78, accuracy: 0.01)
    }

    /// 体积不按密度 1 硬凑成克——牛奶、油、酱的密度差得远，
    /// 宁可返回 nil 让上层去查商品档案。
    func testVolumeUnitsHaveNoGrams() {
        let gallon = PackSize(value: 1, unit: .gal)
        XCTAssertNil(gallon.grams)
        XCTAssertEqual(gallon.milliliters.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0,
                       3785.41, accuracy: 0.01)
    }

    func testCountUnitsHaveNeither() {
        XCTAssertNil(PackSize(value: 12, unit: .ct).grams)
        XCTAssertNil(PackSize(value: 12, unit: .ct).milliliters)
    }

    // MARK: - 跨行身份

    /// 99 Ranch 同一张票上买了两条同样的牛腱，只有价格不同。
    /// 这是跨票匹配最起码要过的一关：连同店同名都合不到一起就别谈了。
    func testSameProductDifferentPriceCollapses() {
        XCTAssertEqual(key("BEEF BANANA SHANK $28.27 F").strict,
                       key("BEEF BANANA SHANK $35.40 F").strict)
        XCTAssertEqual(key("BEEF BANANA SHANK $28.27 F").strict, "BEEF BANANA SHANK")
    }

    func testTaxFlagAndPriceStripped() {
        XCTAssertEqual(key("KK SODIUM SOY SAUCE 3.99 A").strict, "KK SODIUM SOY SAUCE")
        XCTAssertEqual(key("SPINACH 1.29").strict, "SPINACH")
        XCTAssertEqual(key("CILANTRO 0,49").strict, "CILANTRO")
    }

    /// 不同商品绝不能因为都含 TOFU 就合并。
    func testDistinctProductsStayDistinct() {
        XCTAssertNotEqual(key("HAVISTA SOY TOFU").strict, key("TOFU SLICES RG $5.49 F").strict)
    }

    // MARK: - 严格键 vs 宽松键

    func testLooseKeyDropsBrandAndQualifiers() {
        XCTAssertEqual(key("KS ORG CHKN BRST 3 LB").loose, "CHICKEN BREAST")
        XCTAssertEqual(key("NATURAL PORK LOIN").loose, "PORK LOIN")
    }

    func testStrictKeyKeepsQualifiers() {
        XCTAssertEqual(key("KS ORG CHKN BRST 3 LB").strict, "KS ORG CHKN BRST",
                       "有机和非有机是两个 SKU，严格键必须能分开")
        XCTAssertNotEqual(key("ORG SPINACH").strict, key("SPINACH").strict)
        XCTAssertEqual(key("ORG SPINACH").loose, key("SPINACH").loose,
                       "但作为食物是一回事，宽松键要合到一起")
    }

    /// 限定词被剔光时别塌成空串——否则一堆无关商品会因为都是空键而合并。
    func testAllQualifierNameFallsBackToStrict() {
        let result = key("ORGANIC WHOLE")
        XCTAssertFalse(result.loose.isEmpty)
        XCTAssertEqual(result.loose, result.strict)
    }

    /// 百分比是商品身份的一部分，不能当噪声数字丢掉。
    func testPercentageIsPartOfIdentity() {
        XCTAssertEqual(key("MILK 2%").strict, "MILK 2%")
        XCTAssertNotEqual(key("MILK 2%").strict, key("MILK 1%").strict)
    }

    // MARK: - 来源优先级

    /// name 是 DeepSeek 翻译过的中文，规格已经被翻译吃掉了；
    /// 原始行还在的时候必须用原始行。
    func testSourceLinePreferredOverTranslatedName() {
        let result = PantryItemKeyBuilder.make(sourceLine: "JAPAN NO0DLE 25.39 02", fallbackName: "日本面条")
        XCTAssertEqual(result.strict, "JAPAN NOODLE")
        XCTAssertNotNil(result.packSize)
    }

    func testFallsBackToNameWhenNoSourceLine() {
        let result = PantryItemKeyBuilder.make(sourceLine: nil, fallbackName: "菠菜")
        XCTAssertEqual(result.strict, "菠菜")
        XCTAssertNil(result.packSize)
    }

    func testEmptySourceLineFallsBackToName() {
        XCTAssertEqual(PantryItemKeyBuilder.make(sourceLine: "   ", fallbackName: "菠菜").strict, "菠菜")
    }
}
