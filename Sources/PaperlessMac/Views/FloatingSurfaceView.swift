import AppKit
import PaperlessCore

/// One large piece of glass that floats above the content: the see-through surface, cut to round corners,
/// and around it the light edge with its shadow. What it holds goes into `glass`.
final class FloatingSurfaceView: PresentableView {
    let glass: GlassSurfaceView
    private let shadowStyle: GlassShadow
    private var edge: GlassEdge?
    private var observer: GlassObserver?

    var cornerRadius: CGFloat {
        didSet {
            guard cornerRadius != oldValue else { return }
            glass.cornerRadius = cornerRadius
            placeEdge()
        }
    }

    init(
        kind: GlassKind, shadow: GlassShadow, cornerRadius: CGFloat, blending: NSVisualEffectView.BlendingMode = .withinWindow
    ) {
        glass = GlassSurfaceView(kind: kind, blending: blending, cornerRadius: cornerRadius)
        shadowStyle = shadow
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(glass)
        edge = GlassEdge(on: layer)
        observer = GlassObserver { [weak self] in self?.placeEdge() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Lets surface, edge and shadow glide from their former width to the one they already have.
    func animateWidth(from oldWidth: CGFloat) {
        glass.animateWidth(from: oldWidth)
        guard let edge = edge?.layer, !Motion.isReduced else { return }
        let width = edge.bounds.width
        Motion.spring(edge, "bounds.size.width", from: width - bounds.width + oldWidth, to: width, with: .shell)
    }

    private func placeEdge() {
        letOverflow(by: shadowStyle.margin)
        edge?.update(
            bounds: bounds, radius: cornerRadius, shadow: shadowStyle, mode: GlassEnvironment.shared.mode,
            isDark: RedesignTheme.isDark(effectiveAppearance), scale: window?.backingScaleFactor ?? 2
        )
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if glass.frame != bounds { glass.frame = bounds }
        placeEdge()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { placeEdge() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        placeEdge()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        placeEdge()
    }
}
