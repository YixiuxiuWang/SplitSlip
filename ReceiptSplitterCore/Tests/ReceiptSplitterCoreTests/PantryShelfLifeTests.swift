import XCTest
@testable import ReceiptSplitterCore

final class PantryShelfLifeTests: XCTestCase {

    private static let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Self.start)!
    }

    private func receipt(_ id: UUID, _ date: Date) -> Receipt {
        Receipt(id: id, merchantName: "99 Ranch", date: date, currency: .usd, payerPersonId: UUID(),
                source: .photo, rawTotalMinor: 0, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                rawOCRLayout: nil, createdAt: date, updatedAt: date, category: .groceries)
    }

    private func item(_ receiptId: UUID, _ name: String, _ line: String) -> ReceiptItem {
        ReceiptItem(id: UUID(), receiptId: receiptId, name: name, quantity: 1,
                    amountMinor: 999, sourceLineReference: line)
    }

    // MARK: - 常识表

    func testShelfLifeByFoodType() {
        XCTAssertEqual(PantryShelfLife.days(name: "三文鱼", sourceLine: "SALMON FILLET"), 2)
        XCTAssertEqual(PantryShelfLife.days(name: "鸡胸肉", sourceLine: "KS CHKN BRST"), 3)
        XCTAssertEqual(PantryShelfLife.days(name: "菠菜", sourceLine: "SPINACH"), 5)
        XCTAssertEqual(PantryShelfLife.days(name: "全脂牛奶", sourceLine: "MILK 1 GAL"), 7)
        XCTAssertEqual(PantryShelfLife.days(name: "鸡蛋", sourceLine: "PASTURE EGGS"), 28)
    }

    /// 不是生鲜的没有保质期概念——米油酱本来就不该进冰箱视图。
    func testNonPerishableHasNoShelfLife() {
        XCTAssertNil(PantryShelfLife.days(name: "大米", sourceLine: "RICE 5 LB"))
        XCTAssertNil(PantryShelfLife.days(name: "酱油", sourceLine: "SOY SAUCE"))
    }

    /// 判定得出是生鲜、但没命中具体条目的走兜底。
    func testUnknownPerishableFallsBack() {
        XCTAssertEqual(PantryShelfLife.days(name: "某种蔬菜", sourceLine: "MYSTERY PRODUCE"), 7)
    }

    // MARK: - 冷启动：买过一次也要有推断

    /// **这是这次要修的核心问题**：只买过一次时原来完全没有推断日期，
    /// 用户得手动拖每一根。现在按保质期给。
    func testSinglePurchaseStillGetsProjection() {
        let id = UUID()
        let batches = PantryStockCalculator.batches(
            receipts: [receipt(id, day(0))],
            items: [item(id, "菠菜", "SPINACH")],
            records: [], profiles: [], asOf: day(1))

        XCTAssertEqual(batches[0].projectedFinishAt, day(5), "叶菜按 5 天")
        XCTAssertEqual(batches[0].projectionSource, .shelfLife)
        XCTAssertEqual(batches[0].state, .inFridge)
    }

    // MARK: - min(复购间隔, 保质期)

    /// 复购间隔 40 天不代表那把菠菜活了 40 天——它早烂了。取保质期。
    func testSpoilageWinsOverLongRepurchaseGap() {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for n in 0..<3 {
            let id = UUID()
            receipts.append(receipt(id, day(n * 40)))
            items.append(item(id, "菠菜", "SPINACH"))
        }
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [], profiles: [], asOf: day(81))
        let newest = batches.first { $0.purchasedAt == day(80) }!
        XCTAssertEqual(newest.projectedFinishAt, day(85), "40 天的复购间隔让位给 5 天保质期")
        XCTAssertEqual(newest.projectionSource, .shelfLife)
    }

    /// 反过来：买得比保质期还勤，说明还没坏就吃完了，取复购间隔。
    func testFastRepurchaseWinsOverShelfLife() {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for n in 0..<3 {
            let id = UUID()
            receipts.append(receipt(id, day(n * 2)))
            items.append(item(id, "鸡蛋", "PASTURE EGGS"))
        }
        let batches = PantryStockCalculator.batches(receipts: receipts, items: items,
                                                    records: [], profiles: [], asOf: day(5))
        let newest = batches.first { $0.purchasedAt == day(4) }!
        XCTAssertEqual(newest.projectedFinishAt, day(6), "2 天一买，轮不到 28 天的保质期")
        XCTAssertEqual(newest.projectionSource, .repurchaseCycle)
    }

    /// 用户确认过的仍然压倒一切推断。
    func testUserRecordStillWins() {
        let id = UUID()
        let spinach = item(id, "菠菜", "SPINACH")
        let record = PantryStockRecord(receiptItemId: spinach.id, finishedAt: day(2))
        let batches = PantryStockCalculator.batches(
            receipts: [receipt(id, day(0))], items: [spinach],
            records: [record], profiles: [], asOf: day(3))
        XCTAssertEqual(batches[0].finishAt, day(2))
        XCTAssertEqual(batches[0].state, .confirmed)
    }
}
