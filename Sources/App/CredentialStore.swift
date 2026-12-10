import Foundation
import Security

/// Stores balance-query credentials. Secrets (keys) go to the macOS Keychain;
/// non-secret values (e.g. xAI Team ID) go to UserDefaults. Nothing is ever logged.
enum CredentialStore {
    /// Overridden only by the self-test so it never touches real credentials.
    static var service = "com.displaykeep.app.balance"

    private static func account(_ provider: BalanceProvider, _ field: CredentialField) -> String {
        "\(provider.rawValue).\(field.key)"
    }

    static func value(_ provider: BalanceProvider, _ field: CredentialField) -> String? {
        let name = account(provider, field)
        if !field.secret {
            return UserDefaults.standard.string(forKey: "balance.\(name)")
        }
        var query = baseQuery(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func hasValue(_ provider: BalanceProvider, _ field: CredentialField) -> Bool {
        !(value(provider, field) ?? "").isEmpty
    }

    /// Returns false when the Keychain rejected the write.
    @discardableResult
    static func set(_ newValue: String?, _ provider: BalanceProvider, _ field: CredentialField) -> Bool {
        let name = account(provider, field)
        let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmpty = trimmed?.isEmpty ?? true

        if !field.secret {
            if isEmpty { UserDefaults.standard.removeObject(forKey: "balance.\(name)") }
            else { UserDefaults.standard.set(trimmed, forKey: "balance.\(name)") }
            return true
        }
        if isEmpty {
            let status = SecItemDelete(baseQuery(name) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(trimmed!.utf8)
        let update = SecItemUpdate(baseQuery(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        if update != errSecItemNotFound { return false }
        var add = baseQuery(name)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func clear(_ provider: BalanceProvider) {
        for field in provider.fields { set(nil, provider, field) }
    }

    /// All field values for a provider, keyed by field key.
    static func credentials(_ provider: BalanceProvider) -> [String: String] {
        var result: [String: String] = [:]
        for field in provider.fields {
            if let v = value(provider, field), !v.isEmpty { result[field.key] = v }
        }
        return result
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
