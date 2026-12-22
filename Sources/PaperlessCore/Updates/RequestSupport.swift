import Foundation

/// Lets several callers wait for one running request.
public final class RequestBundler<Key: Hashable, Value> {
    public typealias Waiter = (Value) -> Void

    private let lock = NSLock()
    private var waiters: [Key: [UUID: Waiter]] = [:]

    public init() {}

    /// Returns `true` for the caller that has to start the request.
    @discardableResult
    public func join(_ key: Key, id: UUID = UUID(), waiter: @escaping Waiter) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let isFirst = waiters[key] == nil
        waiters[key, default: [:]][id] = waiter
        return isFirst
    }

    /// Returns `true` when nobody waits any more and the request can be stopped.
    @discardableResult
    public func leave(_ key: Key, id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var remaining = waiters[key], remaining.removeValue(forKey: id) != nil else { return false }
        waiters[key] = remaining.isEmpty ? nil : remaining
        return remaining.isEmpty
    }

    public func finish(_ key: Key, with value: Value) {
        lock.lock()
        let finished = waiters.removeValue(forKey: key)
        lock.unlock()
        finished?.values.forEach { $0(value) }
    }

    public func isRunning(_ key: Key) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return waiters[key] != nil
    }
}

/// Remembers failed keys for a short time so a broken resource is not requested on every scroll.
public final class FailureMemo<Key: Hashable> {
    private let lock = NSLock()
    private let lifetime: TimeInterval
    private let limit: Int
    private var failures: [Key: Date] = [:]

    public init(lifetime: TimeInterval = 60, limit: Int = 500) {
        self.lifetime = lifetime
        self.limit = limit
    }

    public func recordFailure(_ key: Key, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        if failures.count >= limit {
            failures = failures.filter { now.timeIntervalSince($0.value) < lifetime }
            if failures.count >= limit { failures.removeAll() }
        }
        failures[key] = now
    }

    public func failedRecently(_ key: Key, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let date = failures[key] else { return false }
        if now.timeIntervalSince(date) < lifetime { return true }
        failures[key] = nil
        return false
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        failures.removeAll()
    }
}

/// Runs at most `limit` jobs at the same time, in the order they were added.
/// Use it from one thread only; a job calls its `done` on that thread as well.
public final class JobLimiter {
    public typealias Job = (_ done: @escaping () -> Void) -> Void

    private let limit: Int
    private var waiting: [Job] = []
    private var running = 0

    public init(limit: Int) {
        self.limit = max(1, limit)
    }

    public var runningCount: Int { running }
    public var waitingCount: Int { waiting.count }

    public func add(_ job: @escaping Job) {
        waiting.append(job)
        startNext()
    }

    private func startNext() {
        while running < limit, !waiting.isEmpty {
            running += 1
            let job = waiting.removeFirst()
            var isDone = false
            job { [weak self] in
                guard !isDone else { return }
                isDone = true
                self?.running -= 1
                self?.startNext()
            }
        }
    }
}

/// Holds the login where requests on any queue can read it.
public final class SessionBox {
    private let lock = NSLock()
    private var stored: PaperlessSession?

    public init() {}

    public var session: PaperlessSession? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}

/// Tells answers of the current session from answers that belong to an earlier one.
public final class SessionEpoch {
    public struct Ticket: Equatable {
        fileprivate let number: Int
    }

    private let lock = NSLock()
    private var number = 0

    public init() {}

    public var current: Ticket {
        lock.lock()
        defer { lock.unlock() }
        return Ticket(number: number)
    }

    /// Call on login, logout and server change.
    public func advance() {
        lock.lock()
        number += 1
        lock.unlock()
    }

    public func isCurrent(_ ticket: Ticket) -> Bool {
        ticket == current
    }
}

/// Lets one refresh run at a time. Calls that come in while it runs lead to exactly one
/// more run afterwards. Use it from one thread only.
public final class RefreshGate {
    private var isRunning = false
    private var isRequestedAgain = false

    public init() {}

    /// Returns `true` if the caller may start now.
    public func begin() -> Bool {
        guard !isRunning else {
            isRequestedAgain = true
            return false
        }
        isRunning = true
        return true
    }

    /// Returns `true` if the refresh has to run once more.
    public func finish() -> Bool {
        isRunning = false
        let again = isRequestedAgain
        isRequestedAgain = false
        return again
    }

    /// Forgets a run whose answer will never be used (session change).
    public func reset() {
        isRunning = false
        isRequestedAgain = false
    }
}

/// Waiting time before a failed request may be repeated: doubles with every failure.
public struct RetryDelay {
    private let first: TimeInterval
    private let longest: TimeInterval
    private var failures = 0
    private var blockedUntil: Date?

    public init(first: TimeInterval = 4, longest: TimeInterval = 60) {
        self.first = first
        self.longest = longest
    }

    public func allowsAttempt(now: Date = Date()) -> Bool {
        guard let blockedUntil = blockedUntil else { return true }
        return now >= blockedUntil
    }

    public mutating func recordFailure(now: Date = Date()) {
        let delay = min(longest, first * pow(2, Double(min(failures, 16))))
        failures += 1
        blockedUntil = now.addingTimeInterval(delay)
    }

    public mutating func reset() {
        failures = 0
        blockedUntil = nil
    }
}
