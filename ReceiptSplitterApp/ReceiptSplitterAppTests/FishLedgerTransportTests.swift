import Foundation
import ReceiptSplitterCore
import XCTest
@testable import ReceiptSplitterApp

// This adapter holds only invented credentials and replies. No URLSession or Keychain.
final class TrialWireStub: @unchecked Sendable {
    private let lock = NSLock()
    private var active: FishPairing?
    private var requests: [URLRequest] = []
    private var responses: [FishLedgerResponse]
    private let unpairAfter: Int?

    init(_ active: FishPairing?, _ responses: [FishLedgerResponse], unpairAfter: Int? = nil) {
        self.active = active
        self.responses = responses
        self.unpairAfter = unpairAfter
    }

    var history: [URLRequest] { lock.withLock { requests } }
    var current: FishPairing? { lock.withLock { active } }
    func replace(_ pairing: FishPairing?) { lock.withLock { active = pairing } }

    func client(_ pairing: FishPairing) -> FishReceiptClient {
        FishReceiptClient(pairing: pairing, readPairing: { self.lock.withLock { self.active } },
                          send: { request in try self.reply(to: request) })
    }

    func reply(to request: URLRequest) throws -> FishLedgerResponse {
        try lock.withLock {
            requests.append(request)
            if requests.count == unpairAfter { active = nil }
            guard !responses.isEmpty else { throw FishReceiptError.unavailable }
            return responses.removeFirst()
        }
    }
}

@MainActor
final class FishLedgerTransportTests: XCTestCase {
    private let pin = String(repeating: "a", count: 64)
    private let token = String(repeating: "b", count: 64)
    private let id = UUID()
    private let capabilities = ["ledger-order-v1", "ledger-drafts-v1"]

    private func pairing(_ host: String = "192.168.1.7", secret: String? = nil) throws -> FishPairing {
        try FishPairing("https://\(host):3093#\(pin).\(secret ?? token)")
    }

    private func reply(_ json: String, status: Int = 200) -> FishLedgerResponse {
        FishLedgerResponse(status: status, data: Data(json.utf8))
    }

    private var window: FishLedgerResponse { reply(#"{"open":false}"#) }
    private var health: FishLedgerResponse {
        reply(#"{"service":"splitslip","version":1,"capabilities":["ledger-order-v1","ledger-drafts-v1"]}"#)
    }

    private func reject(_ operation: @MainActor () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Unexpectedly accepted operation", file: file, line: line)
        } catch { }
    }

    func testPairingIDFollowsTheCredentialAcrossIPChanges() throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [])
        let client: any FishLedgerTransport = stub.client(active)
        XCTAssertTrue(client.isCurrent())
        XCTAssertEqual(client.pairingID.count, 64)
        XCTAssertNotEqual(client.pairingID, token)
        let moved = stub.client(try pairing("192.168.1.8"))
        XCTAssertEqual(client.pairingID, moved.pairingID)
        XCTAssertFalse(moved.isCurrent())
        let next = stub.client(try pairing(secret: String(repeating: "c", count: 64)))
        XCTAssertNotEqual(client.pairingID, next.pairingID)
        XCTAssertFalse(next.isCurrent())
    }

    func testDefaultAPIKeyStoreIsDisabled() throws {
        let disabled = KeychainAPIKeyStore()
        XCTAssertNil(try disabled.loadAPIKey())
        XCTAssertThrowsError(try disabled.saveAPIKey("synthetic"))
    }

    func testOldWindowReceivesNeitherRegistrationNorResumedExchange() async throws {
        let candidate = try pairing()
        for step in ["register", "exchange"] {
            for old in [#"{"legacy":true}"#, #"{"open":"yes"}"#] {
                let stub = TrialWireStub(nil, [reply(old)])
                let client = stub.client(candidate)
                await reject { _ = try await client.pair(step, ["claim": "synthetic"]) }
                XCTAssertEqual(stub.history.map { $0.url?.path }, ["/v1/pair/window"])
                XCTAssertNil(stub.history.first?.httpBody)
                XCTAssertNil(stub.history.first?.value(forHTTPHeaderField: "Authorization"))
            }
        }
    }

    func testRegistrationRequiresOpenWindowAndExchangeChecksAgain() async throws {
        let candidate = try pairing()
        let open = reply(#"{"open":true}"#)
        let stub = TrialWireStub(nil, [window, open, reply(#"{"expires":123}"#), reply(#"{"legacy":true}"#)])
        let client = stub.client(candidate)
        let fields = ["tag": "314", "claim": String(repeating: "a", count: 64)]
        await reject { _ = try await client.pair("register", fields) }
        let registered = try await client.pair("register", fields)
        XCTAssertEqual(registered.expires, 123)
        await reject { _ = try await client.pair("exchange", ["claim": "synthetic"]) }
        XCTAssertEqual(stub.history.map { $0.url?.path },
                       ["/v1/pair/window", "/v1/pair/window", "/v1/pair/register", "/v1/pair/window"])
        XCTAssertTrue(stub.history.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testNoBearerOrBodyGoesToLegacyServiceEvenWithSavedPairing() async throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [reply(#"{"legacy":false}"#)])
        await reject {
            _ = try await stub.client(active).ledgerRequest("/v1/ledger", body: Data("{}".utf8), order: 1, drafts: false)
        }
        XCTAssertEqual(stub.history.map { $0.url?.path }, ["/v1/pair/window"])
        XCTAssertNil(stub.history.first?.httpBody)
        XCTAssertNil(stub.history.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testActivationNeedsCorrectHealthAndAllCapabilities() async throws {
        let candidate = try pairing()
        var invalid = [reply(#"{"service":"other","version":1,"capabilities":["ledger-order-v1","ledger-drafts-v1"]}"#),
                       reply(#"{"service":"splitslip","version":2,"capabilities":["ledger-order-v1","ledger-drafts-v1"]}"#)]
        for missing in capabilities {
            let caps = capabilities.filter { $0 != missing }
            let json: [String: Any] = ["service": "splitslip", "version": 1, "capabilities": caps]
            invalid.append(FishLedgerResponse(status: 200, data: try JSONSerialization.data(withJSONObject: json)))
        }
        for response in invalid {
            let pending = TrialWireStub(nil, [window, response])
            await reject { try await pending.client(candidate).validateForActivation(replacing: nil) }
            let saved = TrialWireStub(candidate, [window, response])
            await reject {
                _ = try await saved.client(candidate).ledgerRequest("/v1/ledger", body: Data("{}".utf8), order: 1, drafts: false)
            }
            XCTAssertEqual(saved.history.map { $0.url?.path }, ["/v1/pair/window", "/health"])
            XCTAssertEqual(saved.history.last?.value(forHTTPHeaderField: "Authorization"), "Bearer " + token)
            XCTAssertNil(saved.history.last?.httpBody)
        }
        let accepted = TrialWireStub(nil, [window, health])
        try await accepted.client(candidate).validateForActivation(replacing: nil)
        XCTAssertFalse(accepted.client(candidate).isCurrent())
    }

    func testLedgerSendsOriginalBytesAndReturns202AndErrorsWithoutRetry() async throws {
        let active = try pairing()
        let pending = reply(#"{"current":false,"reason":"confirmation"}"#, status: 202)
        let conflict = reply(#"{"error":"conflict"}"#, status: 409)
        let stub = TrialWireStub(active, [window, health, pending, window, health, conflict])
        let client: any FishLedgerTransport = stub.client(active)
        let bytes = Data(#"{ "version": 1, "snapshot": {} }"#.utf8)
        for expected in [pending, conflict] {
            let response = try await client.ledgerRequest("/v1/ledger", body: bytes, order: 7, drafts: false)
            XCTAssertEqual(response.status, expected.status)
            XCTAssertEqual(response.data, expected.data)
        }
        XCTAssertEqual(stub.history.compactMap { $0.url?.path }, Array(repeating: ["/v1/pair/window", "/health", "/v1/ledger"], count: 2).flatMap { $0 })
        for request in stub.history {
            XCTAssertEqual(request.url?.host, "192.168.1.7")
            XCTAssertEqual(request.url?.port, 3093)
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertNil(request.url?.fragment)
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Ledger-Drafts"))
            if request.url?.path == "/v1/ledger" {
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.httpBody, bytes)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ledger-Order"), "7")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + token)
            } else {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(request.httpBody)
                XCTAssertNil(request.value(forHTTPHeaderField: "X-Ledger-Order"))
            }
        }
    }

    func testDraftGETAndAckOptInOnlyOnBusinessRequest() async throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [window, health, reply(#"{"tickets":[]}"#),
                                          window, health, reply(#"{"state":"acked"}"#)])
        let client = stub.client(active)
        _ = try await client.ledgerRequest("/v1/inbox", body: nil, order: nil, drafts: true)
        let body = Data(#"{"revision":2,"ledgerOrder":3,"result":"applied"}"#.utf8)
        _ = try await client.ledgerRequest("/v1/receipts/\(id.uuidString.lowercased())/ack", body: body, order: nil, drafts: true)
        let drafts = stub.history.filter { $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == "2" }
        XCTAssertEqual(drafts.map(\.httpMethod), ["GET", "POST"])
        XCTAssertNil(drafts.first?.httpBody)
        XCTAssertNil(drafts.first?.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertEqual(drafts.last?.httpBody, body)
        XCTAssertNil(drafts.last?.value(forHTTPHeaderField: "X-Ledger-Order"))
    }

    func testReviewOnlyOnLedgerAndNoDeclineOrDraftHeaderOnLedger() async throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [window, health, reply("{}")])
        let client = stub.client(active)
        let data = Data("{}".utf8)
        _ = try await client.ledgerRequest("/v1/ledger", body: data, order: 8, drafts: false, review: true)
        XCTAssertEqual(stub.history.compactMap { $0.value(forHTTPHeaderField: "X-Ledger-Review") }, ["1"])
        XCTAssertNil(stub.history.last?.value(forHTTPHeaderField: "X-Ledger-Drafts"))
        await reject { _ = try await client.ledgerRequest("/v1/ledger", body: data, order: 1, drafts: true) }
        await reject { _ = try await client.ledgerRequest("/v1/inbox", body: nil, order: nil, drafts: true, review: true) }
        for (path, body) in [("decline", #"{"revision":1}"#), ("ack", #"{"revision":1,"ledgerOrder":3}"#),
                             ("ack", #"{"revision":1,"ledgerOrder":3,"result":"unknown"}"#)] {
            await reject {
                _ = try await client.ledgerRequest("/v1/receipts/\(id.uuidString)/\(path)",
                    body: Data(body.utf8), order: nil, drafts: true)
            }
        }
        XCTAssertEqual(stub.history.count, 3)
    }

    func testPairingChangeAtEachRoundTripRejectsOldResponse() async throws {
        let active = try pairing()
        let replaced = TrialWireStub(try pairing(secret: String(repeating: "d", count: 64)), [])
        await reject { try await replaced.client(active).available() }
        XCTAssertTrue(replaced.history.isEmpty)
        for step in 1...3 {
            let stub = TrialWireStub(active, [window, health, reply(#"{"tickets":[]}"#)], unpairAfter: step)
            let client = stub.client(active)
            await reject { _ = try await client.ledgerRequest("/v1/inbox", body: nil, order: nil, drafts: true) }
            XCTAssertEqual(stub.history.count, step)
            XCTAssertFalse(client.isCurrent())
        }
    }

    func testPhotoInboxAndDetailCannotAcceptTextDrafts() async throws {
        let active = try pairing()
        let text = #"{"id":"\#(id.uuidString)","source":"ledger","state":"ready","revision":1}"#
        let photo = #"{"id":"\#(UUID().uuidString)","source":"wechat","state":"ready","revision":1}"#
        let mixed = reply(#"{"tickets":[\#(text),\#(photo)]}"#)
        let stub = TrialWireStub(active, [window, health, mixed, window, health, reply(text), window, health, mixed])
        let client = stub.client(active)
        let inbox = try await client.inbox()
        XCTAssertEqual(inbox.map(\.source), ["wechat"])
        await reject { _ = try await client.ticket(self.id) }
        await reject { _ = try await client.ledgerRequest("/v1/inbox", body: nil, order: nil, drafts: false) }
        XCTAssertTrue(stub.history.allSatisfy { $0.value(forHTTPHeaderField: "X-Ledger-Drafts") == nil })
    }

    func testZeroRevisionStopsBeforeAnyProbe() async throws {
        let active = try pairing()
        for (action, json, drafts) in [
            ("ack", #"{"revision":0,"ledgerOrder":1}"#, false),
            ("ack", #"{"revision":0,"ledgerOrder":1}"#, true),
            ("decline", #"{"revision":0}"#, true)
        ] {
            let stub = TrialWireStub(active, [window, health, reply("{}")])
            do {
                _ = try await stub.client(active).ledgerRequest("/v1/receipts/\(id.uuidString)/\(action)",
                    body: Data(json.utf8), order: nil, drafts: drafts)
                XCTFail("Zero is not a queued revision")
            } catch FishReceiptError.invalidDraft { }
            XCTAssertTrue(stub.history.isEmpty)
        }
    }

    func testOnlyOrderedPhotoAcknowledgementCanLeavePhone() async throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [window, health, reply(#"{"state":"saved"}"#)])
        let client = stub.client(active)
        let photo = FishTicket(id: id, source: "iphone", state: "ready", revision: 2, receipt: nil)
        let path = "/v1/receipts/\(id.uuidString.lowercased())/ack"
        await reject { try await client.acknowledge(photo) }
        for invalid in [#"{"revision":2}"#, #"{"revision":2,"ledgerOrder":0}"#, #"{"revision":2,"ledgerOrder":9007199254740992}"#] {
            await reject { _ = try await client.ledgerRequest(path, body: Data(invalid.utf8), order: nil, drafts: false) }
        }
        XCTAssertTrue(stub.history.isEmpty)
        let body = Data(#"{"revision":2,"ledgerOrder":7}"#.utf8)
        let result = try await client.ledgerRequest(path, body: body, order: nil, drafts: false)
        XCTAssertEqual(result.status, 200)
        XCTAssertEqual(stub.history.last?.httpBody, body)
        XCTAssertNil(stub.history.last?.value(forHTTPHeaderField: "X-Ledger-Drafts"))
        XCTAssertNil(stub.history.last?.value(forHTTPHeaderField: "X-Ledger-Order"))
    }

    func testUnorderedBooksAndUnrelatedPathsStopLocally() async throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [])
        let client = stub.client(active)
        let bytes = Data("{}".utf8)
        for order: Int? in [nil, 0, -1, 9_007_199_254_740_992] {
            await reject { _ = try await client.ledgerRequest("/v1/ledger", body: bytes, order: order, drafts: false) }
        }
        for path in ["v1/inbox", "/health", "/v1/pair/register", "/v1/receipts", "/v1/ledger/other"] {
            await reject { _ = try await client.ledgerRequest(path, body: nil, order: nil, drafts: false) }
        }
        XCTAssertTrue(stub.history.isEmpty)
    }

    func testClosedWindowStillAllowsPendingTrialExchangeWithoutBearer() async throws {
        let candidate = try pairing()
        let stub = TrialWireStub(nil, [window, reply(#"{"state":"waiting"}"#)])
        let fields = ["claim": String(repeating: "c", count: 64)]
        let poll = try await stub.client(candidate).pair("exchange", fields)
        XCTAssertEqual(poll.state, "waiting")
        XCTAssertEqual(stub.history.map { $0.url?.path }, ["/v1/pair/window", "/v1/pair/exchange"])
        XCTAssertNil(stub.history.last?.value(forHTTPHeaderField: "Authorization"))
        let bytes = try XCTUnwrap(stub.history.last?.httpBody)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: bytes), fields)
    }

    func testRelocationChecksTrialBeforeBearerAndRequiresOldPairingToStayCurrent() async throws {
        let previous = try pairing()
        let moved = try pairing("192.168.1.8")
        let old = TrialWireStub(previous, [reply(#"{"legacy":false}"#)])
        await reject { try await old.client(moved).validateForActivation(replacing: previous) }
        XCTAssertEqual(old.history.count, 1)
        XCTAssertNil(old.history.first?.value(forHTTPHeaderField: "Authorization"))
        let changed = TrialWireStub(previous, [window, health], unpairAfter: 2)
        await reject { try await changed.client(moved).validateForActivation(replacing: previous) }
        XCTAssertEqual(changed.history.count, 2)
        let approved = TrialWireStub(previous, [window, health])
        try await approved.client(moved).validateForActivation(replacing: previous)
        XCTAssertFalse(approved.client(moved).isCurrent())
    }

    func testHTTPFailuresKeepTheirStatusAndBodyAtEachStage() async throws {
        let active = try pairing()
        let paths = ["/v1/pair/window", "/health", "/v1/ledger"]
        let stages: [FishLedgerResponse.Stage] = [.window, .health, .business]
        for status in [400, 401, 403, 404, 406, 409, 413, 415, 422, 503] {
            let failure = reply(#"{"error":"synthetic"}"#, status: status)
            for stage in paths.indices {
                let stub = TrialWireStub(active, Array([window, health].prefix(stage)) + [failure])
                let client = stub.client(active)
                let result = try await client.ledgerRequest("/v1/ledger", body: Data("{}".utf8), order: 1, drafts: false)
                XCTAssertEqual(result.status, status)
                XCTAssertEqual(result.data, failure.data)
                XCTAssertEqual(result.stage, stages[stage])
                XCTAssertEqual(stub.history.compactMap { $0.url?.path }, Array(paths.prefix(stage + 1)))
                XCTAssertNil(stub.history.first?.value(forHTTPHeaderField: "Authorization"))
                for probe in stub.history.prefix(2) {
                    XCTAssertEqual(probe.httpMethod, "GET")
                    XCTAssertNil(probe.httpBody)
                    XCTAssertNil(probe.value(forHTTPHeaderField: "X-Ledger-Order"))
                    XCTAssertNil(probe.value(forHTTPHeaderField: "X-Ledger-Drafts"))
                }
                XCTAssertTrue(client.isCurrent())
            }
        }
    }

    func testProbeCannotSupplyAConfirmationOrRejectAnIdentityAnonymously() async throws {
        let active = try pairing()
        let hold = reply(#"{"current":false,"reason":"confirmation"}"#, status: 202)
        for replies in [[hold], [window, hold]] {
            let stub = TrialWireStub(active, replies)
            await reject {
                _ = try await stub.client(active).ledgerRequest("/v1/ledger", body: Data("{}".utf8), order: 1, drafts: false)
            }
            XCTAssertEqual(stub.history.count, replies.count)
            XCTAssertTrue(stub.history.allSatisfy { $0.httpBody == nil })
        }
        let anonymous = TrialWireStub(active, [reply("{}", status: 401)])
        do {
            try await anonymous.client(active).available()
            XCTFail("An anonymous error did not validate the peer")
        } catch FishReceiptError.unavailable { }
        XCTAssertEqual(anonymous.history.count, 1)
        let expired = TrialWireStub(active, [window, reply("{}", status: 401)])
        do {
            try await expired.client(active).available()
            XCTFail("An authenticated rejection must reach the caller")
        } catch FishReceiptError.unauthorized { }
        XCTAssertEqual(expired.history.count, 2)
    }

    func testPhotoInboxDoesNotTreatAnAnonymous401AsCredentialRejection() async throws {
        let active = try pairing()
        let stub = TrialWireStub(active, [reply("{}", status: 401)])
        do {
            _ = try await stub.client(active).inbox()
            XCTFail("The anonymous window failed")
        } catch FishReceiptError.unavailable { }
        XCTAssertEqual(stub.history.compactMap { $0.url?.path }, ["/v1/pair/window"])
        XCTAssertTrue(stub.client(active).isCurrent())
    }

    func testHealthErrorStopsUploadAndPreservesStatusForCaller() async throws {
        let active = try pairing()
        for status in [401, 403, 503] {
            let failure = reply(#"{"error":"unavailable"}"#, status: status)
            let stub = TrialWireStub(active, [window, failure])
            let result = try await stub.client(active).ledgerRequest("/v1/ledger", body: Data("{}".utf8), order: 1, drafts: false)
            XCTAssertEqual(result.status, status)
            XCTAssertEqual(result.data, failure.data)
            XCTAssertEqual(stub.history.map { $0.url?.path }, ["/v1/pair/window", "/health"])
        }
    }

    func testPhotoSubmitUsesTrialGateAndRejectsATextReply() async throws {
        let active = try pairing()
        let currency = try XCTUnwrap(Currency(rawValue: "USD"))
        let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
        let text = #"{"id":"\#(id.uuidString)","source":"ledger","state":"ready","revision":1}"#
        let stub = TrialWireStub(active, [window, health, reply(text, status: 202)])
        await reject { _ = try await stub.client(active).submit(photo: bytes, currency: currency, id: self.id) }
        XCTAssertEqual(stub.history.map { $0.url?.path }, ["/v1/pair/window", "/health", "/v1/receipts"])
        let upload = try XCTUnwrap(stub.history.last)
        XCTAssertEqual(upload.httpBody, bytes)
        XCTAssertNil(upload.value(forHTTPHeaderField: "X-Ledger-Drafts"))
        XCTAssertEqual(upload.value(forHTTPHeaderField: "X-Currency"), "USD")
        XCTAssertEqual(upload.value(forHTTPHeaderField: "X-Request-Id"), id.uuidString)
        XCTAssertEqual(upload.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
    }
}
