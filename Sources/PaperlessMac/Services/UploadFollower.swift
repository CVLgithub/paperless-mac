import AppKit
import PaperlessCore

/// Finds out what the server makes of uploads. Whoever asks for the same one gets the same answer.
/// Used on the main thread only.
final class UploadFollower {
    private let state: AppState
    /// The server works on them one after the other, so there is no use in asking for all of them all the time.
    private let limiter = JobLimiter(limit: 3)
    private var account: SessionEpoch.Ticket
    private var waiting: [String: [(UploadOutcome) -> Void]] = [:]

    init(state: AppState) {
        self.state = state
        account = state.sessionEpoch.current
    }

    /// - Parameter completion: Is not called any more after a login or logout.
    func follow(_ task: String, completion: @escaping (UploadOutcome) -> Void) {
        let state = self.state
        if !state.sessionEpoch.isCurrent(account) {
            account = state.sessionEpoch.current
            waiting = [:]
        }
        waiting[task, default: []].append(completion)
        guard waiting[task]?.count == 1 else { return }
        let account = self.account
        limiter.add { done in
            func end(_ outcome: UploadOutcome) {
                done()
                guard state.sessionEpoch.isCurrent(account) else { return }
                self.waiting.removeValue(forKey: task)?.forEach { $0(outcome) }
            }
            // Another server must not be asked for it.
            guard state.sessionEpoch.isCurrent(account) else { return done() }
            state.waitForServerTasks([task]) { result in
                guard case .success = result else { return end(UploadOutcome(result, document: nil)) }
                state.findNewDocument(of: task) { end(UploadOutcome(result, document: try? $0.get())) }
            }
        }
    }
}
