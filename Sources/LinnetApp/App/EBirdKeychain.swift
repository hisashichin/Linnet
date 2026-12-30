import Foundation
import Security

/// Keys of the everyday app and of any other copy are kept apart: the review copy and development builds have keychain items
/// of their own (the service name plus "." and the scope), so they neither show a key nobody gave them nor replace or delete
/// the everyday app's. LINNET_KEYCHAIN_SCOPE, set at launch by the independent-audit copy, names another scope.
enum KeychainScope {
    static func service(_ base: String) -> String {
        service(base, given: ProcessInfo.processInfo.environment["LINNET_KEYCHAIN_SCOPE"], bundleID: Bundle.main.bundleIdentifier, isFormalBuild: FormalLibrary.isFormalBuild)
    }
    static func service(_ base: String, given: String?, bundleID: String?, isFormalBuild: Bool) -> String {
        if let given, !given.isEmpty { return base + "." + given }
        return isFormalBuild ? base : base + (bundleID == "org.natureatlasstudio.review" ? ".review" : ".development")
    }
}

/// The user's eBird API key. Kept only in the login keychain and never written to the library, preferences or logs.
enum EBirdKeychain {
    private static let service = KeychainScope.service("org.natureatlasstudio.ebird-api")
    private static let account = "api-key"
    private static var base: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] }

    static var hasKey: Bool {
        var query = base; query[kSecReturnAttributes as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
    static func read() -> String? {
        var query = base; query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ key: String) -> Bool {
        remove()
        var item = base
        item[kSecValueData as String] = Data(key.utf8); item[kSecAttrLabel as String] = "Linnet · eBird API"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    @discardableResult static func remove() -> Bool {
        let status = SecItemDelete(base as CFDictionary); return status == errSecSuccess || status == errSecItemNotFound
    }
}
