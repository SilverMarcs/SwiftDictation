import Foundation
import Security

/// Where `DictationSettings` keeps each provider's API key.
public protocol DictationKeyStore: Sendable {
    /// The saved key, or an empty string.
    func key(for provider: TranscriptionProvider) async -> String
    /// Saves `key`, or removes the saved one when it's empty.
    func setKey(_ key: String, for provider: TranscriptionProvider) async throws
}

/// Keeps keys in the data protection keychain, one item per provider, with
/// the account `<provider>-api-key`.
public struct KeychainDictationKeyStore: DictationKeyStore {
    public let service: String
    public let accessGroup: String?
    public let accessibility: String

    /// - Parameters:
    ///   - service: Defaults to `<bundle identifier>.dictation`.
    ///   - accessGroup: Share keys with app extensions through a keychain group.
    public init(
        service: String? = nil,
        accessGroup: String? = nil,
        accessibility: String = kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
    ) {
        self.service = service ?? (Bundle.main.bundleIdentifier ?? "SwiftDictation") + ".dictation"
        self.accessGroup = accessGroup
        self.accessibility = accessibility
    }

    public static func account(for provider: TranscriptionProvider) -> String {
        "\(provider.rawValue)-api-key"
    }

    @concurrent
    public func key(for provider: TranscriptionProvider) async -> String {
        var query = query(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    @concurrent
    public func setKey(_ key: String, for provider: TranscriptionProvider) async throws {
        let item = query(for: provider)
        let status: OSStatus
        if key.isEmpty {
            let deleted = SecItemDelete(item as CFDictionary)
            status = deleted == errSecItemNotFound ? errSecSuccess : deleted
        } else {
            let data = Data(key.utf8)
            let updated = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if updated == errSecItemNotFound {
                var added = item
                added[kSecAttrAccessible as String] = accessibility
                added[kSecValueData as String] = data
                status = SecItemAdd(added as CFDictionary, nil)
            } else {
                status = updated
            }
        }
        guard status == errSecSuccess else {
            throw DictationError("Couldn’t save the API key in Keychain (\(status)).")
        }
    }

    private func query(for provider: TranscriptionProvider) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account(for: provider),
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }
}

/// Keeps keys in user defaults, for development builds that shouldn't touch
/// the keychain, or an app group shared with an extension.
public struct UserDefaultsDictationKeyStore: DictationKeyStore {
    private let suiteName: String?
    private let prefix: String

    /// - Parameters:
    ///   - suiteName: An app group's suite, or nil for the standard defaults.
    ///   - prefix: Put before `<provider>-api-key` to name each default.
    public init(suiteName: String? = nil, prefix: String = "dictation.") {
        self.suiteName = suiteName
        self.prefix = prefix
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    private func name(for provider: TranscriptionProvider) -> String {
        prefix + KeychainDictationKeyStore.account(for: provider)
    }

    public func key(for provider: TranscriptionProvider) async -> String {
        defaults.string(forKey: name(for: provider)) ?? ""
    }

    public func setKey(_ key: String, for provider: TranscriptionProvider) async throws {
        defaults.set(key.isEmpty ? nil : key, forKey: name(for: provider))
    }
}
