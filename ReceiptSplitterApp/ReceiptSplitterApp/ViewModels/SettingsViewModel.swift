import Foundation
import Observation

@Observable
final class SettingsViewModel {
    var apiKey = ""
    private let apiKeyStore: APIKeyStoring

    init(apiKeyStore: APIKeyStoring = KeychainAPIKeyStore()) {
        self.apiKeyStore = apiKeyStore
        self.apiKey = (try? apiKeyStore.loadAPIKey()) ?? ""
    }

    func saveAPIKey() throws {
        try apiKeyStore.saveAPIKey(apiKey)
    }
}
