import Foundation
import Observation
import ReceiptSplitterCore

protocol AppSettingsStoring {
    func loadDefaultCurrency() -> Currency
    func saveDefaultCurrency(_ currency: Currency)
    func loadDefaultPayerId() -> UUID?
    func saveDefaultPayerId(_ personId: UUID?)
}

struct UserDefaultsAppSettingsStore: AppSettingsStoring {
    private let defaultCurrencyKey: String
    private let defaultPayerKey: String
    private let userDefaults: UserDefaults

    init(
        defaultCurrencyKey: String = "receipt-splitter.settings.default-currency",
        defaultPayerKey: String = "receipt-splitter.settings.default-payer",
        userDefaults: UserDefaults = .standard
    ) {
        self.defaultCurrencyKey = defaultCurrencyKey
        self.defaultPayerKey = defaultPayerKey
        self.userDefaults = userDefaults
    }

    func loadDefaultCurrency() -> Currency {
        guard let rawValue = userDefaults.string(forKey: defaultCurrencyKey),
              let currency = Currency(rawValue: rawValue) else {
            return .usd
        }
        return currency
    }

    func saveDefaultCurrency(_ currency: Currency) {
        userDefaults.set(currency.rawValue, forKey: defaultCurrencyKey)
    }

    func loadDefaultPayerId() -> UUID? {
        guard let rawValue = userDefaults.string(forKey: defaultPayerKey) else { return nil }
        return UUID(uuidString: rawValue)
    }

    func saveDefaultPayerId(_ personId: UUID?) {
        if let personId {
            userDefaults.set(personId.uuidString, forKey: defaultPayerKey)
        } else {
            userDefaults.removeObject(forKey: defaultPayerKey)
        }
    }
}

enum ConnectionTestState: Equatable, Sendable {
    case idle
    case testing
    case success(latencySeconds: Double)
    case failure(message: String)
}

typealias DeepSeekConnectionTesting = @Sendable (String) async -> Result<DeepSeekConnectionTestSuccess, DeepSeekConnectionTestFailure>

@MainActor
@Observable
final class SettingsViewModel {
    var apiKey = ""
    private(set) var defaultCurrency: Currency
    private(set) var defaultPayerId: UUID?
    private(set) var connectionTestState: ConnectionTestState = .idle
    private let apiKeyStore: APIKeyStoring
    private let settingsStore: AppSettingsStoring
    private let connectionTester: DeepSeekConnectionTesting

    init(
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        settingsStore: AppSettingsStoring = UserDefaultsAppSettingsStore(),
        connectionTester: @escaping DeepSeekConnectionTesting = { apiKey in
            await DeepSeekConnectionTester(apiKey: apiKey).runTest()
        }
    ) {
        self.apiKeyStore = apiKeyStore
        self.settingsStore = settingsStore
        self.connectionTester = connectionTester
        self.apiKey = (try? apiKeyStore.loadAPIKey()) ?? ""
        self.defaultCurrency = settingsStore.loadDefaultCurrency()
        self.defaultPayerId = settingsStore.loadDefaultPayerId()
    }

    func saveAPIKey() throws {
        try apiKeyStore.saveAPIKey(apiKey)
    }

    func testConnection() async {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            connectionTestState = .failure(message: "请先填写 API Key")
            return
        }
        guard connectionTestState != .testing else { return }

        connectionTestState = .testing
        switch await connectionTester(trimmedKey) {
        case let .success(result):
            connectionTestState = .success(latencySeconds: result.latencySeconds)
        case let .failure(failure):
            connectionTestState = .failure(message: failure.message)
        }
    }

    func updateDefaultCurrency(_ currency: Currency) {
        defaultCurrency = currency
        settingsStore.saveDefaultCurrency(currency)
    }

    func updateDefaultPayer(_ personId: UUID?) {
        defaultPayerId = personId
        settingsStore.saveDefaultPayerId(personId)
    }
}
