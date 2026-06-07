import XCTest
@testable import ReceiptSplitterApp

final class SettingsViewModelTests: XCTestCase {
    func testSavingAPIKeyDelegatesToStore() throws {
        let store = InMemoryAPIKeyStore()
        let vm = SettingsViewModel(apiKeyStore: store)
        vm.apiKey = "sk-test"
        try vm.saveAPIKey()
        XCTAssertEqual(store.savedKey, "sk-test")
    }
}

private final class InMemoryAPIKeyStore: APIKeyStoring {
    var savedKey: String?
    func loadAPIKey() throws -> String? { savedKey }
    func saveAPIKey(_ value: String) throws { savedKey = value }
}
