import AppKit
import PaperlessCore
import QuartzCore

/// An event in the calendar, as a block in the week or as a line in the month (K5, K6). Everything is
/// placed by hand. Its colours follow the web interface: filled in the colour of the module, orange
/// border and triangle for a missing note, dashed and italic if it belongs to no module.
final class CalendarEventTile: PlainButton {
    enum Kind { case block, line }

    static let lineHeight: CGFloat = 20

    var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            updateColors()
        }
    }

    private let event: StudiumEvent
    private let kind: Kind
    private let onClick: () -> Void
    /// Appointments of the calendar that no module takes.
    private let isOneOff: Bool
    /// Took place and nothing is missing.
    private let isSettled: Bool

    /// Ground, stripe and border. It clips the stripe to the round corners; the focus ring lies outside.
    private let body = CALayer()
    private let stripe = CAShapeLayer()
    private var dashes: CAShapeLayer?
    private let titleLabel: NSTextField
    private let timeLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()

    private static let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    private static let titleFontItalic = italic(NSFont.systemFont(ofSize: 11.5))
    private static let lineFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
    private static let lineFontItalic = italic(NSFont.systemFont(ofSize: 10.5))
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
    private static let stripeWidth: CGFloat = 3

    private static func italic(_ font: NSFont) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
    }

    init(event: StudiumEvent, kind: Kind, isSelected: Bool, onClick: @escaping () -> Void) {
        self.event = event
        self.kind = kind
        self.isSelected = isSelected
        self.onClick = onClick
        isOneOff = event.series == nil
        isSettled = event.status == .done || event.status == .optional
        // Only appointments without a number have names that need a second line.
        titleLabel = isOneOff && kind == .block
            ? NSTextField(wrappingLabelWithString: "")
            : NSTextField(labelWithString: "")
        super.init(cornerRadius: kind == .block ? RedesignTheme.radiusXS : 5)
        alphaValue = event.cancelled ? 0.56 : 1
        setUpLayers()
        setUpTexts()
        target = self
        action = #selector(clicked)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setUpLayers() {
        body.cornerRadius = cornerRadius
        body.masksToBounds = true
        body.borderWidth = isOneOff ? 0 : 1
        layer?.addSublayer(body)
        stripe.fillColor = nil
        stripe.lineWidth = Self.stripeWidth
        body.addSublayer(stripe)
        if isOneOff {
            stripe.lineDashPattern = [4, 3]
            let outline = CAShapeLayer()
            outline.fillColor = nil
            outline.lineWidth = 1
            outline.lineDashPattern = [4, 3]
            layer?.addSublayer(outline)
            dashes = outline
        }
    }

    private func setUpTexts() {
        let title = StudiumLogic.eventTitle(event)
        let time = StudiumLogic.formatTimeRange(event)
        titleLabel.isSelectable = false
        titleLabel.lineBreakMode = kind == .block ? .byWordWrapping : .byTruncatingTail
        titleLabel.maximumNumberOfLines = kind == .block ? 2 : 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        switch kind {
        case .block:
            titleLabel.font = isOneOff ? Self.titleFontItalic : Self.titleFont
            // "VL 09" stays together if it needs a second line.
            titleLabel.stringValue = isOneOff ? title : title.components(separatedBy: " · ")
                .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: "\u{00A0}· ")
            timeLabel.font = Self.timeFont
            timeLabel.stringValue = time
            timeLabel.lineBreakMode = .byTruncatingTail
            addSubview(timeLabel)
        case .line:
            titleLabel.font = isOneOff ? Self.lineFontItalic : Self.lineFont
            titleLabel.stringValue = event.allDay ? title : "\(StudiumLogic.formatTime(event.start)) \(title)"
        }
        addSubview(titleLabel)

        if let icon = statusIcon {
            iconView.image = VectorIcons.icon(icon, size: iconSize, template: true)
            addSubview(iconView)
        }

        let description = [title, event.summary == title ? "" : event.summary, time, event.status.germanLabel]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        toolTip = description
        setAccessibilityLabel(description)
    }

    @objc private func clicked() { onClick() }

    // MARK: - Status

    private var iconSize: CGFloat { kind == .block ? 12 : 10 }

    private var statusIcon: VectorIcons.Name? {
        switch event.status {
        case .documented: return .checkCircle
        case .gap: return .warning
        case .cancelled: return .minusCircle
        case .pending: return .clock
        case .neutral: return .calendar
        case .upcoming, .done, .optional: return isOneOff ? .calendar : nil
        }
    }

    private var statusColor: NSColor {
        switch event.status {
        case .documented: return RedesignTheme.success
        case .gap, .pending: return RedesignTheme.warning
        case .cancelled: return RedesignTheme.danger
        default: return RedesignTheme.textSecondary
        }
    }

    private var moduleColor: NSColor {
        RedesignTheme.studiumColor(
            hex: StudiumLogic.seriesColor(event.series), fallbackID: event.series?.correspondent ?? event.id
        )
    }

    // MARK: - Layout

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: kind == .line ? Self.lineHeight : NSView.noIntrinsicMetric)
    }

    override func layout() {
        super.layout()
        let width = bounds.width, height = bounds.height
        placeLayers()

        let left = Self.stripeWidth + (kind == .block ? 6 : 4)
        let iconEdge = statusIcon == nil ? width - 4 : width - (kind == .block ? 5 : 4) - iconSize
        if statusIcon != nil {
            iconView.setIsHidden(width < left + iconSize + 24)
            iconView.frame = roundedToPixels(NSRect(
                x: iconEdge, y: kind == .block ? 5 : (height - iconSize) / 2, width: iconSize, height: iconSize
            ))
        }
        let titleRight = iconView.isHidden ? width - 4 : iconEdge - (statusIcon == nil ? 0 : 3)
        let titleWidth = max(0, titleRight - left)
        let oneLine = ValueStyle.lineHeight(of: titleLabel.font ?? Self.titleFont)
        guard kind == .block else {
            titleLabel.place(NSRect(x: left, y: (height - oneLine) / 2, width: titleWidth, height: oneLine))
            return
        }
        let timeHeight = ValueStyle.lineHeight(of: Self.timeFont)
        // Numbered events are short; they only need it in a narrow window, and never instead of the time.
        let hasRoomForTwo = height >= 4 + 2 * oneLine + (isOneOff ? 0 : 1 + timeHeight)
        let lines: CGFloat = hasRoomForTwo && needsSecondLine(width: titleWidth) ? 2 : 1
        titleLabel.place(NSRect(x: left, y: 4, width: titleWidth, height: lines * oneLine))
        let timeTop = 4 + lines * oneLine + 1
        timeLabel.setIsHidden(timeTop + timeHeight > height)
        timeLabel.place(NSRect(x: left, y: timeTop, width: max(0, width - left - 4), height: timeHeight))
    }

    private func needsSecondLine(width: CGFloat) -> Bool {
        ValueStyle.width(of: titleLabel.stringValue, font: titleLabel.font ?? Self.titleFont) > width
    }

    private func placeLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        body.frame = bounds
        let line = CGMutablePath()
        line.move(to: CGPoint(x: Self.stripeWidth / 2, y: 0))
        line.addLine(to: CGPoint(x: Self.stripeWidth / 2, y: bounds.height))
        stripe.frame = body.bounds
        stripe.path = line
        guard let dashes = dashes, bounds.width > 2, bounds.height > 2 else { return }
        dashes.frame = bounds
        let edge = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = min(cornerRadius, edge.width / 2, edge.height / 2)
        dashes.path = CGPath(roundedRect: edge, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // MARK: - Colours

    override func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let appearance = effectiveAppearance
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: appearance) }

        iconView.contentTintColor = statusColor
        timeLabel.textColor = isOneOff ? RedesignTheme.textTertiary : RedesignTheme.textSecondary
        if isOneOff {
            titleLabel.textColor = isSelected ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
            let fill = isSelected ? RedesignTheme.accentSoft : (isHovered ? RedesignTheme.bgPill : NSColor.clear)
            body.backgroundColor = color(fill)
            stripe.strokeColor = color(isSelected ? RedesignTheme.accent : RedesignTheme.borderStrong)
            dashes?.strokeColor = color(isSelected ? RedesignTheme.accent : RedesignTheme.borderStrong)
            return
        }
        titleLabel.textColor = isSettled ? RedesignTheme.textSecondary : RedesignTheme.textPrimary
        let base = moduleColor
        let strength: CGFloat = (isSettled ? 0.07 : 0.17) + (isSelected ? 0.13 : (isHovered ? 0.07 : 0))
        // Opaque, so the lines of the hours do not show through.
        body.backgroundColor = RedesignTheme.resolveOpaque(
            base.faded(strength), over: RedesignTheme.bgSurface, for: appearance
        )
        stripe.strokeColor = color(isSettled ? base.faded(0.45) : base)
        body.borderWidth = isSelected ? 1.5 : 1
        if isSelected {
            body.borderColor = color(base)
        } else {
            body.borderColor = color(event.status == .gap ? RedesignTheme.warning.faded(0.7) : base.faded(0.35))
        }
    }

    // MARK: - For the check in CI

    var isWarning: Bool { event.status == .gap }
    /// Title, time and icon stay clear of each other and inside the block.
    var isTidy: Bool {
        layoutSubtreeIfNeeded()
        let isIconClear = statusIcon == nil || iconView.isHidden
            || titleLabel.alignmentRect(forFrame: titleLabel.frame).maxX <= iconView.frame.minX
        let isTimeClear = kind == .line || timeLabel.isHidden
            || (timeLabel.frame.minY >= titleLabel.frame.maxY - 1 && timeLabel.frame.maxY <= bounds.height + 1)
        return isIconClear && isTimeClear
    }
}
