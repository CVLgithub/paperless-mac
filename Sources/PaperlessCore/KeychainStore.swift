import Foundation
import Security

public protocol TokenStoreProtocol {
    func saveToken(_ token: String, forServer serverURL: String) throws
    func loadToken(forServer serverURL: String) -> String?
    func deleteToken(forServer serverURL: String)
}

public enum KeychainError: Error, LocalizedError {
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Schlüsselbund-Fehler (Code \(status))."
        }
    }
}

/// Stores Paperless API tokens exclusively in the macOS Keychain — never in UserDefaults or logs.
public final class KeychainTokenStore: TokenStoreProtocol {
    public static let defaultService = "de.cvl.paperless-mac.token"

    private let service: String

    public init(service: String = KeychainTokenStore.defaultService) {
        self.service = service
    }

    public func saveToken(_ token: String, forServer serverURL: String) throws {
        let account = PaperlessSession.normalizeServerURL(serverURL)
        guard let data = token.data(using: .utf8) else { return }

        deleteToken(forServer: account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Paperless-ngx API Token",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
            kSecValueData as String: data
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func loadToken(forServer serverURL: String) -> String? {
        let account = PaperlessSession.normalizeServerURL(serverURL)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteToken(forServer serverURL: String) {
        let account = PaperlessSession.normalizeServerURL(serverURL)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Persists non-secret app preferences (server URL, login name, display name, glass toggle, display mode).
public final class AppPreferences {
    public static let defaultServerURL = "https://paperless.pi"

    private enum Keys {
        static let serverURL = "paperless.serverURL"
        static let username = "paperless.username"
        static let displayName = "paperless.displayName"
        static let glassEnabled = "paperless.glassEnabled"
        static let displayMode = "paperless.displayMode"
        static let appearance = "paperless.appearance"
        static let pdfTextSize = "paperless.pdfTextSize"
        static let menuBarItemShown = "paperless.menuBarItemShown"
        static let pdfTwoPages = "paperless.pdfTwoPages"
        static let offlineRetention = "paperless.offlineRetention"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var serverURL: String {
        get {
            let stored = defaults.string(forKey: Keys.serverURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty == false) ? stored! : Self.defaultServerURL
        }
        set {
            let normalized = PaperlessSession.normalizeServerURL(newValue)
            defaults.set(normalized.isEmpty ? Self.defaultServerURL : normalized, forKey: Keys.serverURL)
        }
    }

    /// The name to log in with.
    public var username: String? {
        get { defaults.string(forKey: Keys.username) }
        set { defaults.set(newValue, forKey: Keys.username) }
    }

    /// The name shown for the user, such as "Erika Mustermann". Not good for logging in.
    public var displayName: String? {
        get { defaults.string(forKey: Keys.displayName) }
        set { defaults.set(newValue, forKey: Keys.displayName) }
    }

    /// Notes who is logged in. The shown name of another account does not stay.
    public func rememberAccount(serverURL new: String, username newName: String) {
        let isSame = PaperlessSession.normalizeServerURL(new) == serverURL
            && username?.lowercased() == newName.lowercased()
        serverURL = new
        username = newName
        if !isSame { displayName = nil }
    }

    public var glassEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.glassEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.glassEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.glassEnabled)
        }
    }

    /// Whether there is an item at the right of the menu bar, which also keeps the app running without a window.
    public var menuBarItemShown: Bool {
        get { defaults.object(forKey: Keys.menuBarItemShown) == nil || defaults.bool(forKey: Keys.menuBarItemShown) }
        set { defaults.set(newValue, forKey: Keys.menuBarItemShown) }
    }

    public var displayMode: String {
        get { defaults.string(forKey: Keys.displayMode) ?? "grid" }
        set { defaults.set(newValue, forKey: Keys.displayMode) }
    }

    public var appearance: String {
        get { defaults.string(forKey: Keys.appearance) ?? "system" }
        set { defaults.set(newValue, forKey: Keys.appearance) }
    }

    /// Size of the last text note in the PDF editor.
    public var pdfTextSize: Double {
        get {
            let stored = defaults.double(forKey: Keys.pdfTextSize)
            return PDFTextNote.allowedSizes.contains(stored) ? stored : PDFTextNote.defaultSize
        }
        set { defaults.set(newValue, forKey: Keys.pdfTextSize) }
    }

    /// Two pages side by side in every document.
    public var pdfTwoPages: Bool {
        get { defaults.bool(forKey: Keys.pdfTwoPages) }
        set { defaults.set(newValue, forKey: Keys.pdfTwoPages) }
    }

    /// How long documents are kept locally automatically for offline access.
    public var offlineRetention: OfflineRetention {
        get {
            guard let raw = defaults.string(forKey: Keys.offlineRetention),
                  let retention = OfflineRetention(rawValue: raw) else {
                return OfflineRetention.defaultValue
            }
            return retention
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.offlineRetention)
        }
    }
}
