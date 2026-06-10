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
