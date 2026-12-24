import Foundation

/// Tells two fingers that turn the page from two fingers that scroll. A gesture is either one or the
/// other from its first few points until the fingers touch the trackpad again.
public struct PageSwipe {
    public enum Phase {
        /// The fingers lie on the trackpad and have not moved yet.
        case resting
        case began, moved, ended, cancelled
        /// The page would still roll although the fingers have left.
        case coasting
        /// A mouse wheel, which knows no gestures.
        case wheel
    }

    public enum Step: Equatable {
        /// Not clear yet. The event has to be kept.
        case wait
        /// Scrolling, together with all events that were kept.
        case scroll
        /// The page follows the fingers; points to the right.
        case drag(Double)
        /// 1 for the next page, -1 for the one before.
        case turn(Int)
        /// The page goes back to its place.
        case settle
        case ignore
    }

    private enum Axis { case open, sideways, upright }

    /// Points until the direction is clear.
    static let slack = 5.0
    /// Less than this is never meant as a turn.
    static let shortest = 20.0
    /// Seconds before the end that count for the speed.
    static let flickTime = 0.1

    private var axis = Axis.upright
    private var x = 0.0
    private var y = 0.0
    private var way: [(time: Double, x: Double)] = []
    /// Points per second to the right at the moment the fingers left. The page goes on with it.
    public private(set) var speed = 0.0

    public init() {}

    /// - Parameters:
    ///   - x: Points since the last event, positive to the right.
    ///   - width: Of the page. A wide one has to be moved further.
    public mutating func step(_ phase: Phase, x dx: Double, y dy: Double, at time: Double, width: Double) -> Step {
        switch phase {
        case .wheel:
            return .scroll
        case .coasting:
            return axis == .sideways ? .ignore : .scroll
        case .resting, .began:
            axis = .open
            x = 0
            y = 0
            speed = 0
            way = [(time, 0)]
            return phase == .resting ? .wait : move(dx, dy, at: time)
        case .moved:
            return move(dx, dy, at: time)
        case .ended, .cancelled:
            guard axis == .sideways else {
                axis = .upright
                return .scroll
            }
            x += dx
            speed = lastSpeed(at: time)
            return phase == .ended && isTurn(width: width) ? .turn(x < 0 ? 1 : -1) : .settle
        }
    }

    private mutating func move(_ dx: Double, _ dy: Double, at time: Double) -> Step {
        x += dx
        y += dy
        way.append((time, x))
        if axis == .open, (x * x + y * y).squareRoot() >= Self.slack {
            // In doubt it is scrolling: a page that turns by mistake is worse.
            axis = abs(x) > 1.3 * abs(y) ? .sideways : .upright
        }
        switch axis {
        case .open: return .wait
        case .sideways: return .drag(x)
        case .upright: return .scroll
        }
    }

    /// Far enough, or fast enough to get there.
    private func isTurn(width: Double) -> Bool {
        guard abs(x) >= Self.shortest else { return false }
        let goal = x + speed * 0.15
        return goal * x > 0 && abs(goal) >= min(max(width * 0.18, 60), 160)
    }

    private func lastSpeed(at time: Double) -> Double {
        guard let former = way.last(where: { $0.time <= time - Self.flickTime }) ?? way.first else { return 0 }
        return (x - former.x) / max(time - former.time, 0.02)
    }
}

/// Two fingers apart open the week from the month, together they go back to the month.
public struct PinchSwitch {
    public enum Phase { case began, moved, ended, cancelled }

    public enum Step: Equatable {
        /// The page follows the fingers a little.
        case follow(scale: Double)
        case change(StudiumCalendarView)
        case settle
        case ignore
    }

    private enum State { case idle, following, done }

    /// How far the fingers have to go.
    static let apart = 1.25
    static let together = 0.8

    private var state = State.idle
    private var scale = 1.0

    public init() {}

    /// - Parameter magnification: Since the last event, as a share of the size.
    public mutating func step(_ phase: Phase, by magnification: Double, in view: StudiumCalendarView) -> Step {
        switch phase {
        case .began:
            state = .following
            scale = 1
            return follow(magnification, in: view)
        case .moved:
            return state == .following ? follow(magnification, in: view) : .ignore
        case .ended, .cancelled:
            defer { state = .idle }
            return state == .following ? .settle : .ignore
        }
    }

    private mutating func follow(_ magnification: Double, in view: StudiumCalendarView) -> Step {
        scale = max(0.1, scale * (1 + magnification))
        switch view {
        case .month where scale >= Self.apart:
            state = .done
            return .change(.week)
        case .week where scale <= Self.together:
            state = .done
            return .change(.month)
        case .month:
            return .follow(scale: 1 + 0.25 * max(0, scale - 1))
        case .week:
            return .follow(scale: 1 - 0.25 * max(0, 1 - scale))
        }
    }
}
