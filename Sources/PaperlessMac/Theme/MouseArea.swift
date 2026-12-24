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

    /// From now on `mouseEntered` and `mouseExited` tell when the mouse comes and goes. Call it once, in `init`.
    /// - Parameter owner: Gets the events, the view itself if there is none.
    func followMouse(for owner: NSObject? = nil, when activity: NSTrackingArea.Options = .activeInKeyWindow) {
        addSubview(MouseAreaView(owner: owner ?? self, activity: activity), positioned: .below, relativeTo: nil)
    }
}

/// Follows the mouse for the view it lies in. That view may let its shadow be seen outside, and then the system takes it
/// for visible up to the edge of the scroll area: one mouse would be over every card at once. This one shows nothing and
/// always ends at its bounds, so the system can go on keeping the area up to date.
final class MouseAreaView: NSView {
    fileprivate init(owner: NSObject, activity: NSTrackingArea.Options) {
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        clipsToBounds = true
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, activity, .inVisibleRect], owner: owner, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        fill()
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) { fill() }

    private func fill() {
        if let place = superview?.bounds, place != frame { frame = place }
    }
}
