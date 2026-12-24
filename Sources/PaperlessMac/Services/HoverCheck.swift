import AppKit

/// For the demo in CI: the mouse may only be over what it points at. Finds views that follow it beyond their own bounds,
/// and puts the real mouse on some cards to see which of them answer.
enum HoverCheck {
    private static var wrong: [String: String] = [:]
    private static var mouse: [String] = []
    private static var isMouseRight = true

    static var isFine: Bool { wrong.isEmpty && isMouseRight }

    /// - Parameter place: Where it was seen, for the report.
    static func look(at view: NSView?, place: String) {
        guard let view = view, !view.isHidden else { return }
        if let host = view.superview, view is MouseAreaView, !isSame(view.frame, host.bounds) {
            report(host, "\(place), \(view.frame) instead of \(host.bounds)")
        }
        let follows = view.trackingAreas.contains { $0.options.contains(.inVisibleRect) && isOurs($0.owner) }
        if follows, !view.bounds.insetBy(dx: -1, dy: -1).contains(view.visibleRect) {
            report(view, "\(place), \(view.visibleRect) instead of \(view.visibleBounds)")
        }
        view.subviews.forEach { look(at: $0, place: place) }
    }

    private static func report(_ view: NSView, _ detail: String) {
        let name = "\(type(of: view)) in \(view.superview.map { "\(type(of: $0))" } ?? "nothing")"
        if wrong[name] == nil { wrong[name] = detail }
    }

    /// Only the system can say where the mouse is, so this one is moved for real. Without a view it waits in the menu bar.
    static func moveMouse(to view: NSView?) {
        let screen = NSScreen.screens.first?.frame ?? .zero
        var target = CGPoint(x: screen.midX, y: 1)
        if let place = view.flatMap(middleOnScreen) { target = CGPoint(x: place.x, y: screen.height - place.y) }
        // Two moves: an area only notices the mouse on its way in.
        for step in [CGPoint(x: target.x + 3, y: target.y + 3), target] {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: step, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    /// Whether the mouse can get there: the window may be larger than the screen, and the Dock lies above it.
    static func isInReach(_ view: NSView) -> Bool {
        guard let window = view.window, let place = middleOnScreen(of: view),
              NSScreen.screens.first?.frame.contains(place) == true else { return false }
        return NSWindow.windowNumber(at: place, belowWindowWithWindowNumber: 0) == window.windowNumber
    }

    /// The middle of what can be seen of it.
    private static func middleOnScreen(of view: NSView) -> NSPoint? {
        let seen = view.visibleBounds
        return view.window?.convertPoint(toScreen: view.convert(NSPoint(x: seen.midX, y: seen.midY), to: nil))
    }

    /// Call it a moment after `moveMouse`.
    /// - Parameter place: What the card has been through, for the report.
    static func mouseRests(on view: NSView, isHovered: Bool, othersHovered: Int, of count: Int, place: String) {
        let size = view.visibleRect.size, isKey = view.window?.isKeyWindow == true, isThere = view.isUnderMouse
        mouse.append(
            "\(place): \(isHovered ? "card" : "nothing") below the mouse and \(othersHovered) of \(count - 1) others, "
                + "mouse there: \(isThere), window is key: \(isKey), card \(Int(view.bounds.width))×\(Int(view.bounds.height)), "
                + "visibleRect \(Int(size.width))×\(Int(size.height))"
        )
        // The mouse only counts in the key window, which a runner may refuse.
        if othersHovered > 0 || (isKey && isThere && !isHovered) { isMouseRight = false }
    }

    static func report() {
        for (name, detail) in wrong.sorted(by: { $0.key < $1.key }) { print("Mouse area: \(name) (\(detail))") }
        mouse.forEach { print("Mouse on a card, \($0)") }
        print("Hover: \(isFine ? "ok" : "WRONG")")
    }

    private static func isSame(_ one: NSRect, _ other: NSRect) -> Bool {
        one.insetBy(dx: -1, dy: -1).contains(other) && other.insetBy(dx: -1, dy: -1).contains(one)
    }

    private static func isOurs(_ owner: AnyObject?) -> Bool {
        owner.map { String(reflecting: type(of: $0)).hasPrefix("PaperlessMac.") } ?? false
    }
}
