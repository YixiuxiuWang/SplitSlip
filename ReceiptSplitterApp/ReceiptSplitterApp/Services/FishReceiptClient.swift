import CryptoKit
import Foundation
import ReceiptSplitterCore
import Security

enum FishReceiptError: Error {
    case invalidPairing, unavailable, invalidDraft, unauthorized
}

struct FishPairing: Equatable, Sendable {
    static let port = 3093
    let base: URL
    let pin: String
    let token: String

    init(_ value: String, expectedPort: Int = FishPairing.port) throws {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, let port = parts.port, port == expectedPort,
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
        parts.path = ""
        guard let url = parts.url else { throw FishReceiptError.invalidPairing }
        self.base = url
    }

    static var store: KeychainAPIKeyStore {
        KeychainAPIKeyStore(service: KeychainAPIKeyStore.trialService, account: "lan")
    }

    static func current() throws -> FishPairing? {
        guard let value = try store.loadAPIKey(), !value.isEmpty else { return nil }
        return try FishPairing(value)
    }
}

struct FishTicket: Decodable, Equatable, Sendable {
    let id: UUID
    let source: String
    let state: String
    let revision: Int
    let receipt: ParsedReceipt?
    var created: Int? = nil

    var isPhoto: Bool { source == "iphone" || source == "wechat" }
    var isReadyPhoto: Bool {
        isPhoto && state == "ready" && (1...LedgerBackup.maxFishInteger).contains(revision)
            && (0...LedgerBackup.maxFishInteger).contains(created ?? -1)
    }
}

// A photo can omit the OCR line. Core's local parser requires a string even
// when the desktop supplied no OCR. Do not interpret a ledger split as a photo.
extension FishTicket {
    private enum Key: CodingKey { case id, source, state, revision, created, receipt }
    private struct Photo: Decodable {
        struct Line: Decodable {
            let name: String
            let quantity: Decimal
            let amountMinor, taxMinor, crvMinor: Int
            let isTaxable: Bool
            let sourceLine: String?
            let weight: PackSize?
        }
        let merchantName, dateISO8601: String
        let currency: Currency
        let category: ReceiptCategory?
        let items: [Line]
        let taxMinor, tipMinor, discountMinor, totalMinor: Int
        let unassignedAmountLines: [String]
        let rawTextLines: [String]?

        var parsed: ParsedReceipt {
            let rows = items.map {
                ParsedReceiptItem(name: $0.name, quantity: $0.quantity, amountMinor: $0.amountMinor,
                                  sourceLine: $0.sourceLine ?? "", isTaxable: $0.isTaxable,
                                  taxMinor: $0.taxMinor, crvMinor: $0.crvMinor, weight: $0.weight)
            }
            return ParsedReceipt(merchantName: merchantName, dateISO8601: dateISO8601, currency: currency,
                                 items: rows, taxMinor: taxMinor, tipMinor: tipMinor, discountMinor: discountMinor,
                                 totalMinor: totalMinor, unassignedAmountLines: unassignedAmountLines,
                                 category: category, rawTextLines: rawTextLines)
        }
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        id = try fields.decode(UUID.self, forKey: .id)
        source = try fields.decode(String.self, forKey: .source)
        state = try fields.decode(String.self, forKey: .state)
        revision = try fields.decode(Int.self, forKey: .revision)
        created = try fields.decodeIfPresent(Int.self, forKey: .created)
        if (source == "iphone" || source == "wechat") && state == "ready" {
            receipt = try fields.decodeIfPresent(Photo.self, forKey: .receipt)?.parsed
        } else {
            receipt = nil
        }
    }
}

struct FishPhotoReview: Sendable {
    let pairingID: String
    let ticket: FishTicket
}

protocol FishReceiptComputing: Sendable {
    var pairingID: String { get }
    func isCurrent() -> Bool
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

struct FishLedgerResponse: Sendable {
    enum Stage: Equatable, Sendable { case window, health, business }
    let status: Int
    let data: Data
    let stage: Stage

    init(status: Int, data: Data, stage: Stage = .business) {
        self.status = status
        self.data = data
        self.stage = stage
    }

    func at(_ stage: Stage) -> Self {
        Self(status: status, data: data, stage: stage)
    }

    func checked(_ expected: Int = 200) throws -> Data {
        if status == 401 { throw FishReceiptError.unauthorized }
        guard status == expected else { throw FishReceiptError.unavailable }
        return data
    }
}

protocol FishLedgerTransport: Sendable {
    var pairingID: String { get }
    func isCurrent() -> Bool
    func ledgerRequest(_ path: String, body: Data?, order: Int?, drafts: Bool, review: Bool) async throws -> FishLedgerResponse
}

extension FishLedgerTransport {
    func ledgerRequest(_ path: String, body: Data?, order: Int?, drafts: Bool) async throws -> FishLedgerResponse {
        try await ledgerRequest(path, body: body, order: order, drafts: drafts, review: false)
    }
}

final class FishReceiptClient: FishReceiptComputing, FishLedgerTransport {
    typealias Send = @Sendable (URLRequest) async throws -> FishLedgerResponse
    private static let maxOrder = 9_007_199_254_740_991
    private let pairing: FishPairing
    private let readPairing: @Sendable () throws -> FishPairing?
    private let send: Send
    private let session: URLSession?

    init(pairing: FishPairing,
         readPairing: @escaping @Sendable () throws -> FishPairing? = { try FishPairing.current() },
         send: Send? = nil) {
        self.pairing = pairing
        self.readPairing = readPairing
        if let send {
            self.send = send
            self.session = nil
            return
        }
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.allowsCellularAccess = false
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: PinnedReceiptServer(pairing), delegateQueue: nil)
        self.session = session
        self.send = { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else {
                throw FishReceiptError.unavailable
            }
            return FishLedgerResponse(status: http.statusCode, data: data)
        }
    }

    deinit { session?.invalidateAndCancel() }

    static func configured() -> FishReceiptClient? {
        #if DEBUG && targetEnvironment(simulator)
        guard FishUIFixture.current == nil else { return nil }
        #endif
        guard let pairing = try? FishPairing.current() else { return nil }
        return FishReceiptClient(pairing: pairing)
    }

    // A DHCP change keeps the queue, but a new credential starts a different one.
    var pairingID: String {
        let input = ["SplitSlip-v2", pairing.pin, pairing.token].joined(separator: "|")
        return FishClaim.hex(SHA256.hash(data: Data(input.utf8)))
    }

    func isCurrent() -> Bool { (try? readPairing()) == pairing }

    private func checkCurrent(_ expected: FishPairing?) throws {
        try Task.checkCancellation()
        guard try readPairing() == expected else { throw FishReceiptError.invalidPairing }
    }

    private func request(_ path: String, expecting expected: FishPairing?, authenticated: Bool,
                         body: Data? = nil, type: String = "application/json",
                         headers: [String: String] = [:], timeout: TimeInterval = 6) async throws -> FishLedgerResponse {
        let url = pairing.base.appendingPathComponent(String(path.dropFirst()))
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        if authenticated { request.setValue("Bearer " + pairing.token, forHTTPHeaderField: "Authorization") }
        if body != nil { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        try checkCurrent(expected)
        let response = try await send(request)
        try checkCurrent(expected)
        return response
    }

    struct PairReply: Decodable, Sendable {
        let open: Bool?
        let expires: Int64?
        let state: String?
        let proof: String?
        let token: String?
    }

    // A pinned server can still run the old software. Probe anonymously, even on resume.
    private func windowResponse(expecting expected: FishPairing?) async throws -> FishLedgerResponse {
        try await request("/v1/pair/window", expecting: expected, authenticated: false, timeout: 4)
    }

    private func decodeWindow(_ response: FishLedgerResponse) throws -> PairReply {
        guard response.status == 200 else { throw FishReceiptError.unavailable }
        let window = try JSONDecoder().decode(PairReply.self, from: response.data)
        guard window.open != nil else { throw FishReceiptError.unavailable }
        return window
    }

    enum PairError: Error { case expired }

    func pair(_ step: String, _ fields: [String: String]? = nil) async throws -> PairReply {
        let probe = try await windowResponse(expecting: nil)
        let window = try decodeWindow(probe)
        if step == "window" { return window }
        guard let fields, step == "exchange" || (step == "register" && window.open == true) else {
            throw FishReceiptError.invalidPairing
        }
        let response = try await request("/v1/pair/" + step, expecting: nil, authenticated: false,
                                         body: JSONEncoder().encode(fields), timeout: 4)
        // Revocation removes claims. A missing route also returns 404, without this error.
        if step == "exchange", response.status == 404,
           let fields = try? JSONDecoder().decode([String: String].self, from: response.data),
           fields["error"] == "配对请求已过期" {
            throw PairError.expired
        }
        return try JSONDecoder().decode(PairReply.self, from: response.checked())
    }

    private enum Probe {
        case ready, windowFailure(FishLedgerResponse), healthFailure(FishLedgerResponse)
    }

    private func probe(expecting expected: FishPairing?) async throws -> Probe {
        struct Health: Decodable { let service: String; let version: Int; let capabilities: [String] }
        let window = try await windowResponse(expecting: expected).at(.window)
        if window.status >= 400 { return .windowFailure(window) }
        _ = try decodeWindow(window)
        let response = try await request("/health", expecting: expected, authenticated: true, timeout: 3).at(.health)
        if response.status >= 400 { return .healthFailure(response) }
        let reply = try JSONDecoder().decode(Health.self, from: response.checked())
        guard reply.service == "splitslip", reply.version == 1,
              ["ledger-order-v1", "ledger-drafts-v1"].allSatisfy(reply.capabilities.contains) else {
            throw FishReceiptError.unavailable
        }
        return .ready
    }

    enum Activation { case accepted, expired }

    // Only health may use a newly granted token or a new IP before saving it.
    func activation(replacing previous: FishPairing?) async throws -> Activation {
        if let previous, previous.pin != pairing.pin || previous.token != pairing.token {
            throw FishReceiptError.invalidPairing
        }
        switch try await probe(expecting: previous) {
        case .ready: return .accepted
        case .healthFailure(let response) where response.status == 401: return .expired
        default: throw FishReceiptError.unavailable
        }
    }

    func validateForActivation(replacing previous: FishPairing?) async throws {
        guard try await activation(replacing: previous) == .accepted else { throw FishReceiptError.unauthorized }
    }

    func available() async throws {
        try await validateForActivation(replacing: pairing)
    }

    private func authenticated(_ path: String, body: Data? = nil, type: String = "application/json",
                               headers: [String: String] = [:], forwardWindowErrors: Bool = false) async throws -> FishLedgerResponse {
        switch try await probe(expecting: pairing) {
        // Photo callers use checked(), which would mistake an anonymous 401 for a rejected token.
        case .windowFailure where !forwardWindowErrors: throw FishReceiptError.unavailable
        case .windowFailure(let failure), .healthFailure(let failure): return failure
        case .ready:
            return try await request(path, expecting: pairing, authenticated: true, body: body, type: type,
                                     headers: headers, timeout: body == nil ? 6 : 22)
        }
    }

    private func validateReceiptPath(_ path: String, body: Data?, drafts: Bool) throws {
        if path == "/v1/inbox", body == nil { return }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.hasPrefix("/v1/receipts/"), parts.count >= 4,
              UUID(uuidString: String(parts[3])) != nil else { throw FishReceiptError.invalidDraft }
        if parts.count == 4, body == nil { return }
        guard parts.count == 5, parts[4] == "ack", let body, body.count <= 512,
              let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              Set(fields.keys) == (drafts ? ["revision", "ledgerOrder", "result"] : ["revision", "ledgerOrder"]),
              let ack = try? JSONDecoder().decode(FishAck.self, from: body), (ack.result != nil) == drafts,
              (1...Self.maxOrder).contains(ack.revision), (1...Self.maxOrder).contains(ack.ledgerOrder)
        else { throw FishReceiptError.invalidDraft }
    }

    func ledgerRequest(_ path: String, body: Data?, order: Int?, drafts: Bool, review: Bool) async throws -> FishLedgerResponse {
        var headers: [String: String] = [:]
        if path == "/v1/ledger" {
            guard !drafts, let body, body.count <= 32 * 1024 * 1024, let order, (1...Self.maxOrder).contains(order) else { throw FishReceiptError.invalidDraft }
            headers["X-Ledger-Order"] = String(order)
            if review { headers["X-Ledger-Review"] = "1" }
        } else {
            if drafts { headers["X-Ledger-Drafts"] = "2" }
            guard !review, order == nil else { throw FishReceiptError.invalidDraft }
            try validateReceiptPath(path, body: body, drafts: drafts)
        }
        let response = try await authenticated(path, body: body, headers: headers, forwardWindowErrors: true)
        if !drafts, body == nil, response.status == 200 {
            let decoder = JSONDecoder()
            let tickets: [FishTicket]
            if path == "/v1/inbox" {
                tickets = try decoder.decode(Inbox.self, from: response.data).tickets
            } else {
                tickets = [try decoder.decode(FishTicket.self, from: response.data)]
            }
            guard tickets.allSatisfy(\.isPhoto) else { throw FishReceiptError.invalidDraft }
        }
        return response
    }

    private struct Inbox: Decodable { let tickets: [FishTicket] }

    func submit(photo: Data, currency: Currency, id: UUID) async throws -> FishTicket {
        let type = photo.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) ? "image/png" : "image/jpeg"
        let response = try await authenticated("/v1/receipts", body: photo, type: type,
            headers: ["X-Request-Id": id.uuidString, "X-Currency": currency.rawValue])
        let ticket = try JSONDecoder().decode(FishTicket.self, from: response.checked(202))
        guard ticket.id == id, ticket.source == "iphone" else { throw FishReceiptError.invalidDraft }
        return ticket
    }

    func ticket(_ id: UUID) async throws -> FishTicket {
        let response = try await authenticated("/v1/receipts/" + id.uuidString.lowercased())
        let ticket = try JSONDecoder().decode(FishTicket.self, from: response.checked())
        guard ticket.id == id, ticket.isPhoto else { throw FishReceiptError.invalidDraft }
        return ticket
    }

    func inbox() async throws -> [FishTicket] {
        let response = try await authenticated("/v1/inbox")
        let tickets = try JSONDecoder().decode(Inbox.self, from: response.checked()).tickets
        return tickets.filter { $0.isPhoto && $0.state == "ready" }
    }

    func acknowledge(_ ticket: FishTicket) async throws {
        // The legacy caller has no durable ledger order. Only the queue may send an ack.
        throw FishReceiptError.invalidDraft
    }
}
