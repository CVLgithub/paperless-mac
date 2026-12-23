import AppKit
import PaperlessCore

/// Loads again without a word when someone comes back to the app or wakes the Mac.
final class ReturnRefresher {
    private var plan = ReturnRefreshPlan()
    private let hasUnsavedInput: () -> Bool
    private let refresh: (@escaping (Bool) -> Void) -> Void

    /// - Parameter refresh: Calls back on the main thread, with false if the server cannot be reached.
    init(hasUnsavedInput: @escaping () -> Bool, refresh: @escaping (@escaping (Bool) -> Void) -> Void) {
        self.hasUnsavedInput = hasUnsavedInput
        self.refresh = refresh

        let app = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        app.addObserver(self, selector: #selector(didLeave), name: NSApplication.didResignActiveNotification, object: nil)
        app.addObserver(self, selector: #selector(didReturn), name: NSApplication.didBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didLeave), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didReturn), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func didLeave() { plan.left(at: Date()) }

    /// A Mac may wake with another app in front: the return then comes later.
    @objc private func didReturn() {
        guard NSApp.isActive, plan.returned(at: Date(), hasUnsavedInput: hasUnsavedInput()) else { return }
        start()
    }

    private func start() {
        refresh { [weak self] hasAnswer in
            guard let self = self, let pause = self.plan.finished(hasAnswer: hasAnswer) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
                guard let self = self, self.plan.retry(at: Date(), hasUnsavedInput: self.hasUnsavedInput()) else { return }
                self.start()
            }
        }
    }
}
