import Foundation

/// Starts loads step by step, so that what somebody looks at does not share the server with everything
/// else. A step begins once every load of the one before has answered, well or not, and at the latest
/// after `patience`: a load that never answers holds nothing back for good.
///
/// Whoever lets go of it drops the steps that have not begun. Use it from one thread only; a load calls
/// `answered` on that thread as well.
public final class LoadSteps {
    public typealias Load = (_ answered: @escaping () -> Void) -> Void
    public typealias Schedule = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void

    private let steps: [[Load]]
    private let patience: TimeInterval
    private let schedule: Schedule
    private var begunCount = 0

    public init(
        _ steps: [[Load]],
        patience: TimeInterval,
        schedule: @escaping Schedule = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
    ) {
        self.steps = steps
        self.patience = patience
        self.schedule = schedule
    }

    /// Whether some steps are still to come.
    public var isHoldingBack: Bool { begunCount < steps.count }

    public func start() { begin(0) }

    private func begin(_ index: Int) {
        guard index == begunCount, index < steps.count else { return }
        begunCount += 1
        let loads = steps[index]
        guard !loads.isEmpty else { return begin(index + 1) }
        if isHoldingBack { schedule(patience) { [weak self] in self?.begin(index + 1) } }
        var openCount = loads.count
        for load in loads {
            var hasAnswered = false
            load { [weak self] in
                guard !hasAnswered else { return }
                hasAnswered = true
                openCount -= 1
                if openCount == 0 { self?.begin(index + 1) }
            }
        }
    }
}
