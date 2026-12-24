import AppKit
import PaperlessCore

/// A week or a month. It is built once, mostly before it is needed, and then only moved into view.
class CalendarPage: NSView {
    private enum Place: Equatable {
        case none, filling
        case fixed(NSSize)
    }

    private var place = Place.none
    private var sides: [NSLayoutConstraint] = []
    fileprivate var isShown = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A page that only passes by takes no clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { isShown ? super.hitTest(point) : nil }

    /// The page shown goes along with the size of the calendar.
    fileprivate func fill(_ host: NSView) {
        move(to: .filling) {
            [
                topAnchor.constraint(equalTo: host.topAnchor),
                leadingAnchor.constraint(equalTo: host.leadingAnchor),
                trailingAnchor.constraint(equalTo: host.trailingAnchor),
                bottomAnchor.constraint(equalTo: host.bottomAnchor)
            ]
        }
    }

    /// Every other page has a size of its own. It neither holds on to the window nor is it laid out
    /// again with every step of a window that changes its size.
    fileprivate func fix(_ size: NSSize, in host: NSView) {
        move(to: .fixed(size)) {
            let height = heightAnchor.constraint(equalToConstant: size.height)
            // Many appointments for whole days may need more than there is.
            height.priority = NSLayoutConstraint.Priority(999)
            return [
                topAnchor.constraint(equalTo: host.topAnchor),
                leadingAnchor.constraint(equalTo: host.leadingAnchor),
                widthAnchor.constraint(equalToConstant: size.width),
                height
            ]
        }
    }

    /// The size it was laid out for; many appointments for whole days may have made it higher.
    fileprivate func isFixed(at size: NSSize) -> Bool { place == .fixed(size) }

    /// No longer the page shown: it keeps the size it has.
    fileprivate func stopFilling(_ host: NSView) {
        if place == .filling { fix(frame.size, in: host) }
    }

    private func move(to new: Place, _ makeSides: () -> [NSLayoutConstraint]) {
        guard new != place else { return }
        place = new
        NSLayoutConstraint.deactivate(sides)
        sides = makeSides()
        NSLayoutConstraint.activate(sides)
    }
}

/// The calendar under two fingers: sideways they pull the next week or month into view, apart and
/// together they change between both. The page follows them and springs back if they let go too early.
///
/// Nothing is built between the last movement of the fingers and the first of the page: whatever that
/// takes, the screen would stand still for it. So the pages have to be ready before.
final class CalendarGestureView: NSView {
    /// 1 for the next page, -1 for the one before. Has to `show` it.
    var onTurn: ((Int) -> Void)?
    /// Along with the place of the pointer in the window. Has to `show` the other view.
    var onChangeView: ((StudiumCalendarView, NSPoint) -> Void)?
    /// Two fingers have begun to pinch at this place, but nothing moves yet.
    var onPinch: ((NSPoint) -> Void)?
    /// The page on this side, which the fingers begin to pull into view.
    var pageBeside: ((Int) -> CalendarPage?)?
    /// Nobody sees the calendar any more.
    var onHide: (() -> Void)?
    var shownView = StudiumCalendarView.week

    private(set) var page: CalendarPage?

    /// A page that is seen along with the one shown, for as long as they move.
    private struct Companion {
        let page: CalendarPage
        /// 1 to the right of the page shown, -1 to the left, 0 in the same place while it fades out.
        let side: Int
    }
    private var companions: [Companion] = []

    private var swipe = PageSwipe()
    private var pinch = PinchSwitch()
    /// Events of a gesture that may still become scrolling.
    private var keptEvents: [NSEvent] = []
    /// A scroll view hands on what it does not need itself.
    private var isScrolling = false
    /// Where the fingers hold the page at the moment.
    private var heldPose: SpringPose?
    /// Where the page was seen when the fingers took hold of it.
    private var startOffset = 0.0
    /// Every new movement makes the end of the former one worthless.
    private var movement = 0
    private var lastTouch = -Double.infinity

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Pages

    /// Fingers move or scroll the page. Anything that takes a while would be seen now.
    var isInUse: Bool { heldPose != nil || CACurrentMediaTime() - lastTouch < 0.3 }

    /// Shows a page at once.
    /// - Parameter goesOn: It shows the same days as the one before, so a movement is not interrupted.
    func show(_ new: CalendarPage, goesOn: Bool) {
        guard new !== page else { return }
        if !goesOn { rest() }
        let former = page
        page = new
        takeIn(new)
        new.isShown = true
        new.fill(self)
        new.setIsHidden(false)
        guard let former = former else { return }
        if let layer = new.layer, let formerLayer = former.layer {
            if let pose = heldPose {
                Motion.hold(layer, at: pose)
            } else if Motion.isMoving(formerLayer) {
                layoutSubtreeIfNeeded()
                Motion.spring(layer, from: .atRest, following: formerLayer, with: .shell, completion: endOfMovement())
            }
        }
        putAway(former)
    }

    /// Lays out and draws a page that will be needed soon, without showing it.
    func keep(_ page: CalendarPage) {
        guard !isKept(page), page !== self.page, !bounds.isEmpty,
              !companions.contains(where: { $0.page === page }) else { return }
        takeIn(page)
        page.fix(bounds.size, in: self)
        page.alphaValue = 0
        page.isHidden = false
        layoutSubtreeIfNeeded()
        page.displayIfNeeded()
        putAway(page)
    }

    /// Whether the page could be shown right now, in the size the calendar has.
    func isKept(_ page: CalendarPage) -> Bool { page.superview === self && page.isFixed(at: bounds.size) }

    private func takeIn(_ page: CalendarPage) {
        if page.superview !== self { addSubview(page) }
    }

    private func putAway(_ page: CalendarPage) {
        page.isShown = false
        page.setIsHidden(true)
        page.stopFilling(self)
        page.alphaValue = 1
        Motion.stop(page.layer)
    }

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
        if step != .ignore { lastTouch = CACurrentMediaTime() }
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
            drag(by: way)
        case .turn(let direction):
            turn(direction, speed: swipe.speed)
        case .settle:
            settle(speed: swipe.speed, with: .shell)
        case .wait, .ignore:
            break
        }
    }

    /// Three fingers, if the system settings say so.
    override func swipe(with event: NSEvent) {
        guard event.deltaX != 0 else { return super.swipe(with: event) }
        turn(event.deltaX > 0 ? -1 : 1, speed: 0)
    }

    override func magnify(with event: NSEvent) {
        handlePinch(PinchSwitch.Phase(event), by: Double(event.magnification), at: event.locationInWindow)
    }

    func handlePinch(_ phase: PinchSwitch.Phase, by magnification: Double, at place: NSPoint) {
        if phase == .began {
            if !companions.isEmpty { rest() }
            onPinch?(place)
        }
        switch pinch.step(phase, by: magnification, in: shownView) {
        case .follow(let scale):
            guard let page = page else { return }
            hold(Motion.pose(of: page, scale: scale))
        case .change(let view):
            change(to: view, at: place)
        case .settle:
            settle(speed: 0, with: .appear)
        case .ignore:
            break
        }
    }

    // MARK: - Movement

    private func drag(by way: Double) {
        guard let layer = page?.layer, !Motion.isReduced else { return }
        if heldPose == nil {
            startOffset = Motion.seenPose(of: layer).x
            // What was fading out in the same place is as good as gone.
            companions.filter { $0.side == 0 }.forEach { putAway($0.page) }
            companions.removeAll { $0.side == 0 }
        }
        let width = Double(bounds.width)
        let x = min(width, max(-width, startOffset + way))
        if x != 0 { bringPage(on: x < 0 ? 1 : -1) }
        hold(SpringPose(x: x))
    }

    private func bringPage(on side: Int) {
        guard !companions.contains(where: { $0.side == side }), let next = pageBeside?(side), next !== page else { return }
        takeIn(next)
        next.fix(bounds.size, in: self)
        next.setIsHidden(false)
        layoutSubtreeIfNeeded()
        companions.append(Companion(page: next, side: side))
    }

    private func hold(_ pose: SpringPose) {
        guard let layer = page?.layer else { return }
        movement += 1
        heldPose = pose
        Motion.hold(layer, at: pose)
        for companion in companions {
            guard let layer = companion.page.layer else { continue }
            Motion.hold(layer, at: SpringPose(x: Double(companion.side) * Double(bounds.width) + pose.x))
        }
    }

    /// The former page leaves to the other side and the new one follows it, both from where they are seen.
    private func turn(_ direction: Int, speed: Double) {
        guard let former = page, let layer = former.layer else {
            onTurn?(direction)
            return
        }
        let pose = heldPose ?? Motion.seenPose(of: layer)
        let formerCompanions = companions
        onTurn?(direction)
        guard page !== former else { return settle(speed: speed, with: .shell) }
        lastTouch = -.infinity
        guard !Motion.isReduced else { return rest() }
        // The calendar gets wider if the event beside it is no longer shown.
        let width = Double(direction > 0 ? former.frame.width : bounds.width)
        companions = (formerCompanions + [Companion(page: former, side: 0)])
            .filter { $0.page !== page && $0.side != direction }
            .map { Companion(page: $0.page, side: $0.side - direction) }
        companions.forEach { $0.page.setIsHidden(false) }
        glide(from: SpringPose(x: pose.x + Double(direction) * width), width: width, speed: speed, with: .shell)
    }

    private func settle(speed: Double, with spring: Spring) {
        guard let pose = heldPose else { return }
        lastTouch = -.infinity
        glide(from: pose, width: Double(bounds.width), speed: speed, with: spring)
    }

    /// The page goes to its place, and the ones beside it go along.
    private func glide(from pose: SpringPose, width: Double, speed: Double, with spring: Spring) {
        heldPose = nil
        let completion = endOfMovement()
        for companion in companions {
            guard let layer = companion.page.layer else { continue }
            let place = Double(companion.side) * width
            Motion.spring(
                layer, from: SpringPose(x: place + pose.x), isSeen: true, to: SpringPose(x: place), stays: true,
                speed: speed, with: spring
            )
        }
        guard let layer = page?.layer else { return }
        Motion.spring(layer, from: pose, isSeen: true, speed: speed, with: spring, completion: completion)
    }

    /// The week comes out of the month, the month moves away from the week. Both are seen for a moment.
    private func change(to view: StudiumCalendarView, at place: NSPoint) {
        let former = page, pose = heldPose ?? .atRest
        onChangeView?(view, place)
        guard let old = former, let new = page, old !== new else { return settle(speed: 0, with: .appear) }
        lastTouch = -.infinity
        guard !Motion.isReduced, let oldLayer = old.layer, let newLayer = new.layer else { return rest() }
        let isCloser = view == .week
        let completion = endOfMovement()
        companions = [Companion(page: old, side: 0)]
        old.setIsHidden(false)
        layoutSubtreeIfNeeded()
        old.alphaValue = 0
        Motion.fade(oldLayer, from: 1, to: 0)
        Motion.spring(
            oldLayer, from: pose, isSeen: true, to: Motion.pose(of: old, scale: isCloser ? 1.12 : 0.9), stays: true,
            with: .appear
        )
        Motion.fade(newLayer, from: 0, to: 1)
        Motion.spring(
            newLayer, from: Motion.pose(of: new, scale: isCloser ? 0.94 : 1.05), isSeen: true, with: .appear,
            completion: completion
        )
    }

    /// Begins a movement. What it returns has to be called at its end.
    private func endOfMovement() -> () -> Void {
        movement += 1
        let own = movement
        return { [weak self] in
            guard let self = self, self.movement == own else { return }
            self.rest()
        }
    }

    /// Only the page shown, at its place.
    private func rest() {
        movement += 1
        heldPose = nil
        let gone = companions
        companions = []
        gone.forEach { putAway($0.page) }
        Motion.stop(page?.layer)
    }

    /// The end of a gesture does not reach a page that has just been left.
    func letGo() {
        keptEvents = []
        swipe = PageSwipe()
        pinch = PinchSwitch()
        rest()
    }

    override func viewDidHide() {
        super.viewDidHide()
        letGo()
        onHide?()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        letGo()
    }

    // MARK: - For the check in CI

    func startDemoTurn() { turn(1, speed: -800) }

    /// Where the pages began their last movement, the one shown first.
    var demoStarts: [Double] {
        ([page] + companions.map { $0.page }).compactMap { page in
            page?.layer.flatMap { Motion.startOfRun(of: $0) }
        }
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
