import Foundation
import XCTest
@testable import ReceiptSplitterApp

// Only the synthetic transport is injected. No saved pairing, socket or TLS session.
private final class EnrollmentPeer: @unchecked Sendable {
    static let origin = "https://192.168.1.10:3093"
    static let pin = String(repeating: "b", count: 64)
    static let claim = String(repeating: "a", count: 64)
    static let token = String(repeating: "c", count: 64)

    // The caller inspects the window once. Each subsequent operation checks it again.
    private enum Step {
        case inspect, registerWindow, register, challengeWindow, challenge
        case grantWindow, grant, activationWindow, activate, done
    }
    private let lock = NSLock()
    private var step = Step.inspect
    private var refused = false
    private var history: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { history } }
    var activated: Bool { lock.withLock { step == .done } }
    var refusedOtherPeer: Bool { lock.withLock { refused } }

    func client(pin: String, token: String) throws -> FishReceiptClient {
        let pairing = try FishPairing(Self.origin + "#" + pin + "." + token)
        return FishReceiptClient(pairing: pairing, readPairing: { nil }, send: { request in
            try self.receive(request, pin: pin)
        })
    }

    func receive(_ request: URLRequest, pin: String) throws -> FishLedgerResponse {
        try lock.withLock {
            history.append(request)
            guard pin == Self.pin else {
                guard step == .done, !refused, request.httpMethod == "GET", request.httpBody == nil,
                      request.url?.absoluteString == Self.origin + "/v1/pair/window",
                      request.value(forHTTPHeaderField: "Authorization") == nil
                else { throw FishReceiptError.unavailable }
                refused = true
                throw FishReceiptError.unavailable
            }
            return try answer(request)
        }
    }

    private func answer(_ request: URLRequest) throws -> FishLedgerResponse {
        func reply(_ json: String) -> FishLedgerResponse {
            FishLedgerResponse(status: 200, data: Data(json.utf8))
        }
        guard let url = request.url, url.absoluteString == Self.origin + url.path else {
            throw FishReceiptError.unavailable
        }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        if url.path == "/health", request.httpMethod == "GET", step == .activate,
           auth == "Bearer " + Self.token, request.httpBody == nil {
            step = .done
            return reply(#"{"service":"splitslip","version":1,"capabilities":["ledger-order-v1","ledger-drafts-v1"]}"#)
        }
        guard auth == nil else { throw FishReceiptError.unavailable }
        if url.path == "/v1/pair/window", request.httpMethod == "GET", request.httpBody == nil {
            switch step {
            case .inspect: step = .registerWindow
            case .registerWindow: step = .register
            case .challengeWindow: step = .challenge
            case .grantWindow: step = .grant
            case .activationWindow: step = .activate
            default: throw FishReceiptError.unavailable
            }
            return reply(#"{"open":true}"#)
        }
        guard request.httpMethod == "POST", let body = request.httpBody else { throw FishReceiptError.unavailable }
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        // Same fixed example as RecordViewModelTests, independent of the client's proof computation.
        switch (step, url.path) {
        case (.register, "/v1/pair/register") where fields == ["tag": "314", "claim": Self.claim]:
            step = .challengeWindow
            return reply(#"{"expires":123}"#)
        case (.challenge, "/v1/pair/exchange") where fields == ["claim": Self.claim]:
            step = .grantWindow
            return reply(#"{"state":"verify","proof":"a5a19d9bb7e076f3493a7e6d293f0ab5b4011a6a74a34e42117d7f9e6ebe163c"}"#)
        case (.grant, "/v1/pair/exchange") where fields == [
            "claim": Self.claim, "proof": "d5d8dd0aa88438b2cba9225704e721abc161321c60ef221c51cd46aa09410e73"
        ]:
            step = .activationWindow
            return reply(#"{"state":"paired","token":"\#(Self.token)"}"#)
        default:
            throw FishReceiptError.unavailable
        }
    }
}

@MainActor
final class FishTrialEnrollmentTests: XCTestCase {
    private let first = EnrollmentPeer.origin
    private let second = "https://192.168.1.11:3093"
    private let pin = EnrollmentPeer.pin
    private let otherPin = String(repeating: "d", count: 64)
    private var now: Int64 = 100
    private var pending: FishClaim?
    private var savedWrites = 0

    private func state(_ peer: TrialWireStub) -> FishWeChatPairing.State {
        FishWeChatPairing.State(current: { peer.current }, save: { value in
            self.savedWrites += 1
            if value.isEmpty { peer.replace(nil) }
            else { peer.replace(try FishPairing(value)) }
        }, loadPending: { self.pending }, savePending: { self.pending = $0 }, now: { self.now })
    }

    private func flow(_ peer: TrialWireStub, send: FishReceiptClient.Send? = nil) -> FishWeChatPairing {
        if let send { return FishWeChatPairing(state: state(peer), send: send) }
        return FishWeChatPairing(state: state(peer), send: { try peer.reply(to: $0) })
    }

    private func response(_ status: Int, _ json: String = "{}") -> FishLedgerResponse {
        FishLedgerResponse(status: status, data: Data(json.utf8))
    }
    private var open: FishLedgerResponse { response(200, #"{"open":true}"#) }
    private var closed: FishLedgerResponse { response(200, #"{"open":false}"#) }
    private var waiting: FishLedgerResponse { response(200, #"{"state":"waiting"}"#) }
    private var registered: FishLedgerResponse { response(200, #"{"expires":200}"#) }
    private var ready: FishLedgerResponse {
        response(200, #"{"service":"splitslip","version":1,"capabilities":["ledger-order-v1","ledger-drafts-v1"]}"#)
    }

    func testForegroundCheckReentersOnceAndKeepsTheUnexpiredClaim() async throws {
        let original = try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token)
        let peer = TrialWireStub(original, [closed, ready, closed, response(401), closed, waiting])
        var claim = FishClaim.make(origin: first, pin: pin)
        claim.expires = now + 50
        pending = claim
        var rounds = 0
        let pairing = FishWeChatPairing(state: state(peer), nextRound: { active in
            rounds += 1
            XCTAssertTrue(active.running)
            active.requestCheck()
            XCTAssertEqual(active.checkID, 1)
            if rounds == 1 {
                let duplicate = await active.run()
                XCTAssertNil(duplicate)
                return [self.second: self.otherPin]
            }
            XCTAssertEqual(active.shownCode, claim.shownCode)
            return nil
        }, send: { try peer.reply(to: $0) })

        let initial = await pairing.run()
        XCTAssertEqual(initial, peer.client(original).pairingID)
        XCTAssertFalse(pairing.running)
        XCTAssertEqual(rounds, 0)
        pairing.requestCheck()
        pairing.requestCheck()
        XCTAssertEqual(pairing.checkID, 1)
        let result = await pairing.run()
        XCTAssertNil(result)
        XCTAssertEqual(rounds, 2)
        XCTAssertEqual(savedWrites, 1)
        XCTAssertNil(peer.current)
        XCTAssertEqual(pending?.claim, claim.claim)
        XCTAssertEqual(peer.history.compactMap { $0.url?.path }, [
            "/v1/pair/window", "/health", "/v1/pair/window", "/health",
            "/v1/pair/window", "/v1/pair/exchange"
        ])
        XCTAssertEqual(peer.history.last?.url?.absoluteString, first + "/v1/pair/exchange")
    }

    func testSessionSeesOnlyAuthenticatedPairingExpiry() async throws {
        let credential = try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token)
        let peer = TrialWireStub(credential, [closed, response(401)])
        let pairing = FishWeChatPairing(state: state(peer), nextRound: { _ in nil },
                                        send: { try peer.reply(to: $0) })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = FishManualSession(directory: directory) { peer.current.map { peer.client($0) } }
        let ledger = LedgerViewModel()
        session.prepare(ledger)
        XCTAssertTrue(session.paired)
        await session.runPairing(pairing)
        XCTAssertFalse(session.paired)
        XCTAssertEqual(session.waiting, .unpaired)
        XCTAssertEqual(session.issue, .pairing)
    }

    func testNewForegroundWaitsForCancelledOwnerToCleanUp() async throws {
        let original = try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token)
        let peer = TrialWireStub(original, [response(503), closed, ready])
        let pairing = FishWeChatPairing(state: state(peer), nextRound: { active in
            withUnsafeCurrentTask { $0?.cancel() }
            let overlap = await Task { @MainActor in await active.run() }.value
            XCTAssertNil(overlap)
            XCTAssertTrue(active.running)
            XCTAssertEqual(peer.history.count, 1)
            return nil
        }, send: { try peer.reply(to: $0) })
        let cancelled = await Task { @MainActor in await pairing.run() }.value
        XCTAssertNil(cancelled)
        XCTAssertFalse(pairing.running)
        XCTAssertEqual(pairing.checkID, 1)
        let verified = await pairing.run()
        XCTAssertEqual(verified, peer.client(original).pairingID)
        XCTAssertEqual(peer.history.compactMap { $0.url?.path }, [
            "/v1/pair/window", "/v1/pair/window", "/health"
        ])
        XCTAssertEqual(savedWrites, 0)
    }

    func testMovedHealthRejectionAllowsANewRegistrationOnlyNextRound() async throws {
        let original = try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token)
        let peer = TrialWireStub(original, [response(503), closed, response(401), open, registered, closed, waiting])
        let pairing = flow(peer)
        let finished = try await pairing.attempt([second: pin])
        XCTAssertFalse(finished)
        XCTAssertNil(peer.current)
        XCTAssertEqual(savedWrites, 1)
        XCTAssertEqual(peer.history.compactMap { $0.url?.absoluteString },
                       [first + "/v1/pair/window", second + "/v1/pair/window", second + "/health"])
        XCTAssertEqual(peer.history.last?.value(forHTTPHeaderField: "Authorization"), "Bearer " + EnrollmentPeer.token)
        XCTAssertNil(pairing.shownCode)
        _ = try await pairing.attempt([second: pin])
        XCTAssertNotNil(pairing.shownCode)
        XCTAssertEqual(pending?.origin, second)
        XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/register" }.count, 1)
        XCTAssertEqual(pairing.pairedEpoch, 0)
    }

    func testOnlyVerifiedHealthCanReplaceOrExpireTheSameSavedPairing() async throws {
        let original = try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token)
        let moved = try FishPairing(second + "#" + pin + "." + EnrollmentPeer.token)
        let peer = TrialWireStub(original, [response(503), closed, ready])
        let pairing = flow(peer)
        let finished = try await pairing.attempt([second: pin])
        XCTAssertTrue(finished)
        XCTAssertEqual(peer.current, moved)
        XCTAssertEqual(pairing.pairedEpoch, 1)
        let revoked = TrialWireStub(original, [closed, response(401)])
        _ = try await flow(revoked).attempt([second: pin])
        XCTAssertNil(revoked.current)
        XCTAssertEqual(revoked.history.count, 2)
        XCTAssertEqual(savedWrites, 2)
    }

    func testDifferentPeerStaleCancelledAndTransientRepliesKeepCurrentPairing() async throws {
        enum Failure: CaseIterable { case different, stale, cancelled, timeout, thrown, window, forbidden, unavailable, missing }
        let original = try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token)
        let replacement = try FishPairing(first + "#" + pin + "." + otherPin)
        for failure in Failure.allCases {
            var last = response(401)
            if failure == .forbidden { last = response(403) }
            if failure == .unavailable { last = response(503) }
            if failure == .missing { last = response(200, #"{"service":"splitslip","version":1,"capabilities":[]}"#) }
            let peer = TrialWireStub(original, [response(503), failure == .window ? response(401) : open, last])
            let pairing = flow(peer) { request in
                let reply = try peer.reply(to: request)
                if request.url?.path == "/health" {
                    switch failure {
                    case .stale: peer.replace(replacement)
                    case .cancelled: withUnsafeCurrentTask { $0?.cancel() }
                    case .timeout: throw URLError(.timedOut)
                    case .thrown: throw FishReceiptError.unauthorized
                    default: break
                    }
                }
                return reply
            }
            let candidates = [second: failure == .different ? otherPin : pin]
            let result = await Task { @MainActor in try? await pairing.attempt(candidates) }.value
            XCTAssertNotEqual(result, true)
            XCTAssertEqual(peer.current, failure == .stale ? replacement : original)
            XCTAssertEqual(savedWrites, 0)
            XCTAssertEqual(pairing.pairedEpoch, 0)
            XCTAssertEqual(peer.history.count, failure == .different ? 1 : (failure == .window ? 2 : 3))
            XCTAssertTrue(peer.history.allSatisfy { $0.httpBody == nil })
        }
    }

    func testPendingClaimSurvivesFastPhoneClockAndReopen() async throws {
        let peer = TrialWireStub(nil, [open, registered, closed, waiting, closed, waiting,
                                       closed, waiting])
        now = Int64.max
        let pairing = flow(peer)
        let candidates = [first: pin, second: otherPin]
        _ = try await pairing.attempt(candidates)
        let claim = try XCTUnwrap(pending)
        XCTAssertEqual(peer.history.count, 4)
        XCTAssertEqual(pairing.shownCode, claim.shownCode)
        now = 199
        _ = try await pairing.attempt(candidates)
        XCTAssertEqual(pending?.claim, claim.claim)
        XCTAssertEqual(pairing.shownCode, claim.shownCode)
        XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/register" }.count, 1)
        XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/exchange" }.count, 2)
        XCTAssertTrue(peer.history.allSatisfy { $0.url?.absoluteString.hasPrefix(claim.origin + "/") == true })
        now = Int64.max
        let next = candidates.filter { $0.key != claim.origin }
        let reopened = flow(peer)
        _ = try await reopened.attempt(next)
        XCTAssertEqual(pending?.origin, claim.origin)
        XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/register" }.count, 1)
        XCTAssertEqual(reopened.shownCode, claim.shownCode)
    }

    func testOnlyExplicitExchangeExpiryReleasesThePendingCode() async throws {
        let expired = response(404, #"{"error":"配对请求已过期"}"#)
        let peer = TrialWireStub(nil, [open, registered, closed, response(503), expired, closed,
                                       response(404, #"{"error":"接口不存在"}"#), closed, expired,
                                       open, registered, closed, waiting])
        let pairing = flow(peer)
        let candidates = [first: pin, second: otherPin]
        for expectedCount in [4, 5, 7] {
            do {
                _ = try await pairing.attempt(candidates)
                XCTFail("A failed probe or poll must stop this round")
            } catch FishReceiptError.unavailable { }
            XCTAssertEqual(peer.history.count, expectedCount)
            XCTAssertNotNil(pending)
            XCTAssertEqual(pairing.shownCode, pending?.shownCode)
            XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/register" }.count, 1)
        }
        _ = try await pairing.attempt(candidates)
        XCTAssertNil(pending)
        XCTAssertNil(pairing.shownCode)
        XCTAssertEqual(peer.history.count, 9)
        _ = try await pairing.attempt(candidates)
        XCTAssertNotNil(pairing.shownCode)
        XCTAssertEqual(peer.history.filter { $0.url?.path == "/v1/pair/register" }.count, 2)
        XCTAssertEqual(savedWrites, 0)
    }

    func testSavedClaimFinishesOnItsOwnPeerWhenOnlyAnotherAddressIsAdvertised() async throws {
        let claim = FishClaim(origin: first, pin: pin, claim: EnrollmentPeer.claim, code: "31400112233", expires: 200)
        pending = claim
        let proof = claim.proof("fish")
        let verify = response(200, #"{"state":"verify","proof":"\#(proof)"}"#)
        let grant = response(200, #"{"state":"paired","token":"\#(EnrollmentPeer.token)"}"#)
        let peer = TrialWireStub(nil, [closed, verify, closed, grant, closed, ready])
        let pairing = flow(peer)
        let finished = try await pairing.attempt([second: otherPin])
        XCTAssertTrue(finished)
        XCTAssertEqual(peer.current, try FishPairing(first + "#" + pin + "." + EnrollmentPeer.token))
        XCTAssertEqual(savedWrites, 1)
        XCTAssertNil(pending)
        XCTAssertNil(pairing.shownCode)
        XCTAssertEqual(pairing.pairedEpoch, 1)
        XCTAssertEqual(peer.history.compactMap { $0.url?.path }, [
            "/v1/pair/window", "/v1/pair/exchange", "/v1/pair/window", "/v1/pair/exchange", "/v1/pair/window", "/health"
        ])
        XCTAssertTrue(peer.history.allSatisfy { $0.url?.absoluteString.hasPrefix(first + "/") == true })
    }

    func testOfflineHostStartsBlankBeforeCreatingTheSampleApp() {
        #if LEDGER_TRIAL_OFFLINE
        XCTAssertTrue(BlankTrialHost.didLaunch)
        #endif
        @MainActor func launches(_ environment: [String: String]) -> [String] {
            var calls: [String] = []
            TrialAppEntry.launch(environment: environment, blank: { calls.append("blank") },
                                 sample: { calls.append("sample") })
            return calls
        }
        XCTAssertEqual(launches(["LEDGER_TRIAL_TEST_HOST": "1"]), ["blank"])
        for key in ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"] {
            XCTAssertEqual(launches([key: "synthetic"]), ["blank"], key)
        }
        XCTAssertEqual(launches([:]), ["sample"])
        XCTAssertEqual(launches(["LEDGER_TRIAL_TEST_HOST": "0"]), ["sample"])
    }

    func testEnrollmentPeerRequiresANewWindowAndTheExpectedMethod() throws {
        let peer = EnrollmentPeer()
        func expectRefusal(_ request: URLRequest) throws {
            do {
                _ = try peer.receive(request, pin: EnrollmentPeer.pin)
                XCTFail("The peer accepted a request out of sequence or with the wrong method.")
            } catch FishReceiptError.unavailable { }
        }
        let window = try XCTUnwrap(URL(string: EnrollmentPeer.origin + "/v1/pair/window"))
        var probe = URLRequest(url: window)
        probe.httpMethod = "POST"
        try expectRefusal(probe)
        probe.httpMethod = "GET"
        _ = try peer.receive(probe, pin: EnrollmentPeer.pin)
        let url = try XCTUnwrap(URL(string: EnrollmentPeer.origin + "/v1/pair/register"))
        var registration = URLRequest(url: url)
        registration.httpMethod = "POST"
        registration.httpBody = try JSONEncoder().encode(["tag": "314", "claim": EnrollmentPeer.claim])
        try expectRefusal(registration)
        _ = try peer.receive(probe, pin: EnrollmentPeer.pin)
        registration.httpMethod = "GET"
        try expectRefusal(registration)
        registration.httpMethod = "POST"
        _ = try peer.receive(registration, pin: EnrollmentPeer.pin)
        XCTAssertEqual(peer.requests.count, 6)
    }

    func testEnrollmentAndActivationWithAnInMemoryPeer() async throws {
        let peer = EnrollmentPeer()
        let claim = FishClaim(origin: EnrollmentPeer.origin, pin: EnrollmentPeer.pin,
                              claim: EnrollmentPeer.claim, code: "31400112233", expires: 0)
        let placeholder = String(repeating: "0", count: 64)
        let client = try peer.client(pin: EnrollmentPeer.pin, token: placeholder)
        let window = try await client.pair("window")
        XCTAssertEqual(window.open, true)
        let registration = try await client.pair("register", ["tag": "314", "claim": claim.claim])
        XCTAssertEqual(registration.expires, 123)
        let challenge = try await client.pair("exchange", ["claim": claim.claim])
        XCTAssertEqual(challenge.state, "verify")
        XCTAssertEqual(challenge.proof, claim.proof("fish"))
        let grant = try await client.pair("exchange", ["claim": claim.claim, "proof": claim.proof("phone")])
        XCTAssertEqual(grant.state, "paired")
        let token = try XCTUnwrap(grant.token)
        XCTAssertEqual(token, EnrollmentPeer.token)
        let authorized = try peer.client(pin: EnrollmentPeer.pin, token: token)
        try await authorized.validateForActivation(replacing: nil)
        XCTAssertTrue(peer.activated)

        let otherPeer = try peer.client(pin: placeholder, token: token)
        do {
            try await otherPeer.validateForActivation(replacing: nil)
            XCTFail("The simulated peer refused this connection.")
        } catch FishReceiptError.unavailable {
            XCTAssertTrue(peer.refusedOtherPeer)
        }
        let probe = "GET /v1/pair/window"
        XCTAssertEqual(peer.requests.map { ($0.httpMethod ?? "?") + " " + ($0.url?.path ?? "?") }, [
            probe, probe, "POST /v1/pair/register",
            probe, "POST /v1/pair/exchange",
            probe, "POST /v1/pair/exchange",
            probe, "GET /health",
            probe
        ])
    }
}
