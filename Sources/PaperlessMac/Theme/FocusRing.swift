import AppKit
import PaperlessCore
import QuartzCore

/// G5: the blue ring around whatever has the keyboard, the same for fields, pills, switches and cards.
/// It lies outside the shape. Its layer is made when it is needed for the first time.
final class FocusRing {
    static let width: CGFloat = 3

    /// Buttons take the focus from a click too, but only people with the keyboard need to see where it is.
    static var isKeyboardInUse: Bool { isAlwaysShown || NSApp.currentEvent?.type == .keyDown }
    /// For the pictures of the demo, which presses no keys.
    static var isAlwaysShown = false

    private var ring: CAShapeLayer?

    var isVisible: Bool { ring.map { !$0.isHidden } ?? false }

    /// Also moves a ring that is already there.
    func show(on layer: CALayer?, around rect: NSRect, cornerRadius: CGFloat, appearance: NSAppearance) {
        guard let layer = layer, rect.width > 0, rect.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // AppKit cuts off what lies outside of a view; the ring has to be seen there.
        if layer.masksToBounds { layer.masksToBounds = false }
        (layer.delegate as? NSView)?.letOverflow()
        let ring = self.ring ?? makeRing()
        if ring.superlayer !== layer { layer.addSublayer(ring) }
        let outline = rect.insetBy(dx: -Self.width / 2, dy: -Self.width / 2)
        let radius = min(cornerRadius + Self.width / 2, outline.width / 2, outline.height / 2)
        ring.frame = layer.bounds
        ring.path = CGPath(roundedRect: outline, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ring.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.accentRing, for: appearance)
        ring.isHidden = false
        CATransaction.commit()
    }

    func hide() {
        guard let ring = ring, !ring.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = true
        CATransaction.commit()
    }

    private func makeRing() -> CAShapeLayer {
        let new = CAShapeLayer()
        new.fillColor = nil
        new.lineWidth = Self.width
        new.zPosition = 1
        ring = new
        return new
    }
}

/// A button without a system look that shows the common ring while the keyboard is on it.
class RingButton: NSButton {
    private let ring = FocusRing()
    private(set) var hasKeyboardFocus = false

    /// What the ring goes around; the whole button unless only a part of it is drawn.
    var focusRingRect: NSRect { bounds }
    /// Links are plain text without corners of their own.
    var focusRingRadius: CGFloat { max(4, layer?.cornerRadius ?? 0) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        focusRingType = .none
        wantsLayer = true
        // Without a border the system may fill the whole rectangle while the button is pressed. The buttons are round.
        if let cell = cell as? NSButtonCell {
            cell.highlightsBy = cell.highlightsBy.subtracting([.changeGrayCellMask, .changeBackgroundCellMask])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Called when the keyboard gets here or leaves.
    func keyboardFocusChanged() {}

    /// Buttons give way a little below the mouse. Rows and links are too large or too small for it.
    var givesWay: Bool { true }
    private var isPressed = false

    override func mouseDown(with event: NSEvent) {
        setPressed(isEnabled)
        super.mouseDown(with: event)
        setPressed(false)
    }

    /// What the click does never waits for the button to come back.
    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        setPressed(false)
        return super.sendAction(action, to: target)
    }

    private func setPressed(_ pressed: Bool) {
        guard pressed != isPressed, givesWay, let layer = layer else { return }
        isPressed = pressed
        let pose = Motion.pose(of: self, scale: SpringPose.pressedScale(width: bounds.width))
        if pressed {
            Motion.spring(layer, from: .atRest, to: pose, stays: true, with: .marker)
        } else {
            Motion.spring(layer, from: pose, with: .marker)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let isFirst = super.becomeFirstResponder()
        if isFirst, FocusRing.isKeyboardInUse { setKeyboardFocus(true) }
        return isFirst
    }

    override func resignFirstResponder() -> Bool {
        let hasResigned = super.resignFirstResponder()
        if hasResigned { setKeyboardFocus(false) }
        return hasResigned
    }

    /// For a button that takes the place of one with the focus and its ring.
    func takeOverFocus(showsRing: Bool) {
        if window?.makeFirstResponder(self) == true, showsRing { setKeyboardFocus(true) }
    }

    private func setKeyboardFocus(_ hasFocus: Bool) {
        guard hasFocus != hasKeyboardFocus else { return }
        hasKeyboardFocus = hasFocus
        updateRing()
        keyboardFocusChanged()
    }

    private func updateRing() {
        if hasKeyboardFocus {
            ring.show(on: layer, around: focusRingRect, cornerRadius: focusRingRadius, appearance: effectiveAppearance)
        } else {
            ring.hide()
        }
    }

    override func layout() {
        super.layout()
        if hasKeyboardFocus { updateRing() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if hasKeyboardFocus { updateRing() }
    }
}

/// The same for a view that is not a button for AppKit, such as a pill with a right click of its own
/// or a line that is clicked as a whole. Space and Return click it.
class RingView: NSView {
    private let ring = FocusRing()
    private(set) var hasKeyboardFocus = false

    var focusRingRect: NSRect { bounds }
    var focusRingRadius: CGFloat { layer?.cornerRadius ?? 0 }
    /// Whether there is something to click at the moment.
    var takesKeyboard: Bool { true }

    func clickedWithKeyboard() {}

    override var acceptsFirstResponder: Bool {
        takesKeyboard && (NSApp.isFullKeyboardAccessEnabled || FocusRing.isAlwaysShown)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if FocusRing.isKeyboardInUse { hasKeyboardFocus = true }
        updateRing()
        scrollToVisible(bounds.insetBy(dx: -8, dy: -8))
        return true
    }

    override func resignFirstResponder() -> Bool {
        hasKeyboardFocus = false
        updateRing()
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if takesKeyboard, event.keyCode == 36 || event.keyCode == 49 { clickedWithKeyboard() } else { super.keyDown(with: event) }
    }

    private func updateRing() {
        if hasKeyboardFocus {
            ring.show(on: layer, around: focusRingRect, cornerRadius: focusRingRadius, appearance: effectiveAppearance)
        } else {
            ring.hide()
        }
    }

    override func layout() {
        super.layout()
        if hasKeyboardFocus { updateRing() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if hasKeyboardFocus { updateRing() }
    }
}
