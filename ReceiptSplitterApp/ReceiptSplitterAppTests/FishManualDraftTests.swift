import Combine
import Foundation
import XCTest
import os
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

private let ticketID = "30000000-0000-4000-8000-000000000003"
private let otherID = "40000000-0000-4000-8000-000000000004"
private let header = #""id":"\#(ticketID)","source":"ledger","state":"ready","revision":1,"created":1800000000000"#
private let example = #"""
{\#(header),"receipt":{
 "merchantName":"午饭","dateISO8601":"2026-12-27","currency":"USD","category":"dining",
 "items":[{"name":"午饭","quantity":1,"amountMinor":1501,"sourceLine":"午饭","taxMinor":0,"crvMinor":0,"isTaxable":false}],
 "taxMinor":0,"tipMinor":0,"discountMinor":0,"totalMinor":1501,"unassignedAmountLines":[],
 "splitPlan":{"version":1,"payerPersonId":"10000000-0000-4000-8000-000000000001","items":[{"shares":[
 {"personId":"10000000-0000-4000-8000-000000000001","amountMinor":751},
 {"personId":"20000000-0000-4000-8000-000000000002","amountMinor":750}]}]}}}
"""#

private final class DraftStorage: LedgerStateStoring {
    var ignore = false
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
        if loseReadbackOnSave { primaryUnavailable = true }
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
        case lost, unavailable, http(Int), held(String), json(String), ok
    }
    var books: [Reply] = []
    var acknowledgements: [Reply] = []
    var details: [Reply] = []
    var list = "[{\(header)}]"
    var detail = example
    var malformedFirst = false
    var beforeResponse: (@MainActor (String) async -> Void)?
    private(set) var paths: [String] = []
    private(set) var uploads: [FishLedgerPacket] = []
    private(set) var acks: [FishLedgerPacket] = []
    private(set) var fetched: [String] = []
    private(set) var inFlight = 0
    private(set) var peak = 0

    nonisolated func ledgerRequest(_ path: String, body: Data?, order: Int?, drafts: Bool) async throws -> FishLedgerResponse {
        try await respond(path, body: body, order: order, drafts: drafts)
    }

    private func respond(_ path: String, body: Data?, order: Int?, drafts: Bool) async throws -> FishLedgerResponse {
        paths.append(path)
        inFlight += 1
        peak = max(peak, inFlight)
        defer { inFlight -= 1 }
        await beforeResponse?(path)
        if let body {
            let packet = FishLedgerPacket(path: path, body: body, order: order, drafts: drafts)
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
            guard parts.count == 4, ["ack", "decline"].contains(String(parts[3])) else {
                throw FishDraftIssue.invalid
            }
            acks.append(packet)
            let state = parts[3] == "ack" ? "saved" : "declined"
            let next = acknowledgements.isEmpty ? Reply.ok : acknowledgements.removeFirst()
            return try reply(next, fallback: #"{"id":"\#(parts[2])","state":"\#(state)"}"#)
        }
        XCTAssertTrue(drafts)
        XCTAssertNil(order)
        if path == "/v1/inbox" { return json("{\"tickets\":\(list)}") }
        fetched.append(path)
        if path == "/v1/receipts/" + otherID {
            if malformedFirst { return json("{}") }
            return json(example.replacingOccurrences(of: ticketID, with: otherID))
        }
        XCTAssertEqual(path, "/v1/receipts/" + ticketID)
        return try reply(details.isEmpty ? .ok : details.removeFirst(), fallback: detail)
    }

    private func json(_ text: String, _ status: Int = 200) -> FishLedgerResponse {
        FishLedgerResponse(status: status, data: Data(text.utf8))
    }

    private func reply(_ reply: Reply, fallback: String) throws -> FishLedgerResponse {
        switch reply {
        case .lost: throw URLError(.networkConnectionLost)
        case .http(let status): return json(#"{"error":"试验"}"#, status)
        case .json(let text): return json(text)
        case .ok: return json(fallback)
        default: throw FishDraftIssue.invalid
        }
    }
}

@MainActor
private final class DraftFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: DraftStorage
    let ledger: LedgerViewModel
    let link = DemoPhoneLink()
    var paired: DemoPhoneLink?
    lazy var session = reopen()

    init(_ snapshot: LedgerSnapshot) {
        let storage = DraftStorage(snapshot)
        store = storage
        ledger = LedgerViewModel(storage: storage)
        paired = link
    }

    func reopen() -> FishManualSession {
        FishManualSession(directory: directory) { [weak self] in self?.paired }
    }

    func next() async throws -> FishManualSession.Offer {
        try await session.run(.refresh, on: ledger)
        return try XCTUnwrap(session.offer)
    }

    func head() throws -> FishLedgerPacket? {
        try FishLedgerQueue(directory: directory, pairingID: link.pairingID).next
    }

    func fail(_ action: FishManualSession.Action, _ issue: FishDraftIssue? = nil,
              file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await session.run(action, on: ledger)
            XCTFail("Operation should have stopped", file: file, line: line)
        } catch {
            if let issue { XCTAssertEqual(error as? FishDraftIssue, issue, file: file, line: line) }
        }
    }
}

final class FishManualDraftTests: XCTestCase {
    private func book() -> LedgerSnapshot {
        let a = Person(id: UUID(uuidString: "10000000-0000-4000-8000-000000000001")!, name: "我",
                       themeColorHex: "#007AFF", isSelf: true, createdAt: Date(timeIntervalSince1970: 1))
        let b = Person(id: UUID(uuidString: "20000000-0000-4000-8000-000000000002")!, name: "小林",
                       themeColorHex: "#007AFF", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        return LedgerSnapshot(selfPerson: a, people: [b], balanceBasis: [:], settlements: [],
                              receipts: [], receiptItems: [], itemShares: [])
    }

    private func decode(_ value: String = example) throws -> FishDraft {
        try JSONDecoder().decode(FishDraft.self, from: Data(value.utf8))
    }

    @MainActor
    private func fixture() -> DraftFixture {
        let value = DraftFixture(book())
        let directory = value.directory
        addTeardownBlock {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        return value
    }

    @MainActor
    func testOddCentsAndImmutableShares() throws {
        let draft = try decode()
        let graph = try draft.graph(in: book())
        XCTAssertEqual(graph.shares.map(\.amountMinor), [751, 750])
        XCTAssertTrue(graph.shares.allSatisfy(\.isManualOverride))
        XCTAssertEqual(graph.receipt.desktopRevision, 1)
        XCTAssertEqual(graph.receipt.category, .dining)
        XCTAssertEqual(graph.receipt.id, draft.id)
        for (a, b) in [("750", "751"), ("1501", "1502"), ("1501", "001501"), ("1501", "-1"),
                       ("1501", "1234567891011"), ("1501", "\"1501\""), ("1501", "true"),
                       ("2026-12-27", "2026-02-29"), ("ledger", "iphone"), ("午饭", "小费"),
                       ("20000000-0000-4000-8000-000000000002", "10000000-0000-4000-8000-000000000001")] {
            XCTAssertThrowsError(try decode(example.replacingOccurrences(of: a, with: b)).graph(in: book()))
        }
        var old = book()
        old.receipts = [graph.receipt]
        XCTAssertThrowsError(try draft.graph(in: old))
        var renamed = book()
        renamed.people = []
        XCTAssertThrowsError(try draft.graph(in: renamed))
    }

    @MainActor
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

    // The required projection now includes categories and the complete economic snapshot.
    @MainActor
    func testOnlyFinancialProjectionLeavesPhone() async throws {
        let f = fixture()
        let graph = try decode().graph(in: book())
        var receipt = graph.receipt
        receipt.rawTextLines = ["SYNTHETIC_NOTE"]
        receipt.rawOCRLayout = OCRLayout(lines: [])
        var item = graph.item
        item.sourceLineReference = "SYNTHETIC_NOTE"
        f.ledger.recordReceipt(receipt, items: [item], shares: graph.shares)
        try await f.session.run(.sync, on: f.ledger)
        let body = try XCTUnwrap(f.link.uploads.first?.body)
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("SYNTHETIC_NOTE"))
        let projected = try LedgerBackup.decodeSnapshot(from: body)
        XCTAssertNil(projected.receipts.first?.rawOCRLayout)
        XCTAssertEqual(projected.receipts.first?.category, .dining)
        XCTAssertEqual(projected.itemShares, graph.shares)
        XCTAssertNotNil(f.store.value?.receipts.first?.rawOCRLayout)
    }

    @MainActor
    func testWindowFailureAndTimeoutKeepTheCurrentPairAndExactHead() async throws {
        for status in [401, 403, 404, 503, nil] as [Int?] {
            let f = fixture()
            let saved = try foregroundPair()
            let peer = TrialWireStub(saved, [wire(status ?? 503)])
            let client = FishReceiptClient(pairing: saved, readPairing: { peer.current }, send: { request in
                let reply = try peer.reply(to: request)
                if status == nil { throw URLError(.timedOut) }
                return reply
            })
            let session = FishManualSession(directory: f.directory) { client }
            let queue = try FishLedgerQueue(directory: f.directory, pairingID: client.pairingID)
            let snapshot = try f.ledger.durableFishSnapshot()
            try queue.recover(snapshot)
            try queue.enqueue(snapshot, force: true)
            let before = try XCTUnwrap(queue.next)
            session.start(f.ledger)
            await session.automatic?.value
            XCTAssertTrue(session.paired)
            XCTAssertEqual(session.issue, .unreachable)
            XCTAssertEqual(peer.current, saved)
            XCTAssertEqual(peer.history.compactMap { $0.url?.path }, ["/v1/pair/window"])
            let reopened = try FishLedgerQueue(directory: f.directory, pairingID: client.pairingID)
            XCTAssertEqual(reopened.next, before)
        }
    }

    private func foregroundPair() throws -> FishPairing {
        try FishPairing("https://192.168.1.10:39729#" + String(repeating: "a", count: 64)
                        + "." + String(repeating: "b", count: 64))
    }

    private func wire(_ status: Int, _ json: String = "{}") -> FishLedgerResponse {
        FishLedgerResponse(status: status, data: Data(json.utf8))
    }

    private var trialWindow: FishLedgerResponse {
        wire(200, #"{"open":true,"trial":"ledger-trial-v1"}"#)
    }

    private var trialHealth: FishLedgerResponse {
        wire(200, #"{"service":"splitslip","version":1,"capabilities":["ledger-order-v1","ledger-drafts-v1","ledger-trial-v1"]}"#)
    }

    @MainActor
    func testHealthAndBusinessRejectionsHaveDifferentMeanings() async throws {
        for status in [401, 403] {
            for business in [false, true] {
                let f = fixture()
                let saved = try foregroundPair()
                let peer = TrialWireStub(saved, business
                    ? [trialWindow, trialHealth, wire(status)] : [trialWindow, wire(status)])
                let session = FishManualSession(directory: f.directory) { peer.client(saved) }
                session.start(f.ledger)
                await session.automatic?.value
                XCTAssertEqual(session.issue, business || status == 401 ? .pairing : .unreachable)
                XCTAssertEqual(session.paired, business || status != 401)
                XCTAssertEqual(peer.current, saved)
                XCTAssertEqual(peer.history.last?.url?.path, business ? "/v1/ledger" : "/health")
            }
        }
    }

    @MainActor
    func testManualCheckReprobesAPausedHeadAndCanRegisterWithoutLeavingForeground() async throws {
        for expired in [false, true] {
            let f = fixture()
            let saved = try foregroundPair()
            let peer = TrialWireStub(saved, [
                trialWindow, trialHealth, trialWindow, wire(401), wire(401), trialWindow
            ] + (expired ? [wire(401), trialWindow, wire(200, #"{"expires":200}"#),
                           trialWindow, wire(200, #"{"state":"waiting"}"#)] : [trialHealth]))
            var pending: FishClaim?
            var rounds = 0
            let state = FishWeChatPairing.State(current: { peer.current }, save: { value in
                XCTAssertTrue(value.isEmpty)
                peer.replace(nil)
            }, loadPending: { pending }, savePending: { pending = $0 }, now: { 100 })
            let pairing = FishWeChatPairing(state: state, nextRound: { active in
                guard peer.current == nil else { return nil }
                rounds += 1
                if rounds == 1 { return [saved.base.absoluteString: saved.pin] }
                XCTAssertNotNil(active.shownCode)
                XCTAssertEqual(active.shownCode, pending?.shownCode)
                return nil
            }, send: { try peer.reply(to: $0) })
            let client = peer.client(saved)
            let session = FishManualSession(directory: f.directory) { peer.current == nil ? nil : client }
            await session.runPairing(pairing)
            session.start(f.ledger)
            await session.automatic?.value
            XCTAssertFalse(session.paired)
            XCTAssertEqual(session.issue, .pairing)
            let queue = try FishLedgerQueue(directory: f.directory, pairingID: client.pairingID)
            let before = try XCTUnwrap(queue.next)
            session.start(f.ledger, renewed: true)
            await session.automatic?.value
            XCTAssertFalse(session.paired)
            XCTAssertEqual(peer.history.count, 4)

            pairing.requestCheck()
            await session.runPairing(pairing)
            XCTAssertEqual(peer.history.count, 5)
            XCTAssertFalse(session.paired)
            XCTAssertEqual(peer.current, saved)

            pairing.requestCheck()
            await session.runPairing(pairing)
            XCTAssertEqual(peer.history.dropFirst(5).prefix(2).compactMap { $0.url?.path }, ["/v1/pair/window", "/health"])
            XCTAssertEqual(session.paired, !expired)
            XCTAssertEqual(peer.current == nil, expired)
            XCTAssertEqual(pending != nil, expired)
            XCTAssertEqual(rounds, expired ? 2 : 0)
            XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/register" }.count, expired ? 1 : 0)
            XCTAssertFalse(peer.history.contains { $0.url?.path == "/v1/ledger" })
            let reopened = try FishLedgerQueue(directory: f.directory, pairingID: client.pairingID)
            XCTAssertEqual(reopened.next, before)
        }
    }

    @MainActor
    func testSyncedForegroundExpiryClearsSessionBeforeWaitingOrShowingANewCode() async throws {
        enum Start: CaseIterable { case synced, preview, review }
        for start in Start.allCases {
            let f = fixture()
            let saved = try foregroundPair()
            let peer = TrialWireStub(saved, [
                trialWindow, trialHealth, trialWindow, wire(401),
                trialWindow, wire(200, #"{"expires":200}"#), trialWindow, wire(200, #"{"state":"waiting"}"#)
            ])
            let link = DemoPhoneLink(peer.client(saved).pairingID)
            f.paired = link
            let session = f.session
            switch start {
            case .synced:
                try await session.run(.sync, on: f.ledger)
                XCTAssertTrue(session.paired && session.canSync)
                XCTAssertNil(session.issue)
                XCTAssertEqual(session.phase, .synced)
                XCTAssertNotNil(session.lastAdoption)
            case .preview:
                _ = try await f.next()
                XCTAssertNotNil(session.offer)
            case .review:
                link.books = [.held("declined")]
                await f.fail(.sync, .declined)
                _ = f.ledger.addPerson(name: "小乔")
                await session.automatic?.value
                XCTAssertNotNil(session.review)
            }
            let before = try FishLedgerQueue(directory: f.directory, pairingID: link.pairingID)
            let head = before.next
            let order = session.review?.order
            if start == .review { XCTAssertNotNil(head) }
            let paths = link.paths
            var pending: FishClaim?
            var rounds = 0
            let state = FishWeChatPairing.State(current: { peer.current }, save: { value in
                XCTAssertTrue(value.isEmpty)
                peer.replace(nil)
                link.revoke()
                f.paired = nil
            }, loadPending: { pending }, savePending: { pending = $0 }, now: { 100 })
            let pairing = FishWeChatPairing(state: state, nextRound: { active in
                rounds += 1
                XCTAssertNil(peer.current)
                XCTAssertTrue(active.running)
                XCTAssertFalse(session.paired)
                XCTAssertFalse(session.canSync)
                XCTAssertEqual(session.issue, .pairing)
                XCTAssertEqual(session.phase, .unconfirmed)
                XCTAssertNil(session.lastAdoption)
                XCTAssertNil(session.offer)
                XCTAssertNil(session.review)
                XCTAssertNil(session.stopped)
                XCTAssertFalse(session.checkedInbox)
                if rounds == 1 {
                    XCTAssertNil(active.shownCode)
                    return start == .synced ? [saved.base.absoluteString: saved.pin] : nil
                }
                XCTAssertNotNil(active.shownCode)
                XCTAssertEqual(active.shownCode, pending?.shownCode)
                return nil
            }, send: { try peer.reply(to: $0) })
            // Leave and re-enter the same foreground loop without editing the book.
            await session.runPairing(pairing)
            XCTAssertEqual(rounds, 0)
            XCTAssertFalse(pairing.running)
            XCTAssertTrue(session.paired)
            if start == .synced {
                XCTAssertNil(session.issue)
                XCTAssertEqual(session.phase, .synced)
            }
            await session.runPairing(pairing)
            XCTAssertEqual(rounds, start == .synced ? 2 : 1)
            XCTAssertEqual(peer.history.count, start == .synced ? 8 : 4)
            XCTAssertEqual(pairing.pairedEpoch, 0)
            XCTAssertEqual(link.paths, paths)
            let reopened = try FishLedgerQueue(directory: f.directory, pairingID: link.pairingID)
            XCTAssertEqual(reopened.next, head)
            if let order { XCTAssertEqual(try reopened.reviewableOrder(), order) }
        }
    }

    @MainActor
    func testForegroundFailureOrOldExpiryDoesNotResetSyncedReplacement() async throws {
        enum Fault: CaseIterable, Sendable { case window, timeout, forbidden, cancelled, replaced, failedSave, oldSession }
        for fault in Fault.allCases {
            let f = fixture()
            let saved = try foregroundPair()
            let replacement = try FishPairing(saved.base.absoluteString + "#" + saved.pin + "." + String(repeating: "c", count: 64))
            let peer = TrialWireStub(saved, [fault == .window ? wire(401) : trialWindow,
                                             wire(fault == .forbidden ? 403 : 401)])
            let bound = fault == .oldSession || fault == .replaced ? replacement : saved
            let link = DemoPhoneLink(peer.client(bound).pairingID)
            f.paired = link
            let session = f.session
            try await session.run(.sync, on: f.ledger)
            XCTAssertEqual(session.phase, .synced)
            let state = FishWeChatPairing.State(current: { peer.current }, save: { _ in
                if fault == .failedSave { throw FishDraftIssue.notPersisted }
                peer.replace(nil)
            }, loadPending: { nil }, savePending: { _ in XCTFail() }, now: { 100 })
            let pairing = FishWeChatPairing(state: state, send: { request in
                let reply = try peer.reply(to: request)
                if request.url?.path == "/health" {
                    switch fault {
                    case .replaced: peer.replace(replacement)
                    case .cancelled: withUnsafeCurrentTask { $0?.cancel() }
                    case .timeout: throw URLError(.timedOut)
                    default: break
                    }
                }
                return reply
            })
            await Task { @MainActor in await session.runPairing(pairing) }.value
            XCTAssertEqual(peer.current, fault == .oldSession ? nil : (fault == .replaced ? replacement : saved))
            XCTAssertTrue(session.paired && session.canSync)
            XCTAssertNil(session.issue)
            XCTAssertEqual(session.phase, .synced)
            XCTAssertNotNil(session.lastAdoption)
            XCTAssertEqual(link.uploads.count, 1)
        }
    }

    @MainActor
    func testDraftStatusMapping() {
        XCTAssertEqual(FishDraftIssue.fromHTTP(403), .pairing)
        XCTAssertEqual(FishDraftIssue.fromHTTP(406), .unsupported)
        XCTAssertEqual(FishDraftIssue.fromHTTP(409), .changed)
        XCTAssertEqual(FishDraftIssue.fromHTTP(422), .invalid)
        XCTAssertEqual(FishDraftIssue.fromHTTP(400), .invalid)
        XCTAssertNil(FishDraftIssue.fromHTTP(200))
    }

    @MainActor
    func testLegacyBalanceIsNormalizedWithoutWritingTheLedger() throws {
        var initial = book()
        let graph = try decode().graph(in: initial)
        initial.receipts = [graph.receipt]
        initial.receiptItems = [graph.item]
        initial.itemShares = graph.shares
        let id = initial.people[0].id
        initial.balanceBasis = [id: CurrencyBalanceTotals(usd: 750, rmb: 0)]
        let store = DraftStorage(initial)
        let ledger = LedgerViewModel(storage: store)
        XCTAssertEqual(try ledger.durableFishSnapshot().balanceBasis[id]?.usd, 0)
        XCTAssertEqual(store.value?.balanceBasis[id]?.usd, 750)
    }

    @MainActor
    func testFreshStoreAndUnreadableStoreDiffer() throws {
        let store = DraftStorage(book())
        let restored = LedgerViewModel(storage: store)
        store.primaryUnavailable = true
        XCTAssertNotNil(store.loadSnapshot())
        XCTAssertThrowsError(try restored.durableFishSnapshot())
        store.primaryUnavailable = false
        store.value = nil
        let ledger = LedgerViewModel(storage: store)
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        store.definitelyEmpty = true
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        let fresh = LedgerViewModel(storage: store)
        XCTAssertTrue(try fresh.durableFishSnapshot().receipts.isEmpty)
        XCTAssertNil(store.value)
    }

    @MainActor
    func testMalformedLeadDoesNotHideGoodDraftOrForceSameUpload() async throws {
        let f = fixture()
        f.link.malformedFirst = true
        f.link.list = "[{\(header.replacingOccurrences(of: ticketID, with: otherID))},{\(header)}]"
        for _ in 0..<2 {
            let candidate = try await f.next()
            XCTAssertEqual(candidate.skipped, 1)
            XCTAssertEqual(candidate.graph.receipt.merchantName, "午饭")
            XCTAssertEqual(f.session.phase, .unconfirmed)
        }
        XCTAssertEqual(f.link.uploads.count, 1)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
    }

    @MainActor
    func testLegacyDesktopNeverGetsAnExport() async throws {
        let f = fixture()
        f.link.books = [.unavailable] // trial capability probe rejected by transport
        await f.fail(.refresh)
        XCTAssertTrue(f.link.uploads.isEmpty)
        XCTAssertTrue(f.link.fetched.isEmpty)
        XCTAssertEqual(try f.head()?.order, 1)
    }

    @MainActor
    func testSaveOnlyOnceAndRecoverAfterLostACK() async throws {
        for lose in [false, true] {
            let f = fixture()
            let candidate = try await f.next()
            XCTAssertTrue(f.ledger.receipts.isEmpty)
            if lose {
                f.link.acknowledgements = [.lost]
                await f.fail(.save(candidate.id))
                XCTAssertEqual(f.session.phase, .stored)
                XCTAssertEqual(try f.head(), f.link.acks.first)
                try await f.session.run(.sync, on: f.ledger)
                XCTAssertEqual(f.link.acks.first, f.link.acks.last)
            } else {
                try await f.session.run(.save(candidate.id), on: f.ledger)
            }
            XCTAssertEqual(f.session.phase, .synced)
            XCTAssertEqual(f.store.value?.receipts.count, 1)
            XCTAssertEqual(f.store.value?.itemShares.map(\.amountMinor), [751, 750])
            XCTAssertEqual(f.ledger.balances[candidate.graph.shares[1].personId]?.usd, 750)
            XCTAssertEqual(f.link.acks.count, lose ? 2 : 1)
            XCTAssertEqual(f.link.uploads.map(\.order), [1, 2])
            let ack = try XCTUnwrap(f.link.acks.first)
            XCTAssertEqual(ack.path, "/v1/receipts/" + ticketID + "/ack")
            XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: ack.body),
                           ["revision": 1, "ledgerOrder": 2])
            XCTAssertEqual(f.link.paths[4], "/v1/ledger")
            try await f.session.run(.refresh, on: f.ledger)
            XCTAssertNil(f.session.offer)
            XCTAssertEqual(f.ledger.receipts.count, 1)
        }
    }

    @MainActor
    func testChangedDraftOrBookBlocksSave() async throws {
        for mutation in ["amount", "version", "book", "name", "time"] {
            let f = fixture()
            let candidate = try await f.next()
            switch mutation {
            case "amount": f.link.detail = example.replacingOccurrences(of: "1501", with: "1502")
            case "version": f.link.detail = example.replacingOccurrences(of: "\"revision\":1", with: "\"revision\":2")
            case "time": f.link.detail = example.replacingOccurrences(of: "1800000000000", with: "1800000000001")
            case "name":
                f.ledger.people[0].name = "小吴"
                f.store.value = f.ledger.currentSnapshot
            default: f.ledger.people.removeAll()
            }
            await f.fail(.save(candidate.id))
            XCTAssertTrue(f.link.acks.isEmpty)
            XCTAssertTrue(f.ledger.receipts.isEmpty)
        }
    }

    @MainActor
    func testUnpersistedPhoneNeverAcknowledges() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.store.ignore = true
        await f.fail(.save(candidate.id), .notPersisted)
        XCTAssertEqual(f.session.phase, .needsReview)
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertEqual(f.store.value?.receipts.count, 0)
        XCTAssertEqual(f.link.uploads.count, 1)
        f.store.ignore = false
        await f.fail(.sync, .notPersisted) // the abandoned intent is cleared once
        _ = try await f.next()
        XCTAssertTrue(f.link.acks.isEmpty)
    }

    @MainActor
    func testPairingChangeStopsExportEvenWithoutCachedResponse() async throws {
        for mode in 0...2 {
            let f = fixture()
            if mode == 0 {
                f.link.books = [.lost]
                await f.fail(.refresh)
            } else {
                let candidate = try await f.next()
                if mode == 2 {
                    f.link.books = [.lost]
                    await f.fail(.save(candidate.id))
                }
            }
            let attempts = f.link.paths
            f.link.revoke()
            await f.fail(.refresh, .pairing)
            XCTAssertEqual(f.link.paths, attempts)
            XCTAssertEqual(f.store.value?.receipts.count, mode == 2 ? 1 : 0)
        }
    }

    @MainActor
    func testPairingRejectedAtACKStopsPostSaveExport() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.acknowledgements = [.http(401)]
        await f.fail(.save(candidate.id), .pairing)
        XCTAssertEqual(f.store.value?.receipts.count, 1)
        XCTAssertEqual(try f.head(), f.link.acks.first)
        f.link.revoke()
        await f.fail(.refresh, .pairing)
        XCTAssertEqual(f.link.uploads.count, 2)
        XCTAssertEqual(f.link.acks.count, 1)
    }

    @MainActor
    func testACK409StopsExportUntilFreshInbox() async throws {
        for revoked in [true, false] {
            let f = fixture()
            let candidate = try await f.next()
            f.link.acknowledgements = [.http(409)]
            await f.fail(.save(candidate.id), .changed)
            XCTAssertEqual(f.session.phase, .needsReview)
            XCTAssertNotNil(try f.head())
            if revoked {
                f.link.revoke()
                await f.fail(.refresh, .pairing)
            } else {
                try await f.session.run(.refresh, on: f.ledger)
                XCTAssertNil(f.session.offer)
                XCTAssertEqual(f.link.acks.first, f.link.acks.last)
            }
            XCTAssertEqual(f.link.uploads.count, 2)
            XCTAssertEqual(f.link.acks.count, revoked ? 1 : 2)
            XCTAssertEqual(f.store.value?.receipts.count, 1)
        }
    }

    @MainActor
    func testReopenedPreviewStillVerifiesLostResponse() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.books = [.lost, .http(409)]
        await f.fail(.save(candidate.id))
        let reopened = f.reopen()
        do {
            try await reopened.run(.sync, on: LedgerViewModel(storage: f.store))
            XCTFail()
        } catch FishDraftIssue.changed {}
        XCTAssertEqual(reopened.phase, .needsReview)
        XCTAssertEqual(f.link.uploads.count, 3)
        XCTAssertEqual(f.link.uploads[1], f.link.uploads[2])
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertEqual(f.store.value?.receipts.count, 1)
    }

    @MainActor
    func testRecoveryCannotMoveBetweenLedgersOrPairings() async throws {
        let f = fixture()
        let candidate = try await f.next()
        let other = fixture()
        do {
            try await f.session.run(.save(candidate.id), on: other.ledger)
            XCTFail()
        } catch FishDraftIssue.changed {}
        let retry = try await f.next()
        f.link.books = [.lost]
        await f.fail(.save(retry.id))
        let original = try f.head()
        let replacement = DemoPhoneLink("paired-B")
        f.paired = replacement
        try await f.session.run(.sync, on: f.ledger)
        XCTAssertEqual(replacement.uploads.map(\.order), [1])
        XCTAssertTrue(replacement.acks.isEmpty)
        XCTAssertEqual(try f.head(), original)
        XCTAssertEqual(f.link.uploads.count, 2)
        XCTAssertTrue(other.ledger.receipts.isEmpty)
    }

    // Explicit review permits a new preview only after the original order is adopted.
    @MainActor
    func testExplicitSetAsideAllowsNextDraftWithoutClaimingArchivedWasVerified() async throws {
        let f = fixture()
        let candidate = try await f.next()
        // Only a pending confirmation can later adopt this very same order.
        f.link.books = [.held("confirmation"), .held("confirmation")]
        await f.fail(.save(candidate.id), .confirmation)
        f.link.list = "[{\(header.replacingOccurrences(of: ticketID, with: otherID))}]"
        await f.fail(.refresh, .confirmation)
        XCTAssertNil(f.session.offer)
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertEqual(f.session.phase, .needsReview)
        let next = try await f.next()
        XCTAssertEqual(next.draft.id.uuidString, otherID)
        XCTAssertEqual(f.session.phase, .unconfirmed)
        XCTAssertEqual(f.link.uploads.count, 4)
        XCTAssertTrue(f.link.uploads.dropFirst().allSatisfy { $0 == f.link.uploads[1] })
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertEqual(f.store.value?.receipts.count, 1)
    }


    @MainActor
    func testPairingChangeAfterPreviewBlocksLocalWrite() async throws {
        for duringRequest in [false, true] {
            let f = fixture()
            let candidate = try await f.next()
            if duringRequest {
                f.link.beforeResponse = { [weak link = f.link] _ in link?.revoke() }
            } else {
                f.paired = DemoPhoneLink("paired-B")
            }
            await f.fail(.save(candidate.id), .pairing)
            XCTAssertTrue(f.link.acks.isEmpty)
            XCTAssertEqual(f.link.uploads.count, 1)
            XCTAssertTrue(f.ledger.receipts.isEmpty)
            XCTAssertEqual(f.store.value?.receipts.count, 0)
        }
    }

    @MainActor
    func testOldDeclineCannotClearNewPairingOfferOrSendAcknowledgement() async throws {
        let f = fixture()
        let old = try await f.next()
        let replacement = DemoPhoneLink("paired-B")
        f.paired = replacement
        let current = try await f.next()
        let paths = replacement.paths
        await f.fail(.decline(old.id), .changed)
        XCTAssertTrue(f.session.paired)
        XCTAssertEqual(f.session.offer?.id, current.id)
        XCTAssertEqual(replacement.paths, paths)
        XCTAssertTrue(f.link.acks.isEmpty && replacement.acks.isEmpty)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
    }

    @MainActor
    func testLateDecisionResponseCannotUnpairReplacement() async throws {
        for save in [false, true] {
            let f = fixture()
            let candidate = try await f.next()
            let replacement = DemoPhoneLink("paired-B")
            var states: [Bool] = []
            let subscription = f.session.$paired.sink { states.append($0) }
            f.link.beforeResponse = { [weak f] _ in
                guard let f else { return }
                f.paired = replacement
                f.session.start(f.ledger, renewed: true)
            }
            await f.fail(save ? .save(candidate.id) : .decline(candidate.id), .pairing)
            await f.session.automatic?.value
            subscription.cancel()
            XCTAssertFalse(states.contains(false))
            XCTAssertTrue(f.session.paired)
            XCTAssertTrue(f.link.acks.isEmpty && replacement.acks.isEmpty)
            XCTAssertTrue(f.ledger.receipts.isEmpty)
            XCTAssertEqual(replacement.uploads.map(\.order), [1])
        }
    }

    @MainActor
    func testTransientReadbackFailureRecoversByVerificationWithoutACK() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.store.loseReadbackOnSave = true
        await f.fail(.save(candidate.id), .notPersisted)
        await f.fail(.refresh, .notPersisted)
        XCTAssertEqual(f.link.uploads.count, 1)
        XCTAssertTrue(f.link.acks.isEmpty)
        f.store.primaryUnavailable = false
        let reopened = f.reopen()
        let reloaded = LedgerViewModel(storage: f.store)
        try await reopened.run(.startup, on: reloaded)
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2])
        XCTAssertEqual(reloaded.receipts.map(\.id), [candidate.draft.id])
        XCTAssertNil(try f.head())
    }

    @MainActor
    func testEmptyInboxDoesNotClearConflictUntilVerified() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.books = [.held("confirmation"), .held("confirmation")]
        f.link.list = "[]"
        await f.fail(.save(candidate.id), .confirmation)
        await f.fail(.refresh, .confirmation)
        XCTAssertEqual(f.link.paths.filter { $0 == "/v1/inbox" }.count, 1)
        XCTAssertTrue(f.link.acks.isEmpty)
        try await f.session.run(.refresh, on: f.ledger)
        try await f.session.run(.refresh, on: f.ledger)
        XCTAssertNil(f.session.offer)
        XCTAssertEqual(f.link.uploads.count, 4)
        XCTAssertTrue(f.link.uploads.dropFirst().allSatisfy { $0 == f.link.uploads[1] })
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertEqual(f.store.value?.receipts.count, 1)
    }

    @MainActor
    func testMissingVerificationIsStillPendingOnEmptyInbox() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.list = "[]"
        f.link.books = [.json(#"{"current":true}"#), .json("{}")]
        await f.fail(.save(candidate.id))
        await f.fail(.refresh)
        XCTAssertEqual(f.session.phase, .needsReview)
        XCTAssertEqual(f.link.uploads.count, 3)
        XCTAssertEqual(f.ledger.receipts.count, 1)
        XCTAssertTrue(f.link.acks.isEmpty)
    }

    @MainActor
    func testLostACKAndSyncCannotReplayOriginalOffer() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.books = [.lost]
        f.link.acknowledgements = [.lost]
        await f.fail(.save(candidate.id))
        await f.fail(.save(candidate.id), .changed)
        XCTAssertEqual(f.link.fetched.count, 2)
        await f.fail(.refresh)
        XCTAssertEqual(f.link.acks.count, 1)
        try await f.session.run(.refresh, on: f.ledger)
        XCTAssertNil(f.session.offer)
        XCTAssertEqual(f.link.acks.count, 2)
        XCTAssertEqual(f.store.value?.receipts.count, 1)
        XCTAssertEqual(f.ledger.balances[candidate.graph.shares[1].personId]?.usd, 750)
    }

    @MainActor
    func testLocalSaveDoesNotImplyServerVerification() async throws {
        for reply in [DemoPhoneLink.Reply.lost, .held("older"), .held("declined"), .held("confirmation"),
                      .http(400), .http(401), .http(403), .http(404), .http(409), .http(413),
                      .http(415), .http(422), .http(500), .http(503), .http(202), .json("{}")] {
            let f = fixture()
            let candidate = try await f.next()
            f.link.books = [reply]
            await f.fail(.save(candidate.id))
            XCTAssertNotEqual(f.session.phase, .synced)
            XCTAssertEqual(f.store.value?.receipts.count, 1)
            XCTAssertTrue(f.link.acks.isEmpty)
            XCTAssertEqual(try f.head(), f.link.uploads.last)
            if case .held(let reason) = reply, reason == "older" || reason == "declined" {
                await f.fail(.sync, reason == "older" ? .older : .declined)
                XCTAssertEqual(f.link.uploads.count, 2)
                XCTAssertTrue(f.link.acks.isEmpty)
                XCTAssertEqual(f.session.phase, .needsReview)
            } else {
                try await f.session.run(.sync, on: f.ledger)
                XCTAssertEqual(f.link.uploads[1], f.link.uploads[2])
                XCTAssertEqual(f.link.acks.count, 1)
                XCTAssertEqual(f.session.phase, .synced)
            }
        }
    }

    @MainActor
    func testRawReceiptChecksEveryLineAndPlanField() throws {
        for (old, new) in [
            ("\"version\":1", "\"version\":2"), ("\"quantity\":1", "\"quantity\":2"),
            ("\"taxMinor\":0", "\"taxMinor\":1"), ("\"crvMinor\":0", "\"crvMinor\":1"),
            ("\"tipMinor\":0", "\"tipMinor\":1"), ("\"discountMinor\":0", "\"discountMinor\":1"),
            ("\"totalMinor\":1501", "\"totalMinor\":1502"), ("\"amountMinor\":1501", "\"amountMinor\":1500"),
            ("\"isTaxable\":false", "\"isTaxable\":true"), ("\"name\":\"午饭\"", "\"name\":\"晚饭\""),
            ("\"unassignedAmountLines\":[]", "\"unassignedAmountLines\":[\"漏记\"]"),
            ("ready", "saved"), ("USD", "EUR"), ("dining", "unknown"), ("\"revision\":1", "\"revision\":0"),
            ("\"payerPersonId\":\"1000", "\"payerPersonId\":\"8000"), ("\"personId\":\"1000", "\"personId\":\"8000"),
            ("\"items\":[{", "\"items\":[{}, {"), ("\"shares\":[", "\"shares\":[] ,\"other\":[")
        ] {
            XCTAssertThrowsError(try decode(example.replacingOccurrences(of: old, with: new)).graph(in: book()), old)
        }
        let rmb = try decode(example.replacingOccurrences(of: "USD", with: "RMB")).graph(in: book())
        XCTAssertEqual(rmb.receipt.currency, .rmb)
    }

    @MainActor
    func testRemainderByCreationThenUUIDAndUnambiguousNames() throws {
        var snapshot = book()
        let other = snapshot.people[0]
        snapshot.people[0] = Person(id: other.id, name: other.name, themeColorHex: "#000000",
                                    isSelf: false, createdAt: snapshot.selfPerson.createdAt)
        XCTAssertEqual(try decode().graph(in: snapshot).shares.first?.amountMinor, 751)
        snapshot.people[0] = Person(id: other.id, name: other.name, themeColorHex: "#000000",
                                    isSelf: false, createdAt: Date(timeIntervalSince1970: 0))
        XCTAssertThrowsError(try decode().graph(in: snapshot))
        let reversed = example.replacingOccurrences(of: "751", with: "700")
            .replacingOccurrences(of: "750", with: "751").replacingOccurrences(of: "700", with: "750")
        XCTAssertEqual(try decode(reversed).graph(in: snapshot).shares.first?.personId, other.id)
        snapshot.people[0].name = "我"
        XCTAssertThrowsError(try decode(reversed).graph(in: snapshot))
        snapshot.people.append(other)
        XCTAssertThrowsError(try decode(reversed).graph(in: snapshot))
    }

    @MainActor
    func testNoPairingNoIOEvenAtStartupOrAfterEdit() async throws {
        let f = fixture()
        f.paired = nil
        f.session.start(f.ledger)
        await f.session.automatic?.value
        _ = f.ledger.addPerson(name: "小任")
        await f.session.automatic?.value
        await f.fail(.refresh, .pairing)
        XCTAssertTrue(f.link.paths.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.directory.path))
    }

    @MainActor
    func testLostDetailCanBeFetchedAgainButNeverClaimsAPhoto() async throws {
        let f = fixture()
        let photo = header.replacingOccurrences(of: ticketID, with: otherID)
            .replacingOccurrences(of: "ledger", with: "wechat")
        f.link.list = "[{\(photo)},{\(header)}]"
        f.link.details = [.lost]
        await f.fail(.refresh)
        XCTAssertNil(f.session.offer)
        let candidate = try await f.next()
        XCTAssertEqual(candidate.draft.id.uuidString, ticketID)
        XCTAssertEqual(f.link.fetched, Array(repeating: "/v1/receipts/" + ticketID, count: 2))
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
    }

    @MainActor
    func testOnlyOnePreviewAndNoStaleSheetCanDecide() async throws {
        let f = fixture()
        f.link.list = "[{\(header)},{\(header.replacingOccurrences(of: ticketID, with: otherID))}]"
        let first = try await f.next()
        XCTAssertEqual(f.link.fetched.count, 1)
        let second = try await f.next()
        XCTAssertNotEqual(first.id, second.id)
        await f.fail(.save(first.id), .changed)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        XCTAssertTrue(f.link.acks.isEmpty)
    }

    @MainActor
    func testDeclinePersistsBeforeSendAndRetriesAcrossRestart() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.acknowledgements = [.lost]
        await f.fail(.decline(candidate.id))
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        let packet = try XCTUnwrap(f.head())
        XCTAssertEqual(packet.path, "/v1/receipts/" + ticketID + "/decline")
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: packet.body), ["revision": 1])
        XCTAssertTrue(try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID).contains(candidate.draft.id))
        let restarted = f.reopen()
        try await restarted.run(.startup, on: f.ledger)
        try await restarted.run(.refresh, on: f.ledger)
        XCTAssertEqual(f.link.acks, [packet, packet])
        XCTAssertNil(restarted.offer)
        XCTAssertNil(try f.head())
        XCTAssertTrue(f.ledger.receipts.isEmpty)
    }

    @MainActor
    func testDeclineAlsoRevalidatesBeforeDurableDecision() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.details = [.http(404)]
        await f.fail(.decline(candidate.id), .changed)
        XCTAssertFalse(try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID).contains(candidate.draft.id))
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertTrue(f.ledger.receipts.isEmpty)
    }

    @MainActor
    func testNeverCompleteReceiptForWrongTicketOrWrongState() async throws {
        for disposition in [true, false] {
            let f = fixture()
            let candidate = try await f.next()
            let expected = disposition ? "saved" : "declined"
            let wrong = disposition ? "declined" : "saved"
            f.link.acknowledgements = [
                .json(#"{"id":"\#(otherID)","state":"\#(expected)"}"#),
                .json(#"{"id":"\#(ticketID)","state":"\#(wrong)"}"#)
            ]
            await f.fail(disposition ? .save(candidate.id) : .decline(candidate.id))
            let packet = try XCTUnwrap(f.head())
            await f.fail(.sync)
            XCTAssertEqual(try f.head(), packet)
            XCTAssertNotEqual(f.session.phase, .synced)
            try await f.session.run(.sync, on: f.ledger)
            XCTAssertNil(try f.head())
            XCTAssertEqual(f.link.acks, [packet, packet, packet])
        }
    }

    @MainActor
    func testDoubleTapAndEditWhileSendingStaySerial() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.beforeResponse = { [weak f] path in
            guard let f, path == "/v1/ledger" else { return }
            f.link.beforeResponse = nil
            await f.fail(.save(candidate.id), .busy)
            await f.fail(.decline(candidate.id), .busy)
            _ = f.ledger.addPerson(name: "小秦")
        }
        try await f.session.run(.save(candidate.id), on: f.ledger)
        await f.session.automatic?.value
        XCTAssertEqual(f.link.peak, 1)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2, 3])
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertEqual(f.store.value?.receipts.count, 1)
        XCTAssertEqual(f.link.paths.suffix(3).map { $0 }, ["/v1/ledger", "/v1/receipts/" + ticketID + "/ack", "/v1/ledger"])
    }

    @MainActor
    func testStartupEditDeleteImportAndManualSyncUseOneQueue() async throws {
        let f = fixture()
        f.session.start(f.ledger)
        await f.session.automatic?.value
        let candidate = try await f.next()
        try await f.session.run(.save(candidate.id), on: f.ledger)
        let snapshot = try f.ledger.durableFishSnapshot()
        var receipt = try XCTUnwrap(snapshot.receipts.first)
        receipt.merchantName = "午餐"
        XCTAssertTrue(f.ledger.updateReceipt(receipt, items: snapshot.receiptItems, shares: snapshot.itemShares))
        await f.session.automatic?.value
        XCTAssertTrue(f.ledger.deleteReceipt(id: receipt.id))
        await f.session.automatic?.value
        f.ledger.replaceLedger(with: snapshot)
        await f.session.automatic?.value
        try await f.session.run(.sync, on: f.ledger)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2, 3, 4, 5, 6])
        let counts = try f.link.uploads.map { try LedgerBackup.decodeSnapshot(from: $0.body).receipts.count }
        XCTAssertEqual(counts, [0, 1, 1, 0, 1, 1])
        XCTAssertEqual(f.session.lastAdoption?.records, 1)
        XCTAssertEqual(f.session.lastAdoption?.digest, String(repeating: "a", count: 64))
        XCTAssertEqual(f.link.peak, 1)
    }

    @MainActor
    func testPendingConfirmationHoldsLaterEditUntilManualCheck() async throws {
        let f = fixture()
        f.link.books = [.held("confirmation")]
        await f.fail(.sync, .confirmation)
        let original = try XCTUnwrap(f.head())
        _ = f.ledger.addPerson(name: "小颜")
        await f.session.automatic?.value
        XCTAssertEqual(f.link.uploads, [original])
        XCTAssertEqual(try f.head(), original)
        try await f.session.run(.sync, on: f.ledger)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 1, 2])
        XCTAssertEqual(f.link.uploads[1], original)
        XCTAssertEqual(f.session.phase, .synced)
    }

    @MainActor
    func testTerminalBooksStayStoppedThroughRelaunchSyncAndRefresh() async throws {
        for (reason, issue) in [("older", FishDraftIssue.older), ("declined", FishDraftIssue.declined)] {
            let f = fixture()
            let candidate = try await f.next()
            f.link.books = [.held(reason)]
            await f.fail(.save(candidate.id), issue)
            let original = try XCTUnwrap(f.link.uploads.last)
            let paths = f.link.paths
            XCTAssertNil(f.session.lastAdoption)
            f.session = f.reopen()
            try await f.session.run(.startup, on: f.ledger)
            XCTAssertEqual(f.session.phase, .needsReview)
            XCTAssertEqual(f.session.issue, issue)
            try await f.session.run(.automatic, on: f.ledger)
            await f.fail(.sync, issue)
            await f.fail(.refresh, issue)
            XCTAssertNil(f.session.offer)
            XCTAssertNil(f.session.review)
            XCTAssertEqual(f.link.paths, paths)
            XCTAssertEqual(try f.head(), original)
            let queue = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
            XCTAssertTrue(queue.contains(candidate.draft.id))
            XCTAssertThrowsError(try queue.complete(original))
            XCTAssertThrowsError(try queue.decline(id: UUID(), revision: 1))
            let replacement = DemoPhoneLink("paired-B")
            f.paired = replacement
            try await f.session.run(.startup, on: f.ledger)
            XCTAssertEqual(replacement.uploads.map(\.order), [1])
            XCTAssertTrue(replacement.acks.isEmpty)
            XCTAssertEqual(try f.head(), original)
            XCTAssertTrue(f.link.acks.isEmpty)
        }
    }

    @MainActor
    func testDeclinedAfterConfirmationKeepsEditedAndDeletedBookAndOriginalAckForReview() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.books = [.held("confirmation"), .lost, .held("declined")]
        await f.fail(.save(candidate.id), .confirmation)
        let original = try XCTUnwrap(f.head())
        let saved = try f.ledger.durableFishSnapshot()
        var receipt = try XCTUnwrap(saved.receipts.first)
        receipt.merchantName = "改过的午饭"
        XCTAssertTrue(f.ledger.updateReceipt(receipt, items: saved.receiptItems, shares: saved.itemShares))
        await f.session.automatic?.value
        XCTAssertTrue(f.ledger.deleteReceipt(id: receipt.id))
        await f.session.automatic?.value
        XCTAssertNil(f.session.review)
        let waiting = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        XCTAssertNil(waiting.stopped)
        XCTAssertThrowsError(try waiting.resume(reviewing: 4))
        XCTAssertEqual(waiting.next, original)
        await f.fail(.resume(UUID()), .changed)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2])
        await f.fail(.sync, .unreachable)
        XCTAssertNil(f.session.review)
        await f.fail(.sync, .declined)
        XCTAssertEqual(Array(f.link.uploads.dropFirst()), [original, original, original])
        XCTAssertTrue(f.link.acks.isEmpty)
        let stale = try XCTUnwrap(f.session.review)
        XCTAssertEqual(stale.order, 4)
        _ = f.ledger.addPerson(name: "小颜")
        await f.session.automatic?.value
        await f.fail(.resume(stale.id), .changed)
        XCTAssertEqual(try f.head(), original)
        XCTAssertEqual(f.link.uploads.count, 4)
        let reviewed = try XCTUnwrap(f.session.review)
        XCTAssertEqual(reviewed.order, 5)
        XCTAssertThrowsError(try waiting.resume(reviewing: reviewed.order))
        f.link.books = [.held("confirmation")]
        await f.fail(.resume(reviewed.id), .confirmation)
        XCTAssertNil(f.session.review)
        XCTAssertEqual(f.session.phase, .needsReview)
        XCTAssertTrue(f.link.acks.isEmpty)
        let latest = try XCTUnwrap(f.head())
        XCTAssertEqual(latest.order, 5)
        XCTAssertTrue(try LedgerBackup.decodeSnapshot(from: latest.body).receipts.isEmpty)
        let queue = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        let evidence = try XCTUnwrap(queue.reviewed.last)
        XCTAssertEqual(evidence.reason, .declined)
        XCTAssertEqual(evidence.replacementOrder, 5)
        XCTAssertEqual(evidence.packets.first, original)
        XCTAssertEqual(evidence.packets.map(\.order), [2, nil, 3, 4])
        let ack = try XCTUnwrap(evidence.packets.first { $0.path.hasSuffix("/ack") })
        XCTAssertEqual(ack.path, "/v1/receipts/" + ticketID + "/ack")
        XCTAssertTrue(ack.drafts)
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: ack.body),
                       ["ledgerOrder": 2, "revision": 1])
        let reopened = f.reopen()
        try await reopened.run(.startup, on: f.ledger)
        XCTAssertEqual(Array(f.link.uploads.suffix(2)), [latest, latest])
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertEqual(reopened.phase, .synced)
        try await reopened.run(.refresh, on: f.ledger)
        XCTAssertNil(reopened.offer)
        f.link.list = "[{\(header.replacingOccurrences(of: ticketID, with: otherID))}]"
        try await reopened.run(.refresh, on: f.ledger)
        XCTAssertEqual(reopened.offer?.draft.id.uuidString, otherID)
        XCTAssertEqual(reopened.phase, .unconfirmed)
        XCTAssertTrue(f.link.acks.isEmpty)
        let settled = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        XCTAssertTrue(settled.contains(receipt.id))
        XCTAssertEqual(settled.reviewed, [evidence])
        XCTAssertNil(settled.next)
    }

    @MainActor
    func testRevertingToStoppedContentCannotUnblockItOrForgetPriorDecline() async throws {
        let f = fixture()
        let candidate = try await f.next()
        try await f.session.run(.decline(candidate.id), on: f.ledger)
        let before = try f.ledger.durableFishSnapshot()
        f.link.books = [.held("older")]
        await f.fail(.sync, .older)
        let original = try XCTUnwrap(f.head())
        _ = f.ledger.addPerson(name: "小颜")
        await f.session.automatic?.value
        let review = try XCTUnwrap(f.session.review)
        f.ledger.replaceLedger(with: before)
        await f.session.automatic?.value
        XCTAssertNil(f.session.review)
        await f.fail(.resume(review.id), .changed)
        XCTAssertEqual(try f.head(), original)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2])
        _ = f.ledger.addPerson(name: "小林二")
        await f.session.automatic?.value
        let updated = try XCTUnwrap(f.session.review)
        try await f.session.run(.resume(updated.id), on: f.ledger)
        let queue = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        XCTAssertEqual(queue.reviewed.last?.reason, .older)
        XCTAssertTrue(queue.contains(candidate.draft.id))
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2, 5])
    }

    @MainActor
    func testLocalSplitHintDoesNotReplacePendingConfirmationOrRetry() async throws {
        let f = fixture()
        let graph = try decode().graph(in: book())
        var receipt = graph.receipt
        receipt.desktopRevision = nil
        receipt.merchantName = receipt.id.uuidString
        f.ledger.recordReceipt(receipt, items: [graph.item], shares: [])
        await f.fail(.sync, .invalid)
        XCTAssertFalse(try XCTUnwrap(f.session.splitHint).contains(receipt.id.uuidString))
        XCTAssertTrue(f.link.paths.isEmpty)
        XCTAssertNil(try f.head())
        f.link.books = [.held("confirmation")]
        XCTAssertTrue(f.ledger.updateReceipt(receipt, items: [graph.item], shares: graph.shares))
        await f.session.automatic?.value
        XCTAssertNil(f.session.splitHint)
        XCTAssertEqual(f.session.issue, .confirmation)
        let head = try XCTUnwrap(f.head())
        XCTAssertTrue(f.ledger.updateReceipt(receipt, items: [graph.item], shares: []))
        await f.session.automatic?.value
        XCTAssertNotNil(f.session.splitHint)
        XCTAssertEqual(f.session.issue, .confirmation)
        XCTAssertEqual(try f.head(), head)
        XCTAssertEqual(f.link.uploads, [head])
    }

    @MainActor
    func testLocalSplitHintKeepsStoppedHeadUntilRepairAndReview() async throws {
        let f = fixture()
        f.link.books = [.held("older")]
        await f.fail(.sync, .older)
        let head = try XCTUnwrap(f.head())
        let graph = try decode().graph(in: book())
        var receipt = graph.receipt
        receipt.desktopRevision = nil
        receipt.merchantName = "试算食堂"
        var items = [graph.item]
        items[0].name = "面条"
        f.ledger.recordReceipt(receipt, items: items, shares: [])
        await f.session.automatic?.value
        let hint = try XCTUnwrap(f.session.splitHint)
        XCTAssertTrue(hint.contains("试算食堂"))
        XCTAssertTrue(hint.contains("面条"))
        XCTAssertTrue(hint.contains("15.01"))
        XCTAssertFalse(hint.contains(receipt.id.uuidString))
        XCTAssertEqual(f.session.stopped, .older)
        XCTAssertNil(f.session.review)
        XCTAssertFalse(f.session.canSync)
        XCTAssertEqual(try f.head(), head)
        XCTAssertTrue(f.ledger.itemShares.isEmpty)
        XCTAssertTrue(f.ledger.updateReceipt(receipt, items: items, shares: graph.shares))
        await f.session.automatic?.value
        XCTAssertNil(f.session.splitHint)
        XCTAssertEqual(f.session.stopped, .older)
        XCTAssertNotNil(f.session.review)
        XCTAssertEqual(f.link.uploads, [head])
    }

    @MainActor
    func testOrdinaryChangeDoesNotDisableManualSync() async throws {
        let f = fixture()
        await f.fail(.resume(UUID()), .changed)
        XCTAssertNil(f.session.stopped)
        XCTAssertTrue(f.session.canSync)
        try await f.session.run(.sync, on: f.ledger)
        XCTAssertEqual(f.link.uploads.map(\.order), [1])
    }

    @MainActor
    func testRestoringDeclinedContentBehindAConfirmationStopsOnlyAfterOriginalRecheck() async throws {
        let f = fixture()
        let initial = try f.ledger.durableFishSnapshot()
        f.link.books = [.held("declined"), .held("confirmation")]
        await f.fail(.sync, .declined)
        _ = f.ledger.addPerson(name: "小颜")
        await f.session.automatic?.value
        let reviewed = try XCTUnwrap(f.session.review)
        await f.fail(.resume(reviewed.id), .confirmation)
        let pending = try XCTUnwrap(f.head())
        f.ledger.replaceLedger(with: initial)
        await f.session.automatic?.value
        XCTAssertEqual(try f.head(), pending)
        let waiting = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        XCTAssertFalse(try waiting.isRestored(pending))
        XCTAssertNil(waiting.stopped)
        XCTAssertNil(f.session.review)
        XCTAssertNil(f.session.stopped)
        XCTAssertTrue(f.session.canSync, "202 must still allow retrying the same order")
        await f.fail(.sync, .changed)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2, 2])
        XCTAssertEqual(Array(f.link.uploads.suffix(2)), [pending, pending])
        XCTAssertEqual(try f.head()?.order, 3)
        let reverted = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        XCTAssertEqual(reverted.stopped, .restored)
        XCTAssertEqual(f.session.stopped, .restored)
        XCTAssertFalse(f.session.canSync)
        XCTAssertNil(f.session.review)
        XCTAssertNil(f.session.lastAdoption)
        f.session = f.reopen()
        try await f.session.run(.startup, on: f.ledger)
        XCTAssertEqual(f.session.phase, .needsReview)
        XCTAssertEqual(f.session.stopped, .restored)
        XCTAssertFalse(f.session.canSync)
        XCTAssertNil(f.session.review)
        await f.fail(.refresh, .changed)
        await f.fail(.sync, .changed)
        XCTAssertEqual(f.link.uploads.count, 3)
        _ = f.ledger.addPerson(name: "小乔")
        await f.session.automatic?.value
        let revised = try XCTUnwrap(f.session.review)
        XCTAssertFalse(f.session.canSync)
        XCTAssertEqual(revised.order, 4)
        try await f.session.run(.resume(revised.id), on: f.ledger)
        XCTAssertNil(f.session.stopped)
        XCTAssertTrue(f.session.canSync)
        XCTAssertEqual(f.link.uploads.map(\.order), [1, 2, 2, 4])
        let queue = try FishLedgerQueue(directory: f.directory, pairingID: f.link.pairingID)
        XCTAssertEqual(queue.reviewed.map(\.reason), [.declined, .restored])
    }

    @MainActor
    func testBadAdoptionEvidenceNeverAdvancesHead() async throws {
        let f = fixture()
        let digest = String(repeating: "a", count: 64)
        for bad in [
            #"{"current":true,"digest":"bad","records":0}"#,
            #"{"current":true,"digest":"\#(digest)","records":1}"#,
            #"{"current":true,"digest":"\#(digest)","records":0,"reason":"older"}"#,
            #"{"current":false,"digest":"bad","records":0,"reason":"declined"}"#,
            #"{"current":false,"digest":"\#(digest)","records":1,"reason":"older"}"#,
            #"{"current":false,"digest":"\#(digest)","records":0,"reason":"restored"}"#,
            #"{"current":false,"digest":"\#(digest)","records":0}"#
        ] {
            f.link.books = [.json(bad)]
            await f.fail(.sync)
            XCTAssertNil(f.session.lastAdoption)
            XCTAssertEqual(try f.head(), f.link.uploads.first)
        }
        XCTAssertTrue(f.link.uploads.allSatisfy { $0 == f.link.uploads.first })
        XCTAssertEqual(f.link.uploads.count, 7)
        XCTAssertNil(f.session.review)
    }

    @MainActor
    func testReadbackUnavailableDuringUploadPausesBeforeACK() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.beforeResponse = { [weak f] path in
            if path == "/v1/ledger" { f?.store.primaryUnavailable = true }
        }
        await f.fail(.save(candidate.id), .notPersisted)
        XCTAssertEqual(f.session.phase, .needsReview)
        XCTAssertTrue(f.link.acks.isEmpty)
        XCTAssertEqual(try f.head()?.path, "/v1/receipts/" + ticketID + "/ack")
        f.store.primaryUnavailable = false
        try await f.session.run(.sync, on: f.ledger)
        XCTAssertEqual(f.link.acks.count, 1)
        XCTAssertEqual(f.link.uploads.count, 2)
    }

    @MainActor
    func testRestartWithOnlyACKNeverInfersCurrentFromSaved() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.acknowledgements = [.lost]
        await f.fail(.save(candidate.id))
        let reopened = f.reopen()
        try await reopened.run(.startup, on: f.ledger)
        XCTAssertEqual(reopened.phase, .stored)
        XCTAssertNil(reopened.lastAdoption)
        XCTAssertEqual(f.link.acks.count, 2)
        XCTAssertEqual(f.link.acks.first, f.link.acks.last)
        try await reopened.run(.sync, on: f.ledger)
        XCTAssertEqual(reopened.phase, .synced)
        XCTAssertEqual(reopened.lastAdoption?.records, 1)
    }

    @MainActor
    func testNonBook202DoesNotRequestBookReplacement() async throws {
        let f = fixture()
        let candidate = try await f.next()
        f.link.acknowledgements = [.http(202)]
        await f.fail(.decline(candidate.id), .invalidResponse)
        XCTAssertEqual(try f.head(), f.link.acks.first)
        XCTAssertEqual(f.session.decision, .declined)
        XCTAssertEqual(f.session.phase, .needsReview)
    }

    @MainActor
    func testUnreadyDuplicateOrSwappedListingsCannotLockAnotherTicket() async throws {
        let f = fixture()
        f.link.list = "[{\(header.replacingOccurrences(of: "ready", with: "waiting"))}]"
        try await f.session.run(.refresh, on: f.ledger)
        XCTAssertNil(f.session.offer)
        f.link.list = "[{\(header)},{\(header)}]"
        await f.fail(.refresh, .noUsableEntry)
        XCTAssertTrue(f.link.fetched.isEmpty)
        f.link.list = "[{\(header)}]"
        for (a, b) in [(ticketID, otherID), ("ledger", "iphone"), ("ready", "saved"),
                       ("\"revision\":1", "\"revision\":2"), ("1800000000000", "1800000000001")] {
            f.link.detail = example.replacingOccurrences(of: a, with: b)
            await f.fail(.refresh, .noUsableEntry)
            XCTAssertNil(f.session.offer)
        }
        XCTAssertTrue(f.ledger.receipts.isEmpty)
        XCTAssertTrue(f.link.acks.isEmpty)
    }

    @MainActor
    func testUnusedNamesCannotMakeThePreviewAmbiguous() throws {
        var snapshot = book()
        snapshot.people.append(Person(id: UUID(), name: " 小林 ", themeColorHex: "#007AFF",
                                      isSelf: false, createdAt: Date(timeIntervalSince1970: 3)))
        XCTAssertThrowsError(try decode().graph(in: snapshot))
        let adjustment = example.replacingOccurrences(of: #""sourceLine":"午饭""#,
                                                       with: #""sourceLine":"taxMinor""#)
        XCTAssertThrowsError(try decode(adjustment).graph(in: book()))
    }

    @MainActor
    func testDeletedTicketIsNotOfferedAgainAfterRelaunch() async throws {
        let f = fixture()
        let candidate = try await f.next()
        try await f.session.run(.save(candidate.id), on: f.ledger)
        XCTAssertTrue(f.ledger.deleteReceipt(id: candidate.draft.id))
        await f.session.automatic?.value
        let reopened = f.reopen()
        let ledger = LedgerViewModel(storage: f.store)
        let fetches = f.link.fetched
        try await reopened.run(.refresh, on: ledger)
        XCTAssertNil(reopened.offer)
        XCTAssertEqual(f.link.fetched, fetches)
        XCTAssertTrue(ledger.receipts.isEmpty)
        XCTAssertEqual(f.link.acks.count, 1)
    }
}

extension FishManualDraftTests {
    private func adjustmentBook() throws -> LedgerSnapshot {
        var snapshot = book()
        let graph = try decode().graph(in: snapshot)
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
            graph.item,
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
