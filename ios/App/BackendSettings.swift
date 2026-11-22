import Foundation
import Security

struct BackendSettings: Codable, Equatable {
    var baseURL: String
    var token: String

    var url: URL? {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces)), url.scheme == "https" || url.scheme == "http", url.host != nil else { return nil }
        return url
    }

    var isComplete: Bool { url != nil && !token.isEmpty }
}

enum SettingsKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "gatesparrow.backend",
        kSecAttrAccount as String: "settings",
    ]

    static func load() -> BackendSettings? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(BackendSettings.self, from: data)
    }

    static func save(_ settings: BackendSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}
