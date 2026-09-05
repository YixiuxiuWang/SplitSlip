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

    private func confirmedBatch(
        name: String,
        purchasedAt: Date,
        projectedFinishAt: Date?,
        finishedAt: Date,
        updatedAt: Date,
        wastedFraction: Decimal = 0
    ) -> PantryStockBatch {
        let id = UUID()
        return batch(
            name: name,
            purchasedAt: purchasedAt,
            projectedFinishAt: projectedFinishAt,
            source: .shelfLife,
            state: .confirmed,
            record: PantryStockRecord(
                receiptItemId: id,
                finishedAt: finishedAt,
                wastedFraction: wastedFraction,
                updatedAt: updatedAt
            ),
            id: id
        )
    }

    private func batch(
        name: String,
        purchasedAt: Date,
        projectedFinishAt: Date?,
        source: PantryStockBatch.ProjectionSource,
        state: PantryStockBatch.State,
        record: PantryStockRecord? = nil,
        id: UUID = UUID()
    ) -> PantryStockBatch {
        PantryStockBatch(
            id: id,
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

    func testConfirmedWithinRecentWindowAppearsAsDone() {
        let now = date(2026, 9, 3)
        let confirmed = confirmedBatch(
            name: "豆腐",
            purchasedAt: date(2026, 8, 24),
            projectedFinishAt: date(2026, 8, 27),
            finishedAt: date(2026, 9, 2),
            updatedAt: date(2026, 9, 2)
        )
        let listing = FridgeUrgency.listing(
            from: [confirmed],
            now: now,
            calendar: pacificCalendar,
            lastGroceryReceiptAt: date(2026, 9, 1)
        )
        XCTAssertEqual(listing.rows.map(\.batch.displayName), ["豆腐"])
        XCTAssertEqual(listing.rows.first?.group, .done)
        XCTAssertEqual(listing.rows.first?.decisionCaption, "9月2日")
        XCTAssertEqual(listing.rows.first?.elapsedCaption, "")
        XCTAssertEqual(listing.rows.first?.progress ?? -1, 1)
        XCTAssertNil(listing.rows.first?.sourceMark, "确认之后日期不再是推断，「估」应消失")
        XCTAssertEqual(FridgeListGroup.done.title, "已吃完")
        XCTAssertEqual(listing.olderCompletedCount, 0)
    }

    func testConfirmedBeforeLastReceiptLeavesTheDoneList() {
        let now = date(2026, 9, 3)
        let stale = confirmedBatch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 20),
            projectedFinishAt: date(2026, 8, 25),
            finishedAt: date(2026, 8, 25),
            updatedAt: date(2026, 8, 30)
        )
        let listing = FridgeUrgency.listing(
            from: [stale],
            now: now,
            calendar: pacificCalendar,
            lastGroceryReceiptAt: date(2026, 9, 1)
        )
        XCTAssertTrue(listing.rows.isEmpty)
        XCTAssertEqual(listing.olderCompletedCount, 1)
        XCTAssertEqual(listing.olderCompletedHint, "另有 1 样更早吃完的")
    }

    func testCompletedWindowCapsAtOneWeekWhenNobodyHasLogged() {
        let now = date(2026, 9, 3)
        let lastReceipt = date(2026, 8, 10)
        let recent = confirmedBatch(
            name: "牛奶",
            purchasedAt: date(2026, 8, 20),
            projectedFinishAt: date(2026, 8, 27),
            finishedAt: date(2026, 8, 28),
            updatedAt: date(2026, 8, 28)
        )
        let ancient = confirmedBatch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 12),
            projectedFinishAt: date(2026, 8, 17),
            finishedAt: date(2026, 8, 20),
            updatedAt: date(2026, 8, 20)
        )
        let listing = FridgeUrgency.listing(
            from: [recent, ancient],
            now: now,
            calendar: pacificCalendar,
            lastGroceryReceiptAt: lastReceipt
        )
        XCTAssertEqual(listing.rows.map(\.batch.displayName), ["牛奶"])
        XCTAssertEqual(listing.olderCompletedCount, 1)
    }

    func testDoneListCapsVisibleRowsAndKeepsTheRestInTheHint() {
        let now = date(2026, 9, 3)
        let lastReceipt = date(2026, 8, 28)
        let confirmed = (0..<6).map { index in
            let updated = pacificCalendar.date(byAdding: .day, value: index, to: date(2026, 8, 29))!
            return confirmedBatch(
                name: "批次\(index)",
                purchasedAt: date(2026, 8, 20),
                projectedFinishAt: date(2026, 8, 24),
                finishedAt: date(2026, 8, 29),
                updatedAt: updated
            )
        }
        let listing = FridgeUrgency.listing(
            from: confirmed,
            now: now,
            calendar: pacificCalendar,
            lastGroceryReceiptAt: lastReceipt
        )
        XCTAssertEqual(listing.rows.count, FridgeUrgency.recentCompletedLimit)
        XCTAssertEqual(listing.olderCompletedCount, 2)
        XCTAssertEqual(listing.olderCompletedHint, "另有 2 样更早吃完的")
        XCTAssertEqual(listing.rows.map(\.batch.displayName), ["批次5", "批次4", "批次3", "批次2"])
    }

    func testWastedConfirmedUsesThrownCaption() {
        let now = date(2026, 9, 3)
        let wasted = confirmedBatch(
            name: "菠菜",
            purchasedAt: date(2026, 8, 28),
            projectedFinishAt: date(2026, 9, 2),
            finishedAt: date(2026, 9, 2),
            updatedAt: date(2026, 9, 2),
            wastedFraction: 0.35
        )
        let row = FridgeUrgency.listing(
            from: [wasted],
            now: now,
            calendar: pacificCalendar,
            lastGroceryReceiptAt: date(2026, 9, 1)
        ).rows.first
        XCTAssertEqual(row?.decisionCaption, "扔了 35%")
    }

    func testDoneSectionSortsAfterStable() {
        let now = date(2026, 9, 3)
        let rice = batch(
            name: "大米",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        let tofu = confirmedBatch(
            name: "豆腐",
            purchasedAt: date(2026, 8, 24),
            projectedFinishAt: date(2026, 8, 27),
            finishedAt: date(2026, 9, 2),
            updatedAt: date(2026, 9, 2)
        )
        let sections = FridgeUrgency.sections(
            from: FridgeUrgency.listing(
                from: [tofu, rice],
                now: now,
                calendar: pacificCalendar,
                lastGroceryReceiptAt: date(2026, 9, 1)
            ).rows
        )
        XCTAssertEqual(sections.map(\.group), [.stable, .done])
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
        XCTAssertEqual(row?.group, .perishable)
        XCTAssertEqual(row?.isOverdue, true)
        XCTAssertEqual(row?.elapsedDays, 6)
        XCTAssertEqual(row?.remainingDays, -1)
        XCTAssertEqual(row?.progress ?? -1, 1)
        XCTAssertEqual(row?.decisionCaption, "超了 1 天")
        XCTAssertEqual(row?.elapsedCaption, "买了 6 天")
        XCTAssertEqual(row?.sourceMark, "估")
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
        let computed = rows([chicken, eggs, boundarySoon], now: now)
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡胸肉" }?.group, .perishable)
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡蛋" }?.group, .perishable)
        XCTAssertEqual(computed.first { $0.batch.displayName == "牛奶" }?.group, .perishable)
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡胸肉" }?.decisionCaption, "还能放 1 天")
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡胸肉" }?.elapsedCaption, "买了 2 天")
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡胸肉" }?.progress ?? -1, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡胸肉" }?.showsBar, true)
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡蛋" }?.decisionCaption, "还能放 25 天")
        XCTAssertEqual(computed.first { $0.batch.displayName == "鸡蛋" }?.showsBar, false)
        XCTAssertEqual(computed.first { $0.batch.displayName == "牛奶" }?.sourceMark, nil)
    }

    func testStableItemsHideDaysAndProgress() {
        let now = date(2026, 9, 3)
        let rice = batch(
            name: "大米",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        let row = rows([rice], now: now).first
        XCTAssertEqual(row?.group, .stable)
        XCTAssertEqual(row?.showsUrgency, false)
        XCTAssertEqual(row?.progress ?? -1, 0)
        XCTAssertEqual(row?.decisionCaption, "")
        XCTAssertEqual(row?.elapsedCaption, "")
        XCTAssertNil(row?.sourceMark)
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
        XCTAssertEqual(row?.group, .perishable)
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
        XCTAssertEqual(sections.map(\.group), [.perishable, .stable])
        XCTAssertEqual(FridgeListGroup.perishable.title, "容易坏")
        XCTAssertEqual(FridgeListGroup.stable.title, "不容易坏")
        XCTAssertEqual(FridgeListGroup.done.title, "已吃完")
    }

    func testThreeSectionsAppearTogetherInThatOrder() {
        let now = date(2026, 9, 3)
        let chicken = batch(
            name: "鸡胸肉",
            purchasedAt: date(2026, 9, 1),
            projectedFinishAt: date(2026, 9, 4),
            source: .shelfLife,
            state: .inFridge
        )
        let cola = batch(
            name: "可乐",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        let tofu = confirmedBatch(
            name: "豆腐",
            purchasedAt: date(2026, 8, 24),
            projectedFinishAt: date(2026, 8, 27),
            finishedAt: date(2026, 9, 2),
            updatedAt: date(2026, 9, 2)
        )
        let listing = FridgeUrgency.listing(
            from: [tofu, cola, chicken],
            now: now,
            calendar: pacificCalendar,
            lastGroceryReceiptAt: date(2026, 9, 1)
        )
        XCTAssertEqual(
            FridgeUrgency.sections(from: listing.rows).map(\.group),
            [.perishable, .stable, .done]
        )
        XCTAssertEqual(listing.rows.map(\.batch.displayName), ["鸡胸肉", "可乐", "豆腐"])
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
            if row.showsUrgency {
                XCTAssertTrue(row.elapsedCaption.contains("买了") || row.elapsedCaption == "今天买的")
            } else {
                XCTAssertEqual(row.decisionCaption, "")
                XCTAssertEqual(row.elapsedCaption, "")
            }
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
        XCTAssertFalse(listing.rows.filter(\.isOverdue).isEmpty, "近 7 天超期还应留在会坏的类里")
        XCTAssertGreaterThan(listing.olderOverdueCount, 0, "八周账本必须把更早的超期从列表里拆出去")
        XCTAssertGreaterThan(
            listing.rows.count + listing.olderOverdueCount,
            8,
            "八周生鲜总量仍大，只是超期被截过"
        )
        XCTAssertFalse(listing.rows.contains { $0.isOverdue && -$0.remainingDays > FridgeUrgency.recentOverdueDays })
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

    func testDrinksAndStaplesHideDaysEvenIfSomeoneInventedAWindow() {
        let now = date(2026, 9, 3)
        let cola = batch(
            name: "可乐",
            purchasedAt: date(2026, 8, 26),
            projectedFinishAt: date(2026, 8, 29),
            source: .shelfLife,
            state: .presumedFinished
        )
        let rice = batch(
            name: "大米",
            purchasedAt: date(2026, 8, 20),
            projectedFinishAt: date(2026, 8, 27),
            source: .shelfLife,
            state: .presumedFinished
        )
        let computed = rows([cola, rice], now: now)
        XCTAssertEqual(computed.map(\.group), [.stable, .stable])
        XCTAssertTrue(computed.allSatisfy { !$0.showsUrgency })
        XCTAssertTrue(computed.allSatisfy { $0.decisionCaption.isEmpty })
        XCTAssertTrue(computed.allSatisfy { !$0.isOverdue })
        XCTAssertEqual(FridgeUrgency.listing(from: [cola, rice], now: now, calendar: pacificCalendar).olderOverdueCount, 0)
    }

    func testUnrecognizedNameGoesToStableAndDoesNotGuessAShelf() {
        let now = date(2026, 9, 3)
        let mystery = batch(
            name: "Mystery Item",
            purchasedAt: date(2026, 8, 31),
            projectedFinishAt: nil,
            source: .none,
            state: .unknownCycle
        )
        let row = rows([mystery], now: now).first
        XCTAssertEqual(row?.group, .stable)
        XCTAssertEqual(row?.showsUrgency, false)
        XCTAssertEqual(row?.decisionCaption, "")
    }

    func testPerishabilityOverrideMovesAMisclassifiedItemToStable() {
        let now = date(2026, 9, 3)
        let chicken = batch(
            name: "鸡胸肉",
            purchasedAt: date(2026, 9, 1),
            projectedFinishAt: date(2026, 9, 4),
            source: .shelfLife,
            state: .inFridge
        )
        XCTAssertEqual(rows([chicken], now: now).first?.group, .perishable)
        let profile = PantryProfile(
            strictKey: "鸡胸肉",
            looseKey: "鸡胸肉",
            displayName: "鸡胸肉",
            isPerishableOverride: false
        )
        let listing = FridgeUrgency.listing(
            from: [chicken],
            now: now,
            calendar: pacificCalendar,
            profiles: [profile]
        )
        XCTAssertEqual(listing.rows.first?.group, .stable)
        XCTAssertEqual(listing.rows.first?.showsUrgency, false)
        XCTAssertEqual(listing.rows.first?.decisionCaption, "")
    }

    func testMarkFinishedWritesAConfirmedRecordWithoutWaste() {
        let now = date(2026, 9, 3)
        let ledger = proteinStyleLedger(now: now)
        let batch = ledger.pantryStockBatches(asOf: now).first {
            $0.displayName == "鸡胸肉" && $0.state == .inFridge
        }
        XCTAssertNotNil(batch)
        ledger.markPantryBatchFinished(batch!, at: now)
        let updated = ledger.pantryStockBatches(asOf: now).first { $0.id == batch!.id }
        XCTAssertEqual(updated?.state, .confirmed)
        XCTAssertEqual(updated?.record?.wastedFraction, 0)
        XCTAssertEqual(updated?.record?.finishedAt, now)
    }

    func testSetPerishabilityOverridePersistsOnTheLooseKey() {
        let now = date(2026, 9, 3)
        let ledger = proteinStyleLedger(now: now)
        let batch = ledger.pantryStockBatches(asOf: now).first { $0.displayName == "鸡胸肉" }!
        ledger.setPerishabilityOverride(looseKey: batch.key, displayName: batch.displayName, isPerishable: false)
        XCTAssertEqual(
            ledger.pantryProfiles.first { $0.looseKey == batch.key }?.isPerishableOverride,
            false
        )
        let listing = FridgeUrgency.listing(
            from: ledger.pantryStockBatches(includeNonPerishable: true, asOf: now),
            now: now,
            calendar: pacificCalendar,
            profiles: ledger.pantryProfiles
        )
        XCTAssertTrue(listing.rows.filter { $0.batch.key == batch.key }.allSatisfy { $0.group == .stable || $0.isCompleted })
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
