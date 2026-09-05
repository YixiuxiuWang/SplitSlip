import XCTest
@testable import ReceiptSplitterCore

final class PantryProfileTests: XCTestCase {

    private let receiptId = UUID()

    private func item(_ line: String, amount: Int = 999,
                      quantity: Decimal = 1, weight: PackSize? = nil) -> ReceiptItem {
        ReceiptItem(id: UUID(), receiptId: receiptId, name: line, quantity: quantity,
                    amountMinor: amount, sourceLineReference: line, weight: weight)
    }

    private func key(_ line: String) -> PantryItemKey {
        PantryItemKeyBuilder.make(sourceLine: line, fallbackName: "")
    }

    private func profile(_ line: String, unitGrams: Decimal? = nil,
                         density: Decimal? = nil, protein: Decimal? = nil) -> PantryProfile {
        let k = key(line)
        return PantryProfile(
            strictKey: k.strict, looseKey: k.loose, displayName: line,
            unitGrams: unitGrams, gramsPerMilliliter: density,
            nutrition: protein.map { PantryNutrition(proteinGramsPer100g: $0) }
        )
    }

    private func grams(_ item: ReceiptItem, _ profiles: [PantryProfile]) -> Double? {
        PantryProfileResolver.grams(for: item, profiles: profiles)
            .map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    // MARK: - 克数的优先级阶梯

    /// 称重副行最权威，档案里的单位重量不能覆盖它。
    func testWeighedSubLineWinsOverProfile() {
        let profiles = [profile("BEEF SHANK", unitGrams: 1000)]
        let value = grams(item("BEEF SHANK", weight: PackSize(value: 2, unit: .lb)), profiles)
        XCTAssertEqual(value ?? 0, 907.18, accuracy: 0.01)
    }

    /// 包装规格是「每件多少」，要乘件数；档案没填也照样算得出。
    func testPackSizeMassUsedWithoutProfile() {
        XCTAssertEqual(grams(item("CHIPS 16 OZ", quantity: 2), []) ?? 0, 907.18, accuracy: 0.01)
    }

    /// 体积规格要靠档案里的密度才换得出克——不给密度就是 nil，绝不按 1 硬凑。
    func testVolumePackSizeNeedsDensity() {
        XCTAssertNil(grams(item("MILK 1 GAL"), []), "没有密度不能瞎猜")
        XCTAssertNil(grams(item("MILK 1 GAL"), [profile("MILK 1 GAL", protein: 3.4)]),
                     "档案里只有营养、没有密度，照样算不出克数")

        let withDensity = [profile("MILK 1 GAL", density: 1.03)]
        XCTAssertEqual(grams(item("MILK 1 GAL"), withDensity) ?? 0, 3898.97, accuracy: 1.0)
    }

    /// 票面什么都没印时，才轮到档案里手填的单位重量。
    func testProfileUnitGramsIsTheLastResort() {
        XCTAssertNil(grams(item("HAVISTA SOY TOFU"), []))
        let profiles = [profile("HAVISTA SOY TOFU", unitGrams: 397)]
        XCTAssertEqual(grams(item("HAVISTA SOY TOFU", quantity: 2), profiles) ?? 0, 794, accuracy: 0.01)
    }

    // MARK: - 营养按宽松键继承

    /// 有机菠菜和普通菠菜每 100g 蛋白一样，填一个就够。
    func testNutritionInheritedAcrossSameFood() {
        let profiles = [profile("ORG SPINACH", protein: 2.9)]
        XCTAssertEqual(PantryProfileResolver.nutrition(for: key("SPINACH 1.29"), in: profiles)?
                        .proteinGramsPer100g, 2.9)
    }

    /// 但单位重量**绝不**跨 SKU 借用：一袋多少克是包装决定的。
    func testUnitGramsNeverInheritedAcrossSKU() {
        let profiles = [profile("ORG SPINACH", unitGrams: 142, protein: 2.9)]
        XCTAssertNil(grams(item("SPINACH"), profiles),
                     "同一种菜的另一个包装，克数得自己填")
    }

    func testExactStrictMatchPreferredOverLooseSibling() {
        let profiles = [profile("ORG SPINACH", protein: 99),
                        profile("SPINACH", protein: 2.9)]
        XCTAssertEqual(PantryProfileResolver.nutrition(for: key("SPINACH"), in: profiles)?
                        .proteinGramsPer100g, 2.9, "严格键命中时不该去借同类的")
    }

    // MARK: - 蛋白质

    func testProteinFromWeighedMeat() {
        let profiles = [profile("KS ORG CHKN BRST", protein: 22.5)]
        let chicken = item("KS ORG CHKN BRST", weight: PackSize(value: 3, unit: .lb))
        let protein = PantryProfileResolver.proteinGrams(for: chicken, profiles: profiles)
        XCTAssertEqual(protein.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0,
                       306.18, accuracy: 0.1, "1360.78 g × 22.5%")
    }

    /// 克数或营养缺任何一个都返回 nil——缺一半估一半是编数。
    func testProteinNilWhenEitherHalfMissing() {
        let noNutrition = [profile("BEEF SHANK", unitGrams: 900)]
        XCTAssertNil(PantryProfileResolver.proteinGrams(for: item("BEEF SHANK"), profiles: noNutrition))

        let noGrams = [profile("BEEF SHANK", protein: 21)]
        XCTAssertNil(PantryProfileResolver.proteinGrams(for: item("BEEF SHANK"), profiles: noGrams))
    }

    // MARK: - 还差什么

    private func receipt() -> Receipt {
        Receipt(id: receiptId, merchantName: "99 Ranch", date: Date(), currency: .usd,
                payerPersonId: UUID(), source: .photo, rawTotalMinor: 0, taxMinor: 0,
                tipMinor: 0, discountMinor: 0, rawOCRLayout: nil,
                createdAt: Date(), updatedAt: Date())
    }

    /// 缺口按累计花费排序——先填花钱多的，长尾不用管。
    func testGapsSortedBySpend() {
        let items = [item("SPINACH", amount: 129),
                     item("BEEF SHANK", amount: 2827),
                     item("CILANTRO", amount: 49)]
        let gaps = PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: [])
        XCTAssertEqual(gaps.map(\.strictKey), ["BEEF SHANK", "SPINACH", "CILANTRO"])
        XCTAssertEqual(gaps[0].missing, [.grams, .nutrition])
    }

    /// 有称重副行的商品不缺克数，只缺营养。
    func testWeighedItemOnlyMissesNutrition() {
        let items = [item("BEEF SHANK", amount: 2827, weight: PackSize(value: 2, unit: .lb))]
        let gaps = PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: [])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps[0].missing, [.nutrition])
    }

    /// 档案填全了就从缺口列表里消失。
    func testFullyProfiledItemHasNoGap() {
        let items = [item("HAVISTA SOY TOFU", amount: 549)]
        let profiles = [profile("HAVISTA SOY TOFU", unitGrams: 397, protein: 8.1)]
        XCTAssertTrue(PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: profiles).isEmpty)
    }

    /// 同一商品买过多次时合并成一条，次数和金额累加。
    func testRepeatedPurchasesCollapseIntoOneGap() {
        let items = [item("SPINACH", amount: 129), item("SPINACH 1.39", amount: 139)]
        let gaps = PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: [])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps[0].purchaseCount, 2)
        XCTAssertEqual(gaps[0].totalSpendMinor, 268)
    }

    /// 指向不存在小票的孤儿行不进缺口列表。
    func testOrphanItemsIgnored() {
        let orphan = ReceiptItem(id: UUID(), receiptId: UUID(), name: "X", quantity: 1,
                                 amountMinor: 100, sourceLineReference: "X")
        XCTAssertTrue(PantryProfileResolver.gaps(receipts: [receipt()], items: [orphan], profiles: []).isEmpty)
    }

    // MARK: - 存盘

    func testProfileRoundTrips() throws {
        let original = profile("KS ORG CHKN BRST", unitGrams: 1360, density: nil, protein: 22.5)
        let decoded = try JSONDecoder().decode(PantryProfile.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
    }
}

// MARK: - 称重商品不该被要求填「每件多少克」

extension PantryProfileTests {
    /// 牛腱这类按重量卖的东西，每次买的分量都不一样。某一笔没配上称重副行时，
    /// 那笔的克数就是没了——**填档案救不回来，还会给它安一个假重量**。
    /// 所以缺口列表里不能出现「缺重量」。
    func testSoldByWeightItemDoesNotAskForUnitGrams() {
        let items = [
            item("BEEF BANANA SHANK $35.40 F", amount: 3540, weight: PackSize(value: 2.1, unit: .lb)),
            item("BEEF BANANA SHANK $28.27 F", amount: 2827)
        ]
        let gaps = PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: [])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps[0].missing, [.nutrition], "按重量卖的商品只该被问营养")
    }

    /// 反过来，从来没称过重的商品仍然要问——那才是填了有用的。
    func testNeverWeighedItemStillAsksForUnitGrams() {
        let items = [item("HAVISTA SOY TOFU", amount: 549)]
        let gaps = PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: [])
        XCTAssertEqual(gaps[0].missing, [.grams, .nutrition])
    }

    func testMissingPerishabilityOverrideDecodesAsNilAndKeepsShelfLifeDefault() throws {
        let old = """
        {"id":"00000000-0000-0000-0000-000000000001","strictKey":"rice","looseKey":"rice","displayName":"大米"}
        """.data(using: .utf8)!
        let profile = try JSONDecoder().decode(PantryProfile.self, from: old)
        XCTAssertNil(profile.isPerishableOverride)
        XCTAssertFalse(PantryProfileResolver.isPerishable(
            name: "大米", sourceLine: "RICE 5 LB", looseKey: "rice", profiles: [profile]
        ))
        XCTAssertTrue(PantryProfileResolver.isPerishable(
            name: "鸡胸肉", sourceLine: "KS CHKN BRST", looseKey: "chicken", profiles: []
        ))
    }

    func testPerishabilityOverrideBeatsShelfLifeTable() {
        let forcedStable = PantryProfile(
            strictKey: "chicken", looseKey: "chicken", displayName: "鸡胸肉",
            isPerishableOverride: false
        )
        let forcedFresh = PantryProfile(
            strictKey: "rice", looseKey: "rice", displayName: "大米",
            isPerishableOverride: true
        )
        XCTAssertFalse(PantryProfileResolver.isPerishable(
            name: "鸡胸肉", sourceLine: "KS CHKN BRST", looseKey: "chicken", profiles: [forcedStable]
        ))
        XCTAssertTrue(PantryProfileResolver.isPerishable(
            name: "大米", sourceLine: "RICE 5 LB", looseKey: "rice", profiles: [forcedFresh]
        ))
    }

    /// 称重商品把营养填了就彻底从列表里消失，不会因为那笔缺克数一直挂着。
    func testSoldByWeightItemDisappearsOnceNutritionFilled() {
        let items = [
            item("BEEF BANANA SHANK $35.40 F", amount: 3540, weight: PackSize(value: 2.1, unit: .lb)),
            item("BEEF BANANA SHANK $28.27 F", amount: 2827)
        ]
        let profiles = [profile("BEEF BANANA SHANK $35.40 F", protein: 21.6)]
        XCTAssertTrue(PantryProfileResolver.gaps(receipts: [receipt()], items: items, profiles: profiles).isEmpty)
    }
}

// MARK: - 外食不进缺口列表

extension PantryProfileTests {
    /// 外食小票的菜名不该出现在「还差档案」里：外食整个不参与蛋白质估算，
    /// 给一碗越南粉填每 100g 蛋白既没处用，又占着待填列表。
    func testDiningItemsExcludedFromGaps() {
        let diningId = UUID()
        let dining = Receipt(id: diningId, merchantName: "Pho 99", date: Date(), currency: .usd,
                             payerPersonId: UUID(), source: .photo, rawTotalMinor: 1650,
                             taxMinor: 0, tipMinor: 0, discountMinor: 0, rawOCRLayout: nil,
                             createdAt: Date(), updatedAt: Date(), category: .dining)
        let pho = ReceiptItem(id: UUID(), receiptId: diningId, name: "越南粉", quantity: 1,
                              amountMinor: 1650, sourceLineReference: "PHO TAI")

        let groceryItems = [item("SPINACH", amount: 129)]
        let gaps = PantryProfileResolver.gaps(receipts: [receipt(), dining],
                                              items: groceryItems + [pho], profiles: [])
        XCTAssertEqual(gaps.map(\.displayName), ["SPINACH"], "越南粉不该在列表里")
    }
}
