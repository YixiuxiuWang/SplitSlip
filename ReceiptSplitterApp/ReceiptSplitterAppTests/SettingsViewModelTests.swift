import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class SettingsViewModelTests: XCTestCase {
    func testSavingAPIKeyDelegatesToStore() throws {
        let store = InMemoryAPIKeyStore()
        let vm = SettingsViewModel(apiKeyStore: store, settingsStore: InMemoryAppSettingsStore())
        vm.apiKey = "sk-test"
        try vm.saveAPIKey()
        XCTAssertEqual(store.savedKey, "sk-test")
    }

    func testDefaultCurrencyLoadsFromSettingsStoreAndPersistsUpdates() {
        let settingsStore = InMemoryAppSettingsStore(defaultCurrency: .rmb)
        let vm = SettingsViewModel(apiKeyStore: InMemoryAPIKeyStore(), settingsStore: settingsStore)

        XCTAssertEqual(vm.defaultCurrency, .rmb)

        vm.updateDefaultCurrency(.usd)

        XCTAssertEqual(vm.defaultCurrency, .usd)
        XCTAssertEqual(settingsStore.savedDefaultCurrency, .usd)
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

    init(defaultCurrency: Currency = .usd) {
        self.storedDefaultCurrency = defaultCurrency
    }

    func loadDefaultCurrency() -> Currency {
        storedDefaultCurrency
    }

    func saveDefaultCurrency(_ currency: Currency) {
        storedDefaultCurrency = currency
        savedDefaultCurrency = currency
    }
}
