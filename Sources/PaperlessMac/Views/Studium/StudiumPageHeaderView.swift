import AppKit

/// Head of the pages for calendar, events and problems: large title, one line below it and the
/// round buttons on the right. The title takes a shorter form before it is cut off.
final class StudiumPageHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detail: NSView
    private let controls: NSStackView
    private var titles: [String]
    private static let gap: CGFloat = 14

    /// - Parameter titles: The title and shorter forms of it, longest first.
    init(titles: [String], detail: NSView, controls: [NSView]) {
        self.titles = titles
        self.detail = detail
        self.controls = NSStackView(views: controls)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.setPageTitle(titles.first ?? "")
        self.controls.orientation = .horizontal
        self.controls.alignment = .centerY
        self.controls.spacing = 8
        self.controls.detachesHiddenViews = true
        for view in [titleLabel, detail, self.controls] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for view in [titleLabel, detail] {
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: self.controls.leadingAnchor, constant: -Self.gap),

            detail.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            detail.leadingAnchor.constraint(equalTo: leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),

            self.controls.trailingAnchor.constraint(equalTo: trailingAnchor),
            self.controls.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A page with a plain sentence below its title.
    convenience init(title: String, subtitle: NSTextField, controls: [NSView]) {
        subtitle.font = RedesignTheme.fontMeta
        subtitle.textColor = RedesignTheme.textSecondary
        subtitle.lineBreakMode = .byTruncatingTail
        self.init(titles: [title], detail: subtitle, controls: controls)
    }

    func setTitles(_ newTitles: [String]) {
        guard newTitles != titles else { return }
        titles = newTitles
        needsLayout = true
        showFittingTitle()
    }

    override func layout() {
        super.layout()
        showFittingTitle()
    }

    private func showFittingTitle() {
        let available = controls.frame.minX - Self.gap
        guard let longest = titles.first else { return }
        guard available > 0 else { return titleLabel.setPageTitle(longest) }
        let fitting = titles.first { Self.width(of: $0) <= available }
        titleLabel.setPageTitle(fitting ?? titles.last ?? longest)
    }

    /// For the check in CI: is the title shown in full?
    var isTitleComplete: Bool { Self.width(of: titleLabel.stringValue) <= controls.frame.minX - Self.gap }
    var shownTitle: String { titleLabel.stringValue }

    private static func width(of title: String) -> CGFloat {
        ceil(RedesignTheme.pageTitleString(title).size().width) + 4
    }

    /// Small wheel that is only there while something is loading.
    static func makeSpinner() -> NSProgressIndicator {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        return spinner
    }

    /// Round white button (G4).
    static func makeButton(_ icon: VectorIcons.Name, toolTip: String, target: AnyObject, action: Selector) -> PillIconButton {
        let button = PillIconButton(icon: icon, title: nil, style: .surface)
        button.toolTip = toolTip
        button.setAccessibilityLabel(toolTip)
        button.target = target
        button.action = action
        return button
    }
}

/// Line below the title of the calendar: `KW 52`, the days and how far away they are (K1).
final class CalendarPeriodView: NSView {
    private let weekPlate = PlateView(cornerRadius: RedesignTheme.radiusXS)
    private let daysLabel = NSTextField(labelWithString: "")
    private let relativePlate = PlateView(cornerRadius: 11)
    private let stack = NSStackView()

    init() {
        super.init(frame: .zero)
        daysLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        daysLabel.textColor = RedesignTheme.textPrimary
        weekPlate.setColors(fill: RedesignTheme.bgPillActive, text: RedesignTheme.textPillActive)
        stack.setViews([weekPlate, daysLabel, relativePlate], in: .leading)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(week: String, days: String, relative: String, isCurrent: Bool) {
        weekPlate.setText(week)
        weekPlate.setIsHidden(week.isEmpty)
        daysLabel.setText(days)
        daysLabel.setIsHidden(days.isEmpty)
        relativePlate.setText(relative)
        relativePlate.setColors(
            fill: isCurrent ? RedesignTheme.accentSoft : RedesignTheme.bgPill,
            text: isCurrent ? RedesignTheme.accentText : RedesignTheme.textSecondary
        )
    }

    /// Short text on a coloured ground.
    private final class PlateView: NSView {
        private let label = NSTextField(labelWithString: "")
        private var fill = RedesignTheme.bgPill

        init(cornerRadius: CGFloat) {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = cornerRadius
            label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 22),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
                label.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        func setText(_ text: String) { label.setText(text) }

        func setColors(fill: NSColor, text: NSColor) {
            self.fill = fill
            label.textColor = text
            applyFill()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyFill()
        }

        private func applyFill() {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(fill, for: effectiveAppearance)
        }
    }
}
