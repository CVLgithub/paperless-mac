import AppKit
import PaperlessCore

/// Keeps what the item in the menu bar shows up to date, also while the window is closed. The numbers
/// themselves are part of the state of the app; here are only the first documents and the next events.
final class MenuBarFeed {
    static let mostDocuments = 5
    /// The window comes first when the app starts, and has the server to itself until then.
    private static let startPause: TimeInterval = 8
    /// Right after waking there often is no network yet.
    private static let wakePause: TimeInterval = 15

    private(set) var inbox: [PaperlessDocument] = []
    private(set) var events: [StudiumEvent] = []
    /// When the numbers were right for the last time.
    private(set) var lastAnswer: Date?
    private(set) var isReachable = true

    private let state: AppState
    private let onChange: () -> Void
    private var plan = MenuBarRefreshPlan()
    private var timer: Timer?
    private var startItem: DispatchWorkItem?
    /// The number of documents in the inbox when its first ones were loaded.
    private var knownInboxCount: Int?

    init(state: AppState, onChange: @escaping () -> Void) {
        self.state = state
        self.onChange = onChange

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionDidChange), name: .paperlessSessionDidChange, object: state)
        center.addObserver(self, selector: #selector(stateDidChange), name: .paperlessStateDidChange, object: state)
        center.addObserver(self, selector: #selector(studyDidChange), name: .paperlessStudiumDidChange, object: state)
        center.addObserver(self, selector: #selector(loginDidExpire), name: .paperlessUnauthorized, object: state)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )

        let timer = Timer(timeInterval: MenuBarRefreshPlan.pause, repeats: true) { [weak self] _ in self?.refresh(.timer) }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        start()
    }

    deinit {
        timer?.invalidate()
        startItem?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func refresh(_ reason: MenuBarRefreshPlan.Reason) {
        guard state.isDemoMode || state.session != nil, !state.isSessionExpired else { return }
        let now = Date()
        guard let scope = plan.begin(reason, at: now, day: StudiumLogic.toDateKey(now)) else { return }
        let epoch = state.sessionEpoch.current
        state.refreshCounters { [weak self] hasAnswer in
            guard let self = self, self.state.sessionEpoch.isCurrent(epoch) else { return }
            self.plan.finished(hasAnswer: hasAnswer)
            self.isReachable = hasAnswer
            if hasAnswer {
                self.lastAnswer = Date()
                self.loadInbox()
                if scope == .everything {
                    self.loadEvents()
                    self.state.refreshStudiumSummary()
                }
            }
            self.onChange()
        }
    }

    private func start() {
        startItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh(.demanded) }
        startItem = item
        // The notification comes before the new account is there.
        DispatchQueue.main.asyncAfter(deadline: .now() + (state.isDemoMode ? 0.1 : Self.startPause), execute: item)
    }

    /// Nothing of the former account may stay.
    @objc private func sessionDidChange() {
        plan = MenuBarRefreshPlan()
        inbox = []
        events = []
        lastAnswer = nil
        isReachable = true
        knownInboxCount = nil
        onChange()
        DispatchQueue.main.async { [weak self] in self?.start() }
    }

    @objc private func stateDidChange() {
        // Documents were filed in the window, or new ones have arrived.
        if let known = knownInboxCount, known != state.inboxCount { loadInbox() }
        onChange()
    }

    @objc private func studyDidChange() {
        if lastAnswer != nil { loadEvents() }
    }

    @objc private func loginDidExpire() { onChange() }

    @objc private func didWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakePause) { [weak self] in self?.refresh(.demanded) }
    }

    private func loadInbox() {
        knownInboxCount = state.inboxCount
        guard state.inboxCount > 0 else {
            inbox = []
            return
        }
        state.fetchInboxDocuments(limit: Self.mostDocuments) { [weak self] result in
            guard let self = self, case .success(let documents) = result, documents != self.inbox else { return }
            self.inbox = documents
            self.onChange()
        }
    }

    /// A server without the study pages answers with an error: then there are simply no events.
    private func loadEvents() {
        let today = Date()
        let end = StudiumLogic.addDays(today, days: MenuBarContent.daysAhead)
        state.fetchStudiumCalendar(
            start: StudiumLogic.toDateKey(today), end: StudiumLogic.toDateKey(end)
        ) { [weak self] result in
            guard let self = self, case .success(let answer) = result, answer.events != self.events else { return }
            self.events = answer.events
            self.onChange()
        }
    }
}
