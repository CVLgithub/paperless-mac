import AppKit
import PaperlessCore

/// A popover with the same tint as the other glass, its arrow included. The material comes with the system,
/// so it needs none of its own.
final class GlassPopover: NSPopover {
    override func show(relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge) {
        let wasShown = isShown
        animates = !Motion.isReduced
        super.show(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge)
        guard !wasShown, let content = contentViewController?.view else { return }
        placeGround(behind: content.window?.contentView)
        // What it holds follows a little later, from the button that was clicked.
        content.wantsLayer = true
        Motion.fadeIn(content)
        Motion.slide(content, fromY: Motion.upwards(6, for: content))
    }

    /// The view around the contents cuts everything in it to the shape of the popover.
    private func placeGround(behind contents: NSView?) {
        guard let contents = contents, let frame = contents.superview,
              !frame.subviews.contains(where: { $0 is PopoverGroundView }) else { return }
        let ground = PopoverGroundView(frame: frame.bounds)
        ground.autoresizingMask = [.width, .height]
        frame.addSubview(ground, positioned: .below, relativeTo: contents)
    }
}

private final class PopoverGroundView: NSView {
    private var observer: GlassObserver?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        observer = GlassObserver { [weak self] in self?.applyColor() }
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let isDark = RedesignTheme.isDark(effectiveAppearance)
        layer?.backgroundColor = GlassKind.sheet.ground(isDark: isDark, mode: GlassEnvironment.shared.mode).cgColor
    }
}
