import AppKit

/// A button that is made of its own subviews, placed by hand. It brings what every button needs:
/// mouse and keyboard, a focus ring in its own shape, and VoiceOver as soon as it has a label.
class PlainButton: NSButton {
    let cornerRadius: CGFloat
    private var hover: HoverTracker?
    private(set) var isHovered = false {
        didSet { if isHovered != oldValue { updateColors() } }
    }

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        isBordered = false
        title = ""
        imagePosition = .noImage
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        hover = HoverTracker(self) { [weak self] in self?.isHovered = $0 }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Called for hover, focus and a new appearance.
    func updateColors() {}

    /// The mouse sends no event if the button moved away below it.
    func syncHoverWithMouse() {
        if isHovered, !isUnderMouse { isHovered = false }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        syncHoverWithMouse()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
}
