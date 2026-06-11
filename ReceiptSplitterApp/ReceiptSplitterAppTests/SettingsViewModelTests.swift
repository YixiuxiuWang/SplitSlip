import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

@MainActor
final class SettingsViewModelTests: XCTestCase {
    func testSavingAPIKeyDelegatesToStore() throws {
        let store = InMemoryAPIKeyStore()
        let vm = SettingsViewModel(apiKeyStore: store, settingsStore: InMemoryAppSettingsStore())
        vm.apiKey = "sk-test"
        try vm.saveAPIKey()
        XCTAssertEqual(store.savedKey, "sk-test")
    }

    func testConnectionTestRequiresAPIKey() async {
        let vm = SettingsViewModel(
            apiKeyStore: InMemoryAPIKeyStore(),
            settingsStore: InMemoryAppSettingsStore(),
            connectionTester: { _ in
                XCTFail("没有 Key 时不应发起请求")
                return .failure(.malformedResponse)
            }
        )
        vm.apiKey = "   "

        await vm.testConnection()

        XCTAssertEqual(vm.connectionTestState, .failure(message: "请先填写 API Key"))
    }

    func testConnectionTestSuccessRecordsLatency() async {
        let vm = SettingsViewModel(
            apiKeyStore: InMemoryAPIKeyStore(),
            settingsStore: InMemoryAppSettingsStore(),
            connectionTester: { apiKey in
                XCTAssertEqual(apiKey, "sk-test")
                return .success(DeepSeekConnectionTestSuccess(latencySeconds: 1.2))
            }
        )
        vm.apiKey = " sk-test "

        await vm.testConnection()

        XCTAssertEqual(vm.connectionTestState, .success(latencySeconds: 1.2))
    }

    func testConnectionTestFailureShowsReadableMessage() async {
        let vm = SettingsViewModel(
            apiKeyStore: InMemoryAPIKeyStore(),
            settingsStore: InMemoryAppSettingsStore(),
            connectionTester: { _ in .failure(.invalidKey) }
        )
        vm.apiKey = "sk-bad"

        await vm.testConnection()

        XCTAssertEqual(vm.connectionTestState, .failure(message: "API Key 无效或已过期（401），请检查后重新保存"))
    }

    func testConnectionTesterMapsTimeoutAndStatusCodes() async {
        let timeoutResult = await stubbedTesterResult { request in
            throw URLError(.timedOut)
        }
        XCTAssertEqual(timeoutResult, .failure(.timedOut))

        let invalidKeyResult = await stubbedTesterResult { request in
            try ConnectionStubURLProtocol.response(for: request, statusCode: 401, body: "{}")
        }
        XCTAssertEqual(invalidKeyResult, .failure(.invalidKey))

        let balanceResult = await stubbedTesterResult { request in
            try ConnectionStubURLProtocol.response(for: request, statusCode: 402, body: "{}")
        }
        XCTAssertEqual(balanceResult, .failure(.insufficientBalance))

        let okResult = await stubbedTesterResult { request in
            try ConnectionStubURLProtocol.response(for: request, statusCode: 200, body: #"{"choices":[{"message":{"content":"ok"}}]}"#)
        }
        guard case .success = okResult else {
            return XCTFail("200 响应应判定为连通成功，实际：\(okResult)")
        }
    }

    private func stubbedTesterResult(
        handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)
    ) async -> Result<DeepSeekConnectionTestSuccess, DeepSeekConnectionTestFailure> {
        ConnectionStubURLProtocol.requestHandler = handler
        defer { ConnectionStubURLProtocol.requestHandler = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConnectionStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return await DeepSeekConnectionTester(apiKey: "sk-test", session: session).runTest()
    }

    func testDefaultCurrencyLoadsFromSettingsStoreAndPersistsUpdates() {
        let settingsStore = InMemoryAppSettingsStore(defaultCurrency: .rmb)
        let vm = SettingsViewModel(apiKeyStore: InMemoryAPIKeyStore(), settingsStore: settingsStore)

        XCTAssertEqual(vm.defaultCurrency, .rmb)

        vm.updateDefaultCurrency(.usd)

        XCTAssertEqual(vm.defaultCurrency, .usd)
        XCTAssertEqual(settingsStore.savedDefaultCurrency, .usd)
    }

    func testDefaultPayerLoadsFromSettingsStoreAndPersistsUpdates() {
        let payerId = UUID()
        let settingsStore = InMemoryAppSettingsStore(defaultPayerId: payerId)
        let vm = SettingsViewModel(apiKeyStore: InMemoryAPIKeyStore(), settingsStore: settingsStore)

        XCTAssertEqual(vm.defaultPayerId, payerId)

        let newPayerId = UUID()
        vm.updateDefaultPayer(newPayerId)

        XCTAssertEqual(vm.defaultPayerId, newPayerId)
        XCTAssertEqual(settingsStore.storedDefaultPayerId, newPayerId)

        vm.updateDefaultPayer(nil)

        XCTAssertNil(vm.defaultPayerId)
        XCTAssertNil(settingsStore.storedDefaultPayerId)
    }

    func testUserDefaultsStorePersistsAndClearsDefaultPayerId() {
        let suiteName = "settings-tests-\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsAppSettingsStore(userDefaults: userDefaults)

        XCTAssertNil(store.loadDefaultPayerId())

        let payerId = UUID()
        store.saveDefaultPayerId(payerId)
        XCTAssertEqual(store.loadDefaultPayerId(), payerId)

        store.saveDefaultPayerId(nil)
        XCTAssertNil(store.loadDefaultPayerId())
    }
}

private final class InMemoryAPIKeyStore: APIKeyStoring {
    var savedKey: String?
    func loadAPIKey() throws -> String? { savedKey }
    func saveAPIKey(_ value: String) throws { savedKey = value }
}

private final class InMemoryAppSettingsStore: AppSettingsStoring {
    private var storedDefaultCurrency: Currency
    private(set) var savedDefaultCurrency: Currency?
    private(set) var storedDefaultPayerId: UUID?

    init(defaultCurrency: Currency = .usd, defaultPayerId: UUID? = nil) {
        self.storedDefaultCurrency = defaultCurrency
        self.storedDefaultPayerId = defaultPayerId
    }

    func loadDefaultCurrency() -> Currency {
        storedDefaultCurrency
    }

    func saveDefaultCurrency(_ currency: Currency) {
        storedDefaultCurrency = currency
        savedDefaultCurrency = currency
    }

    func loadDefaultPayerId() -> UUID? {
        storedDefaultPayerId
    }

    func saveDefaultPayerId(_ personId: UUID?) {
        storedDefaultPayerId = personId
    }
}

private final class ConnectionStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func response(for request: URLRequest, statusCode: Int, body: String) throws -> (HTTPURLResponse, Data) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (response, Data(body.utf8))
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let requestHandler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try requestHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
