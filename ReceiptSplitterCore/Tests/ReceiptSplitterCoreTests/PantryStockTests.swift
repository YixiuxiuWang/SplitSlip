import XCTest
@testable import ReceiptSplitterCore

final class PantryStockTests: XCTestCase {

    private let calendar = Calendar.current
    private static let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Self.start)!
    }

    private func receipt(_ id: UUID, _ date: Date, _ category: ReceiptCategory = .groceries) -> Receipt {
        Receipt(id: id, merchantName: "99 Ranch", date: date, currency: .usd, payerPersonId: UUID(),
                source: .photo, rawTotalMinor: 0, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                rawOCRLayout: nil, createdAt: date, updatedAt: date, category: category)
    }

    private func item(_ receiptId: UUID, _ name: String, _ line: String,
                      amount: Int = 1299, weight: PackSize? = nil) -> ReceiptItem {
        ReceiptItem(id: UUID(), receiptId: receiptId, name: name, quantity: 1,
                    amountMinor: amount, sourceLineReference: line, weight: weight)
    }

    /// 每 7 天买一次鸡胸，买了 4 次。
    private func weeklyChicken() -> ([Receipt], [ReceiptItem]) {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for week in 0..<4 {
            let id = UUID()
            receipts.append(receipt(id, day(week * 7)))
            items.append(item(id, "鸡胸肉", "KS CHKN BRST", weight: PackSize(value: 3, unit: .lb)))
        }
        return (receipts, items)
    }

    // MARK: - 该不该进冰箱

    /// 生鲜进，干货不进——这条分界决定这个功能是活是死。
    func testPerishableClassification() {
        XCTAssertTrue(PantryPerishability.isPerishable(name: "鸡胸肉", sourceLine: "KS CHKN BRST"))
        XCTAssertTrue(PantryPerishability.isPerishable(name: "菠菜", sourceLine: "SPINACH"))
        XCTAssertTrue(PantryPerishability.isPerishable(name: "豆腐切片", sourceLine: "TOFU SLICES"))
        XCTAssertFalse(PantryPerishability.isPerishable(name: "大米", sourceLine: "RICE 5 LB"))
        XCTAssertFalse(PantryPerishability.isPerishable(name: "酱油", sourceLine: "SOY SAUCE"))
        XCTAssertFalse(PantryPerishability.isPerishable(name: "纸巾", sourceLine: "TISSUE"))
    }

    /// 两边都命中时按「不会坏」算：错放进来天天骚扰，漏掉只是少条提醒。
    func testStableWinsOverPerishableOnAmbiguousNames() {
        XCTAssertFalse(PantryPerishability.isPerishable(name: "牛肉酱", sourceLine: "BEEF SAUCE"))
        XCTAssertFalse(PantryPerishability.isPerishable(name: "冷冻鸡块", sourceLine: "FROZEN CHICKEN"))
    }

    func testNonPerishableExcludedByDefault() {
        let id = UUID()
        let receipts = [receipt(id, day(0))]
        let items = [item(id, "大米", "RICE 5 LB"), item(id, "鸡胸肉", "KS CHKN BRST")]
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [], profiles: [], asOf: day(1))
        XCTAssertEqual(batches.map(\.displayName), ["鸡胸肉"])

        let all = PantryStockCalculator.batches(receipts: receipts, items: items, records: [],
                                                profiles: [], asOf: day(1), includeNonPerishable: true)
        XCTAssertEqual(Set(all.map(\.displayName)), ["鸡胸肉", "大米"])
    }

    /// 外食小票不进冰箱——那顿已经吃掉了。
    func testDiningNotInFridge() {
        let id = UUID()
        let batches = PantryStockCalculator.batches(
            receipts: [receipt(id, day(0), .dining)],
            items: [item(id, "牛肉面", "BEEF NOODLE")],
            records: [], profiles: [], asOf: day(1))
        XCTAssertTrue(batches.isEmpty)
    }

    // MARK: - 推断吃完日期

    /// 推断的吃完日期 = 买进来 + 平均复购间隔。
    /// **下一次采购就是上一批吃完的信号**，跟速率口径是同一个模型。
    func testProjectedFinishUsesRepurchaseCycle() {
        let (receipts, items) = weeklyChicken()
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [], profiles: [], asOf: day(21))
        let latest = batches.first!
        XCTAssertEqual(latest.purchasedAt, day(21))
        XCTAssertEqual(latest.projectedFinishAt, day(28), "7 天一个周期")
        XCTAssertEqual(latest.state, .inFridge)
    }

    /// 早该吃完但没确认的，标成 presumedFinished，别一直挂在冰箱里。
    func testOldBatchPresumedFinished() {
        let (receipts, items) = weeklyChicken()
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [], profiles: [], asOf: day(21))
        XCTAssertEqual(batches.last!.purchasedAt, day(0))
        XCTAssertEqual(batches.last!.state, .presumedFinished)
    }

    /// 只买过一次就没有周期，推不出吃完日期——**不能瞎给一个**。
    func testSinglePurchaseHasNoProjection() {
        let id = UUID()
        let batches = PantryStockCalculator.batches(
            receipts: [receipt(id, day(0))],
            items: [item(id, "牛香蕉腱", "BEEF BANANA SHANK")],
            records: [], profiles: [], asOf: day(3))
        XCTAssertNil(batches[0].projectedFinishAt)
        XCTAssertEqual(batches[0].state, .unknownCycle)
    }

    // MARK: - 用户确认优先

    /// 用户拖过时间轴之后，以他说的为准，推断值让位。
    func testUserRecordOverridesProjection() {
        let (receipts, items) = weeklyChicken()
        let newest = items.last!
        let record = PantryStockRecord(receiptItemId: newest.id, finishedAt: day(24), wastedFraction: 0.25)
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [record], profiles: [], asOf: day(21))
        let confirmed = batches.first { $0.id == newest.id }!
        XCTAssertEqual(confirmed.state, .confirmed)
        XCTAssertEqual(confirmed.finishAt, day(24), "以用户拖到的日期为准，不是推断的 day(28)")
        XCTAssertEqual(confirmed.remainingFraction(asOf: day(21)), 0, "确认过就是没了")
    }

    func testRemainingFractionDecaysOverCycle() {
        let (receipts, items) = weeklyChicken()
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [], profiles: [], asOf: day(21))
        let latest = batches.first!
        XCTAssertEqual(latest.remainingFraction(asOf: day(21)), 1.0, accuracy: 0.01, "刚买")
        XCTAssertEqual(latest.remainingFraction(asOf: day(24)), 0.57, accuracy: 0.02, "过了一半多")
        XCTAssertEqual(latest.remainingFraction(asOf: day(28)), 0.0, accuracy: 0.01, "到期")
        XCTAssertEqual(latest.remainingFraction(asOf: day(40)), 0.0, accuracy: 0.01, "过期不会变负")
    }

    /// 浪费率是这个功能存在的目的：攒够样本就拿系数直接推，库存转后台。
    func testWasteRateNeedsEnoughSamples() {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for week in 0..<10 {
            let id = UUID()
            receipts.append(receipt(id, day(week * 7)))
            items.append(item(id, "菠菜", "SPINACH", weight: PackSize(value: 1, unit: .lb)))
        }
        // 每批扔掉 20%
        let records = items.map {
            PantryStockRecord(receiptItemId: $0.id, finishedAt: day(3), wastedFraction: 0.2)
        }
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: records, profiles: [], asOf: day(70))
        XCTAssertEqual(PantryStockCalculator.wasteRate(batches: batches) ?? 0, 0.2, accuracy: 0.001)

        XCTAssertNil(PantryStockCalculator.wasteRate(batches: Array(batches.prefix(3))),
                     "三条记录不能当规律")
    }

    // MARK: - 存盘

    func testStockRecordRoundTrips() throws {
        let record = PantryStockRecord(receiptItemId: UUID(), finishedAt: day(5), wastedFraction: 0.3)
        let decoded = try JSONDecoder().decode(PantryStockRecord.self,
                                               from: JSONEncoder().encode(record))
        XCTAssertEqual(decoded, record)
    }

    func testWastedFractionClampedToUnitRange() {
        XCTAssertEqual(PantryStockRecord(receiptItemId: UUID(), finishedAt: Date(), wastedFraction: 5).wastedFraction, 1)
        XCTAssertEqual(PantryStockRecord(receiptItemId: UUID(), finishedAt: Date(), wastedFraction: -2).wastedFraction, 0)
    }

    /// 加 source 之前存的档案一律当手填——估算永远不该覆盖用户填的数。
    func testLegacyProfileDecodesAsManual() throws {
        let json = """
        {"id":"\(UUID().uuidString)","strictKey":"SPINACH","looseKey":"SPINACH",
         "displayName":"菠菜","updatedAt":774000000}
        """
        let profile = try JSONDecoder().decode(PantryProfile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.source, .manual)
    }
}
