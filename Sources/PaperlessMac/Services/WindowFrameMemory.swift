import AppKit
import PaperlessCore

/// Size and place of the windows beyond the end of the app. Off until the app says otherwise: pictures
/// and measurements need windows of a known size and must not change what the user has set up.
final class WindowFrameMemory {
    enum Kind: String { case main, pdf }

    static let shared = WindowFrameMemory()
    var isEnabled = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Puts the window where it was. Returns `false` if nothing is known.
    @discardableResult
    func restore(_ window: NSWindow, as kind: Kind) -> Bool {
        guard isEnabled, let stored = defaults.array(forKey: key(kind)) as? [Double], stored.count == 4,
              let frame = WindowPlacement.frame(
                remembered: NSRect(x: stored[0], y: stored[1], width: stored[2], height: stored[3]),
                screens: NSScreen.screens.map { $0.visibleFrame }, minSize: window.minSize
              ) else { return false }
        window.setFrame(frame, display: false)
        return true
    }

    fileprivate func save(_ frame: NSRect, as kind: Kind) {
        guard isEnabled else { return }
        defaults.set([frame.minX, frame.minY, frame.width, frame.height].map(Double.init), forKey: key(kind))
    }

    private func key(_ kind: Kind) -> String { "de.cvl.paperless-mac.windowFrame.\(kind.rawValue)" }
}

/// Follows one window from the moment it is in its place. Only what the user moves counts, not the place
/// it got by itself.
final class WindowFrameKeeper {
    private weak var window: NSWindow?
    private let kind: WindowFrameMemory.Kind
    /// For a while the window has a size that is not its own, such as in the PDF editor.
    private let isPaused: () -> Bool
    private var lastFrame: NSRect
    private var isUnsaved = false
    private var isFullScreen = false
    private var timer: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    init(_ window: NSWindow, kind: WindowFrameMemory.Kind, isPaused: @escaping () -> Bool = { false }) {
        self.window = window
        self.kind = kind
        self.isPaused = isPaused
        lastFrame = window.frame
        isFullScreen = window.styleMask.contains(.fullScreen)
        func observe(_ name: Notification.Name, _ object: Any?, _ action: @escaping (WindowFrameKeeper) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                if let self = self { action(self) }
            })
        }
        observe(NSWindow.didMoveNotification, window) { $0.frameChanged() }
        observe(NSWindow.didResizeNotification, window) { $0.frameChanged() }
        // The size of the screen is not the size of the window.
        observe(NSWindow.willEnterFullScreenNotification, window) { $0.isFullScreen = true }
        observe(NSWindow.didExitFullScreenNotification, window) { $0.isFullScreen = false }
        observe(NSWindow.willCloseNotification, window) { $0.save() }
        observe(NSApplication.willTerminateNotification, nil) { $0.save() }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        timer?.cancel()
    }

    private func frameChanged() {
        guard let window = window, !isFullScreen, !window.styleMask.contains(.fullScreen), !window.isMiniaturized,
              !isPaused(), window.frame != lastFrame else { return }
        lastFrame = window.frame
        isUnsaved = true
        // While the mouse moves the window there is one change after the other.
        timer?.cancel()
        let next = DispatchWorkItem { [weak self] in self?.save() }
        timer = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: next)
    }

    private func save() {
        timer?.cancel()
        timer = nil
        guard isUnsaved else { return }
        isUnsaved = false
        WindowFrameMemory.shared.save(lastFrame, as: kind)
    }
}
