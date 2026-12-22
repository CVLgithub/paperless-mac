import AppKit
import PaperlessCore

/// Compact Studium assignment badge for document cards (Grid) and list rows (List).
/// Manual frame layout with cached text widths so scrolling never invokes Auto Layout.
/// R6: `.warning` (hint dot) keeps the blue appearance of `.normal`; only the small dot is orange.
/// Red is reserved for real problems (`Kein Termin`, `Mehrdeutig`, `Entfernt`).
final class StudiumBadgeView: NSView {
    private enum VisualTone {
        case normal
        case warning
        case danger
    }

    static let badgeHeight: CGFloat = 19
    private static let textFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    private static let iconSize: CGFloat = 10
    private static let dotSize: CGFloat = 5
    private static let horizontalPadding: CGFloat = 6
    private static let elementGap: CGFloat = 4
    private static let sizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "Ag")
        lbl.font = textFont
        return lbl
    }()
    private static let textHeight: CGFloat = sizingLabel.intrinsicContentSize.height
    private static var textWidthCache: [String: CGFloat] = [:]

    private static func cachedTextWidth(_ text: String) -> CGFloat {
        if let known = textWidthCache[text] { return known }
        sizingLabel.stringValue = text
        let w = ceil(sizingLabel.intrinsicContentSize.width)
        if textWidthCache.count > 500 { textWidthCache.removeAll() }
        textWidthCache[text] = w
        return w
    }

    private let iconView = NSImageView()
    private let textLabel = NSTextField(labelWithString: "")
    private let hintDot = NSView()

    private var tone: VisualTone = .normal
    private var shownBadge: StudiumAssignmentBadge?
    private var cachedTextW: CGFloat = 0
    private var showsHintDot = false
    private(set) var measuredWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: measuredWidth, height: Self.badgeHeight)
    }

    func configure(badge: StudiumAssignmentBadge?) {
        guard badge != shownBadge else { return }
        shownBadge = badge
        guard let badge = badge else {
            isHidden = true
            measuredWidth = 0
            toolTip = nil
            return
        }

        let activeHints = StudiumLogic.activeHints(hints: badge.hints, dismissed: badge.dismissedHints)

        if let problem = badge.problem {
            let label = Self.problemShortLabel(problem)
            isHidden = false
            tone = .danger
            showsHintDot = false
            iconView.image = VectorIcons.icon(.warning, size: Self.iconSize, template: true)
            iconView.isHidden = false
            hintDot.isHidden = true
            textLabel.stringValue = label
            cachedTextW = Self.cachedTextWidth(label)
            measuredWidth = computeWidth()
            toolTip = "\(problem.germanLabel): \(problem.explanation)"
            setAccessibilityLabel(label)
            applyAppearance()
            needsLayout = true
            invalidateIntrinsicContentSize()
            return
        }

        let displayText = Self.badgeDisplayText(for: badge)
        guard !displayText.isEmpty else {
            isHidden = true
            measuredWidth = 0
            toolTip = nil
            return
        }

        isHidden = false
        tone = activeHints.isEmpty ? .normal : .warning
        showsHintDot = !activeHints.isEmpty
        iconView.image = VectorIcons.icon(.calendar, size: Self.iconSize, template: true)
        iconView.isHidden = false
        hintDot.isHidden = !showsHintDot
        textLabel.stringValue = displayText
        cachedTextW = Self.cachedTextWidth(displayText)
        measuredWidth = computeWidth()

        var tooltipParts: [String] = []
        if let fullLabel = badge.label, !fullLabel.isEmpty {
            tooltipParts.append(fullLabel)
        } else {
            tooltipParts.append(displayText)
        }
        if let source = badge.source {
            tooltipParts.append(source.germanLabel)
        }
        for hint in activeHints {
            tooltipParts.append("\(hint.shortLabel): \(hint.explanation)")
        }
        toolTip = tooltipParts.joined(separator: " · ")
        setAccessibilityLabel(displayText)

        applyAppearance()
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func computeWidth() -> CGFloat {
        var w = Self.horizontalPadding * 2 + Self.iconSize + Self.elementGap + cachedTextW
        if showsHintDot {
            w += Self.elementGap + Self.dotSize
        }
        return ceil(w)
    }

    private static func problemShortLabel(_ problem: StudiumProblemType) -> String {
        switch problem {
        case .noEvent: return "Kein Termin"
        case .ambiguous: return "Mehrdeutig"
        case .eventRemoved: return "Entfernt"
        }
    }

    private static func badgeDisplayText(for badge: StudiumAssignmentBadge) -> String {
        if let code = badge.seriesCode, !code.isEmpty {
            if let num = badge.number {
                return "\(code) \(StudiumLogic.pad2(num))"
            }
            return code
        }
        if let label = badge.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        return ""
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = Self.badgeHeight / 2
        layer?.borderWidth = 1
        isHidden = true

        addSubview(iconView)

        textLabel.font = Self.textFont
        textLabel.lineBreakMode = .byTruncatingTail
        addSubview(textLabel)

        hintDot.wantsLayer = true
        hintDot.layer?.cornerRadius = Self.dotSize / 2
        hintDot.isHidden = true
        addSubview(hintDot)

        applyAppearance()
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        var x = Self.horizontalPadding

        iconView.frame = roundedToPixels(NSRect(
            x: x,
            y: (h - Self.iconSize) / 2,
            width: Self.iconSize,
            height: Self.iconSize
        ))
        x += Self.iconSize + Self.elementGap

        let rightReserved = Self.horizontalPadding + (showsHintDot ? (Self.elementGap + Self.dotSize) : 0)
        let textW = max(0, min(cachedTextW, w - x - rightReserved))
        textLabel.place(NSRect(
            x: x,
            y: (h - Self.textHeight) / 2,
            width: textW,
            height: Self.textHeight
        ))
        x += textW

        if showsHintDot {
            x += Self.elementGap
            hintDot.frame = roundedToPixels(NSRect(
                x: x,
                y: (h - Self.dotSize) / 2,
                width: Self.dotSize,
                height: Self.dotSize
            ))
        }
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
        case .normal, .warning:
            // R6: Hint warnings keep the calm blue badge; only the small status dot is orange.
            bg = RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.24)
            fg = RedesignTheme.studiumBadgeText
        case .danger:
            bg = RedesignTheme.dangerSoft
            border = RedesignTheme.dangerBorder
            fg = RedesignTheme.danger
        }

        layer?.backgroundColor = RedesignTheme.resolveOpaque(bg, over: RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        textLabel.textColor = fg
        iconView.contentTintColor = fg
        hintDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warning, for: appearance)
    }
}
