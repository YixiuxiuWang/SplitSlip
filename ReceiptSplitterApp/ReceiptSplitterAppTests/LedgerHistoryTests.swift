import Foundation
import ReceiptSplitterCore
import XCTest
@testable import ReceiptSplitterApp

final class HistoryTestStore: LedgerStateStoring {
    var book: LedgerSnapshot?
    var fail = false
    func loadSnapshot() -> LedgerSnapshot? { book }
    func saveSnapshot(_ value: LedgerSnapshot) { if !fail { book = value } }
    func fishCanStartEmpty() -> Bool { book == nil }
}

enum HistorySamples {
    static func graph(_ book: LedgerSnapshot, name: String, amount: Int, fish: Bool = false) -> FishGraph {
        let date = Date(timeIntervalSince1970: 1_798_500_000)
        let receipt = Receipt(id: UUID(), merchantName: name, date: date, currency: .usd,
                              payerPersonId: book.selfPerson.id, source: .manual, rawTotalMinor: amount,
                              taxMinor: 0, tipMinor: 0, discountMinor: 0, rawOCRLayout: nil, createdAt: date, updatedAt: date,
                              category: .dining, desktopRevision: fish ? 1 : nil)
        let line = ReceiptItem(id: UUID(), receiptId: receipt.id, name: "手工面", quantity: 1,
                               amountMinor: amount, sourceLineReference: nil)
        let share = ItemShare(id: UUID(), receiptItemId: line.id, personId: book.people.first?.id ?? book.selfPerson.id,
                              amountMinor: amount, isManualOverride: false)
        return FishGraph(receipt: receipt, receiptItems: [line], itemShares: [share])
    }

    static func insert(_ graph: FishGraph, into book: inout LedgerSnapshot) {
        book.receipts.append(graph.receipt)
        book.receiptItems += graph.receiptItems
        book.itemShares += graph.itemShares
    }
}

@MainActor
final class LedgerHistoryTests: XCTestCase {
    private func file() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appending(path: "journal")
    }

    func testRandomReplayAndRoundTrips() throws {
        var state: UInt64 = 501
        func random(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1
            return Int(state >> 32) % count
        }
        let url = try file()
        let store = HistoryTestStore()
        let ledger = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
        var saved = [ledger.currentSnapshot]
        let friend = try XCTUnwrap(ledger.addPerson(name: "小林"))
        saved.append(ledger.currentSnapshot)
        for n in 1...500 {
            let a = ledger.currentSnapshot
            let action = a.receipts.isEmpty ? 0 : random(10)
            switch action {
            case 0, 1, 2:
                let g = HistorySamples.graph(a, name: "面馆\(n)", amount: n, fish: action == 1)
                if action == 1 {
                    _ = try ledger.commitFish(receipt: g.receipt, items: g.receiptItems, shares: g.itemShares)
                } else {
                    ledger.recordReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares)
                }
            case 3:
                var g = try XCTUnwrap(FishGraph.read(a.receipts[random(a.receipts.count)].id, in: a))
                g.receipt.rawTotalMinor += 1
                g.receiptItems[0].amountMinor += 1
                g.itemShares[0].amountMinor += 1
                XCTAssertTrue(ledger.updateReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares))
            case 4:
                XCTAssertTrue(ledger.deleteReceipt(id: a.receipts[random(a.receipts.count)].id))
            case 5:
                XCTAssertNotNil(ledger.recordSettlement(person: friend, currency: .usd, amountMinor: 1))
            case 6:
                XCTAssertNotNil(ledger.addPerson(name: "朋友\(n)"))
            case 7:
                let now = Date.now
                let bill = RecurringBill(id: UUID(), displayName: "水费\(n)", currency: .usd,
                                         payerPersonId: friend.id, category: .home, amountMinor: nil,
                                         schedule: .monthly(every: 1, anchorDay: Calendar.current.component(.day, from: now)),
                                         startDate: now.addingTimeInterval(-86400), endDate: nil, isPaused: false,
                                         lastGeneratedOccurrence: nil, note: nil, createdAt: now)
                XCTAssertTrue(ledger.upsertRecurringBill(bill, generatingThrough: now))
            case 8:
                var b = a
                b.receipts.reverse()
                b.balanceBasis[friend.id] = .init(usd: n, rmb: n)
                HistorySamples.insert(HistorySamples.graph(a, name: "搬家\(n)", amount: n), into: &b)
                ledger.replaceLedger(with: b)
            default:
                ledger.upsertPantryStockRecord(.init(receiptItemId: a.receiptItems[random(a.receiptItems.count)].id,
                                                     finishedAt: .now, wastedFraction: 0.25, updatedAt: .now))
            }
            saved.append(ledger.currentSnapshot)
            XCTAssertEqual(ledger.history.steps.count, saved.count, "step \(n)")
        }
        let last = ledger.currentSnapshot
        let model = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
        let steps = model.history.steps
        XCTAssertEqual(saved.count, steps.count)
        XCTAssertTrue(steps.contains { $0.origin == .migration })
        XCTAssertTrue(steps.contains { $0.origin == .recurring })
        XCTAssertTrue(steps.contains { $0.origin == .fish })
        XCTAssertTrue(steps.contains { $0.pantryOnly })
        for index in saved.indices {
            guard try model.history.comparison(steps[index]).after == saved[index] else {
                XCTFail("replay mismatch at step \(index)")
                return
            }
        }
        for index in [0, 1, 49, 50, 51, 499] + (0..<12).map({ _ in random(500) }) {
            let before = model.currentSnapshot
            try model.restoreHistory(model.historyPlan(steps[index], wholeBook: true))
            var expected = saved[index]
            expected.retiredFishIDs = Set(before.retiredFishIDs ?? []).union(before.fishKeys)
                .subtracting(expected.fishKeys).sorted { $0.uuidString < $1.uuidString }
            XCTAssertTrue(expected == model.currentSnapshot, "restore \(index)")
            try model.restoreHistory(model.historyPlan(try XCTUnwrap(steps.last), wholeBook: true))
            XCTAssertTrue(model.currentSnapshot == last, "round trip \(index)")
        }
    }

    func testUndoKeepsUnrelatedBalanceAndRepairsPeople() throws {
        let ledger = LedgerViewModel(storage: HistoryTestStore())
        let who = try XCTUnwrap(ledger.addPerson(name: "小林"))
        let personStep = try XCTUnwrap(ledger.history.steps.last)
        let a = HistorySamples.graph(ledger.currentSnapshot, name: "超市", amount: 8210)
        let b = HistorySamples.graph(ledger.currentSnapshot, name: "花店", amount: 600)
        ledger.recordReceipt(a.receipt, items: a.receiptItems, shares: a.itemShares)
        let first = try XCTUnwrap(ledger.history.steps.last)
        XCTAssertTrue(first.search.contains("小林"))
        XCTAssertTrue(first.search.contains("超市"))
        ledger.recordReceipt(b.receipt, items: b.receiptItems, shares: b.itemShares)
        XCTAssertThrowsError(try ledger.historyPlan(personStep, wholeBook: false))
        let expected = LedgerViewModel(people: [who], initialBalances: [:], receipts: [b.receipt],
                                       receiptItems: b.receiptItems, itemShares: b.itemShares)
        try ledger.restoreHistory(ledger.historyPlan(first, wholeBook: false))
        XCTAssertEqual(ledger.balances, expected.balances)
        XCTAssertEqual(FishGraph.read(b.receipt.id, in: ledger.currentSnapshot), b)
        XCTAssertEqual(ledger.receipts.count, 1)
        XCTAssertTrue(ledger.deleteReceipt(id: b.receipt.id))
        let deleted = try XCTUnwrap(ledger.history.steps.last)
        XCTAssertTrue(ledger.deletePerson(id: who.id))
        try ledger.restoreHistory(ledger.historyPlan(deleted, wholeBook: false))
        XCTAssertEqual(ledger.people, [who])
        XCTAssertEqual(ledger.balances, expected.balances)
    }

    func testConflictStaleBusyAndFailedWrite() throws {
        let store = HistoryTestStore()
        let ledger = LedgerViewModel(storage: store)
        var g = HistorySamples.graph(ledger.currentSnapshot, name: "超市", amount: 8210)
        ledger.recordReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares)
        let step = try XCTUnwrap(ledger.history.steps.last)
        let plan = try ledger.historyPlan(step, wholeBook: false)
        g.receipt.merchantName = "便利店"
        XCTAssertTrue(ledger.updateReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares))
        XCTAssertThrowsError(try ledger.restoreHistory(plan))
        let fresh = try ledger.historyPlan(step, wholeBook: false)
        XCTAssertTrue(fresh.conflict)
        ledger.beforeFishImport = { false }
        XCTAssertThrowsError(try ledger.restoreHistory(fresh)) { XCTAssertEqual($0 as? HistoryProblem, .busy) }
        XCTAssertEqual(ledger.currentSnapshot, fresh.changes.before)
        ledger.beforeFishImport = nil
        store.fail = true
        XCTAssertThrowsError(try ledger.restoreHistory(fresh))
        XCTAssertEqual(ledger.currentSnapshot, store.book)
        XCTAssertNotNil(ledger.readOnlyReason)
        XCTAssertThrowsError(try ledger.historyPlan(step, wholeBook: true))
        XCTAssertThrowsError(try ledger.restoreHistory(fresh))
        XCTAssertEqual(ledger.history.steps.count, 3)
        XCTAssertEqual(try ledger.history.comparison(step).after, plan.changes.before)
    }

    func testInterruptedTruncatedAndCleared() throws {
        for mode in 0...2 {
            let url = try file()
            let store = HistoryTestStore()
            let model = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
            _ = model.addPerson(name: "小林")
            let bytes = try Data(contentsOf: url)
            _ = model.addPerson(name: "小海")
            let book = model.currentSnapshot
            switch mode {
            case 0: try bytes.write(to: url)
            case 1: try Data(contentsOf: url).dropLast(11).write(to: url)
            default: try Data().write(to: url)
            }
            let reopened = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
            XCTAssertEqual(reopened.currentSnapshot, book)
            let history = reopened.history
            XCTAssertEqual(history.steps.last?.origin, mode == 0 ? .missed : .restart)
            XCTAssertEqual(history.warning == nil, mode == 0)
            let change = try history.comparison(XCTUnwrap(history.steps.last))
            XCTAssertEqual(change.after, book)
            if mode != 2 { XCTAssertEqual(change.before.people.count, 1) }
            XCTAssertNotNil(reopened.addPerson(name: "小白"))
            let again = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
            XCTAssertEqual(again.history.steps.last?.origin, .phone)
            XCTAssertEqual(again.people.count, 3)
        }
    }

    func testEarlierEditOnlyRevertsItsOwnGraphAndReplaysOrder() throws {
        let ledger = LedgerViewModel(storage: HistoryTestStore())
        var a = HistorySamples.graph(ledger.currentSnapshot, name: "面馆", amount: 1500)
        var b = HistorySamples.graph(ledger.currentSnapshot, name: "超市", amount: 1800)
        let original = a
        for g in [a, b] { ledger.recordReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares) }
        a.receipt.merchantName = "餐馆"
        XCTAssertTrue(ledger.updateReceipt(a.receipt, items: a.receiptItems, shares: a.itemShares))
        let step = try XCTUnwrap(ledger.history.steps.last)
        XCTAssertEqual(step.receipts, [a.receipt.id])
        XCTAssertEqual(try ledger.history.comparison(step).after, ledger.currentSnapshot)
        b.receipt.merchantName = "小店"
        XCTAssertTrue(ledger.updateReceipt(b.receipt, items: b.receiptItems, shares: b.itemShares))
        let plan = try ledger.historyPlan(step, wholeBook: false)
        XCTAssertFalse(plan.conflict)
        try ledger.restoreHistory(plan)
        XCTAssertEqual(FishGraph.read(a.receipt.id, in: ledger.currentSnapshot), original)
        XCTAssertEqual(FishGraph.read(b.receipt.id, in: ledger.currentSnapshot), b)
        XCTAssertEqual(ledger.history.timeline(receiptID: b.receipt.id).flatMap(\.rows).count, 2)
        XCTAssertEqual(ledger.history.timeline(query: "小店").flatMap(\.rows).count, 1)
        XCTAssertEqual(try ledger.history.comparison(XCTUnwrap(ledger.history.steps.last)).after, ledger.currentSnapshot)
    }

    func testTimelineDayLabelsAtNewYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 1)))
        func label(_ offset: Int) throws -> String {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: now))
            return HistoryStep.day(date, now: now, calendar: calendar)
        }
        XCTAssertEqual(try label(0), "今天")
        XCTAssertEqual(try label(-1), "昨天")
        XCTAssertEqual(try label(-2), "2025年12月30日")
        XCTAssertEqual(try label(4), "1月5日")
    }

    func testTimelinePreservesHistoricalShopNameAndAction() throws {
        let ledger = LedgerViewModel(storage: HistoryTestStore())
        _ = ledger.addPerson(name: "小林")
        let graph = HistorySamples.graph(ledger.currentSnapshot, name: "小林：面馆 2", amount: 1500)
        ledger.recordReceipt(graph.receipt, items: graph.receiptItems, shares: graph.itemShares)
        let created = try XCTUnwrap(ledger.history.steps.last)
        XCTAssertEqual(created.lines.heading, "小林：面馆 2")
        XCTAssertEqual(created.lines.action, "记了 $15.00")
        var next = graph.receipt
        next.merchantName = "新名字"
        XCTAssertTrue(ledger.updateReceipt(next, items: graph.receiptItems, shares: graph.itemShares))
        XCTAssertEqual(ledger.history.steps.last?.lines.heading, "新名字")
        XCTAssertEqual(ledger.history.steps.last?.lines.action, "店名改了")
        XCTAssertEqual(created.lines.heading, "小林：面馆 2")
    }

    // The old app could save a purchase without a shop name; an empty title says nothing.
    func testPurchaseWithoutShopNameStillHasATitle() throws {
        let ledger = LedgerViewModel(storage: HistoryTestStore())
        let friend = try XCTUnwrap(ledger.addPerson(name: "zq"))
        let graph = HistorySamples.graph(ledger.currentSnapshot, name: " ", amount: 2600)
        ledger.recordReceipt(graph.receipt, items: graph.receiptItems, shares: graph.itemShares)
        XCTAssertEqual(ledger.history.steps.last?.lines.heading, "未命名商家")
        XCTAssertEqual(ledger.history.steps.last?.lines.action, "记了 $26.00")
        XCTAssertEqual(ledger.activities(for: friend).map(\.title), ["未命名商家"])
        XCTAssertEqual(["", " \n", "COSTCO "].map(\.shopTitle), ["未命名商家", "未命名商家", "COSTCO "])
    }

    func testShareOnlyChangeSearchPantryAndGrouping() throws {
        let ledger = LedgerViewModel(storage: HistoryTestStore())
        let history = ledger.history
        _ = ledger.addPerson(name: "小林")
        var g = HistorySamples.graph(ledger.currentSnapshot, name: "面馆", amount: 1500)
        ledger.recordReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares)
        let prior = ledger.currentSnapshot
        g.itemShares[0].personId = ledger.selfPerson.id
        XCTAssertTrue(ledger.updateReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares))
        let edit = try XCTUnwrap(history.steps.last)
        let change = try history.comparison(edit)
        let field = try XCTUnwrap(change.cards.first?.fields.first)
        XCTAssertTrue(field.name.contains("分摊"))
        XCTAssertTrue(field.old?.contains("小林") == true)
        XCTAssertTrue(field.new?.contains("我") == true)
        XCTAssertEqual(history.timeline(query: "小林").first?.rows.first, edit)
        try ledger.restoreHistory(ledger.historyPlan(edit, wholeBook: false))
        XCTAssertEqual(ledger.currentSnapshot, prior)
        var next = prior
        next.pantryProfiles.append(.init(strictKey: "rice", looseKey: "rice", displayName: "白米",
                                         unitGrams: 500, nutrition: nil, updatedAt: .now))
        history.record(from: prior, to: next, origin: .phone, date: .now.addingTimeInterval(172800))
        XCTAssertEqual(history.timeline().first?.rows.first?.origin, .rollback)
        XCTAssertEqual(history.timeline(pantry: true).count, 2)
        XCTAssertEqual(history.timeline(query: "白米").first?.rows.first, history.steps.last)
        XCTAssertEqual(try history.comparison(XCTUnwrap(history.steps.last)).after, next)
    }

    func testFailedHistoryAppendLeavesPrimaryUsableAndBackfills() throws {
        let url = try file()
        let store = HistoryTestStore()
        let model = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
        let saved = url.appendingPathExtension("saved")
        try FileManager.default.moveItem(at: url, to: saved)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertNotNil(model.addPerson(name: "小青"))
        XCTAssertNotNil(model.history.warning)
        XCTAssertEqual(store.book, model.currentSnapshot)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: saved, to: url)
        let reopened = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
        XCTAssertEqual(reopened.history.steps.last?.origin, .missed)
        XCTAssertEqual(reopened.people, model.people)
        XCTAssertNotNil(reopened.addPerson(name: "小海"))
        XCTAssertEqual(reopened.history.steps.last?.origin, .phone)
    }

    func testTimelineUsesFastestOfThree() {
        var times = [0.8, 0.2, 0.6]
        let fastest = UISnapshotHarnessTests.fastestTimeline { times.removeFirst() }
        XCTAssertTrue(times.isEmpty)
        XCTAssertEqual(fastest, 0.2)
    }

    func testThreeThousandSteps() throws {
        let url = try file()
        var book = LedgerViewModel(storage: HistoryTestStore()).currentSnapshot
        for i in 0..<150 {
            HistorySamples.insert(HistorySamples.graph(book, name: "面馆\(i)", amount: i + 1), into: &book)
        }
        let history = LedgerHistory(file: url)
        history.open(book)
        let start = Date()
        for i in 1...3000 {
            var next = book
            next.receipts[i % 150].merchantName = "商家\(i)"
            history.record(from: book, to: next, origin: .phone)
            book = next
        }
        let writes = Date().timeIntervalSince(start)
        let cold = Date()
        let loaded = LedgerHistory(file: url)
        loaded.open(book)
        let grouped = loaded.timeline()
        let open = Date().timeIntervalSince(cold)
        XCTAssertEqual(loaded.steps.count, 3001)
        XCTAssertEqual(grouped.first?.rows.first, loaded.steps.last)
        let detailStart = Date()
        let detail = try loaded.comparison(loaded.steps[2949])
        let fields = detail.cards
        let detailTime = Date().timeIntervalSince(detailStart)
        XCTAssertEqual(fields.first?.title, "商家2949")
        XCTAssertTrue(detail.after.receipts.contains { $0.merchantName == "商家2949" })
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        print("HISTORY_METRICS open=\(open) detail=\(detailTime) meanWrite=\(writes / 3000) bytes=\(size)")
        let store = HistoryTestStore()
        store.book = book
        let ledger = LedgerViewModel(storage: store, history: loaded)
        UISnapshotHarnessTests.timeHistory(ledger, step: loaded.steps[2949])
        XCTAssertLessThan(open, 0.5)
        XCTAssertLessThan(writes / 3000, 0.016)
        var samples = [TimeInterval]()
        for i in 0..<100 {
            var next = book
            HistorySamples.insert(HistorySamples.graph(book, name: "小店\(i)", amount: 123), into: &next)
            let began = Date()
            loaded.record(from: book, to: next, origin: .phone)
            samples.append(Date().timeIntervalSince(began))
            book = next
        }
        samples.sort()
        print("HISTORY_APPEND mean=\(samples.reduce(0, +) / 100) p95=\(samples[94])")
        XCTAssertEqual(loaded.steps.count, 3101)
        XCTAssertLessThan(samples[94], 0.016)
    }
}

extension LedgerHistoryTests {
    func testEverySnapshotFieldIsReversible() throws {
        let original = LedgerViewModel(storage: HistoryTestStore()).currentSnapshot
        let fixture = MoveFixture.book(full: true)
        let bill = try XCTUnwrap(fixture.recurringBills.first)
        var move = MoveHistory()
        move.pending = MoveFixture.photos().map(PendingMovePhoto.init)
        move.handled = [UUID(), UUID()]
        move.fingerprints = ["ticket": "value"]
        move.people = ["member": UUID()]
        move.openings = ["balance": .init(usd: 1, rmb: -2)]
        move.profileSources = ["profile": ["source": "manual"]]
        move.extras = .init(merchantCategories: ["shop": ["category": "home"]],
                            translations: ["apple": ["name": "苹果"]], defaultCurrency: .rmb)
        move.projectionID = UUID()
        let mutations: [String: (inout LedgerSnapshot) -> Void] = [
            "selfPerson": { $0.selfPerson = fixture.selfPerson },
            "people": { $0.people = fixture.people },
            "balanceBasis": { $0.balanceBasis = fixture.balanceBasis },
            "settlements": { $0.settlements = fixture.settlements },
            "receipts": { $0.receipts = fixture.receipts },
            "receiptItems": { $0.receiptItems = fixture.receiptItems },
            "itemShares": { $0.itemShares = fixture.itemShares },
            "pantryProfiles": { $0.pantryProfiles = fixture.pantryProfiles },
            "pantryStockRecords": { $0.pantryStockRecords = fixture.pantryStockRecords },
            "recurringBills": { $0.recurringBills = fixture.recurringBills },
            "pendingRecurringAmountEntries": { $0.pendingRecurringAmountEntries = [.init(id: UUID(), billId: bill.id, occurrence: .now)] },
            "retiredFishIDs": { $0.retiredFishIDs = [UUID(), UUID()] },
            "moveHistory": { $0.moveHistory = move },
            "excludedPantryReceiptItemIDs": { $0.excludedPantryReceiptItemIDs = fixture.excludedPantryReceiptItemIDs }
        ]
        let names = Set(Mirror(reflecting: original).children.compactMap(\.label))
        XCTAssertEqual(names, Set(mutations.keys))
        for name in names {
            var next = original
            try XCTUnwrap(mutations[name])(&next)
            XCTAssertTrue(next != original, name)
            let (forward, reverse) = try LedgerHistory.roundTrip(original, next)
            XCTAssertTrue(forward == next, "missing forward \(name)")
            XCTAssertTrue(reverse == original, "missing reverse \(name)")
        }
    }

    func testTwoThousandOperationsReopenEveryTime() throws {
        let url = try file()
        let store = HistoryTestStore()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func open() -> LedgerViewModel { LedgerViewModel(storage: store, history: LedgerHistory(file: url)) }
        var model = open()
        let package = MovePackage(old: MoveFixture.book(full: false), photos: MoveFixture.photos())
        var state: UInt64 = 2231
        func random(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1
            return Int(state >> 32) % n
        }
        var saved = [model.currentSnapshot]
        var imported: HistoryStep?
        var phase = 0
        for index in 1...2000 {
            switch phase {
            case 0, 4:
                let plan = try MovePlan.make(package, into: model.currentSnapshot)
                imported = try XCTUnwrap(model.commitMove(plan, defaults: defaults))
            case 1, 2:
                let photos = try XCTUnwrap(model.moveHistory?.pending)
                let photo = photos[random(photos.count)]
                if phase == 1 {
                    var empty = saved[0]
                    MoveFixture.add(random(60), to: &empty, id: photo.id)
                    model.recordReceipt(empty.receipts[0], items: empty.receiptItems, shares: empty.itemShares)
                } else {
                    model.dismissMovePhoto(photo.id)
                }
            case 3:
                try model.restoreHistory(model.historyPlan(XCTUnwrap(imported), wholeBook: false))
                XCTAssertEqual(model.receipts.count, 1)
                XCTAssertEqual(model.moveHistory?.handled.count, 2)
            case 5:
                let i = random(model.receipts.count)
                let graph = try XCTUnwrap(FishGraph.read(model.receipts[i].id, in: model.currentSnapshot))
                switch random(7) {
                case 0:
                    XCTAssertTrue(model.deleteReceipt(id: graph.receipt.id))
                case 1:
                    model.upsertPantryStockRecord(.init(receiptItemId: graph.receiptItems[0].id,
                                                       finishedAt: .now, wastedFraction: 0.25, updatedAt: .now))
                case 2:
                    XCTAssertNotNil(model.addPerson(name: "朋友\(index)"))
                case 3:
                    let g = HistorySamples.graph(model.currentSnapshot, name: "小店", amount: index, fish: true)
                    _ = try model.commitFish(receipt: g.receipt, items: g.receiptItems, shares: g.itemShares)
                case 4:
                    let now = Date()
                    let rule = RecurringBill(id: UUID(), displayName: "水费", currency: .usd,
                        payerPersonId: model.selfPerson.id, category: .home, amountMinor: 300,
                        schedule: .monthly(every: 1, anchorDay: 2), startDate: now, endDate: nil,
                        isPaused: false, lastGeneratedOccurrence: nil, note: nil, createdAt: now)
                    XCTAssertTrue(model.upsertRecurringBill(rule))
                case 5:
                    XCTAssertNotNil(model.recordSettlement(person: model.people[0], currency: .usd, amountMinor: 1))
                default:
                    var g = graph
                    g.receipt.merchantName += "更正"
                    XCTAssertTrue(model.updateReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares))
                }
            default:
                let target = phase == 6 ? random(saved.count - 1) : 0
                let prior = model.currentSnapshot
                let step = model.history.steps[target]
                let replay = try model.history.comparison(step).after
                guard replay == saved[target] else { return XCTFail("replay at \(target)") }
                var expected = replay
                expected.retiredFishIDs = Set(prior.retiredFishIDs ?? []).union(prior.fishKeys)
                    .subtracting(expected.fishKeys).sorted { $0.uuidString < $1.uuidString }
                if expected == prior {
                    _ = model.addPerson(name: "朋友\(index)")
                    phase = 6
                } else {
                    try model.restoreHistory(model.historyPlan(step, wholeBook: true))
                    guard expected == model.currentSnapshot else { return XCTFail("rollback at \(target)") }
                    if target == 0 { phase = 7 }
                }
            }
            phase = (phase + 1) % 8
            saved.append(model.currentSnapshot)
            model = open()
            guard model.history.steps.count == index + 1,
                  model.currentSnapshot == saved[index], model.history.warning == nil,
                  model.history.steps.last?.origin != .missed else { return XCTFail("reopen at \(index)") }
        }
        XCTAssertEqual(model.history.steps.count, 2001)
    }

    func testRemigrationAndIndividualPendingKeys() throws {
        let url = try file()
        let store = HistoryTestStore()
        let model = LedgerViewModel(storage: store, history: LedgerHistory(file: url))
        let package = MovePackage(old: MoveFixture.book(full: true), photos: MoveFixture.photos())
        let first = try MovePlan.make(package, into: model.currentSnapshot)
        let step = try XCTUnwrap(model.commitMove(first))
        XCTAssertEqual(step.origin, .migration)
        XCTAssertEqual(step.title, "从旧 App 搬来 106 笔")
        let baseline = try XCTUnwrap(model.history.steps.first)
        for whole in [false, true] {
            try model.restoreHistory(model.historyPlan(whole ? baseline : step, wholeBook: whole))
            let next = try MovePlan.make(package, into: model.currentSnapshot)
            XCTAssertTrue(next.result == first.result)
            XCTAssertTrue(next.result.retiredFishIDs == [])
            try model.commitMove(next)
        }
        let ticket = first.added[2]
        XCTAssertTrue(model.deleteReceipt(id: ticket.id))
        XCTAssertTrue(model.deleteSettlement(id: first.result.settlements[0].id))
        let preview = try MovePlan.make(package, into: model.currentSnapshot)
        XCTAssertEqual(preview.deleted.map(\.id), [ticket.id])
        XCTAssertEqual(preview.result.settlements.count, 9)
        XCTAssertFalse(preview.result.fishKeys.contains(ticket.id))
        for photo in package.photos.prefix(2) {
            var book = first.base
            MoveFixture.add(27, to: &book, id: photo.id)
            model.recordReceipt(book.receipts[0], items: book.receiptItems, shares: book.itemShares)
        }
        let undo = try model.historyPlan(step, wholeBook: false)
        XCTAssertTrue(undo.conflict)
        try model.restoreHistory(undo)
        XCTAssertEqual(model.receipts.map(\.id), Array(package.photos.prefix(2)).map(\.id))
        XCTAssertEqual(model.moveHistory?.handled, model.receipts.map(\.id))
        XCTAssertTrue(model.moveHistory?.pending.isEmpty == true)
        let redo = try XCTUnwrap(model.history.steps.last)
        try model.restoreHistory(model.historyPlan(redo, wholeBook: false))
        XCTAssertTrue(model.currentSnapshot == undo.changes.before)
    }

    func testImageOrderingMissingFileAndWireKeys() throws {
        let url = try file()
        let model = LedgerViewModel(storage: HistoryTestStore(), history: LedgerHistory(file: url))
        let package = MovePackage(old: MoveFixture.book(full: false), photos: MoveFixture.photos())
        let plan = try MovePlan.make(package, into: model.currentSnapshot)
        let images = model.history.moveImages
        try Data([1]).write(to: images.directory)
        XCTAssertThrowsError(try model.commitMove(plan))
        XCTAssertTrue(model.currentSnapshot == plan.base)
        XCTAssertEqual(model.history.steps.count, 1)
        try FileManager.default.removeItem(at: images.directory)
        try model.commitMove(plan)
        let ref = try XCTUnwrap(model.moveHistory?.pending.first)
        XCTAssertTrue(images.read(ref) == package.photos[0].originalImageJPEG)
        let encoded = try JSONEncoder().encode(model.currentSnapshot)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("originalImageJPEG"))
        let bytes = try Data(contentsOf: url)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("originalImageJPEG"))
        let wire = try LedgerBackup.fishSnapshot(model.currentSnapshot)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(wire)) as? [String: Any]
        XCTAssertEqual(Set(json?.keys.map { $0 } ?? []), ["selfPerson", "people", "balanceBasis", "settlements",
                         "receipts", "receiptItems", "itemShares", "pantryProfiles", "pantryStockRecords",
                         "recurringBills", "pendingRecurringAmountEntries"])
        model.dismissMovePhoto(ref.id)
        let dismissal = try XCTUnwrap(model.history.steps.last)
        XCTAssertEqual(dismissal.title, "不记这张旧小票：\(ref.merchantName)")
        try model.restoreHistory(model.historyPlan(dismissal, wholeBook: false))
        XCTAssertNotNil(images.read(ref))
        try Data([7]).write(to: images.location(ref))
        XCTAssertNil(images.read(ref))
        try FileManager.default.removeItem(at: images.location(ref))
        XCTAssertNil(images.read(ref))
        XCTAssertTrue(model.moveHistory?.pending.first == ref)
        var draft = plan.base
        MoveFixture.add(10, to: &draft, id: ref.id)
        model.recordReceipt(draft.receipts[0], items: draft.receiptItems, shares: draft.itemShares)
        XCTAssertTrue(model.moveHistory?.handled.contains(ref.id) == true)
    }
}

extension LedgerHistoryTests {
    func testTenEditsRestoreThirdEditWithAndWithoutLaterReceiptOnDisk() throws {
        let journal = try file()
        let ada: Person, ben: Person, later: FishGraph
        var edits = [FishGraph]()
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            ada = try XCTUnwrap(ledger.addPerson(name: "Ada"))
            ben = try XCTUnwrap(ledger.addPerson(name: "Ben"))
            let seed = HistorySamples.graph(ledger.currentSnapshot, name: "Market", amount: 101)
            ledger.recordReceipt(seed.receipt, items: seed.receiptItems, shares: seed.itemShares)
            for n in 1...10 {
                var receipt = seed.receipt
                receipt.rawTotalMinor = 900 + 2 * n
                receipt.payerPersonId = n.isMultiple(of: 2) ? ledger.selfPerson.id : ben.id
                let row = ReceiptItem(id: UUID(), receiptId: receipt.id, name: "Tea \(n)", quantity: 1,
                                      amountMinor: receipt.rawTotalMinor, sourceLineReference: nil)
                func split(_ person: Person, _ amount: Int) -> ItemShare {
                    .init(id: UUID(), receiptItemId: row.id, personId: person.id,
                          amountMinor: amount, isManualOverride: true)
                }
                let shares = [split(ledger.selfPerson, 400 + n), split(ada, 300 + n), split(ben, 200)]
                edits.append(FishGraph(receipt: receipt, receiptItems: [row], itemShares: shares))
                XCTAssertTrue(ledger.updateReceipt(receipt, items: [row], shares: shares), "edit \(n)")
            }
            var extra = HistorySamples.graph(ledger.currentSnapshot, name: "Cafe", amount: 37)
            extra.receipt.currency = .rmb
            later = extra
            ledger.recordReceipt(extra.receipt, items: extra.receiptItems, shares: extra.itemShares)
        }
        let third = edits[2], tenth = edits[9]
        func check(_ ledger: LedgerViewModel, atThird: Bool, keepLater: Bool) {
            let target = atThird ? third : tenth
            let graphs = keepLater ? [target, later] : [target]
            XCTAssertNil(ledger.history.warning)
            XCTAssertEqual(ledger.people, [ada, ben])
            XCTAssertEqual(ledger.receipts, graphs.map(\.receipt))
            XCTAssertEqual(ledger.receiptItems, graphs.flatMap(\.receiptItems))
            XCTAssertEqual(ledger.itemShares, graphs.flatMap(\.itemShares))
            XCTAssertEqual(ledger.balances, [
                ada.id: .init(usd: atThird ? 0 : 310, rmb: keepLater ? 37 : 0),
                ben.id: .init(usd: atThird ? -403 : 200, rmb: 0)
            ])
        }
        let thirdStep: HistoryStep
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            check(ledger, atThird: false, keepLater: true)
            let steps = ledger.history.steps.filter { $0.receipts.contains(third.receipt.id) }
            XCTAssertEqual(steps.count, 11)
            // Entry zero is creation. Undoing edit four restores the state after edit three.
            thirdStep = try XCTUnwrap(steps.dropFirst(3).first)
            let fourth = try XCTUnwrap(steps.dropFirst(4).first)
            let undo = try ledger.historyPlan(fourth, wholeBook: false)
            XCTAssertTrue(undo.conflict)
            try ledger.restoreHistory(undo)
        }
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            check(ledger, atThird: true, keepLater: true)
            let undo = try XCTUnwrap(ledger.history.steps.last)
            XCTAssertEqual(undo.origin, .rollback)
            try ledger.restoreHistory(ledger.historyPlan(undo, wholeBook: false))
            check(ledger, atThird: false, keepLater: true)
            try ledger.restoreHistory(ledger.historyPlan(thirdStep, wholeBook: true))
        }
        let ledger = try MoveFixture.reopen(at: journal)
        check(ledger, atThird: true, keepLater: false)
        XCTAssertEqual(ledger.currentSnapshot.retiredFishIDs, [later.receipt.id])
        XCTAssertEqual(ledger.history.steps.suffix(3).map(\.origin), [.rollback, .rollback, .rollback])
    }
}
