import AppKit
import PaperlessCore

/// Subtle warning banner shown at the top of Studium views when the server's
/// Studium API level is outdated (< 2) or could not be determined (`.unknown`).
final class StudiumServerBannerView: NSView {
    private let container = NSView()
    private let iconView = NSImageView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = StudiumActionPillButton(title: "Erneut prüfen", style: .warning)

    private var currentStatus: StudiumApiStatus = .ok
    private var onRetryHandler: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func update(apiState: StudiumApiState, onRetry: (() -> Void)? = nil) {
        onRetryHandler = onRetry

        switch apiState.status {
        case .ok:
            break
        case .outdated:
            messageLabel.setText(StudiumConstants.outdatedMessage)
        case .unknown:
            messageLabel.setText(StudiumConstants.unknownMessage)
        }
        retryButton.setIsHidden(apiState.status != .unknown || onRetry == nil)
        setIsHidden(apiState.status == .ok)

        guard apiState.status != currentStatus else { return }
        currentStatus = apiState.status
        applyAppearance()
    }

    private func setup() {
        wantsLayer = true
        isHidden = true

        container.wantsLayer = true
        container.layer?.cornerRadius = RedesignTheme.radiusSM
        container.layer?.borderWidth = 1
        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)

        iconView.image = VectorIcons.icon(.warning, size: 15, template: true)
        iconView.contentTintColor = RedesignTheme.warning
        iconView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(iconView)

        messageLabel.font = RedesignTheme.fontMetaMedium
        messageLabel.textColor = RedesignTheme.textPrimary
        messageLabel.maximumNumberOfLines = 3
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(messageLabel)

        retryButton.target = self
        retryButton.action = #selector(retryClicked)
        retryButton.setContentHuggingPriority(.required, for: .horizontal)
        retryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(retryButton)

        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            messageLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            messageLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 9),
            messageLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -9),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: retryButton.leadingAnchor, constant: -10),

            retryButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            retryButton.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        applyAppearance()
    }

    @objc private func retryClicked() {
        onRetryHandler?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        switch currentStatus {
        case .outdated, .unknown:
            container.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warningSoft, for: appearance)
            container.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.warningBorder, for: appearance)
            iconView.contentTintColor = RedesignTheme.warning
        case .ok:
            container.layer?.backgroundColor = NSColor.clear.cgColor
            container.layer?.borderColor = NSColor.clear.cgColor
        }
    }
}

// MARK: - Shared Lightweight Studium UI Primitives

/// Top-left-origin container view for `NSScrollView.documentView` on macOS 10.15.
final class StudiumFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Plain surface card with dynamic border/background colors (never uses `NSVisualEffectView`).
/// With a shadow its contents have to stay clear of the corners.
final class StudiumCardView: NSView {
    private let hasShadow: Bool
    private var lastShadowSize: NSSize = .zero
    private let bgColor: NSColor
    private let borderColor: NSColor
    private let cornerRadiusValue: CGFloat

    init(
        background: NSColor = RedesignTheme.bgSurface,
        border: NSColor = RedesignTheme.borderSubtle,
        cornerRadius: CGFloat = RedesignTheme.radiusMD,
        hasShadow: Bool = false
    ) {
        self.hasShadow = hasShadow
        self.bgColor = background
        self.borderColor = border
        self.cornerRadiusValue = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1
        layer?.masksToBounds = !hasShadow
        if hasShadow { shadow = NSShadow() }
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func layout() {
        super.layout()
        guard hasShadow else { return }
        letOverflow()
        guard bounds.size != lastShadowSize else { return }
        lastShadowSize = bounds.size
        let radius = min(cornerRadiusValue, bounds.width / 2, bounds.height / 2)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(bgColor, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(borderColor, for: appearance)
        if hasShadow { RedesignTheme.Shadow.card.apply(to: layer, appearance: appearance) }
    }
}

/// Compact pill chip for statuses, hints, attendance, and module labels.
final class StudiumChipView: NSView {
    enum Tone: Equatable {
        case neutral
        case accent
        case success
        case warning
        case danger
        case custom(NSColor)
    }

    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var tone: Tone = .neutral

    private struct Content: Equatable {
        let text: String
        let tone: Tone
        let icon: VectorIcons.Name?
        let tooltip: String?
    }
    private var shownContent: Content?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    convenience init(text: String, tone: Tone = .neutral, icon: VectorIcons.Name? = nil, tooltip: String? = nil) {
        self.init(frame: .zero)
        configure(text: text, tone: tone, icon: icon, tooltip: tooltip)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func configure(text: String, tone: Tone, icon: VectorIcons.Name? = nil, tooltip: String? = nil) {
        let content = Content(text: text, tone: tone, icon: icon, tooltip: tooltip)
        guard content != shownContent else { return }
        shownContent = content
        self.tone = tone
        label.setText(text)
        if let icon = icon {
            iconView.image = VectorIcons.icon(icon, size: 11, template: true)
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
        self.toolTip = tooltip
        applyAppearance()
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        iconView.isHidden = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 11),
            iconView.heightAnchor.constraint(equalToConstant: 11)
        ])
        stack.addArrangedSubview(iconView)

        label.font = RedesignTheme.fontMicro
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(label)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        ])

        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        let bg: NSColor
        let border: NSColor
        let fg: NSColor

        switch tone {
        case .neutral:
            bg = RedesignTheme.bgPill
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.textSecondary
        case .accent:
            bg = RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.26)
            fg = RedesignTheme.accentText
        case .success:
            bg = RedesignTheme.successSoft
            border = RedesignTheme.successBorder
            fg = RedesignTheme.success
        case .warning:
            bg = RedesignTheme.warningSoft
            border = RedesignTheme.warningBorder
            fg = RedesignTheme.warningText
        case .danger:
            bg = RedesignTheme.dangerSoft
            border = RedesignTheme.dangerBorder
            fg = RedesignTheme.danger
        case .custom(let color):
            bg = color.faded(0.14)
            border = color.faded(0.32)
            fg = color
        }

        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        label.textColor = fg
        iconView.contentTintColor = fg
    }
}

/// Compact pill button for Studium toolbars, filters, and inline actions.
final class StudiumActionPillButton: RingButton {
    override class var cellClass: AnyClass? {
        get { PillButtonCell.self }
        set {}
    }

    enum Style {
        case neutral
        case primary
        case accentSoft
        case warning
        case danger
        case activePill
    }

    var pillStyle: Style {
        didSet { if pillStyle != oldValue { applyAppearance() } }
    }

    /// It lies on glass, where text needs more contrast.
    var isOnGlass = false {
        didSet { if isOnGlass != oldValue { applyAppearance() } }
    }

    var pillHeight: CGFloat = 26
    var horizontalPadding: CGFloat = 11

    private var isHovered = false
    private var isApplyingAppearance = false
    private var tracking: NSTrackingArea?

    init(title: String, style: Style = .neutral, icon: VectorIcons.Name? = nil) {
        self.pillStyle = style
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.borderWidth = 1
        font = NSFont.systemFont(ofSize: 12, weight: style == .primary || style == .activePill ? .semibold : .medium)
        if let icon = icon {
            image = title.isEmpty
                ? VectorIcons.icon(icon, size: 12, template: true)
                : Self.icon(icon, gap: 4)
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            imageHugsTitle = true
        }
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// AppKit puts text right behind the image, so the image brings the gap along.
    private static func icon(_ name: VectorIcons.Name, gap: CGFloat) -> NSImage {
        let icon = VectorIcons.icon(name, size: 12, template: true)
        let image = NSImage(size: NSSize(width: 12 + gap, height: 12), flipped: false) { _ in
            icon.draw(in: NSRect(x: 0, y: 0, width: 12, height: 12))
            return true
        }
        image.isTemplate = true
        return image
    }

    override var title: String {
        get { super.title }
        set {
            guard newValue != super.title else { return }
            super.title = newValue
            applyAppearance()
        }
    }

    override var isEnabled: Bool {
        get { super.isEnabled }
        set {
            guard newValue != super.isEnabled else { return }
            super.isEnabled = newValue
            alphaValue = newValue ? 1.0 : 0.48
            applyAppearance()
        }
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        let width: CGFloat
        if title.isEmpty {
            width = max(pillHeight, base.width + 10)
        } else {
            width = base.width + horizontalPadding * 2
        }
        return NSSize(width: width, height: pillHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        guard !isApplyingAppearance else { return }
        isApplyingAppearance = true
        defer { isApplyingAppearance = false }

        let appearance = effectiveAppearance
        layer?.cornerRadius = pillHeight / 2.0

        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        let weight: NSFont.Weight

        switch pillStyle {
        case .neutral:
            bg = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.textPrimary
            weight = .medium
        case .primary:
            bg = isHovered ? RedesignTheme.accentHover : RedesignTheme.accent
            border = NSColor.clear
            fg = NSColor.white
            weight = .semibold
        case .accentSoft:
            bg = isOnGlass
                ? (isHovered ? RedesignTheme.lensHover : RedesignTheme.lens)
                : (isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft)
            border = isOnGlass ? .clear : RedesignTheme.accent.faded(0.28)
            fg = isOnGlass ? RedesignTheme.accentOnGlass : RedesignTheme.accentText
            weight = .semibold
        case .warning:
            bg = isHovered ? RedesignTheme.warning.faded(0.22) : RedesignTheme.warningSoft
            border = RedesignTheme.warningBorder
            fg = isOnGlass ? RedesignTheme.warningOnGlass : RedesignTheme.warningText
            weight = .semibold
        case .danger:
            bg = isHovered ? RedesignTheme.danger.faded(0.20) : RedesignTheme.dangerSoft
            border = RedesignTheme.dangerBorder
            fg = RedesignTheme.danger
            weight = .semibold
        case .activePill:
            bg = RedesignTheme.bgPillActive
            border = NSColor.clear
            fg = RedesignTheme.textPillActive
            weight = .semibold
        }

        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        layer?.borderWidth = (pillStyle == .primary || pillStyle == .activePill) ? 0 : 1
        contentTintColor = fg

        let currentFont = NSFont.systemFont(ofSize: 12, weight: weight)
        self.font = currentFont
        if !title.isEmpty {
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: currentFont,
                    .foregroundColor: fg
                ]
            )
        }
    }
}

/// Small solid colored circle (module / series dot).
final class StudiumColorDotView: NSView {
    var dotColor: NSColor {
        didSet { if dotColor != oldValue { applyAppearance() } }
    }

    private let diameter: CGFloat

    init(color: NSColor = RedesignTheme.accent, diameter: CGFloat = 9) {
        self.dotColor = color
        self.diameter = diameter
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = diameter / 2.0
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter)
        ])
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(dotColor, for: effectiveAppearance)
    }
}
