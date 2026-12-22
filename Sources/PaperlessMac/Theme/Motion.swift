import AppKit
import QuartzCore

/// Short transitions. The final layout is in place at once; only the way there is animated,
/// by the window server and without another layout pass.
enum Motion {
    static let duration: TimeInterval = 0.18

    /// "Bewegung reduzieren" in the system settings.
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func animate(_ layer: CALayer, _ keyPath: String, from: CGFloat, to: CGFloat) {
        guard !isReduced, from != to else { return }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "motion.\(keyPath)")
    }

    /// Moves a view from an offset to the place it already has.
    static func slide(_ view: NSView, fromX x: CGFloat = 0, fromY y: CGFloat = 0) {
        guard view.window != nil, let layer = view.layer else { return }
        if x != 0 { animate(layer, "transform.translation.x", from: x, to: 0) }
        if y != 0 { animate(layer, "transform.translation.y", from: y, to: 0) }
    }

    static func fadeIn(_ view: NSView) {
        guard view.window != nil, let layer = view.layer else { return }
        animate(layer, "opacity", from: 0, to: 1)
    }
}

/// Shows and hides a floating view with a short fade.
final class FadingPresenter {
    private let view: NSView
    /// Distance the view travels while it appears, in points upwards.
    private let travel: CGFloat
    private(set) var isVisible: Bool

    init(_ view: NSView, travel: CGFloat) {
        self.view = view
        self.travel = travel
        isVisible = !view.isHidden
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible {
            view.isHidden = false
            view.alphaValue = 1
            Motion.fadeIn(view)
            Motion.slide(view, fromY: -travel)
            return
        }
        guard !Motion.isReduced, view.window?.isVisible == true, !view.isHiddenOrHasHiddenAncestor else {
            view.isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.duration
            view.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            if !self.isVisible { self.view.isHidden = true }
            self.view.alphaValue = 1
        })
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
