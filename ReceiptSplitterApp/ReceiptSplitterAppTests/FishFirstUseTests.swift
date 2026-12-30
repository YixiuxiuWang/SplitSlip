import Foundation
import SwiftData
import XCTest
import ReceiptSplitterCore
@testable import ReceiptSplitterApp

// An opt-in simulator journey. Only discovery and the owner's chat input come from the lab.
@MainActor
final class FishFirstUseTests: XCTestCase {
    private struct Peer: Decodable { let address, pin: String }
    private struct Chat: Decodable { let ok: Bool; let replies: [String] }
    private struct Book: Decodable {
        let count, settlements, acks, cuts: Int
        let review: String
        let balances: [String: [Int]]
        let rows, payments: [String: [String]]
    }
    private enum Failure: Error { case invalidResponse, timeout(String) }

    private var control: URL!
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let suite = UUID().uuidString
    private var ledger: LedgerViewModel!
    private var session: FishManualSession!
    private var pairing: FishWeChatPairing!
    private var foreground: Task<Void, Never>?
    private var enrollment: Task<Void, Never>?
    private var peer: Peer!
    private var pending: FishClaim?
    private var package: MovePackage!
    private var expectedAcks = 0

    @discardableResult
    private func post(_ path: String, _ body: String = "") async throws -> Data {
        var request = URLRequest(url: control.appending(path: path), timeoutInterval: 10)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.invalidResponse }
        return data
    }

    private func book() async throws -> Book {
        try JSONDecoder().decode(Book.self, from: await post("book"))
    }

    @discardableResult
    private func say(_ text: String = "") async throws -> String {
        let chat = try JSONDecoder().decode(Chat.self, from: await post(text.isEmpty ? "notices" : "say", text))
        if !text.isEmpty {
            XCTAssertTrue(chat.ok, "Chat ignored owner input")
            XCTAssertFalse(chat.replies.isEmpty)
        }
        return chat.replies.joined(separator: "\n")
    }

    private func wait(_ step: String, seconds: Double = 32,
                      until ready: () async throws -> Bool) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while try await !ready() {
            if Date() > deadline {
                let pc = try await book()
                let state = "\(step) iOS \(ledger.receipts.count) PC \(pc.count) ack \(pc.acks)/\(expectedAcks) " +
                    "\(pc.review) \(String(describing: session.issue)) \(String(describing: session.waiting))"
                try await post("mark", state)
                throw Failure.timeout(state)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func stop() async {
        foreground?.cancel()
        enrollment?.cancel()
        session?.automatic?.cancel()
        await foreground?.value
        await enrollment?.value
        await session?.automatic?.value
        foreground = nil
        enrollment = nil
        session = nil
        pairing = nil
        ledger = nil
    }

    private func open() throws {
        let config = ModelConfiguration(url: folder.appending(path: "ledger.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
        let store = SwiftDataLedgerStateStore(modelContext: container.mainContext, migratingFrom: nil)
        let vm = LedgerViewModel(storage: store, history: LedgerHistory(file: folder.appending(path: "history")))
        ledger = vm
        let file = folder.appending(path: "credential")
        let port = try XCTUnwrap(URL(string: peer.address)?.port)
        let current: @Sendable () throws -> FishPairing? = {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return try FishPairing(String(contentsOf: file, encoding: .utf8), expectedPort: port)
        }
        let state = FishWeChatPairing.State(current: current, save: { try Data($0.utf8).write(to: file, options: .atomic) },
            loadPending: { [weak self] in self?.pending }, savePending: { [weak self] in self?.pending = $0 },
            now: { Int64(Date().timeIntervalSince1970 * 1000) })
        let candidates = [peer.address: peer.pin]
        let pair = FishWeChatPairing(state: state, nextRound: { _ in
            try? await Task.sleep(for: .seconds(3))
            return candidates
        }, expectedPort: port)
        pairing = pair
        let fish = FishManualSession(directory: folder.appending(path: "queue")) {
            guard let p = try? current() else { return nil }
            return FishReceiptClient(pairing: p, readPairing: current)
        }
        session = fish
        fish.prepare(vm)
        foreground = Task { await fish.runForeground(vm, pairing: pair) }
        enrollment = Task {
            let epoch = pair.pairedEpoch
            await fish.runPairing(pair)
            if pair.pairedEpoch != epoch { fish.start(vm) }
        }
    }

    private func journey(_ run: () async throws -> Void) async throws {
        guard let address = ProcessInfo.processInfo.environment["FIRST_USE"], let url = URL(string: address)
        else { throw XCTSkip("Requires the isolated FIRST_USE lab") }
        control = url
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        do {
            peer = try JSONDecoder().decode(Peer.self, from: await post("reset"))
            package = try MovePackage.read(await post("package"))
            try open()
            XCTAssertTrue(ledger.receipts.isEmpty)
            try await post("mark", "新装 iOS 0")
            try await run()
        } catch {
            await stop()
            throw error
        }
        await stop()
    }

    private func move() throws {
        let before = ledger.receipts.count
        let plan = try MovePlan.make(package, into: ledger.currentSnapshot)
        _ = try XCTUnwrap(ledger.commitMove(plan, defaults: XCTUnwrap(UserDefaults(suiteName: suite))))
        XCTAssertEqual(ledger.receipts.count, before + 106)
    }

    private func pair() async throws {
        let initial = try await book()
        XCTAssertEqual(initial.count, -1)
        try await post("mark", "配对前 iOS \(ledger.receipts.count)")
        let prompt = try await say("配对手机")
        XCTAssertTrue(prompt.contains("数字"))
        try await wait("code") { self.pairing.shownCode != nil }
        let response = try await say(XCTUnwrap(pairing.shownCode))
        XCTAssertTrue(response.contains("配对确认"))
        try await wait("paired") { self.pairing.pairedEpoch > 0 && self.session.paired }
        try await aligned("配对")
    }

    private func aligned(_ step: String, silent: Bool = false) async throws {
        try await wait(step) {
            guard !self.session.busy, self.session.automatic == nil, self.session.waiting == nil else { return false }
            let pc = try await self.book()
            return self.ledger.receipts.allSatisfy { pc.rows[$0.id.uuidString]?.first == $0.merchantName } &&
                self.ledger.people.allSatisfy { pc.balances[$0.id.uuidString] != nil } &&
                pc.review == "none" && pc.count == self.ledger.receipts.count &&
                pc.settlements == self.ledger.settlements.count && pc.acks >= self.expectedAcks &&
                pc.rows.keys.sorted() == self.ledger.receipts.map(\.id.uuidString).sorted()
        }
        let pc = try await book()
        XCTAssertEqual(pc.acks, expectedAcks)
        XCTAssertEqual(pc.count, ledger.receipts.count)
        XCTAssertEqual(pc.balances.count, ledger.people.count + 1)
        for payment in ledger.settlements {
            XCTAssertEqual(pc.payments[payment.id.uuidString],
                [payment.fromPersonId.uuidString, payment.toPersonId.uuidString, String(payment.amountMinor),
                 payment.currency == .usd ? "USD" : "RMB"])
        }
        for p in ledger.people {
            let b = ledger.balances[p.id] ?? .zero
            XCTAssertEqual(pc.balances[p.id.uuidString], [b.usd, b.rmb], p.name)
        }
        let words = try await say()
        if silent { XCTAssertEqual(words, "") }
        if step == "配对" { XCTAssertTrue(words.contains("手机连上了")) }
        // The export normalizes legacy penny differences. Compare its totals, and the UI's own balances above.
        let exported = try LedgerBackup.fishSnapshot(ledger.currentSnapshot)
        for r in exported.receipts {
            XCTAssertEqual(pc.rows[r.id.uuidString], [r.merchantName, String(r.rawTotalMinor), r.currency == .usd ? "USD" : "RMB"])
        }
        try await post("mark", "\(step) iOS \(ledger.receipts.count)+\(ledger.settlements.count)")
    }

    private func taxi() async throws {
        let count = ledger.receipts.count
        let preview = try await say("测试一下，打车 15 刀，记一下")
        XCTAssertTrue(preview.contains("打车 15.00 美元") && preview.contains("记吗"))
        expectedAcks += 1
        let start = Date()
        let answer = try await say("对")
        XCTAssertTrue(answer.contains("记好了"))
        try await wait("taxi") { self.ledger.receipts.count == count + 1 }
        XCTAssertTrue(ledger.receipts.contains { $0.merchantName == "打车" && $0.rawTotalMinor == 1500 })
        try await post("mark", "打车 \(Date().timeIntervalSince(start)) s")
        try await aligned("打车")
    }

    // Switching back from the owner's chat re-enters the same scene task as the root view.
    private func activate() async {
        foreground?.cancel()
        await foreground?.value
        let (fish, vm, pair) = (session!, ledger!, pairing!)
        foreground = Task { await fish.runForeground(vm, pairing: pair) }
    }

    private func query() async throws {
        let all = try await say("查账")
        let one = try await say("白云欠我多少")
        let groups = all.components(separatedBy: "\n你欠的\n")
        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(all.hasPrefix("欠你的\n"))
        for p in ledger.people {
            let b = try XCTUnwrap(ledger.balances[p.id])
            let values = String(format: "%.2f 美元，%.2f 人民币", Double(abs(b.usd)) / 100, Double(abs(b.rmb)) / 100)
            let group = b.usd > 0 ? groups.first : groups.last
            XCTAssertTrue(group?.components(separatedBy: "\n").contains(p.name + " " + values) == true, p.name)
            if p.name == "白云" { XCTAssertEqual(one, p.name + "欠你 " + values + "。") }
        }
    }

    private func manual(_ i: Int) throws {
        let id = UUID()
        var book = ledger.currentSnapshot
        MoveFixture.add(i, to: &book, id: id)
        let graph = try XCTUnwrap(FishGraph.read(id, in: book))
        ledger.recordReceipt(graph.receipt, items: graph.receiptItems, shares: graph.itemShares)
        XCTAssertTrue(ledger.receipts.contains { $0.id == id })
    }

    private func edit(_ id: UUID, to name: String) throws {
        var graph = try XCTUnwrap(FishGraph.read(id, in: ledger.currentSnapshot))
        graph.receipt.merchantName = name
        graph.receipt.updatedAt = .now
        XCTAssertTrue(ledger.updateReceipt(graph.receipt, items: graph.receiptItems, shares: graph.itemShares))
    }

    private func confirm(_ text: String, received: () -> Bool) async throws {
        let preview = try await say(text)
        XCTAssertTrue(preview.contains("？"), preview)
        let answer = try await say("对")
        let verb = text.hasPrefix("删") ? "删" : text.contains("改") ? "改" : "记"
        XCTAssertTrue(answer.hasPrefix(verb + "好了。"), answer)
        expectedAcks += 1
        await activate()
        try await wait(text) { received() }
        try await aligned(text)
    }

    private func changes() async throws {
        let taxi = try XCTUnwrap(ledger.receipts.first { $0.merchantName == "打车" })
        XCTAssertEqual(taxi.rawTotalMinor, 1500)
        try await confirm("删掉刚才那笔") { !self.ledger.receipts.contains { $0.id == taxi.id } }
        let p = try XCTUnwrap(ledger.people.first { $0.name == "白云" })
        let old = try XCTUnwrap(ledger.balances[p.id]).usd
        try await confirm("午饭 30 刀和白云平分，记一下") { self.ledger.receipts.count == 107 }
        XCTAssertEqual(ledger.balances[p.id]?.usd, old + 1500)
        let lunch = try XCTUnwrap(ledger.receipts.first { $0.merchantName == "午饭" })
        try await confirm("刚才那笔改成 40 刀") {
            self.ledger.receipts.contains { $0.id == lunch.id && $0.rawTotalMinor == 4000 }
        }
        XCTAssertEqual(ledger.balances[p.id]?.usd, old + 2000)
        try await confirm("白云还我 5 刀，记一下") { self.ledger.settlements.count == 11 }
        XCTAssertEqual(ledger.balances[p.id]?.usd, old + 1500)
        try edit(package.old.receipts[1].id, to: "手改商家")
        try await aligned("手改", silent: true)
        XCTAssertTrue(ledger.deleteReceipt(id: package.old.receipts[2].id))
        try await aligned("手删", silent: true)
        _ = try XCTUnwrap(ledger.addPerson(name: "松针"))
        try await aligned("加人", silent: true)
        let photo = try XCTUnwrap(ledger.currentSnapshot.moveHistory?.pending.first)
        XCTAssertNotNil(ledger.history.moveImages.read(photo))
        let receipt = Receipt(id: photo.id, merchantName: photo.merchantName,
            date: try FishDraft.day(photo.dateISO8601, zone: .current), currency: photo.currency,
            payerPersonId: ledger.selfPerson.id, source: .manual, rawTotalMinor: photo.totalMinor,
            taxMinor: 0, tipMinor: 0, discountMinor: 0, rawOCRLayout: nil, createdAt: .now, updatedAt: .now)
        let item = ReceiptItem(id: UUID(), receiptId: receipt.id, name: "合计", quantity: 1,
                               amountMinor: photo.totalMinor, sourceLineReference: nil)
        let share = ItemShare(id: UUID(), receiptItemId: item.id, personId: ledger.selfPerson.id,
                              amountMinor: item.amountMinor, isManualOverride: false)
        ledger.recordReceipt(receipt, items: [item], shares: [share])
        XCTAssertEqual(ledger.currentSnapshot.moveHistory?.pending.count, 4)
        try await aligned("待记小票", silent: true)
    }

    private func review(_ step: String, keepOld: Bool = false) async throws {
        try await wait(step) { try await self.book().review == "confirmation" && !self.session.busy }
        try await post("mark", "\(step)待确认 iOS \(ledger.receipts.count)+\(ledger.settlements.count)")
        let question = try await say()
        XCTAssertTrue(question.contains("用手机这版"), question)
        if keepOld {
            let old = try await book()
            let reply = try await say("还用原来的")
            XCTAssertTrue(reply.contains("保留原账"))
            await activate()
            try await wait("保留原账") { self.session.waiting == .resend && !self.session.busy }
            let kept = try await book()
            XCTAssertEqual(kept.rows, old.rows)
            XCTAssertEqual(kept.balances, old.balances)
            try await post("mark", "保留原账 iOS \(ledger.receipts.count) 重新发")
            do { try await session.run(.resume, on: ledger) }
            catch FishDraftIssue.confirmation { XCTAssertEqual(session.waiting, .weChat) }
        } else {
            let reply = try await say("用手机这版")
            XCTAssertTrue(reply.contains("按手机这版算"))
            await activate()
            try await wait(step) { self.session.waiting == nil && !self.session.busy }
            try await aligned(step)
        }
    }

    private func history() async throws {
        let last = try XCTUnwrap(ledger.history.steps.last)
        try ledger.restoreHistory(ledger.historyPlan(last, wholeBook: false))
        XCTAssertEqual(ledger.receipts.count, 106)
        try await aligned("撤一步", silent: true)
        let start = try XCTUnwrap(ledger.history.steps.first)
        try ledger.restoreHistory(ledger.historyPlan(start, wholeBook: true))
        XCTAssertTrue(ledger.receipts.isEmpty)
        try await review("回到搬家前", keepOld: true)
        try await review("重新发")
        try move()
        try await aligned("再搬家", silent: true)
    }

    private func disconnects() async throws {
        let rows = package.old.receipts
        let original = try await book()
        try await post("cut", "upload")
        try edit(rows[3].id, to: "重传商家")
        try await wait("上传中断") { try await self.book().cuts > original.cuts && !self.session.busy }
        let cut = try await book()
        XCTAssertEqual(cut.rows, original.rows)
        try await aligned("上传重试", silent: true)

        try await post("down")
        let previous = try await book()
        for i in 4...6 {
            try edit(rows[i].id, to: "离线商家\(i)")
            try await wait("离线 \(i)") { self.session.automatic == nil }
            let offline = try await book()
            XCTAssertEqual(offline.rows, previous.rows)
            XCTAssertEqual(session.waiting, .offline)
            try await post("mark", "离线第\(i-3)改 iOS \(ledger.receipts.count)")
        }
        try await post("up")
        try await aligned("断网改三次", silent: true)
        try await interruptedPickup(ack: false)
        try await interruptedPickup(ack: true)
        await stop()
        try open()
        try await wait("重启对账") { self.session.lastAligned != nil && !self.session.busy }
        XCTAssertEqual(ledger.receipts.count, 108)
        try await aligned("最终重开")
    }

    private func interruptedPickup(ack: Bool) async throws {
        let before = try await book()
        let stage = ack ? "ack" : "pickup"
        try await post("cut", ack ? "hold" : stage)
        try await say("打车 15 刀，记一下")
        try await say("对")
        await activate()
        try await wait(stage) { try await self.book().cuts > before.cuts && (ack || !self.session.busy) }
        let interrupted = try await book()
        XCTAssertEqual(interrupted.acks, expectedAcks)
        XCTAssertEqual(interrupted.count, before.count + (ack ? 1 : 0))
        XCTAssertEqual(ledger.receipts.count, before.count + (ack ? 1 : 0))
        expectedAcks += 1
        if ack {
            // The HTTPS endpoint is holding the first ack before the service sees it.
            // Cancel while in flight. Drop the app graph, then reopen only from disk.
            XCTAssertTrue(session.busy)
            try await post("mark", "回执被拦 iOS \(ledger.receipts.count)")
            await stop()
            try await post("up")
            try open()
        } else {
            try await post("up")
        }
        try await wait("恢复 \(stage)") { self.ledger.receipts.count == before.count + 1 }
        try await aligned("恢复 \(stage)")
    }

    func testPairFirst() async throws {
        try await journey {
            try await pair()
            try move()
            try await aligned("先配对再搬家", silent: true)
            try await taxi()
        }
    }

    func testTwoFirst() async throws {
        try await journey {
            try manual(121)
            try await post("mark", "手记 iOS 1")
            try manual(122)
            XCTAssertEqual(ledger.receipts.count, 2)
            try await pair()
            try move()
            try await aligned("手记两笔再搬家", silent: true)
        }
    }

    func testWechatThenPhone() async throws {
        try await journey {
            let friend = try XCTUnwrap(ledger.addPerson(name: "白云"))
            try await pair()
            try await confirm("打车 15 刀，记一下") { self.ledger.receipts.count == 1 }
            let ride = try XCTUnwrap(ledger.receipts.first)
            try await confirm("午饭 30 刀和白云平分，记一下") { self.ledger.receipts.count == 2 }
            let lunch = try XCTUnwrap(ledger.receipts.first { $0.merchantName == "午饭" })
            try await confirm("咖啡 6 刀，记一下") { self.ledger.receipts.count == 3 }
            let coffee = try XCTUnwrap(ledger.history.steps.last)
            try edit(lunch.id, to: "午餐")
            try await aligned("手机改午饭", silent: true)
            XCTAssertTrue(ledger.deleteReceipt(id: ride.id))
            try await aligned("手机删打车", silent: true)
            try ledger.restoreHistory(ledger.historyPlan(coffee, wholeBook: false))
            try await aligned("版本记录撤咖啡", silent: true)
            XCTAssertEqual(ledger.receipts.map(\.id), [lunch.id])
            XCTAssertEqual(ledger.receipts.first?.merchantName, "午餐")
            XCTAssertEqual(ledger.balances[friend.id]?.usd, 1500)
            let debt = try await say("查账")
            let sync = try await say("收到没")
            let tickets = try await say("我的小票")
            XCTAssertEqual(debt, "白云欠你 15.00 美元。")
            XCTAssertTrue(sync.hasPrefix("都收到了"), sync)
            XCTAssertTrue(tickets.contains("没有待处理的小票"), tickets)
            try await aligned("丁查询后", silent: true)
        }
    }

    func testMoveFirst() async throws {
        try await journey {
            try move()
            try await post("mark", "搬家 iOS 106")
            await stop()
            try open()
            XCTAssertEqual(ledger.receipts.count, 106)
            try await pair()
            try await query()
            try await taxi()
            try await changes()
            try await history()
            try await disconnects()
        }
    }
}
