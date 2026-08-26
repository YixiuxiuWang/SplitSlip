import XCTest
@testable import ReceiptSplitterCore

final class ReceiptCategoryRulesTests: XCTestCase {
    private func receipt(
        _ merchant: String,
        _ items: [(String, Int)] = [],
        totalMinor: Int = 0
    ) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: merchant,
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: items.map { ParsedReceiptItem(name: $0.0, quantity: 1, amountMinor: $0.1, sourceLine: $0.0) },
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: totalMinor,
            unassignedAmountLines: []
        )
    }

    private func category(_ merchant: String, _ items: [(String, Int)] = [], ocr: [String] = []) -> ReceiptCategory? {
        ReceiptCategoryRules.localGuess(for: receipt(merchant, items), ocrTextLines: ocr)?.category
    }

    // MARK: - 商家硬绑定

    func testMerchantRulesCoverTheUsualSuspects() {
        XCTAssertEqual(category("Costco Wholesale #1063"), .groceries)
        XCTAssertEqual(category("99 Ranch Market #208"), .groceries)
        XCTAssertEqual(category("HAWAII SUPERMARKET"), .groceries)
        XCTAssertEqual(category("Trader Joe's"), .groceries)
        XCTAssertEqual(category("Chevron #9-3821"), .transport)
        XCTAssertEqual(category("CVS Pharmacy #4210"), .health)
        XCTAssertEqual(category("The Home Depot #6212"), .home)
        XCTAssertEqual(category("AMC Theatres 16"), .entertainment)
        XCTAssertEqual(category("Starbucks Store #7412"), .dining)
        XCTAssertEqual(category("SUSHI GEN"), .dining)
    }

    /// 同名不同类的死穴：靠词表顺序解决，不靠否定前瞻。
    func testAmbiguousBrandsResolveByTableOrder() {
        XCTAssertEqual(category("Uber Eats"), .dining, "外卖平台必须排在 uber 之前")
        XCTAssertEqual(category("Uber"), .transport)
        XCTAssertEqual(category("World Market"), .home, "Cost Plus World Market 是家居，不是超市")
        XCTAssertEqual(category("BJ's Restaurant & Brewhouse"), .dining)
        XCTAssertEqual(category("BJ's Wholesale Club"), .groceries)
        XCTAssertEqual(category("SoCalGas"), .home, "燃气费是居家水电，不是加油")
    }

    /// 整词匹配是防误伤的唯一防线：子串匹配会让 shell/cab/bar 到处乱命中。
    func testWordBoundaryPreventsSubstringCollisions() {
        XCTAssertNotEqual(category("Marco's Pizza", [("PEPPERONI", 1_800)]), .transport, "arco 不能命中 Marco's")
        XCTAssertEqual(category("", [("SHELL EGG 24CT", 899), ("WHOLE MILK", 449)]), .groceries, "SHELL EGG 不是加油站")
        XCTAssertNotEqual(category("", [("CABBAGE", 199), ("CABERNET", 1_299)]), .transport, "cab 不能命中卷心菜/红酒")
    }

    // MARK: - 大卖场的两条商品级否决

    func testFuelLineOverridesWarehouseStore() {
        // Costco 加油站的小票商家名同样打 COSTCO WHOLESALE
        XCTAssertEqual(
            category("COSTCO WHOLESALE #1063", [("REGULAR UNLEADED 12.4 GAL", 5_218)]),
            .transport
        )
    }

    func testPrescriptionLineOverridesWarehouseStore() {
        XCTAssertEqual(
            category("Target T-0442", [("RX GENERIC COPAY", 3_000)]),
            .health
        )
    }

    /// 反向：外卖平台送的是一车菜时按杂货算。
    func testDeliveryPlatformWithGroceryBasketFlipsToGroceries() {
        XCTAssertEqual(
            category("Instacart", [("WHOLE MILK", 449), ("EGGS 12CT", 399), ("BREAD", 349), ("BANANA", 129)]),
            .groceries
        )
    }

    // MARK: - 审查回归：词表误伤

    /// "1 GALLON" 是包装规格，不是加油。版式信号不许拿去扫商品行。
    func testGallonInAnItemNameIsNotFuel() {
        XCTAssertEqual(
            category("Amazon Fresh", [
                ("HORIZON ORGANIC WHOLE MILK 1 GALLON", 699),
                ("CRYSTAL GEYSER SPRING WATER 1 GALLON", 129)
            ]),
            .groceries
        )
    }

    /// 原始 OCR 文本里**包含所有商品行**——把 "gallon" 从商品侧挪到版式侧是自欺欺人，
    /// 牛奶那行照样在 OCR 里。这条盯的就是那次没修干净。
    func testGallonInRawOCRIsNotFuelEither() {
        XCTAssertNotEqual(
            category(
                "街角小店",
                [("WHOLE MILK 1 GALLON", 699), ("BREAD", 349)],
                ocr: ["CORNER STORE", "WHOLE MILK 1 GALLON  6.99", "BREAD  3.49", "TOTAL  10.48"]
            ),
            .transport
        )
    }

    /// 但真加油票还是要认出来：靠的是商品名里绝不会出现的版式写法。
    func testRealFuelReceiptStillDetected() {
        XCTAssertEqual(
            category("", [], ocr: ["PUMP # 6", "UNLEADED", "PRICE/GAL 4.201", "TOTAL 52.18"]),
            .transport
        )
    }

    func testDieselJeansIsNotTransport() {
        XCTAssertNotEqual(category("某家没听过的店", [("DIESEL JEANS", 8_900)]), .transport)
    }

    /// "Pho Hoa" 是越南粉店，不是物业费。
    func testVietnameseNamesAreNotMistakenForHomeownersAssociation() {
        XCTAssertEqual(category("Pho Hoa"), .dining)
        XCTAssertEqual(category("Hoa Binh Supermarket"), .groceries)
    }

    /// "有机油麦菜" 里有"机油"，中文子串匹配的老陷阱。
    func testOrganicVegetableIsNotMotorOil() {
        XCTAssertNotEqual(
            category("某家没听过的店", [("有机油麦菜", 399), ("有机菠菜", 349)]),
            .transport
        )
    }

    /// 餐馆菜名不该被生鲜词表吃掉：dining 那组成品菜词必须排在 groceries 之前。
    func testCookedDishesBeatRawIngredientKeywords() {
        XCTAssertEqual(category("老王家", [("牛肉面", 1_500), ("炒饭", 1_200)]), .dining)
        XCTAssertEqual(category("Kiyomi", [("SALMON SASHIMI", 1_800), ("TEMPURA UDON", 1_400)]), .dining)
    }

    /// 以 "#" 收尾的版式词过去永远匹配不上 "PUMP # 6"——边界只能加在字母数字那一侧。
    func testKeywordsEndingInPunctuationStillMatch() {
        XCTAssertEqual(category("", [], ocr: ["PUMP # 6", "GALLONS 12.417"]), .transport)
        XCTAssertEqual(category("", [], ocr: ["TABLE # 12", "SERVER MIKE"]), .dining)
    }

    /// 商家名里带街道词但不是地址，不能被截断成一个通用词。
    func testStreetWordsInBrandNamesSurviveNormalization() {
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("Main Street Cafe"), "main street cafe")
        XCTAssertNotEqual(ReceiptCategoryRules.merchantKey("Main Street Cafe"), ReceiptCategoryRules.merchantKey("Main Street Diner"))
    }

    // MARK: - OCR 版式信号

    func testDiningStructureSignalsFromRawOCR() {
        // 商家名 OCR 没读出来，但堂食小票的版式骗不了人
        XCTAssertEqual(
            category("", [("SPECIAL A", 2_400)], ocr: ["SERVER: MIKE", "TABLE #12", "GUESTS 4"]),
            .dining
        )
    }

    func testFuelStructureSignalsFromRawOCR() {
        XCTAssertEqual(
            category("", [("REG", 5_218)], ocr: ["PUMP # 6", "GALLONS 12.417", "PRICE/GAL 4.201"]),
            .transport
        )
    }

    // MARK: - 商品加权投票

    func testItemVoteNeedsTwoKeywordsAndHalfTheMoney() {
        // 只有一个关键词命中 → 不够，宁可不猜
        XCTAssertNil(category("某家没听过的店", [("MILK", 449), ("MYSTERY SKU 88", 9_900)]))
        // 两个不同关键词 + 占比过半 → 成立
        XCTAssertEqual(
            category("某家没听过的店", [("WHOLE MILK", 449), ("SOURDOUGH BREAD", 549)]),
            .groceries
        )
    }

    func testUnknownMerchantAndUnreadableItemsStayNil() {
        XCTAssertNil(category("未知", [("MISC MDSE", 2_310)]))
        XCTAssertNil(category(""))
    }

    // MARK: - 商家键归一化

    func testMerchantKeyCollapsesStoreNumbersAndSuffixes() {
        let key = ReceiptCategoryRules.merchantKey("Costco Wholesale")
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("COSTCO"), key)
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("Costco #1063"), key)
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("costco wholesale #1063"), key)
    }

    func testMerchantKeyKeepsLeadingDigitsAndBareNumbers() {
        // "99 Ranch" 的数字在首位、"76" 是唯一 token——抹掉就变空串了
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("99 Ranch Market #208"), "99 ranch market")
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("76"), "76")
    }

    func testMerchantKeyNormalizesCurlyApostrophes() {
        XCTAssertEqual(
            ReceiptCategoryRules.merchantKey("Trader Joe\u{2019}s"),
            ReceiptCategoryRules.merchantKey("Trader Joe's")
        )
    }

    func testMerchantKeyDropsStreetAddressTail() {
        XCTAssertEqual(ReceiptCategoryRules.merchantKey("Safeway 1234 Main St"), "safeway")
    }

    // MARK: - 分类字段的存活

    /// 认不出的分类必须当 .other，不能抛错——`Receipt` 是合成 Codable，账本是整包
    /// JSON 快照 + try? 读取，一个未知 rawValue 会让整本账静默变空。
    func testUnknownCategoryDecodesAsOtherInsteadOfThrowing() throws {
        let decoded = try JSONDecoder().decode(ReceiptCategory.self, from: Data("\"travel\"".utf8))
        XCTAssertEqual(decoded, .other)

        struct Box: Codable { let category: ReceiptCategory? }
        let box = try JSONDecoder().decode(Box.self, from: Data(#"{"category":"未来的新分类"}"#.utf8))
        XCTAssertEqual(box.category, .other)

        let empty = try JSONDecoder().decode(Box.self, from: Data("{}".utf8))
        XCTAssertNil(empty.category, "老快照没有这个键，仍应解成 nil")
    }

    func testKnownCategoriesStillRoundTrip() throws {
        for category in ReceiptCategory.allCases {
            let data = try JSONEncoder().encode(category)
            XCTAssertEqual(try JSONDecoder().decode(ReceiptCategory.self, from: data), category)
        }
    }
}
