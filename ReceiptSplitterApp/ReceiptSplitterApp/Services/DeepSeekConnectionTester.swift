import Foundation

// The trial has no default paid session. Injected URLProtocol fixtures keep
// the original request body but cannot fall through to an HTTP endpoint.
struct TrialPaidTransport: Sendable {
    enum Disabled: Error { case unavailable }
    private let session: URLSession?

    init(session: URLSession?) {
        self.session = session
    }

    private func offlineRequest(_ request: URLRequest) throws -> (URLSession, URLRequest) {
        guard let session else { throw Disabled.unavailable }
        var stub = request
        stub.url = URL(string: "trial-offline://stub/request")
        return (session, stub)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (session, stub) = try offlineRequest(request)
        return try await session.data(for: stub)
    }

    func bytes(for request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        let (session, stub) = try offlineRequest(request)
        return try await session.bytes(for: stub)
    }
}

struct DeepSeekConnectionTestSuccess: Equatable, Sendable {
    let latencySeconds: Double
}

enum DeepSeekConnectionTestFailure: Error, Equatable, Sendable {
    case invalidKey
    case insufficientBalance
    case rateLimited
    case serverUnavailable(Int)
    case timedOut
    case offline
    case network(String)
    case unexpectedStatus(Int)
    case malformedResponse

    var message: String {
        switch self {
        case .invalidKey:
            return "API Key 无效或已过期（401），请检查后重新保存"
        case .insufficientBalance:
            return "当前版本不提供此功能"
        case .rateLimited:
            return "请求过于频繁（429），请稍后再试"
        case let .serverUnavailable(code):
            return "DeepSeek 服务暂时不可用（\(code)），请稍后再试"
        case .timedOut:
            return "请求超时：网络能发出请求但 20 秒内没有响应，多为网络路径或服务端拥堵"
        case .offline:
            return "网络不可用，请检查 Wi-Fi 或蜂窝数据"
        case let .network(description):
            return "网络错误：\(description)"
        case let .unexpectedStatus(code):
            return "意外的响应状态（\(code)）"
        case .malformedResponse:
            return "服务返回了无法解析的内容"
        }
    }
}

final class DeepSeekConnectionTester {
    private let apiKey: String
    private let transport: TrialPaidTransport
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    private static let testTimeout: TimeInterval = 20

    init(apiKey: String, session: URLSession? = nil) {
        self.apiKey = apiKey
        self.transport = TrialPaidTransport(session: session)
    }

    func makeRequest() throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.testTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": "deepseek-v4-flash",
            "temperature": 0,
            "max_tokens": 8,
            "thinking": ["type": "disabled"],
            "messages": [
                ["role": "user", "content": "Reply with the single word: ok"]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func runTest() async -> Result<DeepSeekConnectionTestSuccess, DeepSeekConnectionTestFailure> {
        let request: URLRequest
        do {
            request = try makeRequest()
        } catch {
            return .failure(.network(error.localizedDescription))
        }

        let startedAt = Date()
        do {
            let (data, response) = try await transport.data(for: request)
            let latency = Date().timeIntervalSince(startedAt)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(.malformedResponse)
            }
            switch httpResponse.statusCode {
            case 200..<300:
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["choices"] != nil else {
                    return .failure(.malformedResponse)
                }
                return .success(DeepSeekConnectionTestSuccess(latencySeconds: latency))
            case 401, 403:
                return .failure(.invalidKey)
            case 402:
                return .failure(.insufficientBalance)
            case 429:
                return .failure(.rateLimited)
            case 500...:
                return .failure(.serverUnavailable(httpResponse.statusCode))
            default:
                return .failure(.unexpectedStatus(httpResponse.statusCode))
            }
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut:
                return .failure(.timedOut)
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return .failure(.offline)
            default:
                return .failure(.network(urlError.localizedDescription))
            }
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }
}
