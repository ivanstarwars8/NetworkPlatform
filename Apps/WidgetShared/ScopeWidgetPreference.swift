#if os(iOS)
import Foundation
import Security

/// A separate Keychain entry stores the tools preference. Its group cannot access profile data or tunnel handoffs.
enum ScopeWidgetPreference {
    private static var query: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ScopeWidgetGroup") as? String, !group.isEmpty else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "ScopeWidget", kSecAttrAccount as String: "tools"]
    }
    static func read() -> Bool {
        guard var q = query else { return true }
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return true }
        return (item as? Data) != Data([0])
    }
    static func write(_ value: Bool) {
        guard var q = query else { return }
        let attrs = [kSecValueData as String: Data([value ? 1 : 0])]
        if SecItemUpdate(q as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q.merge(attrs) { _, rhs in rhs }
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
#endif
