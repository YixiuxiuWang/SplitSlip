import Foundation
import Observation
import ReceiptSplitterCore

protocol AppSettingsStoring {
    func loadDefaultCurrency() -> Currency
    func saveDefaultCurrency(_ currency: Currency)
}

struct UserDefaultsAppSettingsStore: AppSettingsStoring {
    private let defaultCurrencyKey: String
    private let userDefaults: UserDefaults

    init(defaultCurrencyKey: String = "receipt-splitter.settings.default-currency", userDefaults: UserDefaults = .standard) {
        self.defaultCurrencyKey = defaultCurrencyKey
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
}

@Observable
final class SettingsViewModel {
    var apiKey = ""
    private(set) var defaultCurrency: Currency
    private let apiKeyStore: APIKeyStoring
    private let settingsStore: AppSettingsStoring

    init(
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        settingsStore: AppSettingsStoring = UserDefaultsAppSettingsStore()
    ) {
        self.apiKeyStore = apiKeyStore
        self.settingsStore = settingsStore
        self.apiKey = (try? apiKeyStore.loadAPIKey()) ?? ""
        self.defaultCurrency = settingsStore.loadDefaultCurrency()
    }

    func saveAPIKey() throws {
        try apiKeyStore.saveAPIKey(apiKey)
    }

    func updateDefaultCurrency(_ currency: Currency) {
        defaultCurrency = currency
        settingsStore.saveDefaultCurrency(currency)
    }
}
