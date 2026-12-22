import AppKit
import PaperlessCore
import QuartzCore

/// Everything a card or row shows of a document. Two equal models look the same.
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
    let isSelectionMode: Bool
    let isChecked: Bool
    let thumbnailKey: String

    init(document: PaperlessDocument, state: AppState, tagLimit: Int, thumbnailSize: CGFloat) {
        documentID = document.id
        title = document.displayTitle
        correspondent = state.correspondentName(for: document.correspondent) ?? ""
        date = DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString)
        let type = state.documentTypeName(for: document.documentType) ?? ""
        typeName = type.isEmpty ? nil : type
        pages = document.pageCount.flatMap { $0 > 0 ? "\($0) S." : nil }
        tags = state.resolvedNonInboxTags(for: document, limit: tagLimit).map {
            TagDot(name: $0.name, color: $0.color)
        }
        badge = state.studiumBadge(for: document.id)
        isSelectionMode = state.isSelectionMode
        isChecked = state.selectedDocumentIDs.contains(document.id)
        thumbnailKey = ThumbnailCache.shared.key(for: document, maxPixelSize: thumbnailSize)
    }
}

/// Loads the preview of one card and keeps the shown one until the next is there.
final class DocumentThumbnailLoader {
    private var token: ThumbnailToken?
    private var key: String?
    private var isLoading = false
    private let maxPixelSize: CGFloat
    private let show: (NSImage?) -> Void
    private var hasImage = false

    init(maxPixelSize: CGFloat, show: @escaping (NSImage?) -> Void) {
        self.maxPixelSize = maxPixelSize
        self.show = show
    }

    /// Does nothing if the picture is already shown or on its way.
    func load(_ document: PaperlessDocument, key newKey: String, isSameDocument: Bool, state: AppState) {
        if key == newKey, hasImage || isLoading { return }
        token?.cancel()
        key = newKey
        if hasImage, !isSameDocument { setImage(nil) }
        isLoading = true
        token = state.loadThumbnail(for: document, maxPixelSize: maxPixelSize) { [weak self] image in
            guard let self = self, self.key == newKey else { return }
            self.isLoading = false
            self.setImage(image)
        }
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
        guard bounds.size != lastShadowSize else { return }
        lastShadowSize = bounds.size
        let radius = min(cornerRadius, bounds.width / 2, bounds.height / 2)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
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
        return Content(
            title: "Keine Dokumente gefunden",
            subtitle: "Passe Suche oder Filter an, um Dokumente anzuzeigen.",
            canRetry: false
        )
    }
}

extension NSView {
    /// Whether the mouse rests on the visible part of the view.
    var isUnderMouse: Bool {
        guard let window = window else { return false }
        return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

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
