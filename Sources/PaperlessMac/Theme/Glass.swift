import AppKit
import PaperlessCore
import QuartzCore

extension GlassColor {
    var cgColor: CGColor { nsColor.cgColor }
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

/// Decides for the whole app how its glass looks: the switch of the app and the settings for
/// "Transparenz reduzieren" and "Kontrast erhöhen". Every change is shown at once.
final class GlassEnvironment: NSObject {
    static let shared = GlassEnvironment()
    fileprivate static let didChange = Notification.Name("PaperlessGlassModeDidChange")

    private(set) var mode: GlassMode = .glass

    /// The switch in the menu and the settings.
    var isWanted = true {
        didSet { if isWanted != oldValue { update() } }
    }

    /// Shows a version whatever the system says; for the pictures of the demo.
    var forcedMode: GlassMode? {
        didSet { if forcedMode != oldValue { update() } }
    }

    private override init() {
        super.init()
        mode = currentMode
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemSettingsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    private var currentMode: GlassMode {
        forcedMode ?? GlassMode.resolve(
            isWanted: isWanted,
            reducesTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            increasesContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
    }

    @objc private func systemSettingsDidChange() { update() }

    private func update() {
        let next = currentMode
        guard next != mode else { return }
        mode = next
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

/// Calls back whenever another version of the glass is to be shown, as long as it is kept.
final class GlassObserver {
    private let token: NSObjectProtocol

    init(_ change: @escaping () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: GlassEnvironment.didChange, object: nil, queue: nil
        ) { _ in change() }
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}

extension CALayer {
    /// Layers without a view would fade to every new value on their own.
    func stopImplicitAnimations() {
        var none: [String: CAAction] = [:]
        for key in ["bounds", "position", "contents", "contentsCenter", "contentsScale", "backgroundColor", "cornerRadius",
                    "hidden", "opacity", "sublayers", "onOrderIn", "onOrderOut", "shadowOpacity", "shadowPath"] {
            none[key] = NSNull()
        }
        actions = none
    }
}

// MARK: - Edge

/// Shadow, light edge and inner glow of one piece of glass: a single layer with a picture that is drawn
/// once per size of corner and shared by all pieces alike. Only its middle is stretched.
final class GlassEdge {
    private struct Look: Hashable {
        let radius: CGFloat
        /// Zero unless the light depends on it.
        let capsuleHeight: CGFloat
        let height: CGFloat
        let shadow: GlassShadow
        let mode: GlassMode
        let isDark: Bool
        let isTinted: Bool
        let scale: CGFloat
    }

    private static var pictures: [Look: CGImage] = [:]

    let layer = CALayer()
    private var look: Look?
    private var bounds: CGRect = .null

    init(on host: CALayer?) {
        layer.stopImplicitAnimations()
        layer.anchorPoint = .zero
        // Above ground and marker, whatever is added later.
        layer.zPosition = 1
        host?.addSublayer(layer)
    }

    /// - Parameter bounds: The glass in the layer that holds this edge.
    func update(
        bounds: CGRect, radius: CGFloat, shadow: GlassShadow, mode: GlassMode, isDark: Bool, isTinted: Bool = false,
        scale: CGFloat
    ) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(radius, bounds.width / 2, bounds.height / 2)
        let isCapsule = GlassEdgeStyle.isCapsule(radius: radius, height: bounds.height)
        let next = Look(
            radius: radius, capsuleHeight: isCapsule ? bounds.height : 0,
            // Panels are all drawn in the same height; only very low ones differ.
            height: isCapsule ? bounds.height : min(bounds.height, 100),
            shadow: shadow, mode: mode, isDark: isDark, isTinted: isTinted, scale: scale
        )
        guard next != look || bounds != self.bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if next != look {
            let slice = GlassEdgeSlice.compute(radius: next.radius, height: next.height, shadow: shadow, scale: scale)
            layer.contents = Self.picture(of: next, slice)
            layer.contentsScale = scale
            layer.contentsCenter = slice.center
            look = next
        }
        self.bounds = bounds
        layer.frame = bounds.insetBy(dx: -shadow.margin, dy: -shadow.margin)
        CATransaction.commit()
    }

    private static func picture(of look: Look, _ slice: GlassEdgeSlice) -> CGImage? {
        if let known = pictures[look] { return known }
        guard let picture = draw(look, slice) else { return nil }
        if pictures.count > 80 { pictures.removeAll() }
        pictures[look] = picture
        return picture
    }

    private static func draw(_ look: Look, _ slice: GlassEdgeSlice) -> CGImage? {
        let scale = look.scale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int((slice.size.width * scale).rounded()), height: Int((slice.size.height * scale).rounded()),
            bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let style = GlassEdgeStyle.edge(isDark: look.isDark, mode: look.mode, isTinted: look.isTinted)
        let all = CGRect(origin: .zero, size: slice.size)
        func outline(_ inset: CGFloat) -> CGPath {
            let rect = slice.shape.insetBy(dx: inset, dy: inset)
            let radius = max(0, min(look.radius - inset, rect.width / 2, rect.height / 2))
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        // What throws a shadow stands outside of the picture, so that only the shadow is in it.
        let aside = 2 * slice.size.width + 100
        func shadow(of path: CGPath, offset: CGFloat, blur: CGFloat, color: GlassColor) {
            context.saveGState()
            // Shadows ignore the scale of the context.
            context.setShadow(
                offset: CGSize(width: -aside * scale, height: -offset * scale), blur: blur * scale, color: color.cgColor
            )
            context.translateBy(x: aside, y: 0)
            context.setFillColor(GlassColor.black(1).cgColor)
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }
        let shape = outline(0)

        context.saveGState()
        context.addRect(all)
        context.addPath(shape)
        context.clip(using: .evenOdd)
        for part in [look.shadow.depth, look.shadow.contact] {
            shadow(of: shape, offset: part.offset, blur: part.blur, color: .black(part.opacity(isDark: look.isDark)))
        }
        context.addPath(outline(-GlassEdgeStyle.hairlineWidth))
        context.setFillColor(style.hairline.cgColor)
        context.fillPath()
        context.restoreGState()

        if style.glow.alpha > 0 {
            let inner = outline(GlassEdgeStyle.rimWidth)
            context.saveGState()
            context.addPath(inner)
            context.clip()
            let surroundings = CGMutablePath()
            surroundings.addRect(all.insetBy(dx: -20, dy: -20))
            surroundings.addPath(inner)
            shadow(of: surroundings, offset: 0, blur: GlassEdgeStyle.glowWidth, color: style.glow)
            context.restoreGState()
        }

        context.saveGState()
        context.addPath(shape)
        context.addPath(outline(GlassEdgeStyle.rimWidth))
        context.clip(using: .evenOdd)
        let height = slice.shape.height
        let stops = style.stops(height: height, reach: GlassEdgeStyle.reach(radius: look.radius, height: height))
        if let gradient = CGGradient(
            colorsSpace: space, colors: stops.map { $0.color.cgColor } as CFArray, locations: stops.map { CGFloat($0.location) }
        ) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: slice.shape.maxY), end: CGPoint(x: 0, y: slice.shape.minY), options: []
            )
        }
        context.restoreGState()
        return context.makeImage()
    }
}

// MARK: - Surface

/// The see-through part of one large piece of glass: material of the system and tint, cut to round corners.
/// Without transparency it is one opaque colour and costs nothing.
final class GlassSurfaceView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintLayer = CALayer()
    private let kind: GlassKind
    private var observer: GlassObserver?
    private var glides = 0
    /// Looks the same without transparency everywhere, for a surface on top of glass.
    var isAlwaysSolid = false {
        didSet { if isAlwaysSolid != oldValue { applyAppearance() } }
    }

    /// Whether the desktop or the content of the window shines through.
    var blending: NSVisualEffectView.BlendingMode {
        didSet { if blending != oldValue { applyBlending() } }
    }

    var cornerRadius: CGFloat {
        didSet {
            guard cornerRadius != oldValue else { return }
            layer?.cornerRadius = cornerRadius
            applyBlending()
        }
    }

    init(kind: GlassKind, blending: NSVisualEffectView.BlendingMode = .withinWindow, cornerRadius: CGFloat) {
        self.kind = kind
        self.blending = blending
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true

        switch kind {
        case .bar: effectView.material = .hudWindow
        case .panel: effectView.material = .sidebar
        case .sheet: effectView.material = .popover
        }
        effectView.wantsLayer = true
        effectView.autoresizingMask = [.width, .height]
        addSubview(effectView)
        tintLayer.stopImplicitAnimations()
        effectView.layer?.addSublayer(tintLayer)
        applyBlending()
        observer = GlassObserver { [weak self] in self?.applyAppearance() }
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    /// Whether the material of the system is in use, for the check that there are only a few of them.
    var showsMaterial: Bool { !effectView.isHidden }

    override func layout() {
        super.layout()
        if tintLayer.frame != effectView.bounds { tintLayer.frame = effectView.bounds }
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    /// Lets the surface glide from its former width to the one it already has. The material is as wide as
    /// the wider of both meanwhile, the round corners cut it off.
    func animateWidth(from oldWidth: CGFloat) {
        guard let layer = layer, !Motion.isReduced else { return }
        glides += 1
        let glide = glides
        effectView.frame = NSRect(x: 0, y: 0, width: max(oldWidth, bounds.width), height: bounds.height)
        tintLayer.frame = effectView.bounds
        Motion.spring(layer, "bounds.size.width", from: oldWidth, to: bounds.width, with: .shell) { [weak self] in
            guard let self = self, glide == self.glides else { return }
            self.effectView.frame = self.bounds
            self.needsLayout = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyBlending() {
        effectView.blendingMode = blending
        // A panel in front of the desktop becomes calm with its window, like the sidebars of the system.
        effectView.state = blending == .behindWindow ? .followsWindowActiveState : .active
        // The desktop is brought in by the window server, which cuts it only to the mask of the view itself.
        effectView.maskImage = blending == .behindWindow ? Self.mask(radius: cornerRadius) : nil
    }

    private static func mask(radius: CGFloat) -> NSImage {
        let side = 2 * radius + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    private func applyAppearance() {
        let mode = isAlwaysSolid && GlassEnvironment.shared.mode == .glass ? .solid : GlassEnvironment.shared.mode
        let ground = kind.ground(isDark: RedesignTheme.isDark(effectiveAppearance), mode: mode).cgColor
        effectView.setIsHidden(!mode.isTranslucent)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.backgroundColor = ground
        layer?.backgroundColor = mode.isTranslucent ? nil : ground
        CATransaction.commit()
    }
}

// MARK: - Controls on glass

/// Turns a round control of the top bar into glass: tint and edge. The material lies behind the whole
/// group (`GlassBackdropView`), so a control needs no view for it.
final class GlassCapsule {
    private weak var view: NSView?
    private let edge: GlassEdge
    private let radius: CGFloat
    private var observer: GlassObserver?

    /// Without content behind it the glass has nothing to show and is opaque.
    var isAboveContent = true {
        didSet { if isAboveContent != oldValue { change() } }
    }

    private let change: () -> Void
    private var isTinted = false

    /// - Parameter change: Called when the control has to bring its colours up to date.
    init(_ view: NSView, radius: CGFloat, change: @escaping () -> Void) {
        self.view = view
        self.radius = radius
        self.change = change
        edge = GlassEdge(on: view.layer)
        observer = GlassObserver(change)
    }

    /// Colours of ground and edge.
    /// - Parameters:
    ///   - fill: Ground of a control that is not see-through, such as a chosen one.
    ///   - isTinted: It is a strong colour, which gets a softer light.
    func apply(isHovered: Bool, fill: NSColor? = nil, isTinted: Bool = false) {
        guard let view = view, let layer = view.layer else { return }
        self.isTinted = isTinted
        let mode = GlassEnvironment.shared.mode
        let isDark = RedesignTheme.isDark(view.effectiveAppearance)
        layer.borderWidth = 0
        if let fill = fill {
            layer.backgroundColor = RedesignTheme.resolveCGColor(fill, for: view.effectiveAppearance)
        } else {
            let ground = GlassKind.bar.ground(isDark: isDark, mode: isAboveContent ? mode : .solid)
            // White on white would not be seen, so an opaque ground gets darker instead.
            let hover = isDark || ground.alpha < 1 ? GlassInk.ink(isDark: isDark).hover : GlassColor.black(0.05)
            layer.backgroundColor = (isHovered ? hover.over(ground) : ground).cgColor
        }
        placeEdge()
    }

    /// Follows a new size.
    func placeEdge() {
        guard let view = view else { return }
        view.letOverflow(by: GlassShadow.bar.margin)
        edge.update(
            bounds: view.bounds, radius: radius, shadow: .bar, mode: GlassEnvironment.shared.mode,
            isDark: RedesignTheme.isDark(view.effectiveAppearance), isTinted: isTinted,
            scale: view.window?.backingScaleFactor ?? 2
        )
    }
}

/// Behind the top bar: the soft end of the content and one shared material, cut to the controls of the bar.
final class GlassBackdropView: NSView, GlidesByItself {
    /// A picture of one column. Unlike a gradient layer it stands upright in every coordinate system.
    private let fade = CALayer()
    private let effectView = NSVisualEffectView()
    private var observer: GlassObserver?
    /// Material of the controls on the left while the bar gets wider or narrower: they glide the other way.
    private var leadingView: NSVisualEffectView?
    private var leadingCapsules: [NSRect] = []
    private var trailingCapsules: [NSRect] = []
    private var shownCapsules: (rects: [NSRect], size: NSSize)?
    private var glides = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        fade.stopImplicitAnimations()
        layer?.addSublayer(fade)
        Self.prepare(effectView)
        addSubview(effectView)
        observer = GlassObserver { [weak self] in self?.applyAppearance() }
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Height of the bar itself. The fade runs a little further.
    var barHeight: CGFloat = RedesignTheme.topbarHeight

    private static func prepare(_ view: NSVisualEffectView) {
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
    }

    /// The controls that are glass, in this view: those that keep to its left edge and those that keep to the right one.
    func setCapsules(leading: [NSRect], trailing: [NSRect]) {
        leadingCapsules = leading
        trailingCapsules = trailing
        cutMaterial()
    }

    /// One material cannot move in two directions. For as long as it takes the left controls get their own.
    func glide(from old: NSRect, with spring: Spring) {
        guard let layer = layer, old.width != bounds.width else { return }
        glides += 1
        let glide = glides
        fade.frame = NSRect(x: 0, y: 0, width: max(old.width, bounds.width), height: bounds.height)
        if !effectView.isHidden, !leadingCapsules.isEmpty {
            let view = leadingView ?? NSVisualEffectView()
            if leadingView == nil {
                Self.prepare(view)
                addSubview(view)
                leadingView = view
            }
            view.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
            view.maskImage = Self.mask(leadingCapsules, size: view.frame.size)
        }
        cutMaterial()
        Motion.glide(effectView, fromX: old.width - bounds.width, with: spring)
        Motion.springFrame(layer, from: old, to: frame, with: spring)
        DispatchQueue.main.asyncAfter(deadline: .now() + spring.settlingTime()) { [weak self] in
            guard let self = self, glide == self.glides else { return }
            self.leadingView?.removeFromSuperview()
            self.leadingView = nil
            self.fade.frame = self.bounds
            self.cutMaterial()
        }
    }

    private func cutMaterial() {
        let size = NSSize(width: bounds.width, height: barHeight)
        let capsules = (leadingView == nil ? leadingCapsules : []) + trailingCapsules
        guard size.width > 0, !effectView.isHidden, !isHidden else { return }
        if let shown = shownCapsules, shown.rects == capsules, shown.size == size { return }
        shownCapsules = (capsules, size)
        effectView.maskImage = Self.mask(capsules, size: size)
    }

    private static func mask(_ rects: [NSRect], size: NSSize) -> NSImage {
        NSImage(size: size, flipped: true) { _ in
            NSColor.black.setFill()
            for rect in rects {
                NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
            }
            return true
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let bar = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        if effectView.frame != bar { effectView.frame = bar }
        if leadingView == nil, fade.frame != bounds { fade.frame = bounds }
        cutMaterial()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    /// Nothing runs below the bar: neither fade nor material are needed.
    override var isHidden: Bool {
        didSet { if !isHidden, isHidden != oldValue { cutMaterial() } }
    }

    private func applyAppearance() {
        let mode = GlassEnvironment.shared.mode
        effectView.setIsHidden(!mode.isTranslucent)
        leadingView?.setIsHidden(!mode.isTranslucent)
        fade.contents = fadePicture(GlassScrollEdge.stops(mode: mode, barHeight: barHeight))
        cutMaterial()
    }

    private func fadePicture(_ stops: [(location: Double, opacity: Double)]) -> CGImage? {
        let height = Int(GlassScrollEdge.height) * 2
        let canvas = RedesignTheme.resolveCGColor(RedesignTheme.bgCanvas, for: effectiveAppearance)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let gradient = CGGradient(
            colorsSpace: space, colors: stops.compactMap { canvas.copy(alpha: CGFloat($0.opacity)) } as CFArray,
            locations: stops.map { CGFloat($0.location) }
        ) else { return nil }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: .zero, options: [])
        return context.makeImage()
    }
}

// MARK: - Marker

/// The ground of the chosen entry in a list or switch. It lies below the entries and glides to the next one.
final class SlidingMarker {
    let layer = CALayer()

    init(cornerRadius: CGFloat) {
        layer.stopImplicitAnimations()
        layer.anchorPoint = .zero
        layer.zPosition = -1
        layer.cornerRadius = cornerRadius
        layer.isHidden = true
    }

    /// - Parameters:
    ///   - frame: Place of the chosen entry in `host`; nothing is chosen without it.
    ///   - animated: A marker on its way goes on gliding in any case, for example if a layout moves its goal.
    func move(to frame: CGRect?, in host: CALayer?, animated: Bool, with spring: Spring = .marker) {
        guard let frame = frame, let host = host, !frame.isEmpty else {
            layer.isHidden = true
            return
        }
        if layer.superlayer !== host { host.addSublayer(layer) }
        let former = layer.isHidden ? nil : layer.frame
        guard frame != former else { return }
        let isMoving = !(layer.animationKeys() ?? []).isEmpty
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.isHidden = false
        layer.frame = frame
        CATransaction.commit()
        if animated || isMoving, let former = former {
            Motion.springFrame(layer, from: former, with: spring)
        } else {
            layer.removeAllAnimations()
        }
    }
}
