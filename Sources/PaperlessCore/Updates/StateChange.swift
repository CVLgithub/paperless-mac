import Foundation

/// The parts of the app state that can change independently of each other.
public struct StateChange: OptionSet, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// Login, logout, demo mode, server and user.
    public static let session = StateChange(rawValue: 1 << 0)
    /// Shown page and display mode.
    public static let navigation = StateChange(rawValue: 1 << 1)
    /// Tags, correspondents, types, storage paths, custom fields, saved views.
    public static let lookups = StateChange(rawValue: 1 << 2)
    /// The loaded document list including its total count.
    public static let documents = StateChange(rawValue: 1 << 3)
    /// Bulk selection and selection mode.
    public static let selection = StateChange(rawValue: 1 << 4)
    /// Loading, error and offline state of the document list.
    public static let listStatus = StateChange(rawValue: 1 << 5)
    /// Search text, filters and sorting.
    public static let filters = StateChange(rawValue: 1 << 6)
    /// Sidebar, inspector and glass setting.
    public static let layout = StateChange(rawValue: 1 << 7)
    /// Study badges on documents.
    public static let badges = StateChange(rawValue: 1 << 8)
    /// Statistics and other numbers shown as counters.
    public static let counters = StateChange(rawValue: 1 << 9)
    /// Server tasks.
    public static let tasks = StateChange(rawValue: 1 << 10)
    /// Running uploads.
    public static let uploads = StateChange(rawValue: 1 << 11)
    public static let trash = StateChange(rawValue: 1 << 12)
    public static let versionInbox = StateChange(rawValue: 1 << 13)
    /// The document shown in the detail view.
    public static let openDocument = StateChange(rawValue: 1 << 14)
    /// Study data other than badges.
    public static let studium = StateChange(rawValue: 1 << 15)

    public static let all = StateChange(rawValue: (1 << 16) - 1)
}

/// Collects changes and delivers them once per scheduled pass, so ten changes in one
/// event cost a single update. Use it from one thread only.
public final class ChangeCoalescer {
    private let schedule: (@escaping () -> Void) -> Void
    private let deliver: (StateChange) -> Void
    private var pending: StateChange = []
    private var isScheduled = false

    public init(
        schedule: @escaping (@escaping () -> Void) -> Void,
        deliver: @escaping (StateChange) -> Void
    ) {
        self.schedule = schedule
        self.deliver = deliver
    }

    public var hasPendingChanges: Bool { !pending.isEmpty }

    public func add(_ change: StateChange) {
        guard !change.isEmpty else { return }
        pending.formUnion(change)
        guard !isScheduled else { return }
        isScheduled = true
        schedule { [weak self] in
            self?.isScheduled = false
            self?.flush()
        }
    }

    /// Delivers what is pending right away. Changes made while delivering form the next pass.
    public func flush() {
        guard !pending.isEmpty else { return }
        let change = pending
        pending = []
        deliver(change)
    }
}
