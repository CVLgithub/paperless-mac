import AppKit

/// Close, minimise and zoom as ordinary subviews, so they can sit in the sidebar header.
/// AppKit resets the position of a window's own buttons on every title bar layout; these are
/// separate system buttons, while the originals stay hidden.
final class WindowButtonsView: NSView {
    static let size = NSSize(width: 54, height: 16)
    private static let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    private var buttons: [NSButton] = []
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(styleMask: NSWindow.StyleMask) {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        buttons = Self.types.compactMap { NSWindow.standardWindowButton($0, for: styleMask) }
        for (index, button) in buttons.enumerated() {
            button.setFrameOrigin(NSPoint(
                x: CGFloat(index) * 20,
                y: ((Self.size.height - button.frame.height) / 2).rounded()
            ))
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    override var intrinsicContentSize: NSSize { return Self.size }
    override var mouseDownCanMoveWindow: Bool { return false }

    /// In full screen the originals are needed: they slide in together with the menu bar.
    static func setOriginalsHidden(_ hidden: Bool, in window: NSWindow) {
        for type in types { window.standardWindowButton(type)?.isHidden = hidden }
    }

    /// The system buttons ask their superview whether to show their symbols (×, –, +).
    @objc(_mouseInGroup:)
    func mouseInGroup(_ button: NSButton) -> Bool {
        return isHovered
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window = window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
            center.addObserver(self, selector: #selector(redrawButtons), name: name, object: window)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = tracking { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; redrawButtons() }
    override func mouseExited(with event: NSEvent) { isHovered = false; redrawButtons() }

    @objc private func redrawButtons() {
        buttons.forEach { $0.needsDisplay = true }
    }
}

extension NSWindow {
    /// Replaces the missing title bar: drag to move, double-click as chosen in System Preferences.
    func handleTitleBarMouseDown(_ event: NSEvent) {
        guard event.clickCount == 2 else {
            performDrag(with: event)
            return
        }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": performMiniaturize(nil)
        default: performZoom(nil)
        }
    }
}

/// Empty area that moves the window like a title bar.
final class WindowDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.handleTitleBarMouseDown(event)
    }
}
