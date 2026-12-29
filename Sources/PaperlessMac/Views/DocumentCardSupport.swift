import AppKit
import PaperlessCore
import QuartzCore

/// Everything a card or row shows of a document besides its picture. Two equal models look the same.
struct DocumentCardModel: Equatable {
    struct TagDot: Equatable {
        let name: String
        let color: String?
    }

    let documentID: Int
    let title: String
    let correspondent: String
    let date: String
    let typeName: String?
    let pages: String?
    let tags: [TagDot]
    let badge: StudiumAssignmentBadge?
    let versionBadge: DocumentVersionBadge?
    let isPinnedOffline: Bool
    let isSelectionMode: Bool
    let isChecked: Bool

    /// - Parameter progress: "Seite 12 von 48" in place of the number of pages. It needs the room of the type.
    init(document: PaperlessDocument, state: AppState, tagLimit: Int, progress: String? = nil) {
        documentID = document.id
        title = document.displayTitle
        correspondent = state.correspondentName(for: document.correspondent) ?? ""
        date = DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString)
        let type = state.documentTypeName(for: document.documentType) ?? ""
        typeName = type.isEmpty || progress != nil ? nil : type
        pages = progress ?? document.pageCount.flatMap { $0 > 0 ? "\($0) S." : nil }
        tags = state.resolvedNonInboxTags(for: document, limit: tagLimit).map {
            TagDot(name: $0.name, color: $0.color)
        }
        badge = state.studiumBadge(for: document.id)
        versionBadge = state.versionBadge(for: document)
        isPinnedOffline = state.isDocumentPinnedOffline(document.id)
        isSelectionMode = state.isSelectionMode
        isChecked = state.selectedDocumentIDs.contains(document.id)
    }
}

/// Loads the preview of one card and keeps the shown one until the next is there.
final class DocumentThumbnailLoader {
    private var token: ThumbnailToken?
    private var key: String?
    private var isLoading = false
    private let size: (_ scale: CGFloat) -> ThumbnailSize
    private let show: (NSImage?) -> Void
    private var hasImage = false
    private var document: PaperlessDocument?
    private weak var state: AppState?

    /// - Parameter size: Pictures have more pixels on a Retina screen.
    init(size: @escaping (_ scale: CGFloat) -> ThumbnailSize, show: @escaping (NSImage?) -> Void) {
        self.size = size
        self.show = show
    }

    /// Does nothing if the picture is already shown or on its way.
    func load(_ document: PaperlessDocument, scale: CGFloat, state: AppState) {
        let size = self.size(scale), newKey = ThumbnailCache.shared.key(for: document, size: size)
        if key == newKey, hasImage || isLoading { return }
        token?.cancel()
        key = newKey
        if hasImage, document.id != self.document?.id { setImage(nil) }
        self.document = document
        self.state = state
        isLoading = true
        token = state.loadThumbnail(for: document, size: size) { [weak self] image in
            guard let self = self, self.key == newKey else { return }
            self.isLoading = false
            self.setImage(image)
        }
    }

    /// The view has come to another screen. The picture stays until the one for this screen is there.
    func scaleDidChange(to scale: CGFloat) {
        guard key != nil, let document = document, let state = state else { return }
        load(document, scale: scale, state: state)
    }

    /// Stops loading for a view that is no longer visible; the picture stays for the next use.
    func cancel() {
        token?.cancel()
        token = nil
        isLoading = false
    }

    /// Also lets go of the picture. The memory cache still has it, unless it is long out of sight.
    func release() {
        cancel()
        key = nil
        if hasImage { setImage(nil) }
    }

    private func setImage(_ image: NSImage?) {
        hasImage = image != nil
        show(image)
    }
}

/// Top-aligned aspect-fill image view matching CSS `object-fit: cover; object-position: top center;`.
/// The picture is the content of a layer, so the GPU scales it. That layer rounds its own
/// corners: masking a whole view with its subviews costs an extra drawing pass per card.
final class AspectFillTopImageView: NSView {
    private let imageLayer = CALayer()

    var image: NSImage? {
        didSet {
            guard image !== oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            placeImage()
            CATransaction.commit()
        }
    }

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        imageLayer.cornerRadius = cornerRadius
        imageLayer.masksToBounds = true
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeImage()
        CATransaction.commit()
    }

    private func placeImage() {
        guard let size = image?.size, size.width > 0, size.height > 0, bounds.width > 0 else {
            imageLayer.frame = .zero
            return
        }
        let scale = max(bounds.width / size.width, bounds.height / size.height)
        let visibleWidth = min(1, bounds.width / (size.width * scale))
        let visibleHeight = min(1, bounds.height / (size.height * scale))
        imageLayer.frame = bounds
        imageLayer.contentsRect = CGRect(
            x: (1 - visibleWidth) * 0.5,
            y: 1 - visibleHeight,
            width: visibleWidth,
            height: visibleHeight
        )
    }
}

/// Soft elevation shadow with a fixed outline, so it is never derived from the contents.
final class CardShadowView: NSView {
    private let cornerRadius: CGFloat
    private var lastShadowSize: NSSize = .zero

    var shadowStyle: RedesignTheme.ShadowSpec {
        didSet {
            if shadowStyle != oldValue { applyShadow(for: effectiveAppearance) }
        }
    }

    init(cornerRadius: CGFloat, style: RedesignTheme.ShadowSpec = RedesignTheme.Shadow.card) {
        self.cornerRadius = cornerRadius
        self.shadowStyle = style
        super.init(frame: .zero)
        wantsLayer = true
        shadow = NSShadow()
        layer?.masksToBounds = false
        applyShadow(for: effectiveAppearance)
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyShadow(for appearance: NSAppearance) {
        shadowStyle.apply(to: layer, appearance: appearance)
    }

    /// Switches elevation style with an optional pure-layer animation (leaving `shadowPath` untouched).
    func setShadowStyle(_ newStyle: RedesignTheme.ShadowSpec, animated: Bool) {
        guard newStyle != shadowStyle else { return }
        let oldStyle = shadowStyle
        shadowStyle = newStyle
        guard animated, !Motion.isReduced, window != nil, let layer = layer else {
            applyShadow(for: effectiveAppearance)
            return
        }
        let appearance = effectiveAppearance
        let sign: CGFloat = layer.isGeometryFlipped ? 1 : -1
        let timing = CAMediaTimingFunction(name: .easeOut)

        let opAnim = CABasicAnimation(keyPath: "shadowOpacity")
        opAnim.fromValue = oldStyle.opacity(for: appearance)
        opAnim.toValue = newStyle.opacity(for: appearance)
        opAnim.duration = Motion.duration
        opAnim.timingFunction = timing
        layer.add(opAnim, forKey: "hover.shadowOpacity")

        let radAnim = CABasicAnimation(keyPath: "shadowRadius")
        radAnim.fromValue = oldStyle.radius
        radAnim.toValue = newStyle.radius
        radAnim.duration = Motion.duration
        radAnim.timingFunction = timing
        layer.add(radAnim, forKey: "hover.shadowRadius")

        let offAnim = CABasicAnimation(keyPath: "shadowOffset")
        offAnim.fromValue = NSValue(size: NSSize(width: 0, height: sign * oldStyle.offsetY))
        offAnim.toValue = NSValue(size: NSSize(width: 0, height: sign * newStyle.offsetY))
        offAnim.duration = Motion.duration
        offAnim.timingFunction = timing
        layer.add(offAnim, forKey: "hover.shadowOffset")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyShadow(for: appearance)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyShadow(for: effectiveAppearance)
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        letOverflow()
        guard bounds.size != lastShadowSize else { return }
        lastShadowSize = bounds.size
        layer?.shadowPath = outline(of: bounds.size)
    }

    private func outline(of size: NSSize) -> CGPath {
        let radius = min(cornerRadius, size.width / 2, size.height / 2)
        return CGPath(
            roundedRect: CGRect(origin: .zero, size: size), cornerWidth: radius, cornerHeight: radius, transform: nil
        )
    }
}

/// Compact blue version badge (`v2`, with unread dot while unread) for cards and list rows (R7).
/// Manual layout with cached text widths so scrolling stays smooth on Catalina.
final class VersionBadgeView: NSView {
    static let badgeHeight: CGFloat = 19
    private static let textFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let iconSize: CGFloat = 10
    private static let dotSize: CGFloat = 5
    private static let horizontalPadding: CGFloat = 6
    private static let elementGap: CGFloat = 3.5
    private static let sizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "v2")
        lbl.font = textFont
        return lbl
    }()
    private static let textHeight: CGFloat = sizingLabel.intrinsicContentSize.height
    private static var textWidthCache: [String: CGFloat] = [:]

    private static func cachedTextWidth(_ text: String) -> CGFloat {
        if let known = textWidthCache[text] { return known }
        sizingLabel.stringValue = text
        let w = ceil(sizingLabel.intrinsicContentSize.width)
        if textWidthCache.count > 128 { textWidthCache.removeAll() }
        textWidthCache[text] = w
        return w
    }

    private let unreadDot = NSView()
    private let iconView = NSImageView()
    private let textLabel = NSTextField(labelWithString: "")

    private var shown: DocumentVersionBadge?
    private var cachedTextW: CGFloat = 0
    private(set) var measuredWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.badgeHeight / 2
        layer?.borderWidth = 1
        isHidden = true

        unreadDot.wantsLayer = true
        unreadDot.layer?.cornerRadius = Self.dotSize / 2
        unreadDot.isHidden = true
        addSubview(unreadDot)

        iconView.image = VectorIcons.icon(.layers, size: Self.iconSize, template: true)
        addSubview(iconView)

        textLabel.font = Self.textFont
        textLabel.lineBreakMode = .byTruncatingTail
        addSubview(textLabel)

        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: measuredWidth, height: Self.badgeHeight)
    }

    func configure(_ badge: DocumentVersionBadge?) {
        guard badge != shown else { return }
        shown = badge
        guard let badge = badge else {
            isHidden = true
            measuredWidth = 0
            toolTip = nil
            return
        }

        isHidden = false
        let text = badge.shortText
        textLabel.stringValue = text
        cachedTextW = Self.cachedTextWidth(text)
        unreadDot.isHidden = !badge.hasUnread
        var w = Self.horizontalPadding * 2 + Self.iconSize + Self.elementGap + cachedTextW
        if badge.hasUnread {
            w += Self.dotSize + Self.elementGap
        }
        measuredWidth = ceil(w)
        toolTip = badge.tooltip
        setAccessibilityLabel(badge.tooltip)
        applyAppearance()
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        var x = Self.horizontalPadding
        if shown?.hasUnread == true {
            unreadDot.frame = roundedToPixels(NSRect(
                x: x,
                y: (h - Self.dotSize) / 2,
                width: Self.dotSize,
                height: Self.dotSize
            ))
            x += Self.dotSize + Self.elementGap
        }
        iconView.frame = roundedToPixels(NSRect(
            x: x,
            y: (h - Self.iconSize) / 2,
            width: Self.iconSize,
            height: Self.iconSize
        ))
        x += Self.iconSize + Self.elementGap
        textLabel.place(NSRect(
            x: x,
            y: (h - Self.textHeight) / 2,
            width: cachedTextW,
            height: Self.textHeight
        ))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        let isUnread = shown?.hasUnread == true
        let borderAlpha: CGFloat = isUnread ? 0.34 : 0.22
        let bg = RedesignTheme.accentSoft
        let border = RedesignTheme.accent.faded(borderAlpha)
        let fg = RedesignTheme.studiumBadgeText

        layer?.backgroundColor = RedesignTheme.resolveOpaque(bg, over: RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        textLabel.textColor = fg
        iconView.contentTintColor = fg
        unreadDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentText, for: appearance)
    }
}

/// Compact pin badge shown on cards and list rows for documents kept permanently offline.
final class PinnedOfflineBadgeView: NSView {
    static let badgeHeight: CGFloat = StudiumBadgeView.badgeHeight
    static let badgeWidth: CGFloat = StudiumBadgeView.badgeHeight
    private static let iconSize: CGFloat = 10

    private let iconView = NSImageView()
    private var isShown = false

    var measuredWidth: CGFloat { isShown ? Self.badgeWidth : 0 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.badgeHeight / 2
        layer?.borderWidth = 1
        isHidden = true

        iconView.image = VectorIcons.icon(.pin, size: Self.iconSize, template: true)
        addSubview(iconView)

        toolTip = "Dauerhaft lokal gespeichert"
        setAccessibilityLabel("Dauerhaft lokal gespeichert")
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: measuredWidth, height: Self.badgeHeight)
    }

    func configure(pinned: Bool) {
        guard pinned != isShown else { return }
        isShown = pinned
        isHidden = !pinned
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        super.layout()
        iconView.frame = roundedToPixels(NSRect(
            x: (bounds.width - Self.iconSize) / 2,
            y: (bounds.height - Self.iconSize) / 2,
            width: Self.iconSize,
            height: Self.iconSize
        ))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        let bg = RedesignTheme.accentSoft
        let border = RedesignTheme.accent.faded(0.24)
        let fg = RedesignTheme.studiumBadgeText
        layer?.backgroundColor = RedesignTheme.resolveOpaque(bg, over: RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        iconView.contentTintColor = fg
    }
}

/// Shown instead of an empty list or grid, with the reason for it.
final class DocumentEmptyStateView: NSView {
    private struct Content: Equatable {
        let title: String
        let subtitle: String
        let canRetry: Bool
    }

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let onRetry: () -> Void
    private let retryButton = PillTextButton(title: "Erneut versuchen", primary: false)
    private let stack = NSStackView()
    private var shown: Content?

    init(onRetry: @escaping () -> Void) {
        self.onRetry = onRetry
        super.init(frame: .zero)
        isHidden = true
        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        subtitleLabel.font = RedesignTheme.fontBody
        subtitleLabel.textColor = RedesignTheme.textSecondary
        for label in [titleLabel, subtitleLabel] {
            label.alignment = .center
            label.isSelectable = false
        }
        retryButton.target = self
        retryButton.action = #selector(retryClicked)

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setViews([titleLabel, subtitleLabel, retryButton], in: .center)
        stack.setCustomSpacing(14, after: subtitleLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 520)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func retryClicked() { onRetry() }

    func update(state: AppState) {
        let content = Self.content(for: state)
        guard content != shown else { return }
        shown = content
        isHidden = content == nil
        guard let content = content else { return }
        titleLabel.stringValue = content.title
        subtitleLabel.stringValue = content.subtitle
        retryButton.isHidden = !content.canRetry
    }

    private static func content(for state: AppState) -> Content? {
        guard state.documents.isEmpty, !state.isLoading else { return nil }
        if state.session == nil && !state.isDemoMode {
            return Content(
                title: "Nicht verbunden",
                subtitle: "Verbinde dich mit deinem Paperless-Server oder öffne die Demo-Ansicht.",
                canRetry: false
            )
        }
        if let error = state.errorMessage, !error.isEmpty {
            return Content(title: "Dokumente konnten nicht geladen werden", subtitle: error, canRetry: true)
        }
        if InboxScope(state.listRequest, inbox: state.inboxTags) == .inbox {
            let ending = state.inbox.endingOfShownList
            return Content(
                title: ending?.title ?? "Posteingang leer",
                subtitle: ending?.message ?? "Hier liegt gerade nichts, um das du dich kümmern musst.",
                canRetry: false
            )
        }
        return Content(
            title: "Keine Dokumente gefunden",
            subtitle: "Passe Suche oder Filter an, um Dokumente anzuzeigen.",
            canRetry: false
        )
    }
}

extension NSView {
    /// Sets the frame from the rectangle the layout engine would use for the visible contents.
    func place(_ alignmentRect: NSRect) {
        let scale = pixelsPerPoint
        let newFrame = frame(forAlignmentRect: NSRect(
            x: roundedToPixel(alignmentRect.minX),
            y: roundedToPixel(alignmentRect.minY),
            width: ceil(alignmentRect.width * scale) / scale,
            height: ceil(alignmentRect.height * scale) / scale
        ))
        if newFrame != frame { frame = newFrame }
    }

    /// Moves every edge to the nearest pixel, half pixels up like the layout engine does.
    func roundedToPixels(_ rect: NSRect) -> NSRect {
        let x = roundedToPixel(rect.minX)
        let y = roundedToPixel(rect.minY)
        return NSRect(x: x, y: y, width: roundedToPixel(rect.maxX) - x, height: roundedToPixel(rect.maxY) - y)
    }

    /// Views are often laid out before they are in a window.
    var pixelsPerPoint: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    func roundedToPixel(_ value: CGFloat) -> CGFloat {
        let scale = pixelsPerPoint
        return floor(value * scale + 0.5) / scale
    }
}
