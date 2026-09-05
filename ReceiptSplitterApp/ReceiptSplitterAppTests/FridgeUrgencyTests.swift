import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class FridgeUrgencyTests: XCTestCase {
    private var pacificCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.calendar = pacificCalendar
        components.timeZone = pacificCalendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return pacificCalendar.date(from: components)!
    }

    private func batch(
        name: String,
        purchasedAt: Date,
        projectedFinishAt: Date?,
        source: PantryStockBatch.ProjectionSource,
        state: PantryStockBatch.State,
        record: PantryStockRecord? = nil
    ) -> PantryStockBatch {
        PantryStockBatch(
            id: UUID(),
            key: name,
            displayName: name,
            purchasedAt: purchasedAt,
            grams: 100,
            amountMinor: 100,
            projectedFinishAt: projectedFinishAt,
            projectionSource: source,
            record: record,
            state: state
        )
    }

    private func rows(_ batches: [PantryStockBatch], now: Date) -> [FridgeUrgencyRow] {
        FridgeUrgency.rows(from: batches, now: now, calendar: pacificCalendar)
    }

    func testConfirmedBatchesAreExcluded() {
        let now = date(2026, 9, 3)
        let id = UUID()
        let confirmed = PantryStockBatch(
            id: id,
            key: "SPINACH",
            displayName: "菠菜",
            purchasedAt: date(2026, 8, 26),
            grams: 100,
            amountMinor: 129,
            projectedFinishAt: date(2026, 8, 31),
            projectionSource: .shelfLife,
            record: PantryStockRecord(receiptItemId: id, finishedAt: now, wastedFraction: 0),
            state: .confirmed
        )
        XCTAssertTrue(rows([confirmed], now: now).isEmpty)
    }

    func testPresumedFinishedGoesToOverdueWithComputedOverrun() {
        let now = date(2026, 9, 3)
        let spinach = batch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 28),
            projectedFinishAt: date(2026, 9, 2),
            source: .shelfLife,
            state: .presumedFinished
        )
        let row = rows([spinach], now: now).first
        XCTAssertEqual(row?.group, .overdue)
        XCTAssertEqual(row?.elapsedDays, 6)
        XCTAssertEqual(row?.remainingDays, -1)
        XCTAssertEqual(row?.progress ?? -1, 1)
        XCTAssertEqual(row?.decisionCaption, "超了 1 天")
        XCTAssertEqual(row?.elapsedCaption, "买了 6 天")
        XCTAssertEqual(row?.sourceMark, "估")
        XCTAssertEqual(row?.opensOutcomeOnTap, true)
    }

    func testRemainingTwoDaysIsSoonAndOneMoreIsLater() {
        let now = date(2026, 9, 3)
        let chicken = batch(
            name: "鸡胸肉",
            purchasedAt: date(2026, 9, 1),
            projectedFinishAt: date(2026, 9, 4),
            source: .shelfLife,
            state: .inFridge
        )
        let eggs = batch(
            name: "鸡蛋",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: date(2026, 9, 28),
            source: .shelfLife,
            state: .inFridge
        )
        let boundarySoon = batch(
            name: "牛奶",
            purchasedAt: date(2026, 8, 29),
            projectedFinishAt: date(2026, 9, 5),
            source: .repurchaseCycle,
            state: .inFridge
        )
        let grouped = Dictionary(grouping: rows([chicken, eggs, boundarySoon], now: now), by: \.group)

        XCTAssertEqual(grouped[.soon]?.map(\.batch.displayName).sorted(), ["牛奶", "鸡胸肉"])
        XCTAssertEqual(grouped[.later]?.map(\.batch.displayName), ["鸡蛋"])
        XCTAssertEqual(grouped[.soon]?.first { $0.batch.displayName == "鸡胸肉" }?.decisionCaption, "还能放 1 天")
        XCTAssertEqual(grouped[.soon]?.first { $0.batch.displayName == "鸡胸肉" }?.elapsedCaption, "买了 2 天")
        XCTAssertEqual(grouped[.soon]?.first { $0.batch.displayName == "鸡胸肉" }?.progress ?? -1, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(grouped[.soon]?.first { $0.batch.displayName == "牛奶" }?.sourceMark, nil)
        XCTAssertEqual(grouped[.later]?.first?.opensOutcomeOnTap, false)
        XCTAssertEqual(grouped[.soon]?.first?.opensOutcomeOnTap, false)
    }

    func testUnknownCycleIsItsOwnGroupAndDoesNotInventProgress() {
        let now = date(2026, 9, 3)
        let rice = batch(
            name: "大米",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        let row = rows([rice], now: now).first
        XCTAssertEqual(row?.group, .unknown)
        XCTAssertEqual(row?.progress ?? -1, 0)
        XCTAssertEqual(row?.decisionCaption, "还没看出节奏")
        XCTAssertEqual(row?.elapsedCaption, "买了 3 天")
        XCTAssertNil(row?.sourceMark)
        XCTAssertEqual(row?.opensOutcomeOnTap, false)
    }

    func testProgressIsElapsedOverWindowNeverAUserSuppliedFraction() {
        let now = date(2026, 9, 3)
        let beef = batch(
            name: "牛香蕉腱",
            purchasedAt: date(2026, 8, 29),
            projectedFinishAt: date(2026, 9, 4),
            source: .shelfLife,
            state: .inFridge
        )
        let row = rows([beef], now: now).first
        XCTAssertEqual(row?.elapsedDays, 5)
        XCTAssertEqual(row?.remainingDays, 1)
        XCTAssertEqual(row?.progress ?? -1, 5.0 / 6.0, accuracy: 0.0001)
    }

    func testSectionsDropEmptyGroupsAndKeepUrgencyOrder() {
        let now = date(2026, 9, 3)
        let spinach = batch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 28),
            projectedFinishAt: date(2026, 9, 2),
            source: .shelfLife,
            state: .presumedFinished
        )
        let rice = batch(
            name: "大米",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        let sections = FridgeUrgency.sections(from: rows([rice, spinach], now: now))
        XCTAssertEqual(sections.map(\.group), [.overdue, .unknown])
        XCTAssertEqual(FridgeUrgencyGroup.overdue.title, "该吃了")
        XCTAssertEqual(FridgeUrgencyGroup.soon.title, "这两天")
        XCTAssertEqual(FridgeUrgencyGroup.later.title, "还早")
        XCTAssertEqual(FridgeUrgencyGroup.unknown.title, "说不准")
    }

    func testOverdueSortsMostOverdueFirst() {
        let now = date(2026, 9, 3)
        let mild = batch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 28),
            projectedFinishAt: date(2026, 9, 2),
            source: .shelfLife,
            state: .presumedFinished
        )
        let worse = batch(
            name: "鸡胸肉",
            purchasedAt: date(2026, 8, 26),
            projectedFinishAt: date(2026, 8, 29),
            source: .shelfLife,
            state: .presumedFinished
        )
        let names = rows([mild, worse], now: now).map(\.batch.displayName)
        XCTAssertEqual(names, ["鸡胸肉", "菠菜"])
    }

    func testDecisionCaptionIsTheRemainingNumberNeverTheElapsedPrefix() {
        let now = date(2026, 9, 3)
        let spinach = batch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 28),
            projectedFinishAt: date(2026, 9, 2),
            source: .shelfLife,
            state: .presumedFinished
        )
        let chicken = batch(
            name: "鸡胸肉",
            purchasedAt: date(2026, 9, 1),
            projectedFinishAt: date(2026, 9, 4),
            source: .shelfLife,
            state: .inFridge
        )
        let rice = batch(
            name: "大米",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        for row in rows([spinach, chicken, rice], now: now) {
            XCTAssertFalse(
                row.decisionCaption.contains("买了"),
                "决策句里夹进「买了」就会在窄行里把「还能放 N 天」挤成省略号：\(row.decisionCaption)"
            )
            XCTAssertFalse(row.decisionCaption.contains("·"))
            XCTAssertTrue(row.elapsedCaption.contains("买了") || row.elapsedCaption == "今天买的")
        }
    }

    func testZeroLengthWindowDoesNotDivideByZero() {
        let now = date(2026, 9, 3)
        let sameDay = date(2026, 9, 3)
        let row = rows([
            batch(
                name: "豆腐",
                purchasedAt: sameDay,
                projectedFinishAt: sameDay,
                source: .shelfLife,
                state: .inFridge
            )
        ], now: now).first
        XCTAssertEqual(row?.progress.isFinite, true)
        XCTAssertGreaterThanOrEqual(row?.progress ?? -1, 0)
        XCTAssertLessThanOrEqual(row?.progress ?? 2, 1)
    }

    func testPurchaseInTheFutureDoesNotProduceNegativeElapsedOrNaNProgress() {
        let now = date(2026, 9, 3)
        let row = rows([
            batch(
                name: "牛奶",
                purchasedAt: date(2026, 9, 10),
                projectedFinishAt: date(2026, 9, 17),
                source: .shelfLife,
                state: .inFridge
            )
        ], now: now).first
        XCTAssertEqual(row?.elapsedDays, 0)
        XCTAssertEqual(row?.progress.isNaN, false)
        XCTAssertEqual(row?.progress ?? -1, 0)
    }

    func testEmptyListProducesNoSections() {
        XCTAssertTrue(FridgeUrgency.sections(from: rows([], now: date(2026, 9, 3))).isEmpty)
    }

    func testProteinDemoVolumeKeepsEveryProgressFinite() {
        let now = date(2026, 9, 3)
        let ledger = proteinStyleLedger(now: now)
        let batches = ledger.pantryStockBatches(asOf: now)
        let listing = FridgeUrgency.listing(from: batches, now: now, calendar: pacificCalendar)
        XCTAssertFalse(listing.rows.filter { $0.group == .overdue }.isEmpty, "近 7 天超期还应留在该吃了")
        XCTAssertGreaterThan(listing.olderOverdueCount, 0, "八周账本必须把更早的超期从该吃了里拆出去")
        XCTAssertGreaterThan(
            listing.rows.count + listing.olderOverdueCount,
            8,
            "八周生鲜总量仍大，只是该吃了被截过"
        )
        XCTAssertFalse(listing.rows.contains { $0.group == .overdue && -$0.remainingDays > FridgeUrgency.recentOverdueDays })
        XCTAssertFalse(listing.rows.contains { !$0.progress.isFinite || $0.progress < 0 || $0.progress > 1 })
    }

    func testOverdueOlderThanAWeekLeavesTheEatNowList() {
        let now = date(2026, 9, 3)
        let justInside = batch(
            name: "牛奶",
            purchasedAt: date(2026, 8, 24),
            projectedFinishAt: date(2026, 8, 27),
            source: .repurchaseCycle,
            state: .presumedFinished
        )
        let justOutside = batch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 23),
            projectedFinishAt: date(2026, 8, 26),
            source: .shelfLife,
            state: .presumedFinished
        )
        let listing = FridgeUrgency.listing(from: [justInside, justOutside], now: now, calendar: pacificCalendar)
        XCTAssertEqual(listing.rows.map(\.batch.displayName), ["牛奶"])
        XCTAssertEqual(listing.rows.first?.decisionCaption, "超了 7 天")
        XCTAssertEqual(listing.olderOverdueCount, 1)
    }

    func testOlderOverdueHintWhenEatNowGroupWouldOtherwiseBeEmpty() {
        let now = date(2026, 9, 3)
        let ancient = batch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 1),
            projectedFinishAt: date(2026, 8, 6),
            source: .shelfLife,
            state: .presumedFinished
        )
        let listing = FridgeUrgency.listing(from: [ancient], now: now, calendar: pacificCalendar)
        XCTAssertTrue(listing.rows.isEmpty)
        XCTAssertEqual(listing.olderOverdueCount, 1)
        XCTAssertEqual(listing.olderOverdueHint, "另有 1 样更早的 · 用上面一次确认")
    }

    /// 跟快照 `fridge` 同一套八周买菜账本。
    private func proteinStyleLedger(now: Date) -> LedgerViewModel {
        let me = Person(
            id: UUID(),
            name: "我",
            themeColorHex: AppTheme.primaryHex,
            isSelf: true,
            createdAt: Date(timeIntervalSince1970: 0)
        )
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        for week in 0..<8 {
            let date = pacificCalendar.date(byAdding: .day, value: -(week * 7 + 1), to: now) ?? now
            let id = UUID()
            var lines: [(String, String, Int, PackSize?)] = [
                ("鸡胸肉", "KS CHKN BRST", 1299, PackSize(value: 3, unit: .lb)),
                ("菠菜", "SPINACH 1.29", 129, nil),
            ]
            if week % 2 == 0 {
                lines.append(("牛香蕉腱", "BEEF BANANA SHANK", 2827, PackSize(value: 2.1, unit: .lb)))
            }
            receipts.append(Receipt(
                id: id, merchantName: "99 Ranch Market #208", date: date,
                currency: .usd, payerPersonId: me.id, source: .photo,
                rawTotalMinor: lines.reduce(0) { $0 + $1.2 }, taxMinor: 0, tipMinor: 0,
                discountMinor: 0, rawOCRLayout: nil, createdAt: date, updatedAt: date,
                category: .groceries
            ))
            for (name, sourceLine, amount, weight) in lines {
                items.append(ReceiptItem(
                    id: UUID(), receiptId: id, name: name, quantity: 1,
                    amountMinor: amount, sourceLineReference: sourceLine, weight: weight
                ))
            }
        }
        let shares = items.map {
            ItemShare(id: UUID(), receiptItemId: $0.id, personId: me.id,
                      amountMinor: $0.amountMinor, isManualOverride: false)
        }
        return LedgerViewModel(
            selfPerson: me, people: [], initialBalances: [:],
            receipts: receipts, receiptItems: items, itemShares: shares
        )
    }
}
