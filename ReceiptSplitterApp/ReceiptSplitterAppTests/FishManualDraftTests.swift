import Combine
import Foundation
import XCTest
import os
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

private final class DraftStorage: LedgerStateStoring {
    var ignore = false
    var writes = 0
    var loseAfter: Int?
    var definitelyEmpty = false
    var primaryUnavailable = false
    var loseReadbackOnSave = false
    func fishCanStartEmpty() -> Bool { definitelyEmpty }
    func persistedFishSnapshot() -> LedgerSnapshot? { primaryUnavailable ? nil : value }
    var value: LedgerSnapshot?
    init(_ initial: LedgerSnapshot) { value = initial }
    func loadSnapshot() -> LedgerSnapshot? { value }
    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        if !ignore { value = snapshot }
        writes += 1
        if loseReadbackOnSave || writes == loseAfter { primaryUnavailable = true }
    }
}

// No Keychain, URLSession, app files or clock-based waits in this suite.
@MainActor
private final class DemoPhoneLink: FishLedgerTransport {
    nonisolated let pairingID: String
    nonisolated let valid = OSAllocatedUnfairLock(initialState: true)
    nonisolated func isCurrent() -> Bool { valid.withLock { $0 } }
    func revoke() { valid.withLock { $0 = false } }
    init(_ id: String = "paired-A") { pairingID = id }

    enum Reply {
        case lost, unavailable, http(Int), held(String), json(String), ok, short, probe(Int), malformed
    }
    var books: [Reply] = []
    var acknowledgements: [Reply] = []
    var high = 0
    var review = "none"
    var tickets: [Data] = []
    var details: [Reply] = []
    var beforeResponse: (@MainActor (String) async -> Void)?
    private(set) var paths: [String] = []
    private(set) var uploads: [FishLedgerPacket] = []
    private(set) var acks: [FishLedgerPacket] = []
    private(set) var inFlight = 0
    private(set) var peak = 0

    nonisolated func ledgerRequest(_ path: String, body: Data?, order: Int?, drafts: Bool,
                                   review: Bool) async throws -> FishLedgerResponse {
        try await respond(path, body: body, order: order, drafts: drafts, review: review)
    }

    private func respond(_ path: String, body: Data?, order: Int?, drafts: Bool,
                         review: Bool) async throws -> FishLedgerResponse {
        paths.append(path)
        inFlight += 1
        peak = max(peak, inFlight)
        defer { inFlight -= 1 }
        await beforeResponse?(path)
        if let body {
            let packet = FishLedgerPacket(path: path, body: body, order: order, drafts: drafts,
                                          reviewID: review ? UUID() : nil)
            if path == "/v1/ledger" {
                XCTAssertFalse(drafts)
                XCTAssertGreaterThan(order ?? 0, 0)
                let snapshot = try LedgerBackup.decodeSnapshot(from: body)
                let next = books.isEmpty ? Reply.ok : books.removeFirst()
                if case .unavailable = next { throw FishReceiptError.unavailable }
                uploads.append(packet)
                let records = snapshot.receipts.count + snapshot.settlements.count
                let digest = String(repeating: "a", count: 64)
                let fields = #""records":\#(records),"digest":"\#(digest)""#
                if case .held(let reason) = next {
                    return json(#"{\#(fields),"current":false,"reason":"\#(reason)"}"#,
                                reason == "confirmation" ? 202 : 200)
                }
                return try reply(next, fallback: "{\(fields),\"current\":true}")
            }
            XCTAssertNil(order)
            XCTAssertTrue(drafts)
            let parts = path.split(separator: "/")
            XCTAssertEqual(parts.last, "ack")
            acks.append(packet)
            let result = try JSONDecoder().decode(FishAck.self, from: body)
            let echo = #"{"id":"\#(parts[2])","state":"acked","result":"\#(result.result!.rawValue)"}"#
            return try reply(acknowledgements.isEmpty ? .ok : acknowledgements.removeFirst(), fallback: echo)
        }
        XCTAssertTrue(drafts)
        XCTAssertFalse(review)
        let entries = try tickets.map { try JSONDecoder().decode(FishEntry.self, from: $0) }
        if path == "/v1/inbox" {
            let list = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)
            return json(#"{"high":\#(high),"review":"\#(self.review)","tickets":\#(list)}"#)
        }
        let i = try XCTUnwrap(entries.firstIndex { path == "/v1/receipts/" + $0.id.uuidString.lowercased() })
        return try reply(details.isEmpty ? .ok : details.removeFirst(), fallback: String(decoding: tickets[i], as: UTF8.self))
    }

    private func json(_ text: String, _ status: Int = 200) -> FishLedgerResponse {
        FishLedgerResponse(status: status, data: Data(text.utf8))
    }

    private func reply(_ reply: Reply, fallback: String) throws -> FishLedgerResponse {
        switch reply {
        case .short: return json(#"{"error":"传输不完整，请重传原包"}"#, 400)
        case .probe(let code): return FishLedgerResponse(status: code, data: Data(), stage: .window)
        case .malformed: return json(#"{"current":false,"reason":"confirmation"}"#, 202)
        case .lost: throw URLError(.networkConnectionLost)
        case .http(let status): return json(#"{"error":"试验"}"#, status)
        case .json(let text): return json(text)
        case .ok: return json(fallback)
        default: throw FishDraftIssue.invalid
        }
    }
}


private func id(_ number: Int) -> UUID {
    UUID(uuidString: "00000000-0000-0000-0000-" + String(format: "%012d", number))!
}

private func path(_ number: Int) -> String { "/v1/receipts/" + id(number).uuidString.lowercased() }

@MainActor
private final class DraftFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: DraftStorage
    let link = DemoPhoneLink()
    var ledger: LedgerViewModel
    var paired: DemoPhoneLink?
    lazy var session = reopen()

    init(_ book: LedgerSnapshot) {
        let store = DraftStorage(book)
        self.store = store
        ledger = LedgerViewModel(storage: store)
        paired = link
    }
    func queue() throws -> FishLedgerQueue { try FishLedgerQueue(directory: directory, pairingID: link.pairingID) }
    func seed(_ n: Int) throws {
        let q = try queue()
        try q.reconcile(high: n - 1, review: "none")
        try q.enqueue(ledger.durableFishSnapshot())
        try q.received(XCTUnwrap(q.next), adoption: .init(digest: "start", records: ledger.receipts.count, exportedAt: .now))
        link.high = n
    }
    func reopen() -> FishManualSession {
        FishManualSession(directory: directory) { [weak self] in self?.paired }
    }
    func restart() {
        store.primaryUnavailable = false
        ledger = LedgerViewModel(storage: store)
        session = reopen()
        session.prepare(ledger)
    }
    func run(_ action: FishManualSession.Action = .automatic) async throws {
        try await session.run(action, on: ledger)
    }
    func reject(_ reason: FishDraftIssue) async {
        do { try await run(); XCTFail("Expected \(reason)") }
        catch { XCTAssertEqual(error as? FishDraftIssue, reason) }
    }
    func acks() throws -> [FishAck] { try link.acks.map { try JSONDecoder().decode(FishAck.self, from: $0.body) } }
}

@MainActor
final class FishManualDraftTests: XCTestCase {
    func testSyncCopy() {
        XCTAssertNil(FishCopy.arrivals(0))
        XCTAssertEqual(FishCopy.arrivals(2), "鱼记的 2 笔已收进账本")
        let last = "今天 12:35"
        XCTAssertEqual(FishCopy.sync(nil, nil, aligned: last), "都对齐了，今天 12:35")
        XCTAssertEqual(FishCopy.sync(.unpaired, nil), "在微信里对鱼说「配对手机」，再把这里的数字发给她")
        XCTAssertEqual(FishCopy.sync(.unpaired, .pairing), FishCopy.pair)
        XCTAssertEqual(FishCopy.sync(.unpaired, .permission), "请在微信里让鱼检查这台手机的记账权限")
        XCTAssertEqual(FishCopy.sync(.weChat, .confirmation, aligned: last), "请在微信里回复鱼的核对消息")
        XCTAssertEqual(FishCopy.sync(.weChat, .changed), "有笔账没对上，请在微信里找鱼核对")
        XCTAssertEqual(FishCopy.sync(.resend, .declined, aligned: last), "想恢复原账，去「版本记录」退回。想用手机这本，就重新发。")
        XCTAssertEqual(FishCopy.sync(.resend, .older, aligned: last), "鱼有更新的账，请先核对手机这本")
        XCTAssertEqual(FishCopy.sync(nil, .unsupported), "请在微信里让鱼检查记账功能")
        XCTAssertEqual(FishCopy.sync(nil, .invalid, split: "面没分完。"), "面没分完。请到账本补齐分摊")
        XCTAssertEqual(FishCopy.sync(nil, .invalid, failure: 413), "账本太大，请先导出备份，再检查有没有重复的账")
        XCTAssertEqual(FishCopy.sync(nil, .invalid, failure: 415), "账本格式不支持，请更新小鱼记账")
        XCTAssertEqual(FishCopy.sync(nil, .invalid), "请到账本核对金额和分摊，改好后会自动同步")
        XCTAssertEqual(FishCopy.sync(nil, .notPersisted), "请先核对账本，未入账的小票请重新拍照或发送")
        let retry = "没连上电脑。手机和电脑在同一个 Wi-Fi 时会自己收"
        XCTAssertEqual(FishCopy.sync(.offline, .unreachable), retry)
        XCTAssertEqual(FishCopy.sync(.offline, .unreachable, aligned: last), retry + "\n上次对齐：" + last)
        XCTAssertEqual(FishCopy.sync(nil, nil, aligned: last, current: false), "有新改动，一会儿会自己对齐\n上次对齐：" + last)
        XCTAssertEqual(FishCopy.sync(nil, .invalidResponse, aligned: last), "还没对齐，会自己再试\n上次对齐：" + last)
        XCTAssertEqual(FishCopy.sync(nil, nil), "还没对过账，连上电脑就会自己对")
        XCTAssertEqual(FishCopy.sync(nil, .busy, aligned: last), "正在对账…")
        let waits: [FishManualSession.Waiting?] = [nil, .unpaired, .weChat, .resend, .offline]
        let issues: [FishDraftIssue?] = [nil, .unsupported, .permission, .changed, .invalid, .notPersisted,
            .alreadyRecorded, .conflict, .pairing, .busy, .confirmation, .older, .declined, .unreachable, .invalidResponse]
        for waiting in waits {
            for issue in issues {
                XCTAssertFalse(FishCopy.sync(waiting, issue).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    func testOnlyTicketErrorsCanProduceRejections() throws {
        // The former catch-all would return invalid for both local errors.
        let gap = LedgerBackup.SplitGap(receiptIndex: 0, rowIndex: 1, missing: 12)
        XCTAssertThrowsError(try FishResult(rejecting: gap)) { XCTAssertEqual($0 as? LedgerBackup.SplitGap, gap) }
        XCTAssertThrowsError(try FishResult(rejecting: FishDraftIssue.notPersisted)) {
            XCTAssertEqual($0 as? FishDraftIssue, .notPersisted)
        }
        XCTAssertEqual(try FishResult(rejecting: FishDraftIssue.changed), .changed)
        XCTAssertEqual(try FishResult(rejecting: FishDraftIssue.invalid), .invalid)
        let malformed = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "bad ticket"))
        XCTAssertEqual(try FishResult(rejecting: malformed), .invalid)
    }

    func testConflictWhileHeldPollsListAndRebindsUnsentAck() async throws {
        let f = fixture()
        try f.seed(8)
        f.link.tickets = [add()]
        f.link.books = [.held("confirmation"), .http(409), .ok]
        f.link.acknowledgements = [.lost]
        await f.reject(.unreachable)
        f.link.high = 10
        f.link.review = "confirmation"
        await f.reject(.confirmation)
        XCTAssertEqual(f.link.paths.last, "/v1/inbox")
        f.restart()
        await f.reject(.confirmation)
        XCTAssertEqual(f.link.uploads.map(\.order), [9, 9])
        XCTAssertEqual(f.link.acks.count, 1)
        f.link.review = "none"
        try await f.run()
        XCTAssertEqual(f.link.uploads.map(\.order), [9, 9, 11])
        XCTAssertEqual(try f.acks().map(\.ledgerOrder), [9, 11])
    }

    func testLocalGapDuringDetailKeepsTicketForRepair() async throws {
        let initial = try noodles(40)
        let f = fixture(initial)
        try f.seed(4)
        f.link.tickets = [ticket(41, "delete", target: 40, before: try graph(40, initial))]
        var partial = try noodles(42)
        partial.receipts[0].desktopRevision = nil
        partial.itemShares[0].amountMinor -= 1
        f.link.beforeResponse = { [weak f, partial] route in
            guard let f, route == path(41) else { return }
            f.ledger.recordReceipt(partial.receipts[0], items: partial.receiptItems, shares: partial.itemShares)
        }
        await f.reject(.invalid)
        await f.session.automatic?.value
        XCTAssertNotNil(f.session.splitHint)
        XCTAssertFalse(try f.queue().contains(id(41)))
        XCTAssertTrue(f.link.acks.isEmpty)
        f.link.beforeResponse = nil
        partial.itemShares[0].amountMinor += 1
        XCTAssertTrue(f.ledger.updateReceipt(partial.receipts[0], items: partial.receiptItems, shares: partial.itemShares))
        await f.session.automatic?.value
        XCTAssertEqual(try f.acks().map(\.result), [.applied])
    }

    func testTruncatedAckKeepsExactBytesUntilRetry() async throws {
        let f = fixture()
        try f.seed(5)
        f.link.tickets = [add()]
        f.link.acknowledgements = [.short, .ok]
        await f.reject(.unreachable)
        XCTAssertFalse(try f.queue().disputed)
        XCTAssertEqual(try f.queue().next, f.link.acks.first)
        f.restart()
        try await f.run()
        XCTAssertEqual(f.link.acks.count, 2)
        XCTAssertEqual(f.link.acks.first, f.link.acks.last)
        XCTAssertEqual(f.link.uploads.count, 1)
    }

    func testOnlyBackupRequestsReview() async throws {
        let f = fixture()
        try f.seed(8)
        f.session.prepare(f.ledger)
        f.ledger.onFishChange = nil
        let start = try XCTUnwrap(f.ledger.history.steps.first)
        let old = try noodles(10)
        func move() throws -> HistoryStep {
            let plan = try MovePlan.make(MovePackage(old: old), into: f.ledger.currentSnapshot)
            return try XCTUnwrap(f.ledger.commitMove(plan))
        }
        let step = try move()
        try await f.run()
        XCTAssertNil(try XCTUnwrap(f.link.uploads.last).reviewID)
        try f.ledger.restoreHistory(f.ledger.historyPlan(step, wholeBook: false))
        try await f.run()
        XCTAssertNil(try XCTUnwrap(f.link.uploads.last).reviewID)
        f.ledger.replaceLedger(with: old)
        try await f.run()
        XCTAssertNotNil(try XCTUnwrap(f.link.uploads.last).reviewID)
        try f.ledger.restoreHistory(f.ledger.historyPlan(start, wholeBook: true))
        try await f.run()
        XCTAssertNil(try XCTUnwrap(f.link.uploads.last).reviewID)
    }

    func testHandoverInProgressStopsMoveAndReturn() throws {
        let f = fixture()
        try f.seed(8)
        f.session.prepare(f.ledger)
        f.ledger.onFishChange = nil
        let start = try XCTUnwrap(f.ledger.history.steps.first)
        let move = try MovePlan.make(MovePackage(old: noodles(10)), into: f.ledger.currentSnapshot)
        let step = try XCTUnwrap(f.ledger.commitMove(move))
        let before = f.ledger.currentSnapshot
        // The fish's entry is noted as being written, but the app stopped before it was in the book.
        try f.queue().begin(plan(add(12, "茶", 500, [500]), before))
        var other = try noodles(20)
        other.receipts[0].merchantName = "别的店"
        let next = try MovePlan.make(MovePackage(old: other), into: before)
        XCTAssertEqual(next.added.count, 1)
        XCTAssertThrowsError(try f.ledger.commitMove(next)) { XCTAssertEqual($0 as? HistoryProblem, .busy) }
        for (target, whole) in [(step, false), (start, true)] {
            let back = try f.ledger.historyPlan(target, wholeBook: whole)
            XCTAssertThrowsError(try f.ledger.restoreHistory(back)) { XCTAssertEqual($0 as? HistoryProblem, .busy) }
        }
        XCTAssertEqual(f.ledger.currentSnapshot, before)
        XCTAssertTrue(try f.queue().recover(f.ledger))
        try f.ledger.commitMove(MovePlan.make(MovePackage(old: other), into: f.ledger.currentSnapshot))
        XCTAssertEqual(f.ledger.receipts.count, 3)
    }

    func testReimportOfSamePortableBookDoesNotRequestReview() async throws {
        var initial = try noodles(10)
        initial.retiredFishIDs = [id(99)]
        let f = fixture(initial)
        try f.seed(8)
        f.session.prepare(f.ledger)
        f.ledger.replaceLedger(with: initial)
        let backup = try LedgerBackup.decodeSnapshot(from: LedgerBackup.makeBackupData(from: initial))
        f.ledger.replaceLedger(with: backup)
        XCTAssertFalse(try f.queue().needsBook)
        XCTAssertEqual(f.store.writes, 0)
        try await f.run()
        XCTAssertTrue(f.link.uploads.isEmpty)
        XCTAssertEqual(f.ledger.currentSnapshot.retiredFishIDs, [id(99)])
    }

    func testNavigationPassesPairingAndEditOriginalExplicitly() throws {
        // This checks the call sites in a local simulator checkout, not SwiftUI's private view tree.
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ReceiptSplitterApp/Views")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: views.path), "Requires the source checkout")
        let record = try String(contentsOf: views.appendingPathComponent("Record/RecordView.swift"), encoding: .utf8)
        let edit = try String(contentsOf: views.appendingPathComponent("Review/ReceiptReviewView.swift"), encoding: .utf8)
        XCTAssertTrue(record.contains(".environmentObject(fishPairing)"))
        XCTAssertTrue(edit.contains(".environment(\\.fishOriginal, original)"))
    }

    private func book() -> LedgerSnapshot {
        let me = Person(id: id(1), name: "我", themeColorHex: "#007AFF", isSelf: true, createdAt: .now)
        let lin = Person(id: id(2), name: "小林", themeColorHex: "#007AFF", isSelf: false, createdAt: .now)
        return LedgerSnapshot(selfPerson: me, people: [lin], balanceBasis: [:], settlements: [],
                              receipts: [], receiptItems: [], itemShares: [])
    }

    private func fixture(_ initial: LedgerSnapshot? = nil) -> DraftFixture {
        let value = DraftFixture(initial ?? book())
        let directory = value.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return value
    }

    private func line(_ name: String, _ amount: Int, _ shares: [Int]) -> String {
        let parts = shares.enumerated().compactMap { index, value in
            value > 0 ? #"{"personId":"\#(id(index + 1))","amountMinor":\#(value)}"# : nil
        }.joined(separator: ",")
        return #"""
        {"merchantName":"\#(name)","dateISO8601":"2026-12-28","currency":"USD","category":"dining",
         "items":[{"name":"\#(name)","quantity":1,"amountMinor":\#(amount),"taxMinor":0,"crvMinor":0,"isTaxable":false}],
         "taxMinor":0,"tipMinor":0,"discountMinor":0,"totalMinor":\#(amount),"unassignedAmountLines":[],
         "splitPlan":{"version":1,"payerPersonId":"\#(id(1))","items":[{"shares":[\#(parts)]}]}}
        """#
    }

    private func ticket(_ n: Int, _ kind: String, target: Int? = nil, revision: Int = 1,
                        before: String = #"{"sameIds":[]}"#, after: String = "null", lin: Bool = true) -> Data {
        let friend = lin ? #",{"id":"\#(id(2))","name":"小林","isSelf":false}"# : ""
        return Data(#"""
        {"id":"\#(id(n))","source":"ledger","state":"ready","revision":\#(revision),"created":1800000000000,
        "kind":"\#(kind)","targetId":"\#(id(target ?? n))","people":[{"id":"\#(id(1))","name":"我","isSelf":true}\#(friend)],
        "before":\#(before),"after":\#(after)}
        """#.utf8)
    }

    private func add(_ k: Int = 12, _ name: String = "咖啡", _ cents: Int = 600,
                     _ amounts: [Int] = [600]) -> Data {
        ticket(k, "add", after: line(name, cents, amounts), lin: amounts.count > 1)
    }

    private func plan(_ bytes: Data, _ value: LedgerSnapshot) throws -> FishIntent {
        try JSONDecoder().decode(FishDraft.self, from: bytes)
            .plan(JSONDecoder().decode(FishEntry.self, from: bytes), in: value, detail: bytes)
    }

    private func graph(_ number: Int, _ value: LedgerSnapshot) throws -> String {
        let group = try XCTUnwrap(FishGraph.read(id(number), in: LedgerBackup.fishSnapshot(value)))
        return String(decoding: try JSONEncoder().encode(group), as: UTF8.self)
    }

    private func noodles(_ number: Int, _ amount: Int = 3600) throws -> LedgerSnapshot {
        let seed = book()
        return try plan(add(number, "面", amount, [amount / 2, amount / 2]), seed).candidate(in: seed)
    }

    func testQueuedBookDrainsBeforeRollbackAndDeletedTicketCannotReturn() async throws {
        let f = fixture()
        try f.seed(8)
        f.link.tickets = [add()]
        f.link.books = [.unavailable]
        await f.reject(.unreachable)
        let queued = try XCTUnwrap(f.queue().next)
        XCTAssertEqual(queued.order, 9)
        let step = try XCTUnwrap(f.ledger.history.steps.last)
        XCTAssertEqual(step.origin, .fish)
        // Use explicit cycles so we can observe the queue before reconnecting.
        f.ledger.onFishChange = nil
        try f.ledger.restoreHistory(f.ledger.historyPlan(step, wholeBook: false))
        XCTAssertEqual(f.ledger.currentSnapshot.retiredFishIDs, [id(12)])
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        f.restart()
        try await f.run()
        XCTAssertEqual(f.link.uploads.map(\.order), [9, 10])
        XCTAssertEqual(f.link.uploads.first?.body, queued.body)
        let final = try LedgerBackup.decodeSnapshot(from: XCTUnwrap(f.link.uploads.last).body)
        XCTAssertTrue(try final == LedgerBackup.fishSnapshot(f.ledger.currentSnapshot))
        XCTAssertTrue(final.receipts.isEmpty)
        XCTAssertEqual(try f.acks().map(\.ledgerOrder), [9])
        // The same ticket is still offered by the simulated inbox.
        f.link.high = 10
        try await f.run()
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        XCTAssertTrue(try f.queue().contains(id(12)))
        XCTAssertThrowsError(try plan(add(), f.ledger.currentSnapshot).candidate(in: f.ledger.currentSnapshot))
    }

    func testHistoryRestoredFishTicketAcceptsNextEdit() throws {
        let f = fixture()
        try f.seed(7)
        let q = try f.queue()
        let original = add(10, "面", 3600, [1800, 1800])
        let incoming = try plan(original, f.ledger.currentSnapshot)
        try q.begin(incoming)
        XCTAssertTrue(try q.recover(f.ledger))
        let written = try XCTUnwrap(f.ledger.history.steps.last)
        XCTAssertEqual(written.origin, .fish)
        try f.ledger.restoreHistory(f.ledger.historyPlan(written, wholeBook: false))
        XCTAssertEqual(f.ledger.currentSnapshot.retiredFishIDs, [id(10)])
        XCTAssertThrowsError(try incoming.candidate(in: f.ledger.currentSnapshot))
        let removed = try XCTUnwrap(f.ledger.history.steps.last)
        try f.ledger.restoreHistory(f.ledger.historyPlan(removed, wholeBook: false))
        XCTAssertEqual(f.ledger.currentSnapshot.retiredFishIDs, [])
        let updated = line("面", 3200, [1600, 1600])
        let edit = ticket(11, "edit", target: 10, before: try graph(10, f.ledger.currentSnapshot),
                          after: #"{"mode":"line","receipt":\#(updated)}"#)
        try q.begin(plan(edit, f.ledger.currentSnapshot))
        XCTAssertTrue(try q.recover(f.ledger))
        XCTAssertEqual(f.ledger.receipts.first?.rawTotalMinor, 3200)
    }

    func testShared1CrashAfterSecondWriteAndLostFirstAck() async throws {
        let initial = try noodles(10)
        let f = fixture(initial)
        try f.seed(7)
        let updated = line("面", 3200, [1600, 1600])
        let edit = ticket(11, "edit", target: 10, before: try graph(10, initial),
                          after: #"{"mode":"line","receipt":\#(updated)}"#)
        f.link.tickets = [add(), edit]
        f.store.loseAfter = 2
        await f.reject(.notPersisted)
        XCTAssertEqual(f.link.paths, ["/v1/inbox", path(12), path(11)])
        XCTAssertTrue(try f.queue().unresolved)
        XCTAssertNil(f.ledger.addPerson(name: "不能插队"))
        f.restart()
        XCTAssertEqual(f.session.recent.map(\.kind), [.edit, .add])
        XCTAssertEqual(f.session.received, 0)
        XCTAssertEqual(f.session.recent.first?.targetID, id(10))
        XCTAssertEqual(f.ledger.receipts.map(\.id), [id(10), id(12)])
        XCTAssertEqual(f.ledger.receipts.map(\.rawTotalMinor), [3200, 600])
        XCTAssertEqual(f.ledger.itemShares.filter { $0.personId == id(1) }.map(\.amountMinor).reduce(0,+), 2200)
        XCTAssertEqual(f.ledger.receipts[0].desktopRevision, 1)
        XCTAssertEqual(f.ledger.receipts[0].createdAt, initial.receipts[0].createdAt)
        XCTAssertEqual(f.ledger.receiptItems[0].id, initial.receiptItems[0].id)
        XCTAssertTrue(Set(initial.itemShares.map(\.id)).isSubset(of: Set(f.ledger.itemShares.map(\.id))))
        f.link.acknowledgements = [.lost]
        await f.reject(.unreachable)
        f.restart()
        try await f.run()
        XCTAssertEqual(f.link.uploads.map(\.order), [8])
        XCTAssertEqual(f.link.acks.map(\.path), [path(12) + "/ack", path(12) + "/ack", path(11) + "/ack"])
        XCTAssertEqual(f.link.acks[0], f.link.acks[1])
        XCTAssertEqual(try f.acks(), Array(repeating: FishAck(revision: 1, ledgerOrder: 8, result: .applied), count: 3))
        XCTAssertEqual(f.store.writes, 2)
    }

    func testShared2OverpaymentCrashAtIntentAndHeldBook() async throws {
        var initial = book()
        initial.balanceBasis[id(2)] = .init(usd: 3000, rmb: 0)
        initial = try plan(add(18, "茶", 100, [100]), initial).candidate(in: initial)
        let f = fixture(initial)
        try f.seed(20)
        XCTAssertTrue(f.ledger.deleteReceipt(id: id(18)))
        let payment = #"{"fromPersonId":"\#(id(2))","toPersonId":"\#(id(1))","currency":"USD","amountMinor":5000,"day":"2026-12-28"}"#
        f.link.tickets = [ticket(21, "settle", revision: 2, after: payment)]
        f.store.ignore = true
        await f.reject(.notPersisted)
        XCTAssertTrue(try f.queue().unresolved)
        XCTAssertTrue(f.ledger.settlements.isEmpty)
        f.store.ignore = false
        f.restart()
        let saved = try XCTUnwrap(f.ledger.settlements.first)
        XCTAssertEqual(f.session.received, 1)
        XCTAssertEqual(f.session.recent.first?.action, "还款")
        XCTAssertEqual(saved.id, id(21))
        XCTAssertEqual(saved.fromPersonId, id(2))
        XCTAssertEqual(saved.toPersonId, id(1))
        XCTAssertEqual(saved.amountMinor, 5000)
        XCTAssertNil(saved.note)
        XCTAssertEqual(f.ledger.balances[id(2)]?.usd, -2000)
        f.link.books = [.held("confirmation"), .held("confirmation"), .ok]
        await f.reject(.confirmation)
        XCTAssertEqual(try f.acks(), [.init(revision: 2, ledgerOrder: 21, result: .applied)])
        f.restart()
        f.link.tickets = [add()]
        await f.reject(.confirmation)
        XCTAssertEqual(f.session.waiting, .weChat)
        XCTAssertEqual(f.link.paths.last, "/v1/ledger")
        XCTAssertFalse(f.link.paths.contains(path(12)))
        f.link.tickets = []
        try await f.run()
        XCTAssertEqual(f.link.uploads.map(\.order), [21,21,21])
        XCTAssertTrue(f.link.uploads.allSatisfy { $0.body == f.link.uploads[0].body })
        XCTAssertEqual(f.ledger.settlements, [saved])
        XCTAssertTrue(f.ledger.deleteSettlement(id: saved.id))
        await f.session.automatic?.value
        XCTAssertTrue((f.ledger.currentSnapshot.retiredFishIDs ?? []).contains(id(21)))
    }

    func testShared3ConflictChangedAndRestartAfterAckCommit() async throws {
        let initial = try noodles(40)
        var local = initial
        local.receipts[0].rawTotalMinor = 3900
        local.receiptItems[0].amountMinor = 3900
        local.itemShares[0].amountMinor = 1950
        local.itemShares[1].amountMinor = 1950
        let f = fixture(local)
        try f.seed(29)
        f.link.high = 30
        f.link.tickets = [ticket(41, "delete", target: 40, before: try graph(40, initial))]
        f.link.books = [.http(409), .held("confirmation"), .ok]
        f.link.acknowledgements = [.lost, .ok]
        await f.reject(.unreachable)
        XCTAssertEqual(f.link.paths, ["/v1/inbox",path(41),"/v1/ledger","/v1/inbox","/v1/ledger",path(41)+"/ack"])
        XCTAssertEqual(f.link.uploads.map(\.order), [30,31])
        f.restart()
        try await f.run()
        XCTAssertEqual(try f.acks(), Array(repeating: .init(revision: 1, ledgerOrder: 31, result: .changed), count: 2))
        XCTAssertEqual(f.link.acks[0], f.link.acks[1])
        XCTAssertEqual(f.ledger.receipts.first?.rawTotalMinor, 3900)
    }

    func testCrashAfterFetchAndBeforeSend() async throws {
        let f = fixture()
        try f.seed(1)
        f.link.tickets = [add()]
        f.link.details = [.lost]
        await f.reject(.unreachable)
        XCTAssertFalse(try f.queue().contains(id(12)))
        f.restart()
        f.link.books = [.unavailable]
        await f.reject(.unreachable)
        let packet = try XCTUnwrap(f.queue().next)
        XCTAssertTrue(f.link.uploads.isEmpty)
        f.restart()
        try await f.run()
        XCTAssertEqual(f.link.uploads.first, packet)
        XCTAssertEqual(f.store.writes, 1)
        XCTAssertEqual(f.link.paths.filter { $0 == path(12) }.count, 2)
    }

    func testBadPacketsKeepUnboundResultsAndRebuildAfterEdit() async throws {
        for code in [400, 413, 415, 422] {
            let f = fixture()
            try f.seed(4)
            f.link.tickets = [add()]
            f.link.books = [.http(code)]
            await f.reject(.invalid)
            XCTAssertNil(try f.queue().next)
            XCTAssertEqual(try f.queue().failure, code)
            XCTAssertEqual(f.session.bookFailure, code)
            f.restart()
            await f.reject(.invalid)
            XCTAssertEqual(f.link.uploads.count, 1)
            XCTAssertTrue(f.link.acks.isEmpty)
            XCTAssertNotNil(f.ledger.addPerson(name: "小王"))
            await f.session.automatic?.value
            XCTAssertEqual(f.link.uploads.map(\.order), [5, 6])
            XCTAssertEqual(try f.acks(), [.init(revision: 1, ledgerOrder: 6, result: .applied)])
        }
    }

    func testWindowFailuresAndContradictionsNeverAdvanceHead() async throws {
        let f = fixture()
        try f.seed(1)
        f.link.tickets = [add()]
        let bad = #"{"current":true,"reason":"older","records":1,"digest":"\#(String(repeating: "b", count: 64))"}"#
        f.link.books = [.short, .lost, .probe(401), .probe(413), .http(503), .malformed, .json(bad),
                        .http(401), .http(403), .http(404), .http(418), .ok]
        let failures: [FishDraftIssue] = [.unreachable,.unreachable,.unreachable,.unreachable,.unreachable,
            .invalidResponse,.invalidResponse,.pairing,.permission,.unsupported,.invalidResponse]
        for reason in failures {
            await f.reject(reason)
            XCTAssertTrue(f.link.acks.isEmpty)
            XCTAssertEqual(try f.queue().next, f.link.uploads.first)
            if reason == .unreachable { XCTAssertEqual(f.session.waiting, .offline) }
        }
        try await f.run()
        XCTAssertTrue(f.link.uploads.allSatisfy { $0 == f.link.uploads[0] })
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertNotNil(f.session.lastAligned)
    }

    func testRejectedAckAndBadEchoDoNotLoseFollowingResults() async throws {
        for code in [404,409,400,413,415,422] {
            let f = fixture()
            try f.seed(2)
            f.link.tickets = [add(), add(13, "冰茶")]
            f.link.acknowledgements = [.http(code), .json(#"{"id":"\#(id(13))","state":"acked","result":"changed"}"#)]
            await f.reject(.invalidResponse)
            XCTAssertTrue(try f.queue().disputed)
            XCTAssertEqual(try f.queue().next?.id, id(13))
            f.restart()
            await f.reject(.changed)
            XCTAssertNil(try f.queue().next)
            XCTAssertEqual(f.link.acks[1], f.link.acks[2])
            XCTAssertTrue(try f.queue().contains(id(12)))
            // The next complete book settles it. The notice must not stay for ever.
            XCTAssertTrue(f.ledger.deleteReceipt(id: id(12)))
            await f.session.automatic?.value
            try await f.run()
            XCTAssertFalse(try f.queue().disputed)
            XCTAssertNotNil(f.session.lastAligned)
        }
    }

    func testOlderAndDeclinedRequireReviewWithoutLocalChanges() async throws {
        for reason in ["older", "declined"] {
            let f = fixture()
            try f.seed(3)
            f.link.tickets = [add()]
            f.link.books = [.held(reason)]
            await f.reject(reason == "older" ? .older : .declined)
            XCTAssertEqual(f.session.waiting, .resend)
            XCTAssertEqual(f.link.acks.count, reason == "older" ? 0 : 1)
            f.restart()
            f.link.high = 9
            f.link.review = "declined"
            try await f.run(.resume)
            XCTAssertEqual(f.link.uploads.map(\.order), [4,10])
            XCTAssertNotNil(f.link.uploads.last?.reviewID)
            XCTAssertEqual(try f.acks().first?.ledgerOrder, reason == "older" ? 10 : 4)
        }
    }

    func testCollisionWaitsOnInboxWithoutInventingProof() async throws {
        let f = fixture()
        try f.seed(3)
        f.link.tickets = [add()]
        f.link.books = [.http(409)]
        f.link.beforeResponse = { [weak f] route in
            if route == "/v1/ledger" { f?.link.review = "confirmation" }
        }
        await f.reject(.confirmation)
        f.restart()
        await f.reject(.confirmation)
        XCTAssertEqual(f.link.paths.suffix(2), ["/v1/inbox","/v1/inbox"])
        XCTAssertTrue(f.link.acks.isEmpty)
        f.link.high = 6
        f.link.review = "declined"
        await f.reject(.declined)
        XCTAssertTrue(f.link.acks.isEmpty)
        f.link.beforeResponse = nil
        try await f.run(.resume)
        XCTAssertEqual(try f.acks().first?.ledgerOrder, 7)
    }

    func testReinstallAndImportBeforeLateDetail() async throws {
        let f = fixture()
        f.link.high = 5
        f.link.tickets = [add()]
        try await f.run(.startup)
        XCTAssertEqual(f.link.paths, ["/v1/inbox","/v1/ledger"])
        XCTAssertEqual(f.link.uploads.first?.order, 6)
        XCTAssertNotNil(f.link.uploads.first?.reviewID)
        let backup = try noodles(40)
        f.link.beforeResponse = { [weak f] route in
            if route == path(12) { f?.ledger.replaceLedger(with: backup) }
        }
        await f.reject(.conflict)
        await f.session.automatic?.value
        XCTAssertEqual(f.link.paths.last, "/v1/ledger")
        XCTAssertNotNil(f.link.uploads.last?.reviewID)
        XCTAssertEqual(f.ledger.receipts.map(\.id), [id(40)])
        XCTAssertFalse(try f.queue().contains(id(12)))
    }

    func testFieldsPreservePhotoAndLockSkipsOnlyEditedTarget() async throws {
        var original = try noodles(10)
        original.receipts[0].source = .photo
        original.receipts[0].rawTextLines = ["留在手机"]
        original.receiptItems[0].sourceLineReference = "OCR"
        let f = fixture(original)
        try f.seed(10)
        let before = try graph(10, original)
        let fields = #"{"mode":"fields","day":"2026-12-29","payerPersonId":"\#(id(2))"}"#
        f.link.tickets = [ticket(11, "edit", target: 10, before: before, after: fields), add()]
        let stale = try XCTUnwrap(FishGraph.read(id(10), in: original))
        let lease = FishEdit(id(10))
        f.ledger.editingFish.add(lease)
        try await f.run()
        XCTAssertEqual(f.ledger.receipts.first, original.receipts.first)
        XCTAssertEqual(f.ledger.receipts.count, 2)
        f.ledger.editingFish.remove(lease)
        try await f.run()
        let revised = try XCTUnwrap(FishGraph.read(id(10), in: f.ledger.currentSnapshot))
        XCTAssertEqual(revised.receipt.rawTextLines, ["留在手机"])
        XCTAssertEqual(revised.receipt.payerPersonId, id(2))
        XCTAssertEqual(revised.receiptItems, stale.receiptItems)
        XCTAssertEqual(revised.itemShares, stale.itemShares)
        XCTAssertNil(FishCopy.edit(stale, current: stale))
        XCTAssertEqual(FishCopy.edit(stale, current: revised), "这笔刚在微信里改过，请重新打开")
        XCTAssertEqual(FishCopy.edit(stale, current: nil), "这笔刚在微信里改过，请重新打开")
        XCTAssertFalse(f.ledger.updateReceipt(stale.receipt, items: stale.receiptItems,
                                             shares: stale.itemShares, original: stale))
        XCTAssertFalse(f.ledger.deleteReceipt(id: id(10), original: stale))
        let upload = String(decoding: try XCTUnwrap(f.link.uploads.last?.body), as: UTF8.self)
        XCTAssertFalse(upload.contains("留在手机"))
        XCTAssertFalse(upload.contains("OCR"))
        f.link.tickets = [ticket(13, "delete", target: 10, before: try graph(10, f.ledger.currentSnapshot))]
        try await f.run()
        XCTAssertNil(FishGraph.read(id(10), in: f.ledger.currentSnapshot))
        XCTAssertTrue((f.ledger.currentSnapshot.retiredFishIDs ?? []).contains(id(10)))
        XCTAssertEqual(f.session.recent.map(\.kind), [.delete, .edit, .add])
        XCTAssertEqual(f.session.recent.map(\.action), ["删除", "修改", "记账"])
        XCTAssertEqual(f.session.recent.first?.targetID, id(10))
    }

    func testRosterAndDuplicateDriftInvalidSplitAndNonOwnerOnly() async throws {
        var value = try noodles(40)
        let f = fixture(value)
        try f.seed(9)
        value.itemShares[0].amountMinor -= 1
        value.itemShares[1].amountMinor += 1
        f.link.tickets = [ticket(41, "delete", target: 40, before: try graph(40, value)),
                          add(42, "面", 3600, [1800,1800]), add(43, "水", 15, [4,10]),
                          add(44, "茶", 20, [0,20]), add(45, "饭", 20, [3,17])]
        try await f.run()
        XCTAssertEqual(try f.acks().map(\.result), [.changed, .changed, .invalid, .applied, .applied])
        XCTAssertEqual(f.ledger.itemShares.suffix(3).map(\.amountMinor), [20,3,17])
        XCTAssertTrue(f.ledger.itemShares.allSatisfy(\.isManualOverride))
        XCTAssertEqual(f.link.uploads.count, 1)
        XCTAssertNotNil(f.ledger.addPerson(name: " 小林 "))
        f.link.tickets = [add(46,"菜",20,[10,10])]
        await f.session.automatic?.value
        XCTAssertEqual(try f.acks().last?.result, .changed)
    }

    func testLostDetailVersionAndPairingCannotAuthorizeWrite() async throws {
        let f = fixture()
        try f.seed(8)
        f.link.tickets = [add()]
        f.link.details = [.http(404),.json("{}"),.json(String(decoding: add(13), as: UTF8.self))]
        for _ in 0..<3 { try await f.run() }
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        f.link.beforeResponse = { [weak f] route in
            if route == path(12) { f?.link.revoke() }
        }
        await f.reject(.pairing)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        XCTAssertTrue(f.link.acks.isEmpty)
    }

    func testAutomaticChangesCoalesceAndKeepLastTwenty() async throws {
        let f = fixture()
        try f.seed(1)
        f.link.tickets = (10...30).map { add($0,"茶\($0)") }
        f.link.beforeResponse = { [weak f] route in
            guard let f, route == path(10) else { return }
            f.session.start(f.ledger)
            _ = f.ledger.addPerson(name: "小夏")
            await Task.yield()
        }
        f.session.start(f.ledger)
        await f.session.automatic?.value
        XCTAssertEqual(f.link.peak, 1)
        XCTAssertEqual(f.link.uploads.count, 1)
        XCTAssertEqual(f.session.recent.map(\.id), (11...30).reversed().map(id))
        XCTAssertEqual(f.session.recent.first?.amountMinor, 600)
        XCTAssertEqual(f.session.recent.first?.name, "茶30")
        XCTAssertEqual(f.session.received, 21)
        f.restart()
        XCTAssertEqual(f.session.received, 0)
        XCTAssertEqual(f.session.recent.count, 20)
        XCTAssertNotNil(f.session.lastAligned)
    }

    func testNoPairingNoRequests() async throws {
        let f = fixture()
        f.paired = nil
        f.session.prepare(f.ledger)
        f.session.start(f.ledger)
        XCTAssertNotNil(f.ledger.addPerson(name: "小白"))
        await f.session.automatic?.value
        XCTAssertEqual(f.session.waiting, .unpaired)
        XCTAssertTrue(f.link.paths.isEmpty)
    }

    func testReadbackRecoveryInSameSessionPrecedesImportAndRecurringWork() async throws {
        let f = fixture()
        try f.seed(5)
        f.link.tickets = [add()]
        f.store.loseAfter = 1
        await f.reject(.notPersisted)
        f.store.primaryUnavailable = false
        XCTAssertThrowsError(try f.ledger.durableFishSnapshot())
        f.ledger.replaceLedger(with: try noodles(90))
        XCTAssertEqual(f.ledger.generateDueRecurringBills(), 0)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        try await f.run()
        XCTAssertEqual(f.ledger.receipts.map(\.id), [id(12)])
        XCTAssertEqual(f.store.writes, 1)
        XCTAssertEqual(try f.acks().first?.ledgerOrder, 6)
    }

    func testDeleteAfterDiskBeforeRecoveryAndChangedInsteadOfReplay() async throws {
        for deleted in [false,true] {
            let initial = try noodles(40)
            let f = fixture(initial)
            try f.seed(4)
            let change = ticket(41,"delete",target: 40,before: try graph(40, initial))
            let intent = try plan(change, initial)
            try f.queue().begin(intent)
            if deleted {
                f.store.value = try intent.candidate(in: initial)
            } else {
                var changed = initial
                changed.receipts[0].updatedAt = .distantPast
                f.store.value = changed
            }
            f.restart()
            try await f.run()
            XCTAssertEqual(try f.acks().first?.result, deleted ? .applied : .changed)
            XCTAssertEqual(f.ledger.receipts.isEmpty, deleted)
            XCTAssertEqual(f.store.writes, 0)
        }
    }

    func testHeldImportNeverOvertakesFrozenPacket() async throws {
        let f = fixture()
        try f.seed(10)
        f.link.tickets = [add()]
        f.link.books = [.held("confirmation"),.held("confirmation"),.ok,.ok]
        await f.reject(.confirmation)
        let frozen = try XCTUnwrap(f.queue().next)
        f.ledger.replaceLedger(with: try noodles(40))
        await f.session.automatic?.value
        XCTAssertEqual(try f.queue().next, frozen)
        XCTAssertEqual(f.link.uploads, [frozen, frozen])
        f.restart()
        try await f.run()
        XCTAssertEqual(f.link.uploads.map(\.order), [11,11,11,12])
        XCTAssertNotNil(f.link.uploads.last?.reviewID)
        XCTAssertEqual(f.link.acks.count, 1)
    }

    func testPartialRoundPublishesFirstAndNeverRewritesAfterLatePairSwitch() async throws {
        let f = fixture()
        try f.seed(5)
        f.link.tickets = [add(),add(13,"茶")]
        f.link.details = [.ok,.lost]
        await f.reject(.unreachable)
        XCTAssertTrue(f.link.acks.isEmpty)
        f.restart()
        try await f.run()
        XCTAssertEqual(f.link.paths.suffix(2), ["/v1/ledger",path(12) + "/ack"])
        f.link.beforeResponse = { [weak f] route in
            guard route == path(13), let f else { return }
            f.paired = DemoPhoneLink("new")
            f.session.start(f.ledger)
        }
        await f.reject(.pairing)
        await f.session.automatic?.value
        XCTAssertEqual(f.ledger.receipts.map(\.id), [id(12)])
        XCTAssertEqual(f.paired?.uploads.first?.order, 1)
        XCTAssertTrue(f.session.recent.isEmpty)
        XCTAssertFalse(try f.queue().contains(id(13)))
    }

    func testBadLineAndIncompleteBeforeNeverBecomeLocalDeletes() async throws {
        let initial = try noodles(40)
        let f = fixture(initial)
        try f.seed(6)
        let before = try graph(40, initial).replacingOccurrences(of: #""crvMinor":0"#, with: #""oldDeposit":0"#)
        f.link.tickets = [ticket(41,"delete",target: 40,before: before),
                          add(42,"税费"), add(43," 票"), add(44,"饭",30,[0,0]), add(45,"面",600,[-1])]
        try await f.run()
        XCTAssertEqual(f.ledger.currentSnapshot, initial)
        XCTAssertEqual(try f.acks().map(\.result), Array(repeating: .invalid, count: 5))
        XCTAssertEqual(f.link.uploads.count, 1)
    }

    func testLookupAfterDetailConflictWaitsAndRetries() async throws {
        let f = fixture()
        try f.seed(9)
        f.link.tickets = [add()]
        f.link.details = [.http(409)]
        f.link.beforeResponse = { [weak f] route in
            if route == path(12) { f?.link.review = "confirmation" }
        }
        await f.reject(.confirmation)
        XCTAssertEqual(f.link.paths, ["/v1/inbox", path(12), "/v1/inbox"])
        XCTAssertTrue(f.link.uploads.isEmpty)
        f.link.beforeResponse = nil
        f.link.review = "none"
        try await f.run()
        XCTAssertEqual(f.store.writes, 1)
    }

    func testLocalGapDoesNotReleaseIntentOrStartNetwork() async throws {
        var partial = try noodles(40)
        partial.receipts[0].desktopRevision = nil
        partial.itemShares[0].amountMinor -= 1
        let f = fixture(partial)
        await f.reject(.invalid)
        XCTAssertTrue(f.link.paths.isEmpty)
        XCTAssertTrue(f.session.splitHint?.contains("0.01") == true)
        XCTAssertTrue(f.session.splitHint?.contains("面") == true)
        XCTAssertNil(try f.queue().next)
    }

    func testSettlementDuplicateAndRetiredTargetAreChanged() async throws {
        let payment = #"{"fromPersonId":"\#(id(2))","toPersonId":"\#(id(1))","currency":"USD","amountMinor":5000,"day":"2026-12-28"}"#
        let initial = book()
        let paid = try plan(ticket(21,"settle",after: payment), initial).candidate(in: initial)
        let f = fixture(paid)
        try f.seed(5)
        f.link.tickets = [ticket(22,"settle",after: payment)]
        try await f.run()
        XCTAssertTrue(f.ledger.deleteSettlement(id: id(21)))
        f.link.tickets = [ticket(21,"settle",after: payment)]
        await f.session.automatic?.value
        XCTAssertEqual(try f.acks().map(\.result), [.changed, .changed])
        XCTAssertTrue(f.ledger.settlements.isEmpty)
    }

    func testDayAtDSTAndDateLine() throws {
        for name in ["America/Los_Angeles","Pacific/Kiritimati","Pacific/Honolulu","Asia/Shanghai"] {
            for day in ["2026-03-08","2026-11-01","2026-12-31","2028-02-29"] {
                let zone = try XCTUnwrap(TimeZone(identifier: name))
                let stamp = try FishDraft.day(day, zone: zone)
                for z in [zone,TimeZone(secondsFromGMT: 0)!] {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.timeZone = z
                    formatter.dateFormat = "yyyy-MM-dd"
                    XCTAssertEqual(formatter.string(from: stamp), day)
                }
            }
        }
    }

}

extension FishManualDraftTests {
    private func adjustmentBook() throws -> LedgerSnapshot {
        var snapshot = book()
        let graph = try XCTUnwrap(plan(add(3,"午饭",1501,[751,750]), snapshot).after)
        var receipt = graph.receipt
        receipt.desktopRevision = nil
        receipt.taxMinor = 21
        receipt.tipMinor = 5
        receipt.discountMinor = 11
        receipt.rawTotalMinor = 1516
        snapshot.receipts = [receipt]
        snapshot.receiptItems = [
            ReceiptItem(id: UUID(), receiptId: receipt.id, name: "附加", quantity: 1,
                        amountMinor: 21, sourceLineReference: "taxMinor"),
            graph.receiptItems[0],
            ReceiptItem(id: UUID(), receiptId: receipt.id, name: "优惠 / Coupon", quantity: 1,
                        amountMinor: 11, sourceLineReference: nil),
            ReceiptItem(id: UUID(), receiptId: receipt.id, name: "小费/费用", quantity: 1,
                        amountMinor: 5, sourceLineReference: "服务")
        ]
        return snapshot
    }

    private func splitEditor(_ snapshot: LedgerSnapshot) -> SplitMatrixViewModel {
        SplitMatrixViewModel(receipt: snapshot.receipts[0], allItems: snapshot.receiptItems,
                             allShares: snapshot.itemShares, people: [snapshot.selfPerson] + snapshot.people)
    }

    @MainActor
    func testLocalSplitEmptyProductKeepsAdjustmentPositionsThroughSave() throws {
        let snapshot = try adjustmentBook()
        let storage = DraftStorage(snapshot)
        let ledger = LedgerViewModel(storage: storage)
        let editor = splitEditor(snapshot)
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(snapshot)) { error in
            XCTAssertEqual(error as? LedgerBackup.SplitGap,
                           LedgerBackup.SplitGap(receiptIndex: 0, rowIndex: 1, missing: 1501))
        }
        XCTAssertNotNil(editor.saveIssue(in: ledger))
        editor.toggleParticipant(snapshot.selfPerson)
        XCTAssertNil(editor.saveIssue(in: ledger))
        XCTAssertEqual(editor.shares.map(\.receiptItemId), [snapshot.receiptItems[1].id])
        XCTAssertEqual(editor.totalShareAmount(for: snapshot.selfPerson.id), 1516)
        XCTAssertTrue(ledger.updateReceipt(snapshot.receipts[0], items: editor.items, shares: editor.shares))
        let saved = try XCTUnwrap(storage.value)
        XCTAssertEqual(saved.receiptItems, snapshot.receiptItems)
        XCTAssertEqual(saved.itemShares, editor.shares)
        XCTAssertNoThrow(try LedgerBackup.fishSnapshot(saved))
    }

    @MainActor
    func testLocalSplitOneCentRepairPreservesHistoricalAdjustmentShare() throws {
        var snapshot = try adjustmentBook()
        let rows = snapshot.receiptItems
        let history = ItemShare(id: UUID(), receiptItemId: rows[2].id, personId: snapshot.people[0].id,
                                amountMinor: 11, isManualOverride: true)
        snapshot.itemShares = [history, ItemShare(id: UUID(), receiptItemId: rows[1].id,
                                               personId: snapshot.selfPerson.id, amountMinor: 1500, isManualOverride: true)]
        let ledger = LedgerViewModel(storage: DraftStorage(snapshot))
        let editor = splitEditor(snapshot)
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(snapshot)) { error in
            XCTAssertEqual(error as? LedgerBackup.SplitGap,
                           LedgerBackup.SplitGap(receiptIndex: 0, rowIndex: 1, missing: 1))
        }
        XCTAssertNotNil(editor.saveIssue(in: ledger))
        XCTAssertTrue(editor.updateManualShareAmount(item: rows[1], person: snapshot.selfPerson, text: "15.01"))
        XCTAssertNil(editor.saveIssue(in: ledger))
        XCTAssertEqual(editor.totalShareAmount(for: snapshot.selfPerson.id), 1516)
        XCTAssertFalse(editor.updateManualShareAmount(item: rows[2], person: snapshot.people[0], text: "0.11"))
        editor.toggle(person: snapshot.people[0], for: rows[2])
        editor.toggleAllItems(for: snapshot.people[0])
        editor.applyEqualSplitToAllItems()
        XCTAssertEqual(editor.shares.filter { $0.receiptItemId != rows[1].id }, [history])
        XCTAssertTrue(editor.isParticipatingInAllItems(person: snapshot.people[0]))
        XCTAssertNil(editor.saveIssue(in: ledger))
        XCTAssertTrue(ledger.updateReceipt(snapshot.receipts[0], items: editor.items, shares: editor.shares))
        XCTAssertTrue(ledger.itemShares.contains(history))
    }

    @MainActor
    func testLocalSplitRequiresValidAmountsMembersAndReceiptTotal() throws {
        var snapshot = try adjustmentBook()
        let ledger = LedgerViewModel(storage: DraftStorage(snapshot))
        snapshot.itemShares = [ItemShare(id: UUID(), receiptItemId: snapshot.receiptItems[1].id,
                                         personId: snapshot.selfPerson.id, amountMinor: 1501, isManualOverride: false)]
        XCTAssertNil(splitEditor(snapshot).saveIssue(in: ledger))
        for cents in [-1, 0, 1500, 1502] {
            var bad = snapshot
            bad.itemShares[0].amountMinor = cents
            XCTAssertNotNil(splitEditor(bad).saveIssue(in: ledger))
        }
        var wrong = snapshot
        wrong.receiptItems = [snapshot.receiptItems[1]]
        wrong.itemShares[0].amountMinor = 1500
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: ledger))
        wrong.itemShares[0].amountMinor = 1501
        XCTAssertNil(splitEditor(wrong).saveIssue(in: ledger))
        wrong = snapshot
        wrong.receiptItems[1].amountMinor = 0
        wrong.receipts[0].rawTotalMinor = 15
        wrong.itemShares.removeAll()
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: ledger))
        wrong = snapshot
        wrong.receipts[0].rawTotalMinor += 1
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: ledger))
        wrong = snapshot
        wrong.receipts[0].payerPersonId = UUID()
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: ledger))
        wrong = snapshot
        wrong.itemShares[0].personId = snapshot.people[0].id
        var changed = book()
        changed.people.removeAll()
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: LedgerViewModel(storage: DraftStorage(changed))))
        wrong = snapshot
        wrong.itemShares.append(ItemShare(id: UUID(), receiptItemId: snapshot.receiptItems[0].id,
                                          personId: UUID(), amountMinor: 21, isManualOverride: false))
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: ledger))
        wrong = snapshot
        wrong.receipts[0].desktopRevision = 1
        XCTAssertNotNil(splitEditor(wrong).saveIssue(in: ledger))
    }

    @MainActor
    func testLocalSplitExactAdjustmentNamesReferencesAndRepeatedProductNames() throws {
        var snapshot = try adjustmentBook()
        let ledger = LedgerViewModel(storage: DraftStorage(snapshot))
        let product = snapshot.receiptItems[1]
        snapshot.itemShares = [ItemShare(id: UUID(), receiptItemId: product.id, personId: snapshot.selfPerson.id,
                                         amountMinor: product.amountMinor, isManualOverride: false)]
        for name in ["税费", "小费", "小费/费用", "优惠 / Coupon"] {
            snapshot.receiptItems[0].name = name
            snapshot.receiptItems[0].sourceLineReference = "票面行"
            XCTAssertNil(splitEditor(snapshot).saveIssue(in: ledger))
        }
        snapshot.receiptItems[0].name = product.name
        for reference in ["taxMinor", "tipMinor", "discountMinor"] {
            snapshot.receiptItems[0].sourceLineReference = reference
            XCTAssertNil(splitEditor(snapshot).saveIssue(in: ledger))
        }
        snapshot.receiptItems[0].sourceLineReference = "taxMinor-extra"
        snapshot.receipts[0].rawTotalMinor += 21
        XCTAssertNotNil(splitEditor(snapshot).saveIssue(in: ledger))
        snapshot.receiptItems[0].name = "税费包"
        let editor = splitEditor(snapshot)
        XCTAssertNotNil(editor.saveIssue(in: ledger))
        editor.toggle(person: snapshot.selfPerson, for: snapshot.receiptItems[0])
        XCTAssertNil(editor.saveIssue(in: ledger))
    }
}
