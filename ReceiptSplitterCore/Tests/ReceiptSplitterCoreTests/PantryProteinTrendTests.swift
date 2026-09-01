import XCTest
@testable import ReceiptSplitterCore

final class PantryProteinTrendTests: XCTestCase {

    private let me = UUID()
    private let roommate = UUID()
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2   // 周一，跟 locale 无关，免得测试跟着机器设置飘
        return calendar
    }

    /// 固定基准：2026-06-01 是周一。
    private var anchor: Date { Date(timeIntervalSince1970: 1_780_272_000) }
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: anchor)!
    }

    private func receipt(_ id: UUID, _ date: Date, _ category: ReceiptCategory) -> Receipt {
        Receipt(id: id, merchantName: "M", date: date, currency: .usd, payerPersonId: me,
                source: .photo, rawTotalMinor: 0, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                rawOCRLayout: nil, createdAt: date, updatedAt: date, category: category)
    }

    private func item(_ receiptId: UUID, _ line: String, _ amount: Int,
                      weight: PackSize? = nil) -> ReceiptItem {
        ReceiptItem(id: UUID(), receiptId: receiptId, name: line, quantity: 1,
                    amountMinor: amount, sourceLineReference: line, weight: weight)
    }

    /// 鸡胸：3 lb = 1360.78 g，22.5% 蛋白 → 306.18 g
    private func chickenProfile() -> PantryProfile {
        let key = PantryItemKeyBuilder.make(sourceLine: "KS CHKN BRST", fallbackName: "")
        return PantryProfile(strictKey: key.strict, looseKey: key.loose, displayName: "鸡胸",
                             nutrition: PantryNutrition(proteinGramsPer100g: 22.5))
    }

    private func trend(receipts: [Receipt], items: [ReceiptItem], shares: [ItemShare] = [],
                       profiles: [PantryProfile], weeks: Int = 4, asOfDay: Int) -> [WeeklyProteinPoint] {
        PantryProteinTrend.weekly(receipts: receipts, items: items, shares: shares,
                                  profiles: profiles, selfPersonId: me, weeks: weeks,
                                  asOf: day(asOfDay), calendar: calendar)
    }

    private func grams(_ value: Decimal?) -> Double? {
        value.map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    // MARK: - 基本

    func testProteinLandsInTheRightWeek() {
        let id = UUID()
        let points = trend(receipts: [receipt(id, day(7), .groceries)],
                           items: [item(id, "KS CHKN BRST", 1299, weight: PackSize(value: 3, unit: .lb))],
                           profiles: [chickenProfile()], asOfDay: 21)
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(grams(points[1].proteinGrams) ?? 0, 306.18, accuracy: 0.1)
        XCTAssertEqual(points[0].proteinGrams, 0)
        XCTAssertEqual(points[3].proteinGrams, 0)
    }

    /// 没填营养的商品不计入蛋白质，但要计入覆盖率的分母——
    /// 不然覆盖率永远是 100%，这个数就没用了。
    func testUnprofiledItemLowersCoverage() {
        let id = UUID()
        let items = [item(id, "KS CHKN BRST", 1000, weight: PackSize(value: 3, unit: .lb)),
                     item(id, "MYSTERY SNACK", 1000)]
        let points = trend(receipts: [receipt(id, day(0), .groceries)], items: items,
                           profiles: [chickenProfile()], asOfDay: 0)
        let week = points.last!
        XCTAssertEqual(grams(week.proteinGrams) ?? 0, 306.18, accuracy: 0.1)
        XCTAssertEqual(week.grocerySpendMinor, 2000)
        XCTAssertEqual(week.coveredSpendMinor, 1000)
        XCTAssertEqual(week.coverage ?? 0, 0.5, accuracy: 0.001)
    }

    func testCoverageNilWhenNoGroceriesThatWeek() {
        XCTAssertNil(trend(receipts: [], items: [], profiles: [], asOfDay: 0).last!.coverage)
    }

    // MARK: - 分账：只算自己那份

    /// 一张票分给我和室友，蛋白质只能算我那份。
    func testProteinScaledByMyShare() {
        let id = UUID()
        let chicken = item(id, "KS CHKN BRST", 1200, weight: PackSize(value: 3, unit: .lb))
        let shares = [
            ItemShare(id: UUID(), receiptItemId: chicken.id, personId: me, amountMinor: 400, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: chicken.id, personId: roommate, amountMinor: 800, isManualOverride: false)
        ]
        let points = trend(receipts: [receipt(id, day(0), .groceries)], items: [chicken],
                           shares: shares, profiles: [chickenProfile()], asOfDay: 0)
        XCTAssertEqual(grams(points.last!.proteinGrams) ?? 0, 102.06, accuracy: 0.1, "只有 1/3 是我的")
        XCTAssertEqual(points.last!.grocerySpendMinor, 400)
    }

    /// 完全不属于我的项目一克都不算。
    func testItemsFullyOwnedByOthersContributeNothing() {
        let id = UUID()
        let chicken = item(id, "KS CHKN BRST", 1200, weight: PackSize(value: 3, unit: .lb))
        let shares = [ItemShare(id: UUID(), receiptItemId: chicken.id, personId: roommate,
                                amountMinor: 1200, isManualOverride: false)]
        let points = trend(receipts: [receipt(id, day(0), .groceries)], items: [chicken],
                           shares: shares, profiles: [chickenProfile()], asOfDay: 0)
        XCTAssertEqual(points.last!.proteinGrams, 0)
        XCTAssertEqual(points.last!.grocerySpendMinor, 0)
    }

    /// 没有任何分账记录时按全是自己的算（还没分账的单人账本）。
    func testNoSharesMeansAllMine() {
        let id = UUID()
        let points = trend(receipts: [receipt(id, day(0), .groceries)],
                           items: [item(id, "KS CHKN BRST", 1200, weight: PackSize(value: 3, unit: .lb))],
                           profiles: [chickenProfile()], asOfDay: 0)
        XCTAssertEqual(grams(points.last!.proteinGrams) ?? 0, 306.18, accuracy: 0.1)
    }

    // MARK: - 外食

    /// 外食不参与蛋白质计算，只计次——但必须计到，否则趋势会被误读。
    func testDiningCountedButNotEstimated() {
        let grocery = UUID(), dining = UUID()
        let receipts = [receipt(grocery, day(0), .groceries), receipt(dining, day(1), .dining)]
        let items = [item(grocery, "KS CHKN BRST", 1200, weight: PackSize(value: 3, unit: .lb)),
                     item(dining, "PAD THAI", 1600)]
        let points = trend(receipts: receipts, items: items, profiles: [chickenProfile()], asOfDay: 0)
        let week = points.last!
        XCTAssertEqual(week.diningReceiptCount, 1)
        XCTAssertEqual(week.grocerySpendMinor, 1200, "外食的钱不算进食品采购口径")
        XCTAssertEqual(grams(week.proteinGrams) ?? 0, 306.18, accuracy: 0.1)
    }

    /// 非食品分类既不算蛋白质也不算外食。
    func testNonFoodCategoriesIgnored() {
        let id = UUID()
        let points = trend(receipts: [receipt(id, day(0), .home)],
                           items: [item(id, "LIGHT BULB", 999)],
                           profiles: [], asOfDay: 0)
        XCTAssertEqual(points.last!.grocerySpendMinor, 0)
        XCTAssertEqual(points.last!.diningReceiptCount, 0)
    }

    // MARK: - 4 周滚动

    /// 滚动平均要够 4 周才给——头几周点太少，平均出来是个假的平稳值。
    func testRollingNeedsFourWeeks() {
        let points = trend(receipts: [], items: [], profiles: [], weeks: 5, asOfDay: 28)
        XCTAssertNil(points[0].rollingProteinGrams)
        XCTAssertNil(points[2].rollingProteinGrams)
        XCTAssertNotNil(points[3].rollingProteinGrams)
    }

    /// 低频商品让单周乱跳，滚动平均把它摊平——这正是只看滚动值的理由。
    func testRollingSmoothsALumpyPurchase() {
        let id = UUID()
        let receipts = [receipt(id, day(0), .groceries)]
        let items = [item(id, "KS CHKN BRST", 1200, weight: PackSize(value: 12, unit: .lb))]
        let points = trend(receipts: receipts, items: items, profiles: [chickenProfile()],
                           weeks: 4, asOfDay: 21)

        XCTAssertEqual(grams(points[0].proteinGrams) ?? 0, 1224.7, accuracy: 1.0, "全砸在第一周")
        XCTAssertEqual(points[3].proteinGrams, 0, "后面三周一克没买")
        XCTAssertEqual(grams(points[3].rollingProteinGrams) ?? 0, 306.18, accuracy: 0.5,
                       "摊到四周正好是每周 3 lb 的量")
    }

    // MARK: - 边界

    func testZeroWeeksYieldsNothing() {
        XCTAssertTrue(trend(receipts: [], items: [], profiles: [], weeks: 0, asOfDay: 0).isEmpty)
    }

    /// 窗口之外的老小票不能漏进来。
    func testPurchasesOutsideWindowExcluded() {
        let id = UUID()
        let points = trend(receipts: [receipt(id, day(-70), .groceries)],
                           items: [item(id, "KS CHKN BRST", 1200, weight: PackSize(value: 3, unit: .lb))],
                           profiles: [chickenProfile()], weeks: 4, asOfDay: 0)
        XCTAssertTrue(points.allSatisfy { $0.proteinGrams == 0 })
    }

    func testWeeksAreConsecutiveAndAscending() {
        let points = trend(receipts: [], items: [], profiles: [], weeks: 6, asOfDay: 0)
        XCTAssertEqual(points.count, 6)
        for (earlier, later) in zip(points, points.dropFirst()) {
            XCTAssertEqual(calendar.dateComponents([.day], from: earlier.weekStart, to: later.weekStart).day, 7)
        }
    }
}
