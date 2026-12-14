import Foundation
#if canImport(Security)
import Security
#endif

/// Where a provider's API key was found, in priority order.
enum APIKeySource: String, Equatable, Sendable {
    case keychain = "Keychain (saved in the app)"
    case simulatorFallback = "Simulator fallback (UserDefaults)"
    case schemeEnvironment = "Xcode scheme environment variable"
    case infoPlist = "Info.plist (Secrets.xcconfig)"
}

/// Stores one API key per provider in the iOS Keychain (`kSecClassGenericPassword`).
///
/// - service: "ClefVoice.LLM"
/// - account: the provider's raw value ("FAU LLM", "ChatGPT", "Gemini")
///
/// Unsigned iOS Simulator builds can lack Keychain entitlements, and the Keychain then answers
/// `errSecMissingEntitlement` (-34018). In that case only, the key goes to UserDefaults instead.
/// That fallback is less secure and is meant for simulator testing, not for real devices.
enum KeychainStore {
    static let service = "ClefVoice.LLM"
    /// errSecMissingEntitlement
    static let missingEntitlement: Int32 = -34018

    private static let fallbackPrefix = "clefvoice.llm.keyFallback."

    static func fallbackDefaultsKey(for provider: LLMProvider) -> String {
        fallbackPrefix + provider.rawValue.replacingOccurrences(of: " ", with: "")
    }

    // MARK: Read

    /// The key saved in the app for this provider (Keychain, or the simulator fallback), if any.
    static func read(for provider: LLMProvider, defaults: UserDefaults = .standard) -> (key: String, source: APIKeySource)? {
        #if canImport(Security)
        var query = baseQuery(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess,
           let data = item as? Data,
           let text = String(data: data, encoding: .utf8),
           let key = cleaned(text) {
            return (key, .keychain)
        }
        if status == missingEntitlement, let key = fallbackRead(for: provider, defaults: defaults) {
            return (key, .simulatorFallback)
        }
        return nil
        #else
        if let key = fallbackRead(for: provider, defaults: defaults) {
            return (key, .simulatorFallback)
        }
        return nil
        #endif
    }

    // MARK: Save

    /// Saves (or replaces) the key for one provider. Returns false if it couldn't be stored anywhere.
    @discardableResult
    static func save(_ rawKey: String, for provider: LLMProvider, defaults: UserDefaults = .standard) -> Bool {
        guard let key = cleaned(rawKey) else { return false }
        #if canImport(Security)
        let data = Data(key.utf8)
        let query = baseQuery(for: provider)

        let updateStatus = SecItemUpdate(query as CFDictionary,
                                         [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess {
            defaults.removeObject(forKey: fallbackDefaultsKey(for: provider))
            return true
        }
        if updateStatus == missingEntitlement {
            fallbackSave(key, for: provider, defaults: defaults)
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                defaults.removeObject(forKey: fallbackDefaultsKey(for: provider))
                return true
            }
            if addStatus == missingEntitlement {
                fallbackSave(key, for: provider, defaults: defaults)
                return true
            }
        }
        return false
        #else
        fallbackSave(key, for: provider, defaults: defaults)
        return true
        #endif
    }

    // MARK: Delete

    /// Deletes the in-app key for one provider (Keychain and simulator fallback).
    /// Keys from the scheme or xcconfig can't be deleted here.
    static func delete(for provider: LLMProvider, defaults: UserDefaults = .standard) {
        #if canImport(Security)
        SecItemDelete(baseQuery(for: provider) as CFDictionary)
        #endif
        defaults.removeObject(forKey: fallbackDefaultsKey(for: provider))
    }

    // MARK: Helpers

    #if canImport(Security)
    private static func baseQuery(for provider: LLMProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
    }
    #endif

    private static func fallbackRead(for provider: LLMProvider, defaults: UserDefaults) -> String? {
        cleaned(defaults.string(forKey: fallbackDefaultsKey(for: provider)) ?? "")
    }

    private static func fallbackSave(_ key: String, for provider: LLMProvider, defaults: UserDefaults) {
        defaults.set(key, forKey: fallbackDefaultsKey(for: provider))
    }

    /// Trims spaces and rejects empty values and un-substituted "$(NAME)" placeholders.
    static func cleaned(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
        return trimmed
    }
}

// MARK: - API key lookup

/// Finds the API key for a provider, in this order:
/// 1. In-app Settings: the Keychain (or the simulator UserDefaults fallback)
/// 2. Xcode scheme environment variables (FAULLM_API_KEY, CHATGPT_API_KEY, GEMINI_API_KEY)
/// 3. Info.plist, filled from Config/Secrets.xcconfig at build time
enum APIKeyResolver {
    static func resolve(for provider: LLMProvider,
                        defaults: UserDefaults = .standard,
                        environment: [String: String] = ProcessInfo.processInfo.environment,
                        infoPlist: [String: Any]? = Bundle.main.infoDictionary) -> (key: String, source: APIKeySource)? {
        if let stored = KeychainStore.read(for: provider, defaults: defaults) {
            return stored
        }
        for name in provider.configKeyNames {
            if let value = environment[name], let key = KeychainStore.cleaned(value) {
                return (key, .schemeEnvironment)
            }
        }
        for name in provider.configKeyNames {
            if let value = infoPlist?[name] as? String, let key = KeychainStore.cleaned(value) {
                return (key, .infoPlist)
            }
        }
        return nil
    }

    static func hasKey(for provider: LLMProvider) -> Bool {
        resolve(for: provider) != nil
    }
}
