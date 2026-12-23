import Foundation

/// Which version of a document was seen last, kept apart for every server and user: document 12 of
/// one server has nothing to do with document 12 of another.
public final class VersionReadMarks {
    /// One map for all servers, as earlier versions of the app wrote it.
    static let sharedKey = "de.cvl.paperless-mac.versionInboxRead"
    public static let demoAccount = "demo"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public static func account(serverURL: String, username: String?) -> String {
        CacheKey.server(PaperlessSession(serverURL: serverURL, token: "", username: username?.lowercased()))
    }

    /// Document ID to the newest version seen. Until an account has marks of its own it starts with
    /// the old ones, so an update of the app does not make everything new again.
    public func marks(for account: String) -> [String: Int] {
        if let own = defaults.dictionary(forKey: Self.key(for: account)) as? [String: Int] { return own }
        guard account != Self.demoAccount else { return [:] }
        return defaults.dictionary(forKey: Self.sharedKey) as? [String: Int] ?? [:]
    }

    public func save(_ marks: [String: Int], for account: String) {
        defaults.set(marks, forKey: Self.key(for: account))
        // The first account to save owns the old marks; no other server inherits them.
        if account != Self.demoAccount { defaults.removeObject(forKey: Self.sharedKey) }
    }

    private static func key(for account: String) -> String { "\(sharedKey).\(account)" }
}
