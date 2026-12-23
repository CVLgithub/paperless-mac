import Foundation

/// Bulk actions are only queued by the server when it answers. What has become of them is told later.
public enum BulkAction {
    case edit
    case delete
    case rotate
    case reprocess
    case merge
    case mergeAsVersions

    public enum Outcome: Equatable {
        case done
        /// With the reason, if the server gave one.
        case failed(String?)
        /// Not through within a sensible time.
        case unconfirmed
    }

    /// Followed no longer than this; `ServerTaskWait` says how often the server is asked.
    public static let maximumQuestions = 150

    /// The action itself only starts more tasks, one for each file.
    public var hasFollowUps: Bool {
        switch self {
        case .edit, .delete, .mergeAsVersions: return false
        case .rotate, .reprocess, .merge: return true
        }
    }

    /// - Parameter done: What to say if it worked.
    public func message(for outcome: Outcome, done: String?) -> (text: String, isError: Bool)? {
        switch outcome {
        case .done:
            return done.map { ($0, false) }
        case .failed(let reason):
            let detail = reason.map { ": \($0)" } ?? "."
            return (failure + detail, true)
        case .unconfirmed:
            return ("Der Server ist damit noch nicht fertig. Die Liste zeigt seinen jetzigen Stand.", true)
        }
    }

    private var failure: String {
        switch self {
        case .edit: return "Die Änderung wurde nicht übernommen"
        case .delete: return "Die Dokumente wurden nicht in den Papierkorb verschoben"
        case .rotate: return "Die Dokumente wurden nicht gedreht"
        case .reprocess: return "Die Dokumente wurden nicht neu verarbeitet"
        case .merge, .mergeAsVersions: return "Die Dokumente wurden nicht zusammengeführt"
        }
    }
}
