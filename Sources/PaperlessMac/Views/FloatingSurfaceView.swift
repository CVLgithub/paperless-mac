import AppKit

/// Frosted glass with a shadow behind it. The glass cuts off everything outside its round corners,
/// so the shadow belongs to a view around it.
final class FloatingSurfaceView: NSView {
    let glass: GlassSurfaceView
    private let shadowView: CardShadowView

    init(cornerRadius: CGFloat, shadow: RedesignTheme.ShadowSpec, glass: GlassSurfaceView) {
        self.glass = glass
        shadowView = CardShadowView(cornerRadius: cornerRadius, style: shadow)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(shadowView)
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Lets surface and shadow glide from their former width to the one they already have.
    func animateWidth(from oldWidth: CGFloat) {
        shadowView.animateWidth(from: oldWidth)
        glass.animateWidth(from: oldWidth)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        for view in [shadowView, glass] as [NSView] where view.frame != bounds { view.frame = bounds }
    }
}
