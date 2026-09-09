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

    func testVisionComparisonRunsWithTrimmedKeyAndSelectedCurrency() async throws {
        let settings = InMemoryAppSettingsStore(defaultCurrency: .rmb)
        let imageData = Data([1, 2, 3])
        let vm = SettingsViewModel(
            apiKeyStore: InMemoryAPIKeyStore(),
            settingsStore: settings,
            visionComparisonRunner: { apiKey, receivedData, currency in
                XCTAssertEqual(apiKey, "sk-test")
                XCTAssertEqual(receivedData, imageData)
                XCTAssertEqual(currency, .rmb)
                return ReceiptVisionComparisonResult(
                    textOnlyJSON: "{\"path\":\"text\"}",
                    visionJSON: "{\"path\":\"vision\"}",
                    visionFailure: nil
                )
            }
        )
        vm.apiKey = " sk-test "

        await vm.runVisionComparison(imageData: imageData)

        XCTAssertFalse(vm.isRunningVisionComparison)
        XCTAssertNil(vm.visionComparisonError)
        XCTAssertEqual(try XCTUnwrap(vm.visionComparisonResult).textOnlyJSON, "{\"path\":\"text\"}")
        XCTAssertEqual(vm.visionComparisonResult?.visionJSON, "{\"path\":\"vision\"}")
    }

    func testVisionComparisonRequiresAPIKeyBeforeReadingPhoto() async {
        let vm = SettingsViewModel(
            apiKeyStore: InMemoryAPIKeyStore(),
            settingsStore: InMemoryAppSettingsStore(),
            visionComparisonRunner: { _, _, _ in
                XCTFail("没有 Key 时不应启动 OCR 或视觉请求")
                return ReceiptVisionComparisonResult(textOnlyJSON: "", visionJSON: nil, visionFailure: nil)
            }
        )
        vm.apiKey = "  "

        await vm.runVisionComparison(imageData: Data([1]))

        XCTAssertEqual(vm.visionComparisonError, "请先填写并保存 API Key")
        XCTAssertNil(vm.visionComparisonResult)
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

    func testMonthlyBudgetLoadsAndPersistsPerCurrency() {
        let settingsStore = InMemoryAppSettingsStore(budgets: [.usd: 50000])
        let vm = SettingsViewModel(apiKeyStore: InMemoryAPIKeyStore(), settingsStore: settingsStore)

        XCTAssertEqual(vm.monthlyBudgetMinor(for: .usd), 50000)
        XCTAssertNil(vm.monthlyBudgetMinor(for: .rmb))

        vm.updateMonthlyBudget(120000, for: .rmb)
        XCTAssertEqual(vm.monthlyBudgetMinor(for: .rmb), 120000)
        XCTAssertEqual(settingsStore.storedBudgets[.rmb], 120000)

        vm.updateMonthlyBudget(nil, for: .usd)
        XCTAssertNil(vm.monthlyBudgetMinor(for: .usd))
        XCTAssertNil(settingsStore.storedBudgets[.usd])
    }

    func testUserDefaultsStorePersistsAndClearsMonthlyBudget() {
        let suiteName = "settings-budget-tests-\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsAppSettingsStore(userDefaults: userDefaults)

        XCTAssertNil(store.loadMonthlyBudgetMinor(for: .usd))

        store.saveMonthlyBudgetMinor(50000, for: .usd)
        XCTAssertEqual(store.loadMonthlyBudgetMinor(for: .usd), 50000)
        XCTAssertNil(store.loadMonthlyBudgetMinor(for: .rmb), "币种间相互独立")

        store.saveMonthlyBudgetMinor(0, for: .usd)
        XCTAssertNil(store.loadMonthlyBudgetMinor(for: .usd), "0 视为清除预算")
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
    private(set) var storedBudgets: [Currency: Int]

    init(defaultCurrency: Currency = .usd, defaultPayerId: UUID? = nil, budgets: [Currency: Int] = [:]) {
        self.storedDefaultCurrency = defaultCurrency
        self.storedDefaultPayerId = defaultPayerId
        self.storedBudgets = budgets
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

    func loadMonthlyBudgetMinor(for currency: Currency) -> Int? {
        storedBudgets[currency]
    }

    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency) {
        if let minorUnits, minorUnits > 0 {
            storedBudgets[currency] = minorUnits
        } else {
            storedBudgets[currency] = nil
        }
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
