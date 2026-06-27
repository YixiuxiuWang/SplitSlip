import Foundation
import Observation
import ReceiptSplitterCore

protocol AppSettingsStoring {
    func loadDefaultCurrency() -> Currency
    func saveDefaultCurrency(_ currency: Currency)
    func loadDefaultPayerId() -> UUID?
    func saveDefaultPayerId(_ personId: UUID?)
    /// Monthly spend budget in minor units for a currency, or nil if unset.
    func loadMonthlyBudgetMinor(for currency: Currency) -> Int?
    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency)
}

struct UserDefaultsAppSettingsStore: AppSettingsStoring {
    private let defaultCurrencyKey: String
    private let defaultPayerKey: String
    private let monthlyBudgetKeyPrefix: String
    private let userDefaults: UserDefaults

    init(
        defaultCurrencyKey: String = "receipt-splitter.settings.default-currency",
        defaultPayerKey: String = "receipt-splitter.settings.default-payer",
        monthlyBudgetKeyPrefix: String = "receipt-splitter.settings.monthly-budget.",
        userDefaults: UserDefaults = .standard
    ) {
        self.defaultCurrencyKey = defaultCurrencyKey
        self.defaultPayerKey = defaultPayerKey
        self.monthlyBudgetKeyPrefix = monthlyBudgetKeyPrefix
        self.userDefaults = userDefaults
    }

    func loadMonthlyBudgetMinor(for currency: Currency) -> Int? {
        let key = monthlyBudgetKeyPrefix + currency.rawValue
        guard userDefaults.object(forKey: key) != nil else { return nil }
        let value = userDefaults.integer(forKey: key)
        return value > 0 ? value : nil
    }

    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency) {
        let key = monthlyBudgetKeyPrefix + currency.rawValue
        if let minorUnits, minorUnits > 0 {
            userDefaults.set(minorUnits, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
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
    private(set) var monthlyBudgetsMinor: [Currency: Int]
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
        self.monthlyBudgetsMinor = Dictionary(
            uniqueKeysWithValues: Currency.allCases.compactMap { currency in
                settingsStore.loadMonthlyBudgetMinor(for: currency).map { (currency, $0) }
            }
        )
    }

    func monthlyBudgetMinor(for currency: Currency) -> Int? {
        monthlyBudgetsMinor[currency]
    }

    func updateMonthlyBudget(_ minorUnits: Int?, for currency: Currency) {
        if let minorUnits, minorUnits > 0 {
            monthlyBudgetsMinor[currency] = minorUnits
        } else {
            monthlyBudgetsMinor[currency] = nil
        }
        settingsStore.saveMonthlyBudgetMinor(minorUnits, for: currency)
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
