import AppKit
import PaperlessCore

/// The grid of the calendar under two fingers: sideways they turn to the next week or month, apart and
/// together they change between both. The grid follows them and springs back if they let go too early.
final class CalendarGestureView: NSView {
    /// 1 for the next page, -1 for the one before.
    var onTurn: ((Int) -> Void)?
    /// Along with the place of the pointer in the window.
    var onChangeView: ((StudiumCalendarView, NSPoint) -> Void)?
    var shownView = StudiumCalendarView.week

    private var swipe = PageSwipe()
    private var pinch = PinchSwitch()
    /// Events of a gesture that may still become scrolling.
    private var keptEvents: [NSEvent] = []
    /// A scroll view hands on what it does not need itself.
    private var isScrolling = false
    /// Where the fingers hold the grid at the moment.
    private var heldPose: SpringPose?
    /// Where the grid was seen when the fingers took hold of it.
    private var startOffset = 0.0

    /// How far a new page comes from.
    private static let travel = 80.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Events

    override func scrollWheel(with event: NSEvent) {
        handleScroll(event) { super.scrollWheel(with: $0) }
    }

    /// - Parameter scroll: What the asking view does with an event that is no swipe.
    func handleScroll(_ event: NSEvent, scroll: (NSEvent) -> Void) {
        guard !isScrolling else { return scroll(event) }
        let step = swipe.step(
            PageSwipe.Phase(event), x: Double(event.scrollingDeltaX), y: Double(event.scrollingDeltaY),
            at: event.timestamp, width: Double(bounds.width)
        )
        guard step != .wait else {
            keptEvents.append(event)
            return
        }
        let events = keptEvents + [event]
        keptEvents = []
        switch step {
        case .scroll:
            isScrolling = true
            events.forEach(scroll)
            isScrolling = false
        case .drag(let way):
            if heldPose == nil { startOffset = layer.map { Motion.seenPose(of: $0).x } ?? 0 }
            hold(SpringPose(x: startOffset + PageSwipe.resisted(way)))
        case .turn(let direction):
            turn(direction)
        case .settle:
            settle()
        case .wait, .ignore:
            break
        }
    }

    /// Three fingers, if the system settings say so.
    override func swipe(with event: NSEvent) {
        guard event.deltaX != 0 else { return super.swipe(with: event) }
        turn(event.deltaX > 0 ? -1 : 1)
    }

    override func magnify(with event: NSEvent) {
        handlePinch(PinchSwitch.Phase(event), by: Double(event.magnification), at: event.locationInWindow)
    }

    func handlePinch(_ phase: PinchSwitch.Phase, by magnification: Double, at place: NSPoint) {
        switch pinch.step(phase, by: magnification, in: shownView) {
        case .follow(let scale):
            hold(Motion.pose(of: self, scale: scale))
        case .change(let view):
            onChangeView?(view, place)
            // The week comes closer, the month moves away.
            arrive(from: Motion.pose(of: self, scale: view == .week ? 0.94 : 1.05))
        case .settle:
            settle()
        case .ignore:
            break
        }
    }

    // MARK: - Movement

    private func turn(_ direction: Int) {
        onTurn?(direction)
        arrive(from: SpringPose(x: Double(direction) * Self.travel))
    }

    private func hold(_ pose: SpringPose) {
        guard let layer = layer else { return }
        heldPose = pose
        Motion.hold(layer, at: pose)
    }

    private func settle() {
        guard let layer = layer, let pose = heldPose else { return }
        heldPose = nil
        Motion.spring(layer, from: pose, isSeen: true, with: .appear)
    }

    private func arrive(from pose: SpringPose) {
        heldPose = nil
        guard let layer = layer else { return }
        Motion.fade(layer, from: 0.2, to: 1)
        Motion.spring(layer, from: pose, isSeen: true, with: .appear)
    }

    /// The end of a gesture does not reach a page that has just been left.
    private func letGo() {
        heldPose = nil
        keptEvents = []
        swipe = PageSwipe()
        pinch = PinchSwitch()
        Motion.stop(layer)
    }

    override func viewDidHide() {
        super.viewDidHide()
        letGo()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        letGo()
    }
}

/// Scrolls up and down itself and leaves everything else to the calendar around it.
final class CalendarScrollView: OverlayScrollView {
    private weak var gestures: CalendarGestureView?

    init(gestures: CalendarGestureView) {
        self.gestures = gestures
        super.init(frame: .zero)
        horizontalScrollElasticity = .none
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Otherwise AppKit would take over after the first event and the swipe would never arrive here.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    override func scrollWheel(with event: NSEvent) {
        guard let gestures = gestures else { return super.scrollWheel(with: event) }
        gestures.handleScroll(event) { super.scrollWheel(with: $0) }
    }

    override func magnify(with event: NSEvent) {
        gestures?.magnify(with: event)
    }

    override func swipe(with event: NSEvent) {
        gestures?.swipe(with: event)
    }
}

private extension PageSwipe.Phase {
    init(_ event: NSEvent) {
        let phase = event.phase
        if phase.contains(.began) {
            self = .began
        } else if phase.contains(.ended) {
            self = .ended
        } else if phase.contains(.cancelled) {
            self = .cancelled
        } else if phase.contains(.mayBegin) {
            self = .resting
        } else if !phase.isEmpty {
            self = .moved
        } else {
            self = event.momentumPhase.isEmpty ? .wheel : .coasting
        }
    }
}

private extension PinchSwitch.Phase {
    init(_ event: NSEvent) {
        let phase = event.phase
        if phase.contains(.began) {
            self = .began
        } else if phase.contains(.ended) {
            self = .ended
        } else if phase.contains(.cancelled) {
            self = .cancelled
        } else {
            self = .moved
        }
    }
}
