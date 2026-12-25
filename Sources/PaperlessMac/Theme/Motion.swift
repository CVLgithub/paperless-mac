import AppKit
import PaperlessCore
import QuartzCore

/// Short movements. The final layout is in place at once and can be used; only the way there is shown,
/// by the window server and without another layout pass. Every movement can be turned around in the
/// middle: the next one starts where the layer is seen and keeps its speed.
enum Motion {
    /// Changes of colour and shadow.
    static let duration: TimeInterval = 0.18
    /// Things that appear and leave.
    static let fadeDuration: TimeInterval = 0.14
    private static let poseKeyPath = "transform"

    /// "Bewegung reduzieren" in the system settings.
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: Springs

    /// Kept with an animation, so that the next one knows its speed.
    private final class Run: NSObject {
        let run: SpringRun
        init(_ run: SpringRun) { self.run = run }
    }

    private static let runKey = "paperlessSpringRun"

    private static func key(_ keyPath: String) -> String { "motion.\(keyPath)" }

    private static func run(of layer: CALayer, _ keyPath: String) -> SpringRun? {
        (layer.animation(forKey: key(keyPath))?.value(forKey: runKey) as? Run)?.run
    }

    private static func add(
        _ run: SpringRun, to layer: CALayer, _ keyPath: String, from: Any, to: Any, stays: Bool, completion: (() -> Void)?
    ) {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.mass = 1
        animation.stiffness = CGFloat(run.spring.stiffness)
        animation.damping = CGFloat(run.spring.friction)
        animation.initialVelocity = CGFloat(run.speed)
        animation.duration = run.duration
        animation.fromValue = from
        animation.toValue = to
        if stays {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        animation.setValue(Run(run), forKey: runKey)
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        layer.add(animation, forKey: key(keyPath))
        CATransaction.commit()
    }

    /// Springs a number of a layer to the value it already has.
    /// - Parameter start: Where it stood until now. If it is still on its way, the visible place counts.
    static func spring(
        _ layer: CALayer, _ keyPath: String, from start: CGFloat, to end: CGFloat, with spring: Spring,
        completion: (() -> Void)? = nil
    ) {
        guard !isReduced else {
            layer.removeAnimation(forKey: key(keyPath))
            completion?()
            return
        }
        let former = run(of: layer, keyPath)
        var visible = Double(start)
        if former != nil, let shown = layer.presentation()?.value(forKeyPath: keyPath) as? NSNumber {
            visible = shown.doubleValue
        }
        guard abs(visible - Double(end)) > 0.01 else {
            layer.removeAnimation(forKey: key(keyPath))
            completion?()
            return
        }
        let next = SpringRun.next(after: former, visible: [visible], to: [Double(end)], at: CACurrentMediaTime(), spring: spring)
        add(next, to: layer, keyPath, from: visible, to: Double(end), stays: false, completion: completion)
    }

    /// Springs a layer to the frame it already has.
    static func springFrame(_ layer: CALayer, from old: CGRect, with spring: Spring) {
        springFrame(layer, from: old, to: layer.frame, with: spring)
    }

    /// - Parameter new: The frame the layer already has.
    static func springFrame(_ layer: CALayer, from old: CGRect, to new: CGRect, with spring: Spring) {
        let anchor = layer.anchorPoint
        self.spring(layer, "bounds.size.width", from: old.width, to: new.width, with: spring)
        self.spring(layer, "bounds.size.height", from: old.height, to: new.height, with: spring)
        self.spring(
            layer, "position.x", from: old.minX + anchor.x * old.width, to: new.minX + anchor.x * new.width, with: spring
        )
        self.spring(
            layer, "position.y", from: old.minY + anchor.y * old.height, to: new.minY + anchor.y * new.height, with: spring
        )
    }

    /// Springs the way a layer is drawn, compared to its place, which stays the same.
    /// - Parameters:
    ///   - start: Where it begins if it rests now.
    ///   - isSeen: `start` is what the screen shows at the moment, also if the layer is on its way.
    ///   - shift: How far its place itself has just moved; the picture stays where it is.
    ///   - stays: Keeps the last picture until another movement begins.
    ///   - speed: Of the fingers that let go, in points per second to the right.
    ///   - other: Goes on with the movement of this layer, which is replaced.
    static func spring(
        _ layer: CALayer, from start: SpringPose, isSeen: Bool = false, to end: SpringPose = .atRest,
        shift: CGPoint = .zero, stays: Bool = false, speed: Double? = nil, following other: CALayer? = nil,
        with spring: Spring, completion: (() -> Void)? = nil
    ) {
        guard !isReduced else {
            layer.removeAnimation(forKey: key(poseKeyPath))
            completion?()
            return
        }
        let former = run(of: other ?? layer, poseKeyPath)
        var visible = start
        if former != nil, !isSeen, let shown = (other ?? layer).presentation()?.transform {
            visible = SpringPose(scale: Double(shown.m11), x: Double(shown.m41), y: Double(shown.m42))
        }
        visible = SpringPose(scale: visible.scale, x: visible.x + Double(shift.x), y: visible.y + Double(shift.y))
        guard visible != end || stays else {
            layer.removeAnimation(forKey: key(poseKeyPath))
            completion?()
            return
        }
        let now = CACurrentMediaTime()
        let next = speed.map {
            SpringRun.thrown([0, $0, 0], visible: visible.numbers, to: end.numbers, at: now, spring: spring)
        } ?? SpringRun.next(after: former, visible: visible.numbers, to: end.numbers, at: now, spring: spring)
        add(
            next, to: layer, poseKeyPath, from: NSValue(caTransform3D: visible.transform),
            to: NSValue(caTransform3D: end.transform), stays: stays, completion: completion
        )
    }

    /// Shows a layer away from its place, for example under the fingers. The movement that follows
    /// has to be told where that was.
    static func hold(_ layer: CALayer, at pose: SpringPose) {
        guard !isReduced else { return }
        let transform = NSValue(caTransform3D: pose.transform)
        let animation = CABasicAnimation(keyPath: poseKeyPath)
        animation.fromValue = transform
        animation.toValue = transform
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: key(poseKeyPath))
    }

    /// Where a layer is seen at the moment, compared to its place.
    static func seenPose(of layer: CALayer) -> SpringPose {
        guard layer.animation(forKey: key(poseKeyPath)) != nil, let shown = layer.presentation()?.transform else {
            return .atRest
        }
        return SpringPose(scale: Double(shown.m11), x: Double(shown.m41), y: Double(shown.m42))
    }

    /// For the check in CI: where a movement began, compared to the place of the layer.
    static func startOfRun(of layer: CALayer) -> Double? { run(of: layer, poseKeyPath)?.from[1] }

    /// For the check in CI that nothing goes on moving.
    static func isMoving(_ layer: CALayer) -> Bool {
        (layer.animationKeys() ?? []).contains { $0.hasPrefix("motion.") }
    }

    /// Shows a layer at its place and in full, whatever was on its way.
    static func stop(_ layer: CALayer?) {
        layer?.removeAnimation(forKey: key(poseKeyPath))
        layer?.removeAnimation(forKey: key("opacity"))
    }

    // MARK: Fades

    /// Fades a layer to the opacity it already has.
    static func fade(
        _ layer: CALayer, from start: CGFloat, to end: CGFloat, delay: TimeInterval = 0, duration: TimeInterval = fadeDuration,
        completion: (() -> Void)? = nil
    ) {
        let key = self.key("opacity")
        let visible = layer.animation(forKey: key) == nil ? start : CGFloat(layer.presentation()?.opacity ?? Float(start))
        guard !isReduced, visible != end else {
            layer.removeAnimation(forKey: key)
            completion?()
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = visible
        animation.toValue = end
        animation.duration = duration * TimeInterval(max(0.3, min(1, abs(end - visible))))
        if delay > 0 {
            animation.beginTime = CACurrentMediaTime() + delay
            animation.fillMode = .backwards
        }
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        layer.add(animation, forKey: key)
        CATransaction.commit()
    }

    /// Shows a layer with the opacity it has. A movement goes on.
    static func stopFade(_ layer: CALayer?) { layer?.removeAnimation(forKey: key("opacity")) }

    static func fadeIn(_ view: NSView, from start: CGFloat = 0) {
        guard view.window != nil, let layer = view.layer else { return }
        fade(layer, from: start, to: 1)
    }

    // MARK: Views

    /// Moves a view from an offset to the place it already has.
    static func slide(_ view: NSView, fromX x: CGFloat = 0, fromY y: CGFloat = 0, with spring: Spring = .appear) {
        guard view.window != nil, let layer = view.layer else { return }
        self.spring(layer, from: SpringPose(x: Double(x), y: Double(y)), with: spring)
    }

    /// The place of a view has just changed; it glides there from where it is seen.
    static func glide(_ view: NSView, fromX x: CGFloat, with spring: Spring) {
        guard view.window != nil, let layer = view.layer else { return }
        self.spring(layer, from: .atRest, shift: CGPoint(x: x, y: 0), with: spring)
    }

    /// Offset by this many points upwards on the screen.
    static func upwards(_ points: CGFloat, for view: NSView) -> CGFloat {
        view.superview?.isFlipped == true ? -points : points
    }

    /// A picture of the view a little smaller and away from its place.
    /// - Parameter offset: To the right and upwards.
    static func pose(of view: NSView, scale: Double, offset: CGPoint = .zero) -> SpringPose {
        .centered(
            scale: scale, x: Double(offset.x), y: Double(upwards(offset.y, for: view)), size: view.bounds.size,
            anchor: view.layer?.anchorPoint ?? .zero
        )
    }

    /// A new page or view comes in from a little below. It is there at once and never quite invisible.
    static func arrive(_ view: NSView, travel: CGFloat = 8) {
        guard !isReduced, view.window?.isVisible == true else { return }
        fadeIn(view, from: 0.2)
        slide(view, fromY: upwards(-travel, for: view))
    }
}

private extension SpringPose {
    var numbers: [Double] { [scale, x, y] }
    var transform: CATransform3D {
        var matrix = CATransform3DMakeScale(CGFloat(scale), CGFloat(scale), 1)
        matrix.m41 = CGFloat(x)
        matrix.m42 = CGFloat(y)
        return matrix
    }
}

/// Shows and hides a small control at its place, for example while the mouse is over its card. It can turn around at
/// any time and goes on from what is seen.
final class FadingControl {
    private unowned let view: NSView
    /// Otherwise it is only invisible, and the keyboard and VoiceOver still find it.
    private let isHiddenCompletely: Bool
    private(set) var isShown = true
    private var turn = 0

    init(_ view: NSView, isHiddenCompletely: Bool) {
        self.view = view
        self.isHiddenCompletely = isHiddenCompletely
    }

    func setShown(_ shown: Bool, animated: Bool) {
        let isNew = shown != isShown
        isShown = shown
        if shown, view.isHidden { view.isHidden = false }
        let alpha: CGFloat = shown ? 1 : 0
        if view.alphaValue != alpha { view.alphaValue = alpha }
        guard animated, !Motion.isReduced, view.window != nil, let layer = view.layer else {
            turn += 1
            Motion.stopFade(view.layer)
            return finish(turn)
        }
        guard isNew else { return }
        turn += 1
        let own = turn
        Motion.fade(layer, from: 1 - alpha, to: alpha) { [weak self] in self?.finish(own) }
    }

    private func finish(_ finished: Int) {
        if finished == turn, !isShown, isHiddenCompletely, !view.isHidden { view.isHidden = true }
    }
}

/// A view that floats above others and can leave. On its way out it takes no clicks any more.
class PresentableView: NSView {
    fileprivate(set) var isLeaving = false
    override func hitTest(_ point: NSPoint) -> NSView? { isLeaving ? nil : super.hitTest(point) }
}

/// Shows and hides a floating view: it grows and fades in, and leaves the same way, only faster.
/// `isVisible` and the clicks follow at once, also in the middle of a movement.
final class FadingPresenter {
    private let view: PresentableView
    /// Where the view comes from: points to the right of its place and above it.
    var travel: CGPoint
    private let scale: Double
    private let spring: Spring
    /// Without a fade the view leaves only once it has gone all its way, for example out of the window.
    private let fades: Bool
    private var presence: Presence

    var isVisible: Bool { presence.isShown }

    init(_ view: PresentableView, travel: CGPoint, scale: Double = 0.94, spring: Spring = .appear, fades: Bool = true) {
        self.view = view
        self.spring = spring
        self.fades = fades
        self.travel = travel
        self.scale = scale
        presence = Presence(isShown: !view.isHidden)
    }

    func setVisible(_ visible: Bool) {
        let isSeen = view.window?.isVisible == true && view.superview?.isHiddenOrHasHiddenAncestor == false
        let isAnimated = isSeen && !Motion.isReduced
        let wasHidden = view.isHidden
        guard presence.setShown(visible, animated: isAnimated) else { return }
        view.isLeaving = !presence.takesClicks
        if !visible { giveUpFocus() }
        guard isAnimated, let layer = view.layer else {
            view.isHidden = !visible
            view.alphaValue = 1
            Motion.stop(view.layer)
            return
        }
        let turn = presence.turn
        let finish: () -> Void = { [weak self] in self?.finish(turn) }
        view.isHidden = false
        // Its size decides where the middle is.
        if visible, view.bounds.isEmpty { view.superview?.layoutSubtreeIfNeeded() }
        let away = Motion.pose(of: view, scale: scale, offset: travel)
        guard fades else {
            if visible {
                Motion.spring(layer, from: wasHidden ? away : .atRest, with: spring, completion: finish)
            } else {
                Motion.spring(layer, from: .atRest, to: away, stays: true, with: spring, completion: finish)
            }
            return
        }
        view.alphaValue = visible ? 1 : 0
        if visible {
            Motion.fade(layer, from: wasHidden ? 0 : 1, to: 1)
            Motion.spring(layer, from: wasHidden ? away : .atRest, with: spring, completion: finish)
        } else {
            Motion.spring(layer, from: .atRest, to: away, stays: true, with: spring)
            Motion.fade(layer, from: 1, to: 0, completion: finish)
        }
    }

    private func finish(_ turn: Int) {
        guard presence.finish(turn: turn) else { return }
        view.isHidden = true
        view.alphaValue = 1
        view.isLeaving = false
        Motion.stop(view.layer)
    }

    /// Nobody can type into something that leaves.
    private func giveUpFocus() {
        guard let window = view.window, let focused = window.firstResponder as? NSView else { return }
        // While text is edited the shared editor has the focus; it lies inside of its field.
        if focused.isDescendant(of: view) { window.makeFirstResponder(nil) }
    }
}

extension NSTextField {
    /// Does nothing if the text is already shown, so neither layout nor drawing starts.
    func setText(_ text: String) {
        if stringValue != text { stringValue = text }
    }

    /// Applies the shared tracked page title style (28 pt bold, −0.8 pt kern) without redundant updates.
    func setPageTitle(_ text: String, color: NSColor = RedesignTheme.textPrimary) {
        if stringValue == text,
           attributedStringValue.length > 0,
           (attributedStringValue.attribute(.kern, at: 0, effectiveRange: nil) as? CGFloat) == RedesignTheme.kernPageTitle {
            return
        }
        attributedStringValue = RedesignTheme.pageTitleString(text, color: color)
    }

    /// Applies the shared tracked section/group title style (15 pt bold, −0.2 pt kern) without redundant updates.
    func setSectionTitle(_ text: String, color: NSColor = RedesignTheme.textPrimary) {
        if stringValue == text,
           attributedStringValue.length > 0,
           (attributedStringValue.attribute(.kern, at: 0, effectiveRange: nil) as? CGFloat) == RedesignTheme.kernSectionTitle {
            return
        }
        attributedStringValue = RedesignTheme.sectionTitleString(text, color: color)
    }
}

extension NSView {
    /// Sets `isHidden` only if it differs; stack views lay out again on every assignment.
    func setIsHidden(_ newValue: Bool) {
        if isHidden != newValue { isHidden = newValue }
    }
}
