import UIKit
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

@MainActor
final class TrialLANIntegrationTests: XCTestCase {
    func testWeChatEnrollmentOverThePinnedLocalTLSConnection() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let origin = env["FISH_TRIAL_TEST_ORIGIN"], let pin = env["FISH_TRIAL_TEST_PIN"] else {
            throw XCTSkip("The dedicated synthetic trial LAN peer is required for this simulator integration test.")
        }
        let claim = FishClaim(origin: origin, pin: pin, claim: String(repeating: "a", count: 64), code: "31400112233", expires: 0)
        let placeholder = String(repeating: "0", count: 64)
        let client = FishReceiptClient(pairing: try FishPairing(origin + "#" + pin + "." + placeholder),
                                       readPairing: { nil })
        let window = try await client.pair("window")
        XCTAssertEqual(window.open, true)
        XCTAssertEqual(window.trial, "ledger-trial-v1")
        _ = try await client.pair("register", ["tag":"314", "claim":claim.claim])
        let challenge = try await client.pair("exchange", ["claim":claim.claim])
        XCTAssertEqual(challenge.proof, claim.proof("fish"))
        let grant = try await client.pair("exchange", ["claim":claim.claim, "proof":claim.proof("phone")])
        let token = try XCTUnwrap(grant.token)
        let authorized = FishReceiptClient(pairing: try FishPairing(origin + "#" + pin + "." + token),
                                           readPairing: { nil })
        try await authorized.validateForActivation(replacing: nil)
        let wrongPin = pin == placeholder ? String(repeating: "1", count: 64) : placeholder
        let other = try FishPairing(origin + "#" + wrongPin + "." + token)
        let wrong = FishReceiptClient(pairing: other, readPairing: { nil })
        // PinnedReceiptServer cancels the challenge on the first, anonymous request.
        // A later health failure or an unavailable peer cannot establish that refusal.
        do {
            try await wrong.validateForActivation(replacing: nil)
            XCTFail("The synthetic peer should have been refused at the window request.")
        } catch let error as URLError where error.code == .userCancelledAuthentication || error.code == .cancelled {
            try Task.checkCancellation()
            XCTAssertEqual(error.failingURL, other.base.appendingPathComponent("v1/pair/window"))
        }
    }
}
