import AppKit

/// A button that is made of its own subviews, placed by hand. It brings what every button needs:
/// mouse and keyboard, the focus ring, and VoiceOver as soon as it has a label.
class PlainButton: RingButton {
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
        layer?.cornerRadius = cornerRadius
        hover = HoverTracker(self) { [weak self] in self?.isHovered = $0 }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var givesWay: Bool { false }

    /// Called for hover and a new appearance.
    func updateColors() {}

    /// The mouse sends no event if the button moved away below it.
    func syncHoverWithMouse() {
        if isHovered, !isUnderMouse { isHovered = false }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
        syncHoverWithMouse()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var focusRingRadius: CGFloat { cornerRadius }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
}
