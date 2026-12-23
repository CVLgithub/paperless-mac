import Foundation

/// Decides whether to load again when someone comes back to the app or wakes the computer.
///
/// At most once for each return, only after a longer absence, and never while something is not saved:
/// the refresh then waits for the next return.
public struct ReturnRefreshPlan {
    public static let minimumAbsence: TimeInterval = 5 * 60
    /// Between two attempts, for a server that cannot be reached.
    public static let minimumDistance: TimeInterval = 60
    /// Right after waking there often is no network yet.
    public static let retryPause: TimeInterval = 20

    private var leftAt: Date?
    private var lastStart: Date?
    private var isDue = false
    private var isRunning = false
    private var mayRetry = false

    public init() {}

    /// The app is no longer in front, or the computer goes to sleep. The first of the two counts.
    public mutating func left(at now: Date) {
        if leftAt == nil { leftAt = now }
    }

    /// - Returns: Whether to load now. `finished` has to follow.
    public mutating func returned(at now: Date, hasUnsavedInput: Bool) -> Bool {
        if let leftAt = leftAt, now.timeIntervalSince(leftAt) >= Self.minimumAbsence { isDue = true }
        leftAt = nil
        if let lastStart = lastStart, abs(now.timeIntervalSince(lastStart)) < Self.minimumDistance { return false }
        guard start(at: now, hasUnsavedInput: hasUnsavedInput) else { return false }
        mayRetry = true
        return true
    }

    /// - Returns: How long to wait before `retry`, or nil if there is nothing more to do.
    public mutating func finished(hasAnswer: Bool) -> TimeInterval? {
        isRunning = false
        guard !hasAnswer else { return nil }
        isDue = true
        defer { mayRetry = false }
        return mayRetry ? Self.retryPause : nil
    }

    /// - Returns: Whether to load now. `finished` has to follow.
    public mutating func retry(at now: Date, hasUnsavedInput: Bool) -> Bool {
        start(at: now, hasUnsavedInput: hasUnsavedInput)
    }

    private mutating func start(at now: Date, hasUnsavedInput: Bool) -> Bool {
        guard isDue, !isRunning, !hasUnsavedInput else { return false }
        isDue = false
        isRunning = true
        lastStart = now
        return true
    }
}
