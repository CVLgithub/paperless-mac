import Foundation

/// Decides how often the server is asked about its tasks, and when the documents are worth loading
/// again. Only the numbers of all tasks are known, also those of other users, the mail and the index.
/// One of them may hang for ever, so nothing here waits until all of them are through.
public struct TaskPollPlan: Equatable {
    public struct Step: Equatable {
        /// There is something new to show about the tasks themselves.
        public var countsChanged: Bool
        /// Something was finished: the documents may be different now.
        public var reloadsDocuments: Bool
        /// Seconds until the next question. `nil` ends it.
        public var pause: TimeInterval?
    }

    /// The server may need a moment to list a task it has just accepted.
    static let graceQuestions = 3
    /// A large import finishes something all the time. The more there is to load, the less often.
    static let reloadInterval: TimeInterval = 15
    static let documentsPerInterval = 250
    static let pauses: ClosedRange<TimeInterval> = 4...60
    /// Nothing has moved for so long that nobody waits for it any more.
    static let patience: TimeInterval = 30 * 60
    static let maximumFailures = 10

    private var known: PaperlessTaskStatusCounts?
    private var graceLeft = 0
    private var failures = 0
    private var lastChange = Date.distantPast
    private var lastReload = Date.distantPast
    /// Something was finished, but the documents were not loaded again since.
    private var isReloadDue = false
    /// Something was started here, so it has to show in the end even if its finish was not noticed.
    private var expectsResult = false
    public private(set) var isRunning = false

    public init() {}

    /// Also while it is running already, for another task. Returns the pause before the first question.
    public mutating func start(expectsResult isOwn: Bool, now: Date) -> TimeInterval {
        if !isRunning {
            known = nil
            isReloadDue = false
            expectsResult = false
        }
        isRunning = true
        expectsResult = expectsResult || isOwn
        graceLeft = Self.graceQuestions
        failures = 0
        lastChange = now
        return 1
    }

    public mutating func stop() { self = TaskPollPlan() }

    /// - Parameter counts: All tasks, also those marked as read. Marking them would otherwise look like
    ///   an end, or hide one.
    /// - Parameter loaded: How many documents a reload would fetch.
    public mutating func answered(_ counts: PaperlessTaskStatusCounts, loaded: Int = 0, now: Date) -> Step {
        failures = 0
        if let known = known, Self.finishedSome(from: known, to: counts) { isReloadDue = true }
        let isNew = known != counts
        if isNew { lastChange = now }
        known = counts

        let idle = now.timeIntervalSince(lastChange)
        if counts.inProgress > 0 {
            graceLeft = 0
            if idle >= Self.patience { return finish(countsChanged: isNew, now: now) }
        } else if graceLeft > 0 {
            graceLeft -= 1
        } else {
            return finish(countsChanged: isNew, now: now)
        }

        let interval = Self.reloadInterval * Double(max(1, loaded / Self.documentsPerInterval))
        let untilReload = interval - now.timeIntervalSince(lastReload)
        let reloads = isReloadDue && untilReload <= 0
        if reloads { noteReload(now: now) }
        var pause = counts.inProgress > 0 ? min(max(idle / 4, Self.pauses.lowerBound), Self.pauses.upperBound) : 2
        // A finished document does not wait for the end of an unrelated long pause.
        if isReloadDue { pause = min(pause, max(untilReload, 1)) }
        return Step(countsChanged: isNew, reloadsDocuments: reloads, pause: pause)
    }

    /// The question was not answered. Returns the pause before the next one, or `nil` to give up.
    public mutating func failed() -> TimeInterval? {
        failures += 1
        guard failures < Self.maximumFailures else {
            stop()
            return nil
        }
        return 15
    }

    private mutating func finish(countsChanged: Bool, now: Date) -> Step {
        let reloads = isReloadDue || expectsResult
        stop()
        if reloads { lastReload = now }
        return Step(countsChanged: countsChanged, reloadsDocuments: reloads, pause: nil)
    }

    private mutating func noteReload(now: Date) {
        lastReload = now
        isReloadDue = false
        expectsResult = false
    }

    private static func finishedSome(from old: PaperlessTaskStatusCounts, to new: PaperlessTaskStatusCounts) -> Bool {
        new.completed + new.needsAttention > old.completed + old.needsAttention || new.inProgress < old.inProgress
    }
}
