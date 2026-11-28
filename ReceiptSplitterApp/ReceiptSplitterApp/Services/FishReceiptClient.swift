import CryptoKit
import Foundation
import ReceiptSplitterCore
import Security

enum FishReceiptError: Error {
    case invalidPairing, unavailable, invalidDraft, unauthorized
}

struct FishPairing {
    let base: URL
    let pin: String
    let token: String

    init(_ value: String) throws {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, let port = parts.port, (1...65535).contains(port),
              parts.user == nil, parts.password == nil, parts.query == nil, ["", "/"].contains(parts.path),
              let fragment = parts.fragment else { throw FishReceiptError.invalidPairing }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        let ip = octets.compactMap { UInt8($0) }
        guard ip.count == 4, ip.map(String.init).joined(separator: ".") == host,
              ip[0] == 10 || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 172 && (16...31).contains(ip[1]))
        else { throw FishReceiptError.invalidPairing }
        let keys = fragment.split(separator: ".", omittingEmptySubsequences: false)
        guard keys.count == 2, keys.allSatisfy({ $0.count == 64 && $0.allSatisfy { "0123456789abcdef".contains($0) } })
        else { throw FishReceiptError.invalidPairing }
        self.pin = String(keys[0]); self.token = String(keys[1])
        parts.fragment = nil
        guard let url = parts.url else { throw FishReceiptError.invalidPairing }
        self.base = url
    }

    static var store: KeychainAPIKeyStore { KeychainAPIKeyStore(service: "SplitSlip.Fish", account: "lan") }
}

struct FishTicket: Decodable, Sendable {
    let id: UUID
    let source: String
    let state: String
    let revision: Int
    let receipt: ParsedReceipt?
}

protocol FishReceiptComputing: Sendable {
    func available() async throws
    func submit(photo: Data, currency: Currency, id: UUID) async throws -> FishTicket
    func ticket(_ id: UUID) async throws -> FishTicket
    func inbox() async throws -> [FishTicket]
    func acknowledge(_ ticket: FishTicket) async throws
}

private final class PinnedReceiptServer: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let host: String, port: Int, pin: String
    init(_ pairing: FishPairing) {
        host = pairing.base.host ?? ""; port = pairing.base.port ?? 443; pin = pairing.pin
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == host,
              space.port == port, let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first
        else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        let actual = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        guard actual == pin else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class FishReceiptClient: FishReceiptComputing, @unchecked Sendable {
    private let pairing: FishPairing
    private let session: URLSession
    init(pairing: FishPairing) {
        self.pairing = pairing
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false; config.allowsCellularAccess = false
        config.urlCache = nil; config.httpCookieStorage = nil
        session = URLSession(configuration: config, delegate: PinnedReceiptServer(pairing), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    static func configured() -> FishReceiptClient? {
        guard let value = try? FishPairing.store.loadAPIKey(), let pairing = try? FishPairing(value) else { return nil }
        return FishReceiptClient(pairing: pairing)
    }
    private func request(_ path: String, body: Data? = nil, type: String? = nil,
                         headers: [String: String] = [:], timeout: TimeInterval = 6, authenticated: Bool = true) async throws -> Data {
        var req = URLRequest(url: pairing.base.appendingPathComponent(path), timeoutInterval: timeout)
        req.httpMethod = body == nil ? "GET" : "POST"; req.httpBody = body
        if authenticated { req.setValue("Bearer " + pairing.token, forHTTPHeaderField: "Authorization") }
        if let type { req.setValue(type, forHTTPHeaderField: "Content-Type") }
        for (key, value) in headers { req.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw FishReceiptError.unavailable }
        if http.statusCode == 401 { throw FishReceiptError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw FishReceiptError.unavailable }
        return data
    }
    struct PairReply: Decodable { let open: Bool?; let expires: Int64?; let state: String?; let proof: String?; let token: String? }
    func pair(_ step: String, _ fields: [String: String]? = nil) async throws -> PairReply {
        let data = try await request("v1/pair/" + step, body: try fields.map { try JSONEncoder().encode($0) },
                                     type: "application/json", timeout: 4, authenticated: false)
        return try JSONDecoder().decode(PairReply.self, from: data)
    }
    func available() async throws {
        struct Health: Decodable { let service: String; let version: Int }
        let reply = try JSONDecoder().decode(Health.self, from: await request("health", timeout: 3))
        guard reply.service == "splitslip", reply.version == 1 else { throw FishReceiptError.unavailable }
    }
    func submit(photo: Data, currency: Currency, id: UUID) async throws -> FishTicket {
        let data = try await request("v1/receipts", body: photo, type: "image/jpeg",
            headers: ["X-Request-Id": id.uuidString, "X-Currency": currency.rawValue], timeout: 22)
        let ticket = try JSONDecoder().decode(FishTicket.self, from: data)
        guard ticket.id == id else { throw FishReceiptError.invalidDraft }
        return ticket
    }
    func ticket(_ id: UUID) async throws -> FishTicket {
        let data = try await request("v1/receipts/" + id.uuidString.lowercased())
        let t = try JSONDecoder().decode(FishTicket.self, from: data)
        guard t.id == id else { throw FishReceiptError.invalidDraft }
        return t
    }
    func inbox() async throws -> [FishTicket] {
        struct Inbox: Decodable { let tickets: [FishTicket] }
        return try JSONDecoder().decode(Inbox.self, from: await request("v1/inbox")).tickets
    }
    func acknowledge(_ ticket: FishTicket) async throws {
        let body = try JSONEncoder().encode(["revision": ticket.revision])
        _ = try await request("v1/receipts/" + ticket.id.uuidString.lowercased() + "/ack", body: body, type: "application/json")
    }
}
