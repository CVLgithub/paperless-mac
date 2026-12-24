import Foundation

/// Decides when the numbers behind the item in the menu bar are asked for again. They have to be right
/// without the window, but may not keep server and network busy.
public struct MenuBarRefreshPlan {
    public static let pause: TimeInterval = 5 * 60
    /// The longest pause while the server cannot be reached.
    public static let longestPause: TimeInterval = 30 * 60
    /// Whoever opens the menu wants to see what is true now.
    public static let freshness: TimeInterval = 60
    /// Events and problems take several requests and change seldom.
    public static let studyPause: TimeInterval = 30 * 60

    public enum Scope: Equatable {
        case counters
        /// Events and problems of the study pages as well.
        case everything
    }

    public enum Reason {
        case timer
        case menuOpened
        /// The user asked for it, or nothing is known yet.
        case demanded
    }

    private var lastStart: Date?
    private var lastStudy: (start: Date, day: String)?
    private var failures = 0
    private var isRunning = false

    public init() {}

    /// - Parameter day: Today, because at midnight other events count.
    /// - Returns: What to load now, or nil. `finished` has to follow.
    public mutating func begin(_ reason: Reason, at now: Date, day: String) -> Scope? {
        guard !isRunning, isDue(reason, at: now) else { return nil }
        isRunning = true
        lastStart = now
        if reason != .demanded, let last = lastStudy, last.day == day, !hasPassed(Self.studyPause, since: last.start, at: now) {
            return .counters
        }
        lastStudy = (now, day)
        return .everything
    }

    public mutating func finished(hasAnswer: Bool) {
        isRunning = false
        failures = hasAnswer ? 0 : failures + 1
        // Nothing of it has arrived.
        if !hasAnswer { lastStudy = nil }
    }

    private func isDue(_ reason: Reason, at now: Date) -> Bool {
        guard let last = lastStart else { return true }
        switch reason {
        case .demanded: return true
        case .menuOpened: return hasPassed(Self.freshness, since: last, at: now)
        case .timer:
            return hasPassed(min(Self.longestPause, Self.pause * Double(1 << min(failures, 4))), since: last, at: now)
        }
    }

    /// A timer may come a little early or late. A clock that was set back must not stop everything.
    private func hasPassed(_ pause: TimeInterval, since start: Date, at now: Date) -> Bool {
        let distance = now.timeIntervalSince(start)
        return distance < 0 || distance >= pause * 0.9
    }
}
