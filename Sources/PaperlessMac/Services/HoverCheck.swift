import AppKit

/// For the demo in CI: the mouse may only be over what it points at. Finds views that follow it beyond their own bounds,
/// and puts the real mouse on a card to see which cards answer.
enum HoverCheck {
    private static var wide: [String: String] = [:]
    private static var stale: [String: String] = [:]
    private static var mouse: String?
    private static var isMouseRight = true

    static var isFine: Bool { wide.isEmpty && isMouseRight }

    /// - Parameter place: Where it was seen, for the report.
    static func look(at view: NSView?, place: String) {
        guard let view = view, !view.isHidden else { return }
        for area in view.trackingAreas where isOurs(area.owner) {
            let name = "\(type(of: view)) in \(view.superview.map { "\(type(of: $0))" } ?? "nothing")"
            let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
            let own = view.visibleBounds
            if !rect.isEmpty, !view.bounds.insetBy(dx: -1, dy: -1).contains(rect) {
                if wide[name] == nil { wide[name] = "\(place), \(rect) instead of \(own)" }
            } else if !own.isEmpty, !isSame(rect, own) {
                if stale[name] == nil { stale[name] = "\(place), \(rect) instead of \(own)" }
            }
        }
        view.subviews.forEach { look(at: $0, place: place) }
    }

    /// Only the system can say where the mouse is, so this one is moved for real.
    static func moveMouse(to view: NSView?) {
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        var target = CGPoint(x: 1, y: screenHeight - 1)
        if let view = view, let window = view.window {
            let middle = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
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
    static func mouseRests(on view: NSView, isHovered: Bool, othersHovered: Int, of count: Int) {
        let size = view.visibleRect.size
        mouse = "\(isHovered ? 1 : 0) card below the mouse and \(othersHovered) of \(count - 1) others are hovered, "
            + "mouse there: \(view.isUnderMouse), window is key: \(view.window?.isKeyWindow == true), "
            + "card \(Int(view.bounds.width))×\(Int(view.bounds.height)), visibleRect \(Int(size.width))×\(Int(size.height))"
        // Without the right to move the mouse nothing is hovered, which says nothing about the cards.
        isMouseRight = othersHovered == 0
    }

    static func report() {
        for (name, detail) in wide.sorted(by: { $0.key < $1.key }) { print("Follows the mouse too far: \(name) (\(detail))") }
        for (name, detail) in stale.sorted(by: { $0.key < $1.key }) { print("Mouse area is not up to date: \(name) (\(detail))") }
        print("Mouse on a card: \(mouse ?? "not tried")")
        print("Hover: \(isFine ? "ok" : "WRONG")")
    }

    private static func isSame(_ one: NSRect, _ other: NSRect) -> Bool {
        one.insetBy(dx: -1, dy: -1).contains(other) && other.insetBy(dx: -1, dy: -1).contains(one)
    }

    private static func isOurs(_ owner: AnyObject?) -> Bool {
        owner.map { String(reflecting: type(of: $0)).hasPrefix("PaperlessMac.") } ?? false
    }
}
