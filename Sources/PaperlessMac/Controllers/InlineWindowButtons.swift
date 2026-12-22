import AppKit

/// Moves close/minimise/zoom out of the (invisible) title bar into the sidebar header.
///
/// AppKit puts the buttons back whenever it lays out the title bar, so the position is re-applied
/// on every frame change. If the private view hierarchy ever differs, the buttons simply stay where
/// AppKit puts them.
final class InlineWindowButtons {
    /// Width of the three buttons including gaps.
    static let groupWidth: CGFloat = 52
    private static let pitch: CGFloat = 20

    /// Left edge of the close button, in window coordinates.
    var leading: CGFloat {
        didSet { if leading != oldValue { apply() } }
    }

    private let centerFromTop: CGFloat
    private weak var window: NSWindow?
    private var isApplying = false
    private var isSuspended = false
    private var defaultFrames: [(view: NSView, frame: NSRect)] = []
    private var observers: [NSObjectProtocol] = []

    init(window: NSWindow, leading: CGFloat, centerFromTop: CGFloat) {
        self.window = window
        self.leading = leading
        self.centerFromTop = centerFromTop

        if let (container, bar, buttons) = views() {
            defaultFrames = ([container, bar] + buttons).map { ($0, $0.frame) }
            for view in [container, bar, buttons[0]] {
                view.postsFrameChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification, object: view, queue: nil
                ) { [weak self] _ in self?.apply() })
            }
        }
        apply()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Full screen has its own title bar that slides in with the menu bar; it needs the standard layout.
    func suspend() {
        isSuspended = true
        guard let window = window else { return }
        for (index, entry) in defaultFrames.enumerated() {
            var frame = entry.frame
            if index < 2 { frame.size.width = window.frame.width }
            if index == 0 { frame.origin.y = window.frame.height - frame.height }
            entry.view.frame = frame
        }
    }

    func resume() {
        isSuspended = false
        apply()
    }

    func apply() {
        guard !isApplying, !isSuspended, let window = window,
              !window.styleMask.contains(.fullScreen),
              let (container, bar, buttons) = views() else { return }
        isApplying = true
        defer { isApplying = false }

        // Only as large as needed: the rest of the top edge belongs to the app's own controls.
        let height = centerFromTop + 12
        let size = NSSize(width: leading + Self.groupWidth + 6, height: height)
        set(container, NSRect(origin: NSPoint(x: 0, y: window.frame.height - height), size: size))
        set(bar, NSRect(origin: .zero, size: size))
        for (index, button) in buttons.enumerated() {
            let offset = bar.isFlipped ? centerFromTop : height - centerFromTop
            set(button, NSRect(
                x: leading + CGFloat(index) * Self.pitch,
                y: (offset - button.frame.height / 2).rounded(),
                width: button.frame.width,
                height: button.frame.height
            ))
        }
    }

    private func set(_ view: NSView, _ frame: NSRect) {
        if view.frame != frame { view.frame = frame }
    }

    private func views() -> (container: NSView, bar: NSView, buttons: [NSView])? {
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons: [NSView] = types.compactMap { window?.standardWindowButton($0) }
        guard buttons.count == 3, let bar = buttons[0].superview, let container = bar.superview,
              container !== window?.contentView?.superview else { return nil }
        return (container, bar, buttons)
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
