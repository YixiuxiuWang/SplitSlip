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
