import AppKit
import PaperlessCore

/// Compact Studium assignment badge for document cards (Grid) and list rows (List).
/// Shows the event label (e.g. `VL 03`) or problem short text (`Kein Termin` / `Mehrdeutig` / `Entfernt`),
/// color-coded for normal, active-hint warning, or problem danger states, with a descriptive German tooltip.
final class StudiumBadgeView: NSView {
    private enum VisualTone {
        case normal
        case warning
        case danger
    }

    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let textLabel = NSTextField(labelWithString: "")
    private let hintDot = NSView()

    private var tone: VisualTone = .normal
    private var shownBadge: StudiumAssignmentBadge?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func configure(badge: StudiumAssignmentBadge?) {
        guard badge != shownBadge else { return }
        shownBadge = badge
        guard let badge = badge else {
            isHidden = true
            toolTip = nil
            return
        }

        let activeHints = StudiumLogic.activeHints(hints: badge.hints, dismissed: badge.dismissedHints)

        if let problem = badge.problem {
            isHidden = false
            tone = .danger
            iconView.image = VectorIcons.icon(.warning, size: 10, template: true)
            iconView.isHidden = false
            hintDot.isHidden = true
            textLabel.stringValue = Self.problemShortLabel(problem)
            toolTip = "\(problem.germanLabel): \(problem.explanation)"
            applyAppearance()
            return
        }

        let displayText = Self.badgeDisplayText(for: badge)
        guard !displayText.isEmpty else {
            isHidden = true
            toolTip = nil
            return
        }

        isHidden = false
        tone = activeHints.isEmpty ? .normal : .warning
        iconView.image = VectorIcons.icon(.calendar, size: 10, template: true)
        iconView.isHidden = false
        hintDot.isHidden = activeHints.isEmpty
        textLabel.stringValue = displayText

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

        applyAppearance()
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
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        isHidden = true

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 10),
            iconView.heightAnchor.constraint(equalToConstant: 10)
        ])
        stack.addArrangedSubview(iconView)

        textLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        textLabel.lineBreakMode = .byTruncatingTail
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(textLabel)

        hintDot.wantsLayer = true
        hintDot.layer?.cornerRadius = 2.5
        hintDot.isHidden = true
        hintDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hintDot.widthAnchor.constraint(equalToConstant: 5),
            hintDot.heightAnchor.constraint(equalToConstant: 5)
        ])
        stack.addArrangedSubview(hintDot)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2.5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2.5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        ])

        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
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
        case .normal:
            bg = RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.24)
            fg = RedesignTheme.studiumBadgeText
        case .warning:
            bg = RedesignTheme.warningSoft
            border = RedesignTheme.warningBorder
            fg = RedesignTheme.warning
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
