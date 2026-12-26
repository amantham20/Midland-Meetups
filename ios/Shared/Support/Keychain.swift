import Foundation
import Security

/// Minimal keychain wrapper for the refresh token + cached identity.
/// The web client leans on `browserLocalPersistence`; on iOS the keychain is the
/// equivalent durable store, and it survives app reinstalls being wiped by design.
enum Keychain {
    private static let service = "com.midlandmeetups.app.auth"

    /// The group the app and the iMessage app share. Signing puts the team id in
    /// front, so it can only be recognized by its ending.
    private static let sharedGroup = ".com.midlandmeetups.shared"

    private static let isAppClip = Bundle.main.bundleIdentifier?.hasSuffix(".Clip") == true

    /// Updates in place rather than deleting and adding: iOS can end the iMessage
    /// app at any moment, and between the two there would be no session at all.
    static func set(_ data: Data, for account: String) {
        // Except in the App Clip. iOS marks what a clip adds, hands exactly that to
        // the full app when it's installed, and drops the mark on an update. Nothing
        // else reads the clip's items, so the gap is harmless there.
        if isAppClip {
            remove(account)
            add(data, for: account)
            return
        }
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(query(account) as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound { add(data, for: account) }
    }

    static func data(for account: String) -> Data? {
        var find = query(account)
        find[kSecReturnData as String] = true
        find[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(find as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    /// Items saved before the iMessage app existed, or handed over by the App Clip,
    /// sit in a group only the app can read. This moves them to the shared one.
    /// Does nothing in a target without that group, such as the App Clip.
    static func moveToSharedGroup(_ account: String) {
        guard let data = data(for: account) else { return }
        // Items are added to the shared group unless told otherwise. If there is
        // already one there, this fails and that one is kept.
        add(data, for: account)

        let groups = accessGroups(of: account)
        guard groups.contains(where: { $0.hasSuffix(sharedGroup) }) else { return }
        for group in groups where !group.hasSuffix(sharedGroup) {
            var old = query(account)
            old[kSecAttrAccessGroup as String] = group
            SecItemDelete(old as CFDictionary)
        }
    }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func add(_ data: Data, for account: String) {
        var item = query(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func accessGroups(of account: String) -> [String] {
        var find = query(account)
        find[kSecReturnAttributes as String] = true
        find[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        guard SecItemCopyMatching(find as CFDictionary, &out) == errSecSuccess,
              let items = out as? [[String: Any]]
        else { return [] }
        return items.compactMap { $0[kSecAttrAccessGroup as String] as? String }
    }
}
