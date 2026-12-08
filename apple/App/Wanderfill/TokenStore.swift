// The token in the Keychain (section 12): one generic password, readable only while the
// device is unlocked, never synchronised, never in a backup that leaves the device.
//
// Every query names the data-protection keychain, the delete included: in phase 0 a
// `SecItemDelete` without it removed the data-protection item as well. Only an absent item
// is "signed out"; any other status (a locked device, a missing entitlement) is an error,
// and the app says so instead of acting as if nobody were signed in (section 12: a locked
// Keychain must never switch accounts silently).
//
// The account id and name ride along as the item's attributes, so the avatar can name the
// account without reading the secret. The secret is read only when a request needs it.
import Foundation
import Security

struct KeychainError: Error, Equatable, CustomStringConvertible {
    let status: OSStatus
    var description: String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        return "Keychain error \(status) (\(text))"
    }
}

struct TokenStore: Sendable {
    /// Distinct per store so tests never touch the app's own item.
    let service: String

    static let app = TokenStore(service: "com.faeton.wanderfill.nomadmania-token")

    private func base() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecUseDataProtectionKeychain as String: true]
    }

    /// The account the stored token belongs to, or nil when there is none. Reads no secret.
    func account() throws(KeychainError) -> Account? {
        var q = base()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let attrs = out as? [String: Any] else {
            throw KeychainError(status: status == errSecSuccess ? errSecDecode : status)
        }
        guard let idText = attrs[kSecAttrAccount as String] as? String, let id = Int(idText)
        else { throw KeychainError(status: errSecDecode) }
        return Account(id: id, name: attrs[kSecAttrLabel as String] as? String ?? "")
    }

    /// The stored token, or nil when there is none.
    func token() throws(KeychainError) -> Token? {
        var q = base()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data,
              let text = String(data: data, encoding: .utf8), let token = Token(parsing: text)
        else { throw KeychainError(status: status == errSecSuccess ? errSecDecode : status) }
        return token
    }

    /// Replaces whatever is stored. Called only after the owner said the account is theirs.
    func save(_ token: Token, for account: Account) throws(KeychainError) {
        try forget()
        var q = base()
        q[kSecAttrAccount as String] = String(account.id)
        q[kSecAttrLabel as String] = account.name
        q[kSecValueData as String] = Data(token.reveal().utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    /// Removes the item. Ends this app's access only: the token stays valid on the server.
    func forget() throws(KeychainError) {
        let status = SecItemDelete(base() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}
