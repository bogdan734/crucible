import Foundation
import Security

/// Secrets of the app, such as the Claude API key, kept in the login keychain as generic passwords.
public enum Keychain {
    public struct Failure: Error, Equatable {
        public let status: OSStatus
    }

    public static let service = "Crucible"
    public static let anthropic = "anthropic"

    public static func read(_ account: String, service: String = Keychain.service) -> String? {
        var query = base(account, service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func save(_ secret: String, as account: String, service: String = Keychain.service) throws(Failure) {
        let data = Data(secret.utf8)
        let found = SecItemUpdate(base(account, service) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if found == errSecSuccess { return }
        guard found == errSecItemNotFound else { throw Failure(status: found) }
        var item = base(account, service)
        item[kSecValueData as String] = data
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
    }

    public static func delete(_ account: String, service: String = Keychain.service) {
        SecItemDelete(base(account, service) as CFDictionary)
    }

    private static func base(_ account: String, _ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
