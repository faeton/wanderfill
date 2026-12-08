// Phase 0 Keychain spike (docs/swift-rebuild.md, sections 12 and 13). Throwaway code.
//
// One probe, built twice: inside a Mac app bundle and as a bare command-line tool. Each
// stores, reads or deletes one generic password holding a made-up secret, and prints only
// the OSStatus and a byte count, never the value. No real token is ever involved.
//
//   <binary> store|read|delete dp     the data-protection keychain, the access group from
//                                     the binary's own `keychain-access-groups`
//   <binary> store|read|delete file   the file-based login keychain (no entitlement)
import Foundation
import Security

enum Probe {
    static let service = "com.faeton.wanderfill.spike.keychain"
    static let account = "made-up"

    static func query(_ dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if dataProtection {
            q[kSecUseDataProtectionKeychain as String] = true
        }
        return q
    }

    static func describe(_ s: OSStatus) -> String {
        let text = SecCopyErrorMessageString(s, nil) as String? ?? "?"
        return "\(s) (\(text))"
    }

    static func run(_ args: [String]) -> Int32 {
        guard args.count == 2, ["store", "read", "delete"].contains(args[0]),
              ["dp", "file"].contains(args[1]) else {
            print("usage: store|read|delete dp|file")
            return 64
        }
        let dp = args[1] == "dp"
        let status: OSStatus
        switch args[0] {
        case "store":
            SecItemDelete(query(dp) as CFDictionary)
            var q = query(dp)
            q[kSecValueData as String] = Data("made-up-secret-\(UUID().uuidString)".utf8)
            if dp {
                q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                q[kSecAttrSynchronizable as String] = false
            }
            status = SecItemAdd(q as CFDictionary, nil)
            print("store \(args[1]): \(describe(status))")
        case "read":
            var q = query(dp)
            q[kSecReturnData as String] = true
            q[kSecReturnAttributes as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            // Asks for no dialog. The data-protection keychain honours that; the file keychain
            // answered -128 (cancelled) in phase 0, so do not run `read file` unattended.
            q["u_AuthUI"] = "u_AuthUIF"  // kSecUseAuthenticationUIFail, without the deprecation
            var out: CFTypeRef?
            status = SecItemCopyMatching(q as CFDictionary, &out)
            var extra = ""
            if status == errSecSuccess, let d = out as? [String: Any] {
                let n = (d[kSecValueData as String] as? Data)?.count ?? -1
                let group = d[kSecAttrAccessGroup as String] as? String ?? "none"
                extra = ", \(n) bytes, access group \(group)"
            }
            print("read \(args[1]): \(describe(status))\(extra)")
        default:
            status = SecItemDelete(query(dp) as CFDictionary)
            print("delete \(args[1]): \(describe(status))")
        }
        return status == errSecSuccess ? 0 : 1
    }
}
