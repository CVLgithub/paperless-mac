import Foundation

extension PaperlessSession {
    /// Whether a new login is for the account that is signed in now. Only then may changes that were made
    /// before be saved with it: document numbers of another account or server mean other documents.
    /// - Parameter username: What the server calls the current user. The name kept with the login may be
    ///   the one shown in the app ("Erika Muster"), so without an answer of the server nobody knows.
    public func isRenewed(by login: PaperlessSession, username: String?) -> Bool {
        guard let username = username, !username.isEmpty else { return false }
        return login.serverURL == serverURL && login.username == username
    }
}
