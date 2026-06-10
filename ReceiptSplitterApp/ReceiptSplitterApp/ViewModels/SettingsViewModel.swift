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

@Observable
final class SettingsViewModel {
    var apiKey = ""
    private(set) var defaultCurrency: Currency
    private(set) var defaultPayerId: UUID?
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
        self.defaultPayerId = settingsStore.loadDefaultPayerId()
    }

    func saveAPIKey() throws {
        try apiKeyStore.saveAPIKey(apiKey)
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
