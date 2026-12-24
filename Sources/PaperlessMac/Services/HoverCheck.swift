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

    /// Only the system can say where the mouse is, so this one is moved for real.
    static func moveMouse(to view: NSView?) {
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        var target = CGPoint(x: 1, y: screenHeight - 1)
        if let view = view, let window = view.window {
            let seen = view.visibleBounds, middle = NSPoint(x: seen.midX, y: seen.midY)
            let place = window.convertPoint(toScreen: view.convert(middle, to: nil))
            target = CGPoint(x: place.x, y: screenHeight - place.y)
        }
        // Two moves: an area only notices the mouse on its way in.
        for step in [CGPoint(x: target.x + 3, y: target.y + 3), target] {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: step, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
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
