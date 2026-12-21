import Foundation
import Security

struct Credential: Equatable {
    var username: String
    var password: String
}

/// Per-service login stored as a generic password in the user's login keychain
/// (visible in Keychain Access as "IMquisitor – <service name>").
enum Keychain {
    private static func baseQuery(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "IMquisitor:\(id.uuidString)",
        ]
    }

    /// Reads only the username; this does not trigger a keychain access prompt.
    static func username(for id: UUID) -> String? {
        var query = baseQuery(id)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let attributes = result as? [String: Any] else { return nil }
        return attributes[kSecAttrAccount as String] as? String
    }

    static func load(_ id: UUID) -> Credential? {
        var query = baseQuery(id)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let item = result as? [String: Any] else {
            if status != errSecItemNotFound { NSLog("IMquisitor: keychain read failed: \(status)") }
            return nil
        }
        let username = item[kSecAttrAccount as String] as? String ?? ""
        let password = (item[kSecValueData as String] as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return Credential(username: username, password: password)
    }

    @discardableResult
    static func save(_ credential: Credential, for id: UUID, label: String) -> Bool {
        delete(id)
        var query = baseQuery(id)
        query[kSecAttrAccount as String] = credential.username
        query[kSecAttrLabel as String] = "IMquisitor – \(label)"
        query[kSecValueData as String] = Data(credential.password.utf8)
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess { NSLog("IMquisitor: keychain write failed: \(status)") }
        return status == errSecSuccess
    }

    static func delete(_ id: UUID) {
        SecItemDelete(baseQuery(id) as CFDictionary)
    }
}
