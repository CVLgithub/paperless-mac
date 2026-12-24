import AppKit

extension NSView {
    /// What can be seen of the view itself. `visibleRect` alone reaches beyond the view as soon as it lets its shadow be
    /// seen (`letOverflow`): up to the edge of the scroll area, across all the other cards.
    var visibleBounds: NSRect {
        let part = visibleRect.intersection(bounds)
        return part.isNull ? .zero : part
    }

    /// Whether the mouse rests on the visible part of the view.
    var isUnderMouse: Bool {
        guard let window = window else { return false }
        return visibleBounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// Tells the owner when the mouse comes and goes. It belongs into `updateTrackingAreas()`, which AppKit calls whenever
    /// the view moves. The option `.inVisibleRect` would save that, but it goes by `visibleRect`: one mouse would then be
    /// over every card at once.
    /// - Parameters:
    ///   - old: The area of the last call, which is replaced.
    ///   - owner: Gets the events, the view itself if there is none.
    func followMouse(
        insteadOf old: NSTrackingArea?, owner: Any? = nil, when activity: NSTrackingArea.Options = .activeInKeyWindow
    ) -> NSTrackingArea {
        if let old = old { removeTrackingArea(old) }
        // Cards are made before they scroll into sight, and pages are hidden. An empty area would leave them without the
        // mouse if nobody asks again once they are seen.
        let seen = visibleBounds
        let area = NSTrackingArea(
            rect: seen.isEmpty ? bounds : seen, options: [.mouseEnteredAndExited, activity],
            owner: owner ?? self, userInfo: nil
        )
        addTrackingArea(area)
        return area
    }
}
