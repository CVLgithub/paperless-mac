import AppKit

/// Keeps slim overlay scrollers even when a mouse is attached: AppKit otherwise switches back to
/// the wide legacy scrollers, which take space away from the content.
final class OverlayScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        super.scrollerStyle = .overlay
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        super.scrollerStyle = .overlay
    }

    override var scrollerStyle: NSScroller.Style {
        get { return .overlay }
        set { super.scrollerStyle = .overlay }
    }
}
