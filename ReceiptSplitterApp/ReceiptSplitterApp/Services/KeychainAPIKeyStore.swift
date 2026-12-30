import Foundation
import Security

protocol APIKeyStoring {
    func loadAPIKey() throws -> String?
    func saveAPIKey(_ value: String) throws
}

enum KeychainError: Error {
    case disabled
    case unexpectedStatus(OSStatus)
}

final class KeychainAPIKeyStore: APIKeyStoring, Sendable {
    static let trialService = "org.dsh.trial.ledger.fish"
    private let account: String?

    // Default app API-key storage stays disabled, including for an explicitly named old service.
    init(service: String = "", account: String = "") {
        self.account = service == Self.trialService && ["lan", "pending-wechat"].contains(account) ? account : nil
    }

    func loadAPIKey() throws -> String? {
        guard let account else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.trialService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
        guard let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveAPIKey(_ value: String) throws {
        guard let account else { throw KeychainError.disabled }
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.trialService,
            kSecAttrAccount as String: account
        ]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.unexpectedStatus(status) }
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound { throw KeychainError.unexpectedStatus(updateStatus) }
        var insert = query
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        insert[kSecValueData as String] = data
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
    }
}
