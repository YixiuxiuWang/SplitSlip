import Foundation
import ReceiptSplitterCore
import XCTest
@testable import ReceiptSplitterApp

@MainActor
final class LedgerJoinTests: XCTestCase {
    private func empty() -> LedgerSnapshot {
        LedgerViewModel(storage: HistoryTestStore()).currentSnapshot
    }

    private func directory() throws -> URL {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func recurring(zone: Any) throws -> MovePlan {
        var source = empty()
        source.recurringBills = MoveFixture.book(full: true).recurringBills
        source.recurringBills[0].payerPersonId = source.selfPerson.id
        var object = try MoveFixture.object(source)
        var bills = try XCTUnwrap(object["recurringBills"] as? [[String: Any]])
        bills[0]["timeZoneIdentifier"] = zone
        object["recurringBills"] = bills
        let input = try MovePackage.read(JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(input.old.recurringBills, source.recurringBills)
        return try MovePlan.make(input, into: empty())
    }

    func testCurrentZoneIsQuietAndOtherZoneIsExplained() throws {
        let here = TimeZone.current.identifier
        let other = here == "Asia/Shanghai" ? "Europe/London" : "Asia/Shanghai"
        XCTAssertTrue(try recurring(zone: here).notices.isEmpty)
        XCTAssertEqual(try recurring(zone: other).notices, ["每月账单原来按\(other)时区算，现在按手机的时区算"])
        XCTAssertThrowsError(try recurring(zone: 123))
    }

    func testOptionalNullIsAbsentButRequiredAndUnknownChargesStillFail() throws {
        XCTAssertTrue(try recurring(zone: NSNull()).notices.isEmpty)
        let source = MoveFixture.book(full: false)
        var object = try MoveFixture.object(source)
        var rows = try XCTUnwrap(object["receipts"] as? [[String: Any]])
        rows[0]["customTip"] = NSNull()
        rows[0]["rawOCRLayout"] = NSNull()
        object["receipts"] = rows
        object["excludedPantryReceiptItemIDs"] = NSNull()
        func read() throws -> MovePackage { try MovePackage.read(JSONSerialization.data(withJSONObject: object)) }
        XCTAssertTrue(try read().old == source)
        XCTAssertTrue(try read().ignored.isEmpty)
        rows[0]["otherCharge"] = 3
        object["receipts"] = rows
        XCTAssertThrowsError(try read())
        rows[0].removeValue(forKey: "otherCharge")
        rows[0]["rawTotalMinor"] = NSNull()
        object["receipts"] = rows
        XCTAssertThrowsError(try read())
    }

    func testFullFixtureHasRealisticMonthlySchema() throws {
        let old = MoveFixture.book(full: true)
        let data = try MoveFixture.data(old)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let snapshot = try XCTUnwrap(object["snapshot"] as? [String: Any])
        let rules = try XCTUnwrap(snapshot["recurringBills"] as? [[String: Any]])
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules.first?["timeZoneIdentifier"] as? String, TimeZone.current.identifier)
        XCTAssertEqual(Set(old.people.map(\.name)).count, 10)
        XCTAssertTrue(old.balanceBasis.values.allSatisfy { $0 == .zero })
        XCTAssertEqual(old.recurringBills.first?.isPaused, false)
        XCTAssertNoThrow(try LedgerBackup.fishSnapshot(MovePackage.read(data).old))
    }

    func testDuplicateNamesStaySeparateAndUUIDWinsRegardlessOfOrder() throws {
        let first = MoveFixture.person("小王")
        let second = MoveFixture.person(" 小王 ")
        var local = empty()
        var source = empty()
        source.people = [second, first]
        source.balanceBasis = [first.id: .init(usd: 100, rmb: 10), second.id: .init(usd: -200, rmb: 50)]
        MoveFixture.add(1, to: &source)
        for existing in [[], [first]] {
            local.people = existing
            let plan = try MovePlan.make(.init(old: source), into: local)
            XCTAssertEqual(Set(plan.result.people.map(\.id)), [first.id, second.id])
            XCTAssertEqual(plan.result.balanceBasis, source.balanceBasis)
            XCTAssertEqual(plan.result.receipts.first?.payerPersonId, second.id)
            XCTAssertTrue(plan.notices.contains("有两位都叫小王，没有合在一起"))
        }
        source = empty()
        source.people = [MoveFixture.person("小王")]
        local.people = [first, second]
        let plan = try MovePlan.make(.init(old: source), into: local)
        XCTAssertEqual(plan.result.people.count, 3)
        XCTAssertTrue(plan.notices.contains { $0.contains("没有合在一起") })
    }

    func testPriorMappingReservesMemberBeforeNameMatching() throws {
        var source = empty()
        var local = empty()
        let a = MoveFixture.person("小王")
        let b = MoveFixture.person("小林")
        let localA = MoveFixture.person("小王")
        source.people = [a, b]
        local.people = [localA]
        local.moveHistory = MoveHistory(people: [b.id.uuidString: localA.id])
        let plan = try MovePlan.make(.init(old: source), into: local)
        XCTAssertEqual(plan.result.people.map(\.id), [localA.id, a.id])
        XCTAssertEqual(plan.comparisons.last?.match?.id, localA.id)
        XCTAssertTrue(plan.notices.contains("有两位都叫小王，没有合在一起"))
    }

    func testOnlyTrueIdentityCanSkipEqualOpening() throws {
        var source = empty()
        var local = empty()
        let old = MoveFixture.person("小王")
        let here = MoveFixture.person("小王")
        let amount = CurrencyBalanceTotals(usd: 1000, rmb: -230)
        source.people = [old]
        source.balanceBasis = [old.id: amount]
        local.people = [here]
        local.balanceBasis = [here.id: amount]
        let result = try MovePlan.make(.init(old: source), into: local).result
        XCTAssertEqual(result.balanceBasis[here.id], .init(usd: 2000, rmb: -460))
        XCTAssertEqual(result.moveHistory?.openings[old.id.uuidString], amount)
        XCTAssertTrue(try MovePlan.make(.init(old: source), into: result).result == result)
        local.moveHistory = MoveHistory(people: [old.id.uuidString: here.id])
        XCTAssertEqual(try MovePlan.make(.init(old: source), into: local).result.balanceBasis[here.id], amount)
        XCTAssertEqual(try MovePlan.make(.init(old: source), into: source).result.balanceBasis[old.id], amount)
    }

    func testHandoffBlocksMoveBeforeImagesOrLedgerChange() throws {
        let model = LedgerViewModel(storage: HistoryTestStore(), history: LedgerHistory(file: try directory().appending(path: "log")))
        let plan = try MovePlan.make(.init(old: MoveFixture.book(full: false), photos: MoveFixture.photos()),
                                     into: model.currentSnapshot)
        var checks = 0
        model.beforeFishImport = { checks += 1; return false }
        XCTAssertThrowsError(try model.commitMove(plan)) { error in
            XCTAssertTrue(error.localizedDescription.contains("正在和电脑交接，等一会儿再试"))
        }
        XCTAssertEqual(checks, 1)
        XCTAssertTrue(model.currentSnapshot == plan.base)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.history.moveImages.directory.path))
        XCTAssertEqual(model.history.steps.count, 1)
    }

    private func mismatch(_ cents: Int, gap: Bool = false) -> LedgerSnapshot {
        var book = empty()
        var g = HistorySamples.graph(book, name: "小面馆", amount: 150)
        g.receipt.rawTotalMinor += cents
        if gap { g.itemShares[0].amountMinor -= 30 }
        HistorySamples.insert(g, into: &book)
        return book
    }

    func testMoveWarnsAboutIncompleteSplitEvenWithRoundingDifference() throws {
        let source = mismatch(2, gap: true)
        let package = try MovePackage.read(JSONEncoder().encode(source))
        let plan = try MovePlan.make(package, into: empty())
        XCTAssertTrue(plan.notices.contains { $0.contains("小面馆") && $0.contains("分") })
        XCTAssertEqual(plan.result.receipts[0].rawTotalMinor, 152)
        XCTAssertEqual(plan.result.itemShares.first?.amountMinor, 120)
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(plan.result))
    }

    func testTenCentFloorAndPreviewWarningBeyondLimit() throws {
        for amount in [-10, -2, 2, 10] {
            let source = mismatch(amount)
            let plan = try MovePlan.make(.init(old: source), into: empty())
            XCTAssertTrue(plan.notices.isEmpty)
            XCTAssertEqual(try LedgerBackup.fishSnapshot(plan.result).receipts.first?.rawTotalMinor, 150)
            XCTAssertEqual(plan.result.receipts.first?.rawTotalMinor, 150 + amount)
        }
        let large = try MovePlan.make(.init(old: mismatch(11)), into: empty())
        XCTAssertTrue(large.notices.contains { $0.contains("小面馆") && $0.contains("同步") })
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(large.result))
    }

    func testWholeAndSingleRestoreSavedMismatchButRejectDanglingIDs() throws {
        let store = HistoryTestStore()
        var stored = mismatch(2, gap: true)
        stored.retiredFishIDs = []
        store.book = stored
        let ledger = LedgerViewModel(storage: store)
        let start = try XCTUnwrap(ledger.history.steps.first)
        _ = ledger.addPerson(name: "小河")
        let added = try XCTUnwrap(ledger.history.steps.last)
        for whole in [true, false] {
            let plan = try ledger.historyPlan(whole ? start : added, wholeBook: whole)
            XCTAssertTrue(plan.changes.after == stored)
        }
        try ledger.restoreHistory(ledger.historyPlan(added, wholeBook: false))
        XCTAssertTrue(ledger.currentSnapshot == stored)
        var invalid = stored
        invalid.receipts[0].payerPersonId = UUID()
        let history = LedgerHistory()
        history.open(invalid)
        XCTAssertThrowsError(try history.plan(XCTUnwrap(history.steps.first), wholeBook: true, current: stored))
    }

    func testPhotoAndExcludedConflictsArePerIDAndIgnoreProjectionID() throws {
        let history = LedgerHistory()
        let base = empty()
        let photos = MoveFixture.photos().map(PendingMovePhoto.init)
        var first = base
        let row = UUID()
        first.excludedPantryReceiptItemIDs = [row]
        first.moveHistory = MoveHistory(pending: [photos[0]], projectionID: UUID())
        history.open(base)
        history.record(from: base, to: first, origin: .migration)
        let step = try XCTUnwrap(history.steps.last)
        for kind in 0...3 {
            var current = first
            current.moveHistory?.projectionID = UUID()
            switch kind {
            case 0: current.moveHistory?.pending = []
            case 1: current.excludedPantryReceiptItemIDs = []
            case 2: current.moveHistory?.pending.append(photos[1])
            default: current.excludedPantryReceiptItemIDs?.append(UUID())
            }
            XCTAssertEqual(try history.plan(step, wholeBook: false, current: current).conflict, kind < 2)
        }
    }

    func testArchiveOnlyUnreadableSuffixAndContinueIfArchiveFails() throws {
        for longName in [false, true] {
            let root = try directory()
            let name = longName ? String(repeating: "h", count: 249) : "history"
            let file = root.appending(path: name)
            let store = HistoryTestStore()
            let first = LedgerViewModel(storage: store, history: LedgerHistory(file: file))
            XCTAssertNotNil(first.addPerson(name: "小林"))
            let suffix = Data([1, 2, 3, 4])
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: suffix)
            try handle.close()
            let reopened = LedgerViewModel(storage: store, history: LedgerHistory(file: file))
            XCTAssertEqual(reopened.history.steps.last?.origin, .restart)
            XCTAssertNotNil(reopened.addPerson(name: "小海"))
            let checked = LedgerViewModel(storage: store, history: LedgerHistory(file: file))
            XCTAssertEqual(checked.history.steps.last?.origin, .phone)
            XCTAssertEqual(checked.people.count, 2)
            let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            if !longName {
                let archive = try XCTUnwrap(files.first { $0.lastPathComponent != name })
                XCTAssertTrue(try Data(contentsOf: archive) == suffix)
            } else {
                XCTAssertEqual(files.count, 1)
            }
        }
    }

    func testUndoEntireMoveAllowsFreshImportAfterManualDeletion() throws {
        let ledger = LedgerViewModel(storage: HistoryTestStore())
        let package = MovePackage(old: MoveFixture.book(full: true))
        let plan = try MovePlan.make(package, into: ledger.currentSnapshot)
        let step = try XCTUnwrap(ledger.commitMove(plan))
        XCTAssertTrue(ledger.deleteReceipt(id: plan.added[0].id))
        XCTAssertTrue(ledger.deleteSettlement(id: plan.result.settlements[0].id))
        let skipped = try MovePlan.make(package, into: ledger.currentSnapshot)
        XCTAssertEqual(skipped.deleted.count, 1)
        XCTAssertEqual(skipped.result.settlements.count, 9)
        try ledger.restoreHistory(ledger.historyPlan(step, wholeBook: false))
        let again = try MovePlan.make(package, into: ledger.currentSnapshot)
        XCTAssertEqual(again.added.count, 106)
        XCTAssertEqual(again.result.settlements.count, 10)
        try ledger.commitMove(again)
        XCTAssertTrue(ledger.currentSnapshot == plan.result)
    }
}
