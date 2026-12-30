import XCTest
import ReceiptSplitterCore
@testable import ReceiptSplitterApp

final class FishTrialPrivacyTests: XCTestCase {
    @MainActor
    func testTrialDiscardsTypedKeyBeforeEitherDiagnosticCanStart() async {
        let settings = TrialSettingsMemory()
        let vm = SettingsViewModel(
            settingsStore: settings,
            connectionTester: { _ in
                XCTFail("当前设置不应发起连接测试")
                return .failure(.offline)
            },
            visionComparisonRunner: { _, _, _ in
                XCTFail("当前设置不应把照片交给对比服务")
                throw URLError(.cancelled)
            }
        )
        vm.apiKey = "  fake-trial-input  "
        XCTAssertEqual(vm.apiKey, "")
        XCTAssertThrowsError(try vm.saveAPIKey()) { error in
            guard let failure = error as? KeychainError, case .disabled = failure else {
                return XCTFail("当前版本必须拒绝保存")
            }
        }
        await vm.testConnection()
        await vm.runVisionComparison(imageData: Data([1, 2, 3]))
        XCTAssertEqual(vm.connectionTestState, .failure(message: "当前版本不提供此功能"))
        XCTAssertEqual(vm.visionComparisonError, "当前版本不提供此功能")
        XCTAssertNil(vm.visionComparisonResult)
        XCTAssertFalse(vm.isRunningVisionComparison)

        vm.updateDefaultCurrency(.rmb)
        vm.updateMonthlyBudget(1234, for: .rmb)
        XCTAssertEqual(settings.currency, .rmb)
        XCTAssertEqual(settings.budget, 1234)
    }

    func testBothResponsePathsRefuseBeforeCreatingATask() async throws {
        let transport = TrialPaidTransport(session: nil)
        let request = URLRequest(url: try XCTUnwrap(URL(string: "trial-offline://fake/request")))
        do {
            _ = try await transport.data(for: request)
            XCTFail("普通请求不应发送")
        } catch TrialPaidTransport.Disabled.unavailable {}
        do {
            _ = try await transport.bytes(for: request)
            XCTFail("流式请求不应发送")
        } catch TrialPaidTransport.Disabled.unavailable {}
    }

    func testInjectedStubReceivesOnlyANonNetworkURL() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TrialDiagnosticStub.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let result = await DeepSeekConnectionTester(apiKey: "fake", session: session).runTest()
        XCTAssertEqual(result, .failure(.timedOut))
    }
}

private final class TrialDiagnosticStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTAssertEqual(request.url?.absoluteString, "trial-offline://stub/request")
        client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
    }
    override func stopLoading() {}
}

private final class TrialSettingsMemory: AppSettingsStoring {
    var currency: Currency = .usd
    var budget: Int?
    func loadDefaultCurrency() -> Currency { currency }
    func saveDefaultCurrency(_ currency: Currency) { self.currency = currency }
    func loadDefaultPayerId() -> UUID? { nil }
    func saveDefaultPayerId(_ personId: UUID?) {}
    func loadMonthlyBudgetMinor(for currency: Currency) -> Int? { budget }
    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency) { budget = minorUnits }
}
