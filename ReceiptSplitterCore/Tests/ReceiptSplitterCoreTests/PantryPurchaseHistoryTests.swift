import XCTest
@testable import ReceiptSplitterCore

final class PantryPurchaseHistoryTests: XCTestCase {

    private let calendar = Calendar.current

    private func day(_ offsetFromStart: Int) -> Date {
        calendar.date(byAdding: .day, value: offsetFromStart, to: Self.start)!
    }
    private static let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))

    private func receipt(_ id: UUID, _ date: Date) -> Receipt {
        Receipt(id: id, merchantName: "99 Ranch", date: date, currency: .usd,
                payerPersonId: UUID(), source: .photo, rawTotalMinor: 0, taxMinor: 0,
                tipMinor: 0, discountMinor: 0, rawOCRLayout: nil,
                createdAt: date, updatedAt: date)
    }

    private func item(_ receiptId: UUID, line: String, amount: Int,
                      quantity: Decimal = 1, weight: PackSize? = nil) -> ReceiptItem {
        ReceiptItem(id: UUID(), receiptId: receiptId, name: line, quantity: quantity,
                    amountMinor: amount, sourceLineReference: line, weight: weight)
    }

    /// 每 7 天买一次鸡胸，买了 5 次。
    private func weeklyChickenLedger() -> ([Receipt], [ReceiptItem]) {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for week in 0..<5 {
            let id = UUID()
            receipts.append(receipt(id, day(week * 7)))
            items.append(item(id, line: "KS CHKN BRST", amount: 1299,
                              weight: PackSize(value: 3, unit: .lb)))
        }
        return (receipts, items)
    }

    // MARK: - 归并

    /// 缩写和品牌不同的两行要落到同一个商品上。
    func testDifferentWordingsMergeIntoOneProduct() {
        let a = UUID(), b = UUID()
        let receipts = [receipt(a, day(0)), receipt(b, day(7))]
        let items = [item(a, line: "KS ORG CHKN BRST", amount: 1299),
                     item(b, line: "CHICKEN BREAST", amount: 1199)]

        let products = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(14))
        XCTAssertEqual(products.count, 1, "缩写展开 + 去品牌之后应该是同一个商品")
        XCTAssertEqual(products[0].key, "CHICKEN BREAST")
        XCTAssertEqual(products[0].purchaseCount, 2)
    }

    /// 同一张票上买两条一样的东西：算两笔采购，但只算**一个**复购日期。
    func testSameDayDuplicatesCountOnceForInterval() {
        let a = UUID(), b = UUID()
        let receipts = [receipt(a, day(0)), receipt(b, day(10))]
        let items = [item(a, line: "BEEF SHANK", amount: 2827),
                     item(a, line: "BEEF SHANK", amount: 3540),
                     item(b, line: "BEEF SHANK", amount: 3110)]

        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(10))[0]
        XCTAssertEqual(product.purchaseCount, 3)
        XCTAssertEqual(product.distinctPurchaseDates.count, 2)
        XCTAssertEqual(product.averageIntervalDays, 10)
        XCTAssertEqual(product.totalSpendMinor, 9477)
    }

    // MARK: - 克数来源的两种语义

    /// 按磅副行的重量是「这一笔称了多少」，**不能再乘件数**。
    func testWeighedItemGramsNotMultipliedByQuantity() {
        let id = UUID()
        let items = [item(id, line: "BEEF SHANK", amount: 2827, quantity: 3,
                          weight: PackSize(value: 2, unit: .lb))]
        let product = PantryPurchaseHistory.products(receipts: [receipt(id, day(0))], items: items, asOf: day(7))[0]
        XCTAssertEqual(product.totalGrams.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0,
                       907.18, accuracy: 0.01, "2 lb 是称出来的总重，不该再乘 3")
    }

    /// 商品名里的包装规格是「每件多少」，要乘件数。
    func testPackagedItemGramsMultipliedByQuantity() {
        let id = UUID()
        let items = [item(id, line: "CHIPS 16 OZ", amount: 998, quantity: 2)]
        let product = PantryPurchaseHistory.products(receipts: [receipt(id, day(0))], items: items, asOf: day(7))[0]
        XCTAssertEqual(product.totalGrams.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0,
                       907.18, accuracy: 0.01, "16 oz/件 × 2 件")
    }

    /// 累计克数缺一笔就整体为 nil：拿有克数的部分求和会得到一个看不出偏低的数。
    func testMissingGramsMakesCumulativeTotalNil() {
        let a = UUID(), b = UUID()
        let receipts = [receipt(a, day(0)), receipt(b, day(7))]
        let items = [item(a, line: "SPINACH", amount: 129, weight: PackSize(value: 1, unit: .lb)),
                     item(b, line: "SPINACH", amount: 139)]
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(14))[0]
        XCTAssertNil(product.totalGrams, "有一笔不知道多少克，累计量就是不知道")
        // 但速率的分子只有第一笔（最后一笔还在冰箱里），那一笔克数是全的，所以算得出。
        XCTAssertEqual(product.weeklyGrams ?? 0, 453.59, accuracy: 0.01)
    }

    /// 缺克数的那笔一旦进了分子（不再是最后一笔），速率就必须变成 nil。
    func testMissingGramsInCompletedCycleMakesRateNil() {
        let a = UUID(), b = UUID(), c = UUID()
        let receipts = [receipt(a, day(0)), receipt(b, day(7)), receipt(c, day(14))]
        let items = [item(a, line: "SPINACH", amount: 129, weight: PackSize(value: 1, unit: .lb)),
                     item(b, line: "SPINACH", amount: 139),
                     item(c, line: "SPINACH", amount: 149, weight: PackSize(value: 1, unit: .lb))]
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(14))[0]
        XCTAssertNil(product.weeklyGrams)
        XCTAssertNotNil(product.weeklySpendMinor, "钱是全的，花费速率照算")
    }

    // MARK: - 速率

    /// 每周 3 lb 鸡胸买 5 周，周均就该是 3 lb ≈ 1360 g。
    ///
    /// 这是整个速率口径的支点：5 笔采购只跨了 **4** 个周期。
    /// 拿 5 笔的量除 4 周的时间会凭空高出 25%，所以分子必须扣掉最后一笔
    /// ——那袋还在冰箱里没吃。
    func testWeeklyRateMatchesActualCadence() {
        let (receipts, items) = weeklyChickenLedger()
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(28))[0]
        XCTAssertEqual(product.observedSpanDays, 28)
        XCTAssertEqual(product.weeklyGrams ?? 0, 1360.78, accuracy: 1.0)
        XCTAssertEqual(product.averageIntervalDays ?? 0, 7, accuracy: 0.01)
    }

    /// 速率按**已走完的周期**算，所以之后隔了多久没买都不改变它——
    /// 那段时间是在吃存货，不是吃得少了。过时与否交给 `daysSinceLastPurchase` 表达。
    func testRateIsStableAsTimePassesWithoutNewPurchases() {
        let (receipts, items) = weeklyChickenLedger()
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(56))[0]
        XCTAssertEqual(product.weeklyGrams ?? 0, 1360.78, accuracy: 1.0)
        XCTAssertEqual(product.daysSinceLastPurchase, 28, "但要看得出已经 4 周没买了")
    }

    // MARK: - 置信度

    func testSinglePurchaseGivesNoRate() {
        let id = UUID()
        let items = [item(id, line: "SAFFRON", amount: 1999)]
        let product = PantryPurchaseHistory.products(receipts: [receipt(id, day(0))], items: items, asOf: day(30))[0]
        XCTAssertEqual(product.confidence, .insufficient)
        XCTAssertNil(product.averageIntervalDays)
        XCTAssertNil(product.weeklyGrams, "一个周期都没走完，给不出速率")
        XCTAssertNil(product.weeklySpendMinor)
    }

    func testTwoPurchasesAreRoughOnly() {
        let a = UUID(), b = UUID()
        let receipts = [receipt(a, day(0)), receipt(b, day(7))]
        let items = [item(a, line: "SPINACH", amount: 129), item(b, line: "SPINACH", amount: 139)]
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(14))[0]
        XCTAssertEqual(product.confidence, .rough)
    }

    func testFrequentPurchasesOverLongSpanAreUsable() {
        let (receipts, items) = weeklyChickenLedger()
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(28))[0]
        XCTAssertEqual(product.confidence, .usable, "5 次 / 28 天，远超两个复购周期")
    }

    /// 低频商品：买了 4 次但每次隔 6 周，观察时长还不到两个周期时不能算可用。
    func testLowFrequencyItemStaysRoughUntilSpanCoversTwoCycles() {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for index in 0..<4 {
            let id = UUID()
            receipts.append(receipt(id, day(index * 42)))
            items.append(item(id, line: "RICE 5 LB", amount: 1299))
        }
        // 跨度 126 天，平均间隔 42 天 → 126 >= 84，够了
        let usable = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(126))[0]
        XCTAssertEqual(usable.confidence, .usable)

        // 只看前两次（间隔 42 天），观察 50 天 < 84 天
        let early = PantryPurchaseHistory.products(receipts: Array(receipts.prefix(2)),
                                                  items: Array(items.prefix(2)), asOf: day(50))[0]
        XCTAssertEqual(early.confidence, .rough)
    }

    // MARK: - 边界

    func testEmptyLedgerYieldsNoProducts() {
        XCTAssertTrue(PantryPurchaseHistory.products(receipts: [], items: [], asOf: day(0)).isEmpty)
    }

    /// 商品行指向一张不存在的小票时跳过，不能崩也不能算进去。
    func testOrphanItemIsSkipped() {
        let items = [item(UUID(), line: "SPINACH", amount: 129)]
        XCTAssertTrue(PantryPurchaseHistory.products(receipts: [], items: items, asOf: day(0)).isEmpty)
    }

    /// 只买过一天：没有完整周期，速率一律 nil，绝不能是 0 或除零出来的 inf。
    func testSingleDayGivesNoSpanAndNoRate() {
        let id = UUID()
        let items = [item(id, line: "SPINACH", amount: 129), item(id, line: "SPINACH", amount: 139)]
        let product = PantryPurchaseHistory.products(receipts: [receipt(id, day(0))], items: items, asOf: day(0))[0]
        XCTAssertNil(product.observedSpanDays)
        XCTAssertNil(product.weeklySpendMinor)
        XCTAssertNil(product.weeklyQuantity)
        XCTAssertEqual(product.totalSpendMinor, 268, "但累计花费照样要算")
    }

    /// 同一天的重复采购不能被当成分子里的「已吃掉」部分。
    func testDuplicatesOnLastDayExcludedFromRate() {
        let a = UUID(), b = UUID()
        let receipts = [receipt(a, day(0)), receipt(b, day(7))]
        let items = [item(a, line: "SPINACH", amount: 100),
                     item(b, line: "SPINACH", amount: 200),
                     item(b, line: "SPINACH", amount: 300)]
        let product = PantryPurchaseHistory.products(receipts: receipts, items: items, asOf: day(7))[0]
        XCTAssertEqual(product.weeklySpendMinor ?? 0, 100, accuracy: 0.01,
                       "最后一天买的两笔都还在冰箱里，分子只有第一天那 100")
    }
}
