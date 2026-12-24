import AppKit

/// Close, minimise and zoom for the sidebar header and the bar of the PDF window.
/// Drawn by the app: AppKit moves its own buttons back on every title bar layout, and copies of them
/// behave differently between macOS versions. The originals are hidden and only return in full screen.
final class WindowButtonsView: NSView {
    static let size = NSSize(width: 52, height: 14)

    private let buttons = TrafficLightButton.Kind.allCases.map { TrafficLightButton(kind: $0) }
    private var tracking: NSTrackingArea?
    /// A dot in the close button, as in every window with unsaved changes.
    var isDocumentEdited = false {
        didSet { if isDocumentEdited != oldValue { redrawButtons() } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: CGFloat(index) * 20, y: 1, width: 12, height: 12)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    override var mouseDownCanMoveWindow: Bool { return false }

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

    override func mouseEntered(with event: NSEvent) { buttons.forEach { $0.showsSymbol = true } }
    override func mouseExited(with event: NSEvent) { buttons.forEach { $0.showsSymbol = false } }

    @objc private func redrawButtons() {
        buttons.forEach { $0.needsDisplay = true }
    }
}

private final class TrafficLightButton: NSButton {
    enum Kind: CaseIterable {
        case close, minimize, zoom
    }

    var showsSymbol = false {
        didSet { needsDisplay = true }
    }

    private let kind: Kind

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        title = ""
        isBordered = false
        focusRingType = .none
        target = self
        action = #selector(clicked)
        switch kind {
        case .close:
            setAccessibilitySubrole(.closeButton)
            setAccessibilityLabel("Fenster schließen")
        case .minimize:
            setAccessibilitySubrole(.minimizeButton)
            setAccessibilityLabel("Im Dock ablegen")
        case .zoom:
            setAccessibilitySubrole(.fullScreenButton)
            setAccessibilityLabel("Vollbild")
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { return false }

    /// Like the system buttons: usable while the window is in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    @objc private func clicked() {
        switch kind {
        case .close: window?.performClose(nil)
        case .minimize: window?.performMiniaturize(nil)
        case .zoom:
            if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
                window?.performZoom(nil)
            } else {
                window?.toggleFullScreen(nil)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.25, dy: 0.25))
        let isActive = window?.isKeyWindow == true || window?.isMainWindow == true || showsSymbol
        var fill = RedesignTheme.borderStrong
        if isActive {
            switch kind {
            case .close: fill = NSColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 1)
            case .minimize: fill = NSColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 1)
            case .zoom: fill = NSColor(srgbRed: 0.16, green: 0.79, blue: 0.26, alpha: 1)
            }
        }
        fill.setFill()
        circle.fill()
        if isHighlighted {
            NSColor(white: 0, alpha: 0.25).setFill()
            circle.fill()
        }
        if showsSymbol {
            drawSymbol()
        } else if kind == .close, (superview as? WindowButtonsView)?.isDocumentEdited == true {
            NSColor(white: 0, alpha: 0.55).setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 2, y: bounds.midY - 2, width: 4, height: 4)).fill()
        }
    }

    private func drawSymbol() {
        let color = NSColor(white: 0, alpha: 0.55)
        color.setStroke()
        color.setFill()
        let path = NSBezierPath()
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        switch kind {
        case .close:
            path.move(to: NSPoint(x: 4, y: 4)); path.line(to: NSPoint(x: 8, y: 8))
            path.move(to: NSPoint(x: 4, y: 8)); path.line(to: NSPoint(x: 8, y: 4))
            path.stroke()
        case .minimize:
            path.move(to: NSPoint(x: 3.2, y: 6)); path.line(to: NSPoint(x: 8.8, y: 6))
            path.stroke()
        case .zoom:
            // Two triangles pointing to opposite corners. NSButton is flipped, so y grows downwards.
            path.move(to: NSPoint(x: 3.4, y: 4.6)); path.line(to: NSPoint(x: 3.4, y: 8.6))
            path.line(to: NSPoint(x: 7.4, y: 8.6)); path.close()
            path.move(to: NSPoint(x: 8.6, y: 7.4)); path.line(to: NSPoint(x: 8.6, y: 3.4))
            path.line(to: NSPoint(x: 4.6, y: 3.4)); path.close()
            path.fill()
        }
    }
}

extension NSWindow {
    /// For windows with a `WindowButtonsView`.
    func hideSystemButtons(_ isHidden: Bool) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(type)?.isHidden = isHidden
        }
    }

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
