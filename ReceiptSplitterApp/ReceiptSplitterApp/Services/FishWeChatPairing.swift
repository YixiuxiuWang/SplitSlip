import Combine
import CryptoKit
import Foundation

struct FishClaim: Codable {
    let origin: String
    let pin: String
    let claim: String
    let code: String
    var expires: Int64

    static func make(origin: String, pin: String) -> Self {
        let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        return Self(origin: origin, pin: pin, claim: hex(bytes),
                    code: String(format: "%03d%08d", Int.random(in: 100...999), Int.random(in: 0...99_999_999)), expires: 0)
    }
    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
    func proof(_ role: String) -> String {
        let digest = Self.hex(SHA256.hash(data: Data(claim.utf8)))
        let message = ["SplitSlip-v2", role, pin, digest].joined(separator: "|")
        return Self.hex(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(code.utf8))))
    }
    var shownCode: String { [String(code.prefix(3)), String(code.dropFirst(3).prefix(4)), String(code.suffix(4))].joined(separator: " ") }
}

/// The Wi-Fi announcement carries an address and a public certificate fingerprint. The
/// device secret stays on this phone until its owner gives it to the fish in WeChat.
@MainActor
final class FishWeChatPairing: NSObject, ObservableObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    @Published private(set) var shownCode: String?
    @Published private(set) var pairedEpoch = 0
    @Published private(set) var checkID = 0
    @Published private(set) var running = false
    var onExpiry: (@MainActor (String) -> Void)?
    private var requested = false
    private var resumeAfterCancellation = false
    private var verifiedID: String?
    private static let serviceType = "_splitslip._tcp."
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var endpoints: [String: String] = [:]

    struct State: Sendable {
        let current: @Sendable () throws -> FishPairing?
        let save: @MainActor (String) throws -> Void
        let loadPending: @MainActor () throws -> FishClaim?
        let savePending: @MainActor (FishClaim?) throws -> Void
        let now: @MainActor () -> Int64
    }
    private let state: State
    private let expectedPort: Int
    private let send: FishReceiptClient.Send?
    private let nextRound: (@MainActor (FishWeChatPairing) async -> [String: String]?)?

    override init() {
        expectedPort = FishPairing.port
        let temporary = KeychainAPIKeyStore(service: KeychainAPIKeyStore.trialService, account: "pending-wechat")
        state = State(current: { try FishPairing.current() }, save: { try FishPairing.store.saveAPIKey($0) },
                      loadPending: {
                          guard let text = try temporary.loadAPIKey(), let bytes = Data(base64Encoded: text) else { return nil }
                          return try? JSONDecoder().decode(FishClaim.self, from: bytes)
                      }, savePending: { claim in
                          let text = try claim.map { try JSONEncoder().encode($0).base64EncodedString() }
                          try temporary.saveAPIKey(text ?? "")
                      }, now: { Int64(Date().timeIntervalSince1970 * 1000) })
        send = nil
        nextRound = nil
        super.init()
    }

    init(state: State,
         nextRound: @escaping @MainActor (FishWeChatPairing) async -> [String: String]? = { _ in nil },
         expectedPort: Int = FishPairing.port,
         send: FishReceiptClient.Send? = nil) {
        self.expectedPort = expectedPort
        self.state = state
        self.send = send
        self.nextRound = nextRound
        super.init()
    }

    private func makeClient(_ pairing: FishPairing) -> FishReceiptClient {
        FishReceiptClient(pairing: pairing, readPairing: state.current, send: send)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service); service.delegate = self; service.resolve(withTimeout: 5)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender.type == Self.serviceType, sender.port == FishPairing.port,
              let data = sender.txtRecordData() else { return }
        let txt = NetService.dictionary(fromTXTRecord: data)
        guard let ip = txt["ip"].flatMap({ String(data: $0, encoding: .utf8) }),
              let pin = txt["pin"].flatMap({ String(data: $0, encoding: .utf8) }),
              let candidate = try? FishPairing("https://" + ip + ":" + String(sender.port) + "#" + pin + "." + String(repeating: "0", count: 64))
        else { return }
        endpoints[candidate.base.absoluteString] = pin
    }
    private func browse() {
        guard browser == nil else { return }
        let finder = NetServiceBrowser()
        browser = finder; finder.delegate = self
        finder.searchForServices(ofType: Self.serviceType, inDomain: "local.")
    }
    private func stopBrowsing() {
        browser?.stop(); browser = nil
        for service in services { service.stop() }
        services.removeAll(); endpoints.removeAll()
    }
    private func pending() throws -> FishClaim? {
        try state.loadPending()
    }

    private func anonymous(_ request: FishClaim) throws -> FishReceiptClient {
        makeClient(try FishPairing(request.origin + "#" + request.pin + "." + String(repeating: "0", count: 64), expectedPort: expectedPort))
    }

    private func selectClaim(_ candidates: [String: String]) async throws -> FishClaim? {
        if let claim = try pending() { return claim }
        shownCode = nil
        for (origin, pin) in candidates {
            try Task.checkCancellation()
            var request = FishClaim.make(origin: origin, pin: pin)
            let fields = ["tag": String(request.code.prefix(3)), "claim": request.claim]
            guard let reply = try? await anonymous(request).pair("register", fields),
                  let until = reply.expires, until > 0 else { continue }
            try Task.checkCancellation()
            guard try state.current() == nil, try pending() == nil else { return nil }
            request.expires = until
            try state.savePending(request)
            return request
        }
        return nil
    }

    private func enroll(_ request: FishClaim) async throws -> Bool {
        let client = try anonymous(request)
        shownCode = request.shownCode
        let grant: FishReceiptClient.PairReply
        do {
            let poll = try await client.pair("exchange", ["claim": request.claim])
            guard poll.state == "verify", poll.proof == request.proof("fish") else { return false }
            try Task.checkCancellation()
            guard try pending()?.claim == request.claim else { return false }
            grant = try await client.pair("exchange", ["claim": request.claim, "proof": request.proof("phone")])
        } catch FishReceiptClient.PairError.expired {
            try Task.checkCancellation()
            guard try state.current() == nil, try pending()?.claim == request.claim else { return false }
            try state.savePending(nil)
            shownCode = nil
            return false
        }
        guard grant.state == "paired", let token = grant.token else { throw FishReceiptError.invalidPairing }
        let credential = request.origin + "#" + request.pin + "." + token
        let granted = makeClient(try FishPairing(credential, expectedPort: expectedPort))
        try await granted.validateForActivation(replacing: nil)
        try Task.checkCancellation()
        guard try state.current() == nil, try pending()?.claim == request.claim else {
            throw FishReceiptError.invalidPairing
        }
        try state.save(credential)
        verifiedID = granted.pairingID
        try? state.savePending(nil)
        shownCode = nil; pairedEpoch += 1
        return true
    }

    private func reconnect(_ saved: FishPairing, _ candidates: [String: String]) async throws -> Bool {
        let original = saved.base.absoluteString
        let alternatives = candidates.compactMap { origin, pin in
            pin == saved.pin && origin != original ? origin : nil
        }
        for origin in [original] + alternatives {
            try Task.checkCancellation()
            let value = origin + "#" + saved.pin + "." + saved.token
            guard let target = try? FishPairing(value, expectedPort: expectedPort) else { continue }
            let client = makeClient(target)
            guard let result = try? await client.activation(replacing: saved) else { continue }
            try Task.checkCancellation()
            guard try state.current() == saved else { return false }
            if result == .expired {
                try state.save("")
                onExpiry?(makeClient(saved).pairingID)
                return false
            }
            if origin != original {
                try state.save(value)
                pairedEpoch += 1
            }
            verifiedID = client.pairingID
            return true
        }
        return false
    }

    // One round ends at the first registered claim, even if its exchange fails.
    func attempt(_ candidates: [String: String]) async throws -> Bool {
        try Task.checkCancellation()
        if let saved = try state.current() { return try await reconnect(saved, candidates) }
        guard let claim = try await selectClaim(candidates) else { return false }
        return try await enroll(claim)
    }

    // Wake the scene-owned task only when its previous run has ended.
    func requestCheck() {
        guard !running, !requested else { return }
        requested = true
        checkID &+= 1
    }

    func run() async -> String? {
        guard !Task.isCancelled else { return nil }
        guard !running else {
            // SwiftUI can start the next foreground task before the cancelled
            // transport returns. Let the old owner finish cleanup first.
            resumeAfterCancellation = true
            return nil
        }
        running = true
        requested = false
        verifiedID = nil
        defer {
            onExpiry = nil
            stopBrowsing()
            shownCode = nil
            running = false
            if resumeAfterCancellation && Task.isCancelled { requestCheck() }
            resumeAfterCancellation = false
        }
        while !Task.isCancelled {
            if (try? await attempt(endpoints)) == true {
                return Task.isCancelled ? nil : verifiedID
            }
            if Task.isCancelled { return nil }
            if let nextRound {
                // Injected peers never start Bonjour or use a wall-clock delay.
                guard let candidates = await nextRound(self) else { return nil }
                endpoints = candidates
            } else {
                browse()
                do { try await Task.sleep(for: .seconds(3)) } catch { return nil }
            }
        }
        return nil
    }
}
