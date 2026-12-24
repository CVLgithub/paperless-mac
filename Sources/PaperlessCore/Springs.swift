import CoreGraphics
import Foundation

/// A spring in the terms people think in: how long it takes and how much it swings.
public struct Spring: Equatable {
    /// Seconds of one swing without damping.
    public let response: Double
    /// 1 comes to rest without swinging, smaller values pass the goal a little.
    public let damping: Double

    public init(response: Double, damping: Double) {
        self.response = response
        self.damping = damping
    }

    /// Markers that glide to the chosen entry, buttons that come back after a click.
    public static let marker = Spring(response: 0.28, damping: 0.86)
    /// Bars, toasts, popovers and pages that appear.
    public static let appear = Spring(response: 0.36, damping: 0.80)
    /// Sidebar, inspector and a document that opens from its card.
    public static let shell = Spring(response: 0.42, damping: 0.92)

    // For a mass of 1, as `CASpringAnimation` wants them.
    public var stiffness: Double { frequency * frequency }
    public var friction: Double { 2 * damping * frequency }

    /// The fastest start, in ways per second, that does not carry a movement visibly past its goal.
    public var calmStart: Double { damping * frequency }

    private var frequency: Double { 2 * .pi / response }
    private var swing: Double { frequency * max(1 - damping * damping, 1e-6).squareRoot() }

    /// Share of the way after `time` seconds. `speed` is the speed at the start, in ways per second.
    public func progress(at time: Double, speed: Double = 0) -> Double {
        guard time > 0 else { return 0 }
        let decay = damping * frequency
        return 1 - exp(-decay * time) * (cos(swing * time) + (decay - speed) / swing * sin(swing * time))
    }

    /// Ways per second after `time` seconds.
    public func speed(at time: Double, speed: Double = 0) -> Double {
        guard time > 0 else { return speed }
        let decay = damping * frequency
        let factor = (decay - speed) / swing
        return exp(-decay * time)
            * ((decay - factor * swing) * cos(swing * time) + (decay * factor + swing) * sin(swing * time))
    }

    /// Seconds until this share of the way is done for the first time. Never longer than the whole way takes.
    public func time(toReach share: Double) -> Double {
        guard share > 0 else { return 0 }
        // Up to its first turn the movement only goes forward.
        var early = 0.0, late = Double.pi / swing
        for _ in 0..<30 {
            let middle = (early + late) / 2
            if progress(at: middle) < min(share, 1) { early = middle } else { late = middle }
        }
        return late
    }

    /// Seconds until less than a thousandth of the way is left.
    public func settlingTime(speed: Double = 0) -> Double {
        let factor = (damping * frequency - speed) / swing
        return log(1000 * (1 + factor * factor).squareRoot()) / (damping * frequency)
    }
}

/// A movement on its way: from where to where, with what speed it began and when.
/// A new goal in the middle of it starts at the visible place and keeps the speed.
public struct SpringRun: Equatable {
    /// In ways per second. Only reached if the new goal lies next to the visible place, where the way is close to 0.
    static let topSpeed = 60.0

    public let from: [Double]
    public let to: [Double]
    public let speed: Double
    public let start: Double
    public let spring: Spring

    public init(from: [Double], to: [Double], speed: Double = 0, start: Double, spring: Spring) {
        self.from = from
        self.to = to
        self.speed = speed
        self.start = start
        self.spring = spring
    }

    public var duration: Double { spring.settlingTime(speed: speed) }

    public func value(at time: Double) -> [Double] {
        let part = spring.progress(at: time - start, speed: speed)
        return zip(from, to).map { $0 + ($1 - $0) * part }
    }

    public func velocity(at time: Double) -> [Double] {
        guard time - start < duration else { return from.map { _ in 0 } }
        let part = spring.speed(at: time - start, speed: speed)
        return zip(from, to).map { ($1 - $0) * part }
    }

    /// The next movement. `visible` is what the screen shows; only the speed towards the new goal is kept.
    public static func next(
        after former: SpringRun?, visible: [Double], to goal: [Double], at time: Double, spring: Spring
    ) -> SpringRun {
        let way = zip(visible, goal).map { $1 - $0 }
        let length = way.reduce(0) { $0 + $1 * $1 }
        guard let former = former, length > 0, former.from.count == goal.count else {
            return SpringRun(from: visible, to: goal, start: time, spring: spring)
        }
        let along = zip(former.velocity(at: time), way).reduce(0) { $0 + $1.0 * $1.1 } / length
        return SpringRun(
            from: visible, to: goal, speed: min(topSpeed, max(-topSpeed, along)), start: time, spring: spring
        )
    }

    /// Goes on with the speed of the fingers that let go, in units per second. However fast they were, it
    /// does not shoot past the goal.
    public static func thrown(
        _ velocity: [Double], visible: [Double], to goal: [Double], at time: Double, spring: Spring
    ) -> SpringRun {
        let way = zip(visible, goal).map { $1 - $0 }
        let length = way.reduce(0) { $0 + $1 * $1 }
        let along = length > 0 ? zip(velocity, way).reduce(0) { $0 + $1.0 * $1.1 } / length : 0
        let top = spring.calmStart
        return SpringRun(from: visible, to: goal, speed: min(top, max(-top, along)), start: time, spring: spring)
    }
}

/// Where a view is drawn compared to its place: scaled around its centre and moved.
/// AppKit turns its layers around a corner, so the way to the centre is part of the numbers.
public struct SpringPose: Equatable {
    public let scale: Double
    public let x: Double
    public let y: Double

    public init(scale: Double = 1, x: Double = 0, y: Double = 0) {
        self.scale = scale
        self.x = x
        self.y = y
    }

    public static let atRest = SpringPose()

    /// Numbers for a layer of this size that turns around `anchor`, from 0 to 1.
    public static func centered(scale: Double, x: Double = 0, y: Double = 0, size: CGSize, anchor: CGPoint) -> SpringPose {
        SpringPose(
            scale: scale,
            x: x + (0.5 - Double(anchor.x)) * Double(size.width) * (1 - scale),
            y: y + (0.5 - Double(anchor.y)) * Double(size.height) * (1 - scale)
        )
    }

    /// Puts a layer with the frame `target` onto `source`. The width decides about the size.
    public static func covering(_ source: CGRect, from target: CGRect, anchor: CGPoint) -> SpringPose {
        guard target.width > 0, source.width > 0 else { return atRest }
        return centered(
            scale: Double(source.width / target.width),
            x: Double(source.midX - target.midX), y: Double(source.midY - target.midY),
            size: target.size, anchor: anchor
        )
    }

    /// A pressed button gets at most 4 % smaller and never by more than 4 points.
    public static func pressedScale(width: CGFloat) -> Double {
        width > 0 ? max(0.96, 1 - 4 / Double(width)) : 1
    }
}

/// Text beside an edge that passes it, like the names in a sidebar that gets narrow: it is gone before
/// the edge would cut it off, and comes back only once there is room again.
public struct EdgeFade: Equatable {
    public let delay: Double
    public let duration: Double

    static let longest = 0.14
    /// Two or three pictures of the display; anything shorter is a jump.
    static let shortest = 0.04

    /// - Parameter textEnd: Right end of the text, on the same scale as the places of the edge.
    public static func compute(textEnd: Double, edgeFrom start: Double, to end: Double, with spring: Spring) -> EdgeFade {
        guard end != start else { return EdgeFade(delay: 0, duration: longest) }
        let passage = spring.time(toReach: (textEnd - start) / (end - start))
        return end < start
            ? EdgeFade(delay: 0, duration: min(longest, max(shortest, passage)))
            : EdgeFade(delay: passage, duration: longest)
    }
}

/// What a card does if the layout has given it another place.
public enum LayoutStep: Equatable {
    case stays, glides
    /// It is in another row now. On its way there it would fly across the others.
    case appears

    public static func between(_ old: CGRect, _ new: CGRect) -> LayoutStep {
        if abs(new.midY - old.midY) > min(old.height, new.height) / 2 { return .appears }
        let changes = [new.minX - old.minX, new.minY - old.minY, new.width - old.width, new.height - old.height]
        return changes.contains { abs($0) > 0.01 } ? .glides : .stays
    }
}

/// Whether something floating is there. It counts as shown or hidden at once; only the way there takes time.
public struct Presence: Equatable {
    public enum Stage: Equatable { case hidden, appearing, shown, disappearing }

    public private(set) var stage: Stage
    /// Every change of mind makes the end of the former movement worthless.
    public private(set) var turn = 0

    public init(isShown: Bool) { stage = isShown ? .shown : .hidden }

    public var isShown: Bool { stage == .appearing || stage == .shown }
    /// Nothing can be clicked that is about to leave.
    public var takesClicks: Bool { isShown }

    /// False if it already is or gets that way.
    public mutating func setShown(_ shown: Bool, animated: Bool) -> Bool {
        guard shown != isShown else { return false }
        turn += 1
        if animated { stage = shown ? .appearing : .disappearing } else { stage = shown ? .shown : .hidden }
        return true
    }

    /// Called at the end of the movement that began with this `turn`. True if the view has to be hidden now.
    public mutating func finish(turn finished: Int) -> Bool {
        guard finished == turn else { return false }
        if stage == .appearing { stage = .shown }
        guard stage == .disappearing else { return false }
        stage = .hidden
        return true
    }
}
