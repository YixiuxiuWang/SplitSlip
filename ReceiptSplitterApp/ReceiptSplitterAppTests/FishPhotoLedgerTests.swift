import Foundation
import SwiftData
import XCTest
import ReceiptSplitterCore
@testable import ReceiptSplitterApp

// Exercise FishReceiptClient through URLRequest, including its real pairing,
// capability, photo and ACK validation. No URLSession, Keychain or LAN peer.
private final class PhotoWire: @unchecked Sendable {
    static let id = "62000000-0000-4000-8000-000000000001"
    static let path = "/v1/receipts/" + id
    static let textID = "62000000-0000-4000-8000-000000000002"
    static let textPath = "/v1/receipts/" + textID
    static let row = #""id":"\#(id)","source":"wechat","state":"ready","revision":3,"created":1800000000123"#
    static let detail = #"""
    {\#(row),"receipt":{"merchantName":"试验菜摊","dateISO8601":"2026-12-27","currency":"USD","category":"dining",
      "items":[{"name":"白菜","quantity":1,"amountMinor":1201,"taxMinor":0,"crvMinor":0,"isTaxable":false,"sourceLine":"白菜"},
               {"name":"番茄","quantity":1,"amountMinor":351,"taxMinor":0,"crvMinor":0,"isTaxable":false,"sourceLine":"番茄"}],
      "taxMinor":0,"tipMinor":0,"discountMinor":0,"totalMinor":1552,"unassignedAmountLines":[]}}
    """#
    struct Scenario {
        var current = true
        var inbox = #"{"tickets":[{\#(PhotoWire.row)}]}"#
        var detail = PhotoWire.detail
        var textDetail: String?
        var revokeOnDetail = false
        var loseBook = false
        var holdBook = false
        var olderBook = false
        var loseAck = false
        var wrongAck = false
    }
    private let lock = NSLock()
    private var scenario = Scenario()
    private var history: [URLRequest] = []

    func change(_ edit: (inout Scenario) -> Void) { lock.withLock { edit(&scenario) } }
    var allRequests: [URLRequest] { lock.withLock { history } }
    var requests: [URLRequest] {
        allRequests.filter { $0.url?.path != "/v1/pair/window" && $0.url?.path != "/health" }
    }
    var photoRequests: [URLRequest] {
        requests.filter { !($0.url?.path == "/v1/inbox" && $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == "2") }
    }
    var paths: [String] { photoRequests.compactMap { $0.url?.path } }
    func client(secret: String = "b") throws -> FishReceiptClient {
        let fragment = String(repeating: "a", count: 64) + "." + String(repeating: secret, count: 64)
        let pair = try FishPairing("https://192.168.1.7:3093#" + fragment)
        return FishReceiptClient(pairing: pair, readPairing: {
            self.lock.withLock { self.scenario.current ? pair : nil }
        }, send: { request in try self.respond(request, pairing: pair) })
    }

    private func respond(_ request: URLRequest, pairing: FishPairing) throws -> FishLedgerResponse {
        func json(_ body: String, _ status: Int = 200) -> FishLedgerResponse {
            FishLedgerResponse(status: status, data: Data(body.utf8))
        }
        return try lock.withLock {
            history.append(request)
            let path = request.url?.path
            let write = path == "/v1/ledger" || path == Self.path + "/ack" || path == Self.textPath + "/ack"
            let auth: String? = path == "/v1/pair/window" ? nil : "Bearer " + pairing.token
            guard request.httpMethod == (write ? "POST" : "GET"), (request.httpBody != nil) == write,
                  request.value(forHTTPHeaderField: "Authorization") == auth else {
                XCTFail("Unexpected method, body or authorization on the synthetic photo transport.")
                throw FishReceiptError.unavailable
            }
            if path == "/v1/pair/window" { return json(#"{"open":false}"#) }
            if path == "/health" {
                return json(#"{"service":"splitslip","version":1,"capabilities":["ledger-order-v1","ledger-drafts-v1"]}"#)
            }
            if path == "/v1/inbox" {
                if request.value(forHTTPHeaderField: "X-Ledger-Drafts") == "2" {
                    return json(scenario.inbox.replacingOccurrences(of: #"{"tickets""#, with: #"{"high":0,"review":"none","tickets""#))
                }
                return json(scenario.inbox)
            }
            if path == Self.path {
                if scenario.revokeOnDetail { scenario.current = false }
                return json(scenario.detail)
            }
            if path == Self.textPath, let text = scenario.textDetail { return json(text) }
            if path == Self.textPath + "/ack" {
                return json(#"{"state":"acked","result":"applied","id":"\#(Self.textID)"}"#)
            }
            if path == "/v1/ledger", let body = request.httpBody {
                if scenario.loseBook { throw URLError(.networkConnectionLost) }
                let book = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: body)
                let count = book.snapshot.receipts.count + book.snapshot.settlements.count
                let digest = String(repeating: "a", count: 64)
                if scenario.holdBook {
                    return json(#"{"current":false,"reason":"confirmation","records":\#(count),"digest":"\#(digest)"}"#, 202)
                }
                if scenario.olderBook {
                    return json(#"{"current":false,"reason":"older","records":\#(count),"digest":"\#(digest)"}"#)
                }
                return json(#"{"current":true,"records":\#(count),"digest":"\#(digest)"}"#)
            }
            if path == Self.path + "/ack" {
                if scenario.loseAck { throw URLError(.networkConnectionLost) }
                let id = scenario.wrongAck ? UUID().uuidString : Self.id
                return json(#"{"state":"saved","id":"\#(id)"}"#)
            }
            throw URLError(.badURL)
        }
    }
}

// A real temporary primary store, with two independently controllable failure windows.
private final class PhotoStorage: LedgerStateStoring {
    let base: SwiftDataLedgerStateStore
    var dropWrite = false
    var failReadback = false
    private var unreadable = false
    init(_ root: URL) throws {
        let config = ModelConfiguration(url: root.appendingPathComponent("photo.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
        base = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
    }
    func loadSnapshot() -> LedgerSnapshot? { base.loadSnapshot() }
    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        if !dropWrite { base.saveSnapshot(snapshot) }
        if failReadback { unreadable = true }
    }
    func flush() { base.flush() }
    func persistedFishSnapshot() -> LedgerSnapshot? { unreadable ? nil : base.persistedFishSnapshot() }
}

@MainActor
private final class PhotoFixture {
    let root: URL
    let wire: PhotoWire
    let computer: FishReceiptClient
    var paired: FishReceiptClient?
    var store: PhotoStorage
    var ledger: LedgerViewModel
    lazy var record = RecordViewModel(selectedCurrency: .usd, desktopClient: { [weak self] in self?.paired })
    lazy var session = makeSession()

    init(root: URL) throws {
        self.root = root
        let wire = PhotoWire()
        let client = try wire.client()
        self.wire = wire
        computer = client
        paired = client
        let store = try PhotoStorage(root)
        self.store = store
        let me = Person(id: UUID(), name: "测试甲", themeColorHex: "#007AFF", isSelf: true, createdAt: .now)
        let payer = Person(id: UUID(), name: "测试乙", themeColorHex: "#007AFF", isSelf: false, createdAt: .now)
        store.saveSnapshot(LedgerSnapshot(selfPerson: me, people: [payer], balanceBasis: [:], settlements: [],
                                          receipts: [], receiptItems: [], itemShares: []))
        store.flush()
        ledger = LedgerViewModel(storage: store)
    }

    private func makeSession() -> FishManualSession {
        FishManualSession(directory: root) { [weak self] in self?.paired }
    }
    func reopen() throws {
        store = try PhotoStorage(root)
        ledger = LedgerViewModel(storage: store)
        session = makeSession()
    }
    func head() throws -> FishLedgerPacket? {
        try FishLedgerQueue(directory: root, pairingID: computer.pairingID).next
    }
    func action() async throws -> FishManualSession.Action {
        await record.collectDesktop(savedRevisions: [:], quietly: true)
        let photo = try XCTUnwrap(record.desktopPhoto)
        let snapshot = try ledger.durableFishSnapshot()
        let payer = try XCTUnwrap(snapshot.people.first)
        let matrix = SplitMatrixViewModel(parsedReceipt: try XCTUnwrap(record.parsedReceipt), payer: payer,
                                          people: [snapshot.selfPerson, payer], source: .upload,
                                          receiptId: photo.ticket.id, desktopRevision: photo.ticket.revision)
        let rows = matrix.items
        let shares = [
            ItemShare(id: UUID(), receiptItemId: rows[0].id, personId: payer.id, amountMinor: 601, isManualOverride: true),
            ItemShare(id: UUID(), receiptItemId: rows[0].id, personId: snapshot.selfPerson.id, amountMinor: 600, isManualOverride: true),
            ItemShare(id: UUID(), receiptItemId: rows[1].id, personId: payer.id, amountMinor: 351, isManualOverride: true)
        ]
        return .savePhoto(photo, receipt: try XCTUnwrap(matrix.receipt), items: rows, shares: shares)
    }
    func perform(_ action: FishManualSession.Action) async throws {
        try await session.run(action, on: ledger)
        await session.automatic?.value
    }
    func reject(_ action: FishManualSession.Action, _ issue: FishDraftIssue,
                file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await perform(action)
            XCTFail("Unexpected save", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? FishDraftIssue, issue, file: file, line: line)
        }
    }
}

@MainActor
final class FishPhotoLedgerTests: XCTestCase {
    private func fixture() throws -> PhotoFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return try PhotoFixture(root: root)
    }

    func testAutomaticPickupSkipsTextAndFetchesPhotoDetailWithoutDraftHeader() async throws {
        let f = try fixture()
        let text = PhotoWire.row.replacingOccurrences(of: "wechat", with: "ledger")
            .replacingOccurrences(of: PhotoWire.id, with: UUID().uuidString)
        f.wire.change { $0.inbox = #"{"tickets":[{\#(text)},{\#(PhotoWire.row)}]}"# }
        _ = try await f.action()
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path])
        XCTAssertTrue(f.wire.requests.allSatisfy {
            $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == nil && $0.httpMethod == "GET"
        })
        XCTAssertEqual(f.record.desktopTicket?.revision, 3)
        XCTAssertEqual(f.record.parsedReceipt?.items.count, 2)
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        XCTAssertNil(try f.head())
    }

    func testTextOnlyInboxAndRetiredPhotoAreNotClaimed() async throws {
        let f = try fixture()
        let text = PhotoWire.row.replacingOccurrences(of: "wechat", with: "ledger")
        f.wire.change { $0.inbox = #"{"tickets":[{\#(text)}]}"# }
        await f.record.collectDesktop(savedRevisions: [:], quietly: true)
        f.wire.change { $0.inbox = PhotoWire.Scenario().inbox }
        await f.record.collectDesktop(savedRevisions: [:], retired: [try XCTUnwrap(UUID(uuidString: PhotoWire.id))])
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", "/v1/inbox"])
        XCTAssertNil(f.record.desktopPhoto)
    }

    func testListDoesNotAuthorizeDifferentVersionOriginTimeOrStatus() async throws {
        let f = try fixture()
        for (old, new) in [(#""revision":3"#, #""revision":4"#), ("wechat", "iphone"),
                           ("1800000000123", "1800000000124"), ("ready", "saved"),
                           (PhotoWire.id, UUID().uuidString), ("wechat", "ledger")] {
            f.wire.change { $0.detail = PhotoWire.detail.replacingOccurrences(of: old, with: new) }
            await f.record.collectDesktop(savedRevisions: [:])
            XCTAssertNil(f.record.desktopPhoto)
            XCTAssertNil(f.record.parsedReceipt)
        }
        XCTAssertEqual(f.wire.paths.count, 12)
    }

    func testSavedMatchingZeroAndDifferentRevisionNeverFabricateAck() async throws {
        let f = try fixture()
        let id = try XCTUnwrap(UUID(uuidString: PhotoWire.id))
        for revision in [3, 0, 2] {
            await f.record.collectDesktop(savedRevisions: [id: revision])
            if revision != 3 { XCTAssertEqual(f.record.revisedSavedTicket?.id, id) }
            await f.record.keepSavedVersion()
            f.record.resetAfterReceiptSaved()
        }
        XCTAssertEqual(f.wire.paths, Array(repeating: "/v1/inbox", count: 3))
    }

    func testFullBookContainsConfirmedPhotoPayerAndSharesBeforeOrderedAck() async throws {
        let f = try fixture()
        let action = try await f.action()
        try await f.perform(action)
        let calls = f.wire.photoRequests
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path, PhotoWire.path, "/v1/ledger", PhotoWire.path + "/ack"])
        let publication = try XCTUnwrap(calls.first { $0.url?.path == "/v1/ledger" })
        let book = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: XCTUnwrap(publication.httpBody)).snapshot
        let receipt = try XCTUnwrap(book.receipts.first)
        XCTAssertEqual(book.receipts.count, 1)
        XCTAssertEqual(receipt.id.uuidString.lowercased(), PhotoWire.id)
        XCTAssertEqual(receipt.payerPersonId, book.people.first?.id)
        XCTAssertEqual(receipt.rawTotalMinor, 1552)
        XCTAssertEqual(receipt.desktopRevision, 3)
        XCTAssertEqual(book.receiptItems.map(\.amountMinor), [1201, 351])
        XCTAssertEqual(book.itemShares.map(\.amountMinor).sorted(), [351, 600, 601])
        XCTAssertTrue(book.receiptItems.allSatisfy { $0.sourceLineReference == nil })
        for zone in [TimeZone.current, try XCTUnwrap(TimeZone(secondsFromGMT: 0))] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            XCTAssertEqual(calendar.component(.day, from: receipt.date), 27)
        }
        let order = try XCTUnwrap(publication.value(forHTTPHeaderField: "X-Ledger-Order").flatMap(Int.init))
        XCTAssertEqual(order, 1)
        let ack = try XCTUnwrap(calls.last)
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: XCTUnwrap(ack.httpBody)),
                       ["revision": 3, "ledgerOrder": order])
        XCTAssertNil(ack.value(forHTTPHeaderField: "X-Ledger-Order"))
        XCTAssertTrue(calls.allSatisfy { $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == nil })
        XCTAssertEqual(f.wire.requests.filter { $0.value(forHTTPHeaderField: "X-Ledger-Drafts") != nil }
            .compactMap { $0.url?.path }, ["/v1/inbox"])
        XCTAssertNil(try f.head())
        try f.reopen()
        XCTAssertEqual(try f.ledger.durableFishSnapshot().receipts.map(\.id), [receipt.id])
        await f.reject(action, .alreadyRecorded)
        XCTAssertEqual(f.wire.photoRequests.count, calls.count)
    }

    func testRepairedOrRevokedBeforeConfirmationDoesNotWrite() async throws {
        for unpair in [false, true] {
            let f = try fixture()
            let action = try await f.action()
            if unpair { f.wire.change { $0.current = false } }
            else { f.paired = try f.wire.client(secret: "c") }
            await f.reject(action, .pairing)
            XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
            XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path])
            XCTAssertNil(try f.head())
        }
    }

    func testOldPhotoSaveLeavesCurrentPairingAndBookIntactForPickup() async throws {
        let f = try fixture()
        let old = try await f.action()
        let photo = try XCTUnwrap(f.record.desktopPhoto)
        let replacement = try f.wire.client(secret: "c")
        f.paired = replacement
        try await f.perform(.startup)
        let paths = f.wire.paths
        let adoption = try XCTUnwrap(f.session.lastAdoption)
        XCTAssertTrue(f.session.needsPickup(photo))
        await f.reject(old, .pairing)
        XCTAssertTrue(f.session.paired)
        XCTAssertEqual(f.session.phase, .synced)
        XCTAssertNil(f.session.issue)
        XCTAssertEqual(f.session.lastAdoption?.digest, adoption.digest)
        XCTAssertEqual(f.wire.paths, paths)
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        XCTAssertNil(try f.head())
        let queue = try FishLedgerQueue(directory: f.root, pairingID: replacement.pairingID)
        XCTAssertNil(queue.next)
        XCTAssertFalse(queue.contains(photo.ticket.id))
        f.record.resetAfterReceiptSaved()
        await f.record.collectDesktop(savedRevisions: [:])
        let fresh = try XCTUnwrap(f.record.desktopPhoto)
        XCTAssertEqual(fresh.pairingID, replacement.pairingID)
        XCTAssertFalse(f.session.needsPickup(fresh))
    }

    func testRefetchBeforeSaveRejectsRevisionOrContentsChanged() async throws {
        let f = try fixture()
        let action = try await f.action()
        for (old, new) in [(#""revision":3"#, #""revision":4"#), ("白菜", "水果")] {
            f.wire.change { $0.detail = PhotoWire.detail.replacingOccurrences(of: old, with: new) }
            await f.reject(action, .changed)
        }
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path, PhotoWire.path, PhotoWire.path])
        XCTAssertNil(try f.head())
    }

    func testWrongMatrixOrUnbalancedShareDoesNotCreateIntent() async throws {
        let f = try fixture()
        let action = try await f.action()
        guard case .savePhoto(let photo, var receipt, let items, var shares) = action else { return XCTFail() }
        receipt.desktopRevision = 2
        await f.reject(.savePhoto(photo, receipt: receipt, items: items, shares: shares), .changed)
        receipt.desktopRevision = 3
        shares[0].amountMinor -= 1
        await f.reject(.savePhoto(photo, receipt: receipt, items: items, shares: shares), .invalid)
        let queue = try FishLedgerQueue(directory: f.root, pairingID: f.computer.pairingID)
        try queue.recover(f.ledger)
        XCTAssertNil(queue.next)
        XCTAssertFalse(queue.contains(receipt.id))
    }

    func testDroppedWriteNeverAcksAndCanBeConfirmedAgainAfterRecovery() async throws {
        let f = try fixture()
        let action = try await f.action()
        f.store.dropWrite = true
        await f.reject(action, .notPersisted)
        XCTAssertTrue(f.session.recent.isEmpty)
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path, PhotoWire.path])
        try f.reopen()
        await f.reject(.startup, .notPersisted)
        XCTAssertNil(f.ledger.readOnlyReason)
        XCTAssertEqual(f.session.issue, .notPersisted)
        XCTAssertNil(try f.head())
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        try await f.perform(action)
        XCTAssertEqual(try f.ledger.durableFishSnapshot().receipts.count, 1)
        XCTAssertEqual(f.wire.paths.filter { $0.hasSuffix("/ack") }.count, 1)
    }

    func testClearedPhotoIntentDoesNotFreezeLaunchPreparation() async throws {
        let f = try fixture()
        let action = try await f.action()
        f.store.dropWrite = true
        await f.reject(action, .notPersisted)
        try f.reopen()
        f.session.prepare(f.ledger)
        XCTAssertNil(f.ledger.readOnlyReason)
        XCTAssertEqual(f.session.issue, .notPersisted)
        XCTAssertFalse(try FishLedgerQueue(directory: f.root, pairingID: f.computer.pairingID).unresolved)
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        XCTAssertFalse(f.wire.paths.contains(PhotoWire.path + "/ack"))
    }

    func testWriteWithoutReadbackSendsNothingUntilRestartVerifiesIntent() async throws {
        let f = try fixture()
        let action = try await f.action()
        f.store.failReadback = true
        await f.reject(action, .notPersisted)
        XCTAssertEqual(f.ledger.readOnlyReason, .unverifiedWrite)
        XCTAssertTrue(f.session.recent.isEmpty)
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path, PhotoWire.path])
        try f.reopen()
        try await f.perform(.startup)
        XCTAssertEqual(Array(f.wire.paths.suffix(2)), ["/v1/ledger", PhotoWire.path + "/ack"])
        XCTAssertEqual(try f.ledger.durableFishSnapshot().receipts.count, 1)
        await f.reject(action, .alreadyRecorded)
        XCTAssertNil(try f.head())
    }

    func testLostOrHeldBookReplaysIdenticalOrderAndBytesBeforeAck() async throws {
        for hold in [false, true] {
            let f = try fixture()
            let action = try await f.action()
            f.wire.change { $0.loseBook = !hold; $0.holdBook = hold }
            try await f.perform(action)
            XCTAssertEqual(f.session.issue, hold ? .confirmation : .unreachable)
            let head = try XCTUnwrap(f.head())
            XCTAssertEqual(head.path, "/v1/ledger")
            XCTAssertFalse(f.wire.paths.contains(PhotoWire.path + "/ack"))
            try f.reopen()
            f.wire.change { $0.loseBook = false; $0.holdBook = false }
            try await f.perform(.startup)
            let books = f.wire.photoRequests.filter { $0.url?.path == "/v1/ledger" }
            XCTAssertEqual(books.map(\.httpBody), [head.body, head.body])
            XCTAssertEqual(books.map { $0.value(forHTTPHeaderField: "X-Ledger-Order") }, ["1", "1"])
            XCTAssertEqual(f.wire.paths.last, PhotoWire.path + "/ack")
            XCTAssertEqual(try f.ledger.durableFishSnapshot().receipts.count, 1)
            XCTAssertNil(try f.head())
        }
    }

    func testStoppedPhotoPreservesItsUnsentReceiptAcrossDeleteReviewAndReopen() async throws {
        let f = try fixture()
        let action = try await f.action()
        f.wire.change { $0.olderBook = true }
        try await f.perform(action)
        XCTAssertEqual(f.session.issue, .older)
        let id = try XCTUnwrap(UUID(uuidString: PhotoWire.id))
        XCTAssertTrue(f.ledger.deleteReceipt(id: id))
        await f.session.automatic?.value
        try f.reopen()
        f.wire.change { $0.olderBook = false }
        await f.reject(.startup, .older)
        XCTAssertEqual(f.session.waiting, .resend)
        await f.reject(.resume, .changed)
        let publications = f.wire.photoRequests.filter { $0.url?.path == "/v1/ledger" }
        XCTAssertEqual(publications.last?.value(forHTTPHeaderField: "X-Ledger-Review"), "1")
        XCTAssertFalse(f.wire.paths.contains(PhotoWire.path + "/ack"))
        let queue = try FishLedgerQueue(directory: f.root, pairingID: f.computer.pairingID)
        XCTAssertTrue(queue.disputed)
        XCTAssertTrue(queue.contains(id))
        XCTAssertNil(queue.next)
    }

    func testLostOrWrongAckRestartsAtOriginalAckOnly() async throws {
        for wrong in [false, true] {
            let f = try fixture()
            let action = try await f.action()
            f.wire.change { $0.loseAck = !wrong; $0.wrongAck = wrong }
            try await f.perform(action)
            let packet = try XCTUnwrap(f.head())
            XCTAssertEqual(packet.path, PhotoWire.path + "/ack")
            XCTAssertEqual(f.session.issue, wrong ? .invalidResponse : .unreachable)
            try f.reopen()
            f.wire.change { $0.loseAck = false; $0.wrongAck = false }
            try await f.perform(.startup)
            XCTAssertEqual(f.wire.paths.filter { $0 == "/v1/ledger" }.count, 1)
            XCTAssertEqual(f.wire.photoRequests.suffix(2).map(\.httpBody), [packet.body, packet.body])
            XCTAssertTrue(f.wire.photoRequests.suffix(2).allSatisfy { $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == nil })
            XCTAssertEqual(try f.ledger.durableFishSnapshot().receipts.count, 1)
            XCTAssertNil(try f.head())
        }
    }

    func testEditAndDeletePublishOnSameSequenceAndPreventReplayAfterRestart() async throws {
        let f = try fixture()
        let action = try await f.action()
        try await f.perform(action)
        let book = try f.ledger.durableFishSnapshot()
        var edited = try XCTUnwrap(book.receipts.first)
        edited.merchantName = "试验改名"
        XCTAssertTrue(f.ledger.updateReceipt(edited, items: book.receiptItems, shares: book.itemShares))
        await f.session.automatic?.value
        XCTAssertTrue(f.ledger.deleteReceipt(id: edited.id))
        await f.session.automatic?.value
        try f.reopen()
        await f.reject(action, .alreadyRecorded)
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        let books = f.wire.photoRequests.filter { $0.url?.path == "/v1/ledger" }
        XCTAssertEqual(books.compactMap { $0.value(forHTTPHeaderField: "X-Ledger-Order") }, ["1", "2", "3"])
        XCTAssertEqual(f.wire.paths.filter { $0.hasSuffix("/ack") }.count, 1)
    }

    func testPhotoAckRemainsPhotoAfterDeletionAndRestart() async throws {
        let f = try fixture()
        let action = try await f.action()
        f.wire.change { $0.loseAck = true }
        try await f.perform(action)
        let pending = try XCTUnwrap(f.head())
        XCTAssertFalse(pending.drafts)
        XCTAssertTrue(f.ledger.deleteReceipt(id: try XCTUnwrap(UUID(uuidString: PhotoWire.id))))
        await f.session.automatic?.value
        XCTAssertEqual(try f.head(), pending)
        try f.reopen()
        f.wire.change { $0.loseAck = false }
        try await f.perform(.startup)
        XCTAssertEqual(Array(f.wire.paths.suffix(2)), [PhotoWire.path + "/ack", "/v1/ledger"])
        let replay = try XCTUnwrap(f.wire.photoRequests.dropLast().last)
        XCTAssertEqual(replay.httpBody, pending.body)
        XCTAssertNil(replay.value(forHTTPHeaderField: "X-Ledger-Drafts"))
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        await f.reject(action, .alreadyRecorded)
    }

    func testAbsentSourceLineAllowedButUnassignedOrOffByACentIsNot() async throws {
        let f = try fixture()
        for (old, new) in [(#""totalMinor":1552"#, #""totalMinor":1553"#),
                           (#""unassignedAmountLines":[]"#, #""unassignedAmountLines":["未分配"]"#)] {
            f.wire.change { $0.detail = PhotoWire.detail.replacingOccurrences(of: old, with: new) }
            await f.record.collectDesktop(savedRevisions: [:])
            XCTAssertNil(f.record.desktopPhoto)
        }
        f.wire.change { $0.detail = PhotoWire.detail.replacingOccurrences(of: #","sourceLine":"白菜""#, with: "") }
        let action = try await f.action()
        XCTAssertEqual(f.record.parsedReceipt?.items.first?.sourceLine, "")
        try await f.perform(action)
        XCTAssertEqual(f.wire.paths.last, PhotoWire.path + "/ack")
    }

    func testWrongPayerBeforeSaveLeavesNoIntent() async throws {
        let f = try fixture()
        let action = try await f.action()
        guard case .savePhoto(let photo, var receipt, let items, let shares) = action else { return XCTFail() }
        receipt.payerPersonId = UUID()
        await f.reject(.savePhoto(photo, receipt: receipt, items: items, shares: shares), .invalid)
        let queue = try FishLedgerQueue(directory: f.root, pairingID: f.computer.pairingID)
        try queue.recover(f.ledger)
        XCTAssertNil(queue.next)
        XCTAssertFalse(queue.contains(receipt.id))
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path])
    }

    func testRevocationDuringFinalDetailDoesNotReachLocalCommit() async throws {
        let f = try fixture()
        let action = try await f.action()
        f.wire.change { $0.revokeOnDetail = true }
        await f.reject(action, .pairing)
        XCTAssertNil(try f.head())
        XCTAssertTrue(try f.ledger.durableFishSnapshot().receipts.isEmpty)
        XCTAssertEqual(f.wire.paths, ["/v1/inbox", PhotoWire.path, PhotoWire.path])
    }

    func testPhotoThenAutomaticDraftShareOrdersButOnlyDraftOptsIn() async throws {
        let f = try fixture()
        let action = try await f.action()
        try await f.perform(action)
        let id = try f.ledger.durableFishSnapshot().selfPerson.id.uuidString
        let row = #""id":"\#(PhotoWire.textID)","source":"ledger","state":"ready","revision":1,"created":1800000000234"#
        f.wire.change {
            $0.inbox = #"{"tickets":[{\#(row)}]}"#
            $0.textDetail = #"""
            {\#(row),"kind":"add","targetId":"\#(PhotoWire.textID)","people":[{"id":"\#(id)","name":"测试甲","isSelf":true}],
             "before":{"sameIds":[]},"after":{"merchantName":"测试早餐","dateISO8601":"2026-12-28","currency":"USD","category":"dining",
             "items":[{"name":"测试早餐","quantity":1,"amountMinor":750,"taxMinor":0,"crvMinor":0,"isTaxable":false}],
             "taxMinor":0,"tipMinor":0,"discountMinor":0,"totalMinor":750,"unassignedAmountLines":[],
             "splitPlan":{"version":1,"payerPersonId":"\#(id)","items":[{"shares":[{"personId":"\#(id)","amountMinor":750}]}]}}}
            """#
        }
        try await f.perform(.automatic)
        let calls = f.wire.requests
        XCTAssertEqual(calls.compactMap { $0.value(forHTTPHeaderField: "X-Ledger-Order") }, ["1", "2"])
        let enabled = calls.filter { $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == "2" }
        XCTAssertEqual(enabled.compactMap { $0.url?.path },
                       ["/v1/inbox", "/v1/inbox", PhotoWire.textPath, PhotoWire.textPath + "/ack"])
        let body = try XCTUnwrap(calls.last?.httpBody)
        XCTAssertEqual(try JSONDecoder().decode(FishAck.self, from: body), FishAck(revision: 1, ledgerOrder: 2, result: .applied))
        let snapshot = try f.ledger.durableFishSnapshot()
        XCTAssertEqual(snapshot.receipts.map(\.rawTotalMinor), [1552, 750])
        XCTAssertNil(try f.head())
    }

    func testWireCountsProbesSeparatelyFromBusinessRequests() async throws {
        let wire = PhotoWire()
        let client = try wire.client()
        wire.change { $0.current = false }
        _ = try await client.pair("window")
        XCTAssertEqual(wire.allRequests.count, 1)
        XCTAssertTrue(wire.requests.isEmpty)
        wire.change { $0.current = true }
        _ = try await client.inbox()
        XCTAssertEqual(wire.allRequests.map { ($0.httpMethod ?? "?") + " " + ($0.url?.path ?? "?") },
                       ["GET /v1/pair/window", "GET /v1/pair/window", "GET /health", "GET /v1/inbox"])
        XCTAssertEqual(wire.paths, ["/v1/inbox"])
    }

    func testUnpairedPhoneCanStillEditWithoutARequest() async throws {
        let f = try fixture()
        f.paired = nil
        f.wire.change { $0.current = false }
        f.session.start(f.ledger)
        await f.record.collectDesktop(savedRevisions: [:], quietly: true)
        XCTAssertNil(f.record.desktopPhoto)
        XCTAssertNotNil(f.ledger.addPerson(name: "测试丙", themeColorHex: "#FF0000"))
        await f.session.automatic?.value
        XCTAssertEqual(try f.ledger.durableFishSnapshot().people.count, 2)
        XCTAssertEqual(f.wire.allRequests.count, 0)
    }
}
