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
    private let temporary = KeychainAPIKeyStore(service: "SplitSlip.Fish", account: "pending-wechat")
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var endpoints: [String: String] = [:]

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service); service.delegate = self; service.resolve(withTimeout: 5)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let data = sender.txtRecordData() else { return }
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
        finder.searchForServices(ofType: "_splitslip._tcp.", inDomain: "local.")
    }
    private func stopBrowsing() {
        browser?.stop(); browser = nil
        for service in services { service.stop() }
        services.removeAll(); endpoints.removeAll()
    }
    private func pending() -> FishClaim? {
        guard let text = try? temporary.loadAPIKey(), let bytes = Data(base64Encoded: text),
              let saved = try? JSONDecoder().decode(FishClaim.self, from: bytes),
              saved.expires > Int64(Date().timeIntervalSince1970 * 1000) else { return nil }
        return saved
    }
    private func enroll(_ origin: String, pin: String) async throws {
        let candidate = try FishPairing(origin + "#" + pin + "." + String(repeating: "0", count: 64))
        let client = FishReceiptClient(pairing: candidate)
        var request: FishClaim
        if let saved = pending(), saved.origin == origin, saved.pin == pin {
            request = saved
        } else {
            guard try await client.pair("window").open == true else { return }
            request = .make(origin: origin, pin: pin)
            let reply = try await client.pair("register", ["tag": String(request.code.prefix(3)), "claim": request.claim])
            guard let until = reply.expires else { throw FishReceiptError.invalidPairing }
            request.expires = until
            try Task.checkCancellation()
            try temporary.saveAPIKey(try JSONEncoder().encode(request).base64EncodedString())
        }
        shownCode = request.shownCode
        let poll = try await client.pair("exchange", ["claim": request.claim])
        guard poll.state == "verify", poll.proof == request.proof("fish") else { return }
        let grant = try await client.pair("exchange", ["claim": request.claim, "proof": request.proof("phone")])
        guard grant.state == "paired", let token = grant.token else { throw FishReceiptError.invalidPairing }
        let credential = origin + "#" + pin + "." + token
        _ = try FishPairing(credential)
        try Task.checkCancellation()
        try FishPairing.store.saveAPIKey(credential)
        try? temporary.saveAPIKey("")
        shownCode = nil; pairedEpoch += 1
    }
    private func existing() -> FishPairing? {
        guard let value = try? FishPairing.store.loadAPIKey() else { return nil }
        return try? FishPairing(value)
    }
    func run() async {
        defer { stopBrowsing(); shownCode = nil }
        while !Task.isCancelled {
            var saved = existing()
            if let current = saved {
                do { try await FishReceiptClient(pairing: current).available(); return }
                catch FishReceiptError.unauthorized { try? FishPairing.store.saveAPIKey(""); saved = nil }
                catch { }
            }
            if Task.isCancelled { return }
            browse()
            var available = endpoints
            if let claim = pending() { available[claim.origin] = claim.pin } else { shownCode = nil }
            for (origin, pin) in available {
                if Task.isCancelled { return }
                do {
                    if let saved {
                        guard saved.pin == pin, saved.base.absoluteString != origin else { continue }
                        let value = origin + "#" + pin + "." + saved.token
                        try await FishReceiptClient(pairing: try FishPairing(value)).available()
                        try Task.checkCancellation()
                        try FishPairing.store.saveAPIKey(value); pairedEpoch += 1; return
                    }
                    try await enroll(origin, pin: pin)
                    if existing() != nil { return }
                } catch { }
            }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
    }
}
