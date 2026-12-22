import AppKit
import PaperlessCore

/// Page title, document count, selection mode toggle, advanced filter toggle,
/// save-view button, sort segmented control, quick filter pill rows, and collapsible AdvancedFilterPanelView.
final class FilterBarView: NSView {
    private let state: AppState
    private let onRequestSaveView: () -> Void

    private let rootStack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "Alle Dokumente")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let resetLinkButton = NSButton()

    private let rightControlsStack = NSStackView()
    private let selectModeButton = PillIconButton(icon: .checkCircle, title: "Auswählen")
    private let advancedFilterButton = PillIconButton(icon: .filter, title: "Filter")
    private let saveViewButton = PillIconButton(icon: .bookmark, title: "Speichern")
    private let sortContainer = NSView()
    private var sortButtons: [SortField: SortSegmentButton] = [:]

    private let docTypeScroll = OverlayScrollView()
    private let docTypeRow = FilterPillRowView()

    private let correspondentScroll = OverlayScrollView()
    private let correspondentRow = FilterPillRowView()

    /// Built when it is opened for the first time; it then keeps its unsaved input.
    private var advancedFilterPanel: AdvancedFilterPanelView?

    private let errorBanner = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(state: AppState, onRequestSaveView: @escaping () -> Void) {
        self.state = state
        self.onRequestSaveView = onRequestSaveView
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 10
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])

        // Header Row (Title + Subtitle left, Actions + Sort right)
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        titleLabel.font = RedesignTheme.fontPageTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(subtitleLabel)

        resetLinkButton.isBordered = false
        resetLinkButton.attributedTitle = NSAttributedString(
            string: "Filter zurücksetzen",
            attributes: [
                .font: RedesignTheme.fontMetaMedium,
                .foregroundColor: RedesignTheme.accentText
            ]
        )
        resetLinkButton.target = self
        resetLinkButton.action = #selector(resetFiltersClicked)
        resetLinkButton.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(resetLinkButton)

        rightControlsStack.orientation = .horizontal
        rightControlsStack.alignment = .centerY
        rightControlsStack.spacing = 8
        rightControlsStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rightControlsStack)

        selectModeButton.toolTip = "Mehrfachauswahl für Bulk-Aktionen umschalten"
        selectModeButton.target = self
        selectModeButton.action = #selector(toggleSelectionModeClicked)
        selectModeButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(selectModeButton)

        advancedFilterButton.toolTip = "Erweiterte Filter ein-/ausblenden"
        advancedFilterButton.target = self
        advancedFilterButton.action = #selector(toggleAdvancedFilterClicked)
        advancedFilterButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(advancedFilterButton)

        saveViewButton.toolTip = "Aktuelle Filter als Gespeicherte Ansicht sichern"
        saveViewButton.target = self
        saveViewButton.action = #selector(saveViewClicked)
        saveViewButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(saveViewButton)

        sortContainer.wantsLayer = true
        sortContainer.layer?.cornerRadius = 16
        sortContainer.layer?.borderWidth = 1
        sortContainer.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(sortContainer)

        let sortStack = NSStackView()
        sortStack.orientation = .horizontal
        sortStack.spacing = 2
        sortStack.translatesAutoresizingMaskIntoConstraints = false
        sortContainer.addSubview(sortStack)

        for field in SortField.allCases {
            let btn = SortSegmentButton(field: field)
            btn.target = self
            btn.action = #selector(sortButtonClicked(_:))
            sortButtons[field] = btn
            sortStack.addArrangedSubview(btn)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightControlsStack.leadingAnchor, constant: -14),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            resetLinkButton.leadingAnchor.constraint(equalTo: subtitleLabel.trailingAnchor, constant: 10),
            resetLinkButton.centerYAnchor.constraint(equalTo: subtitleLabel.centerYAnchor),

            rightControlsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            rightControlsStack.topAnchor.constraint(equalTo: headerRow.topAnchor, constant: 4),

            selectModeButton.heightAnchor.constraint(equalToConstant: 32),
            advancedFilterButton.heightAnchor.constraint(equalToConstant: 32),
            saveViewButton.heightAnchor.constraint(equalToConstant: 32),
            sortContainer.heightAnchor.constraint(equalToConstant: 32),

            sortStack.leadingAnchor.constraint(equalTo: sortContainer.leadingAnchor, constant: 3),
            sortStack.trailingAnchor.constraint(equalTo: sortContainer.trailingAnchor, constant: -3),
            sortStack.topAnchor.constraint(equalTo: sortContainer.topAnchor, constant: 3),
            sortStack.bottomAnchor.constraint(equalTo: sortContainer.bottomAnchor, constant: -3)
        ])

        // Quick filter pill rows
        docTypeRow.onClick = { [weak self] id, exclude in
            guard let id = id else {
                self?.state.clearDocumentTypeFilters()
                return
            }
            self?.state.toggleDocumentType(id, exclude: exclude)
        }
        docTypeRow.install(in: docTypeScroll)
        rootStack.addArrangedSubview(docTypeScroll)
        docTypeScroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        docTypeScroll.heightAnchor.constraint(equalToConstant: 30).isActive = true

        correspondentRow.onClick = { [weak self] id, exclude in
            guard let id = id else {
                self?.state.clearCorrespondentFilters()
                return
            }
            self?.state.toggleCorrespondent(id, exclude: exclude)
        }
        correspondentRow.install(in: correspondentScroll)
        rootStack.addArrangedSubview(correspondentScroll)
        correspondentScroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        correspondentScroll.heightAnchor.constraint(equalToConstant: 30).isActive = true

        // Error banner (hidden unless API/TLS error)
        errorBanner.wantsLayer = true
        errorBanner.layer?.cornerRadius = RedesignTheme.radiusSM
        errorBanner.layer?.borderWidth = 1
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(errorBanner)
        errorBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        errorLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBanner.addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 10),
            errorLabel.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -10),
            errorLabel.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 12),
            errorLabel.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -12)
        ])

        applyColors()
    }

    /// Changes only what differs from what is shown.
    func refresh() {
        titleLabel.setText(state.pageTitle)

        if state.isLoading {
            subtitleLabel.setText("Dokumente werden geladen …")
        } else {
            let count = state.totalCount
            let countText = count == 1 ? "1 Dokument" : "\(count) Dokumente"
            subtitleLabel.setText(countText + (state.hasActiveFilters ? " ·" : ""))
        }

        resetLinkButton.setIsHidden(!state.hasActiveFilters)

        selectModeButton.setTitle(state.isSelectionMode ? " Fertig " : " Auswählen ")
        selectModeButton.isActiveState = state.isSelectionMode

        let hasAdv = !state.advancedFilter.isEmpty || state.moreLikeDocumentID != nil
        advancedFilterButton.isActiveState = state.isAdvancedFilterOpen || hasAdv
        showAdvancedPanel(state.isAdvancedFilterOpen || state.moreLikeDocumentID != nil)

        for (field, btn) in sortButtons {
            btn.update(isActive: state.sortField == field, descending: state.sortReverse)
        }

        updatePills(
            docTypeRow, in: docTypeScroll,
            allTitle: "Alle Typen",
            items: state.documentTypes.map { (id: $0.id, name: $0.name) },
            showsDots: false,
            filter: state.documentTypeFilter
        )
        updatePills(
            correspondentRow, in: correspondentScroll,
            allTitle: "Alle Korrespondenten",
            items: state.correspondents.map { (id: $0.id, name: $0.name) },
            showsDots: true,
            filter: state.correspondentFilter
        )

        let error = state.errorMessage ?? ""
        if !error.isEmpty { errorLabel.setText(error) }
        errorBanner.setIsHidden(error.isEmpty)
    }

    /// The middle of a pill in the window, for tests that click it.
    func pointOnPill(documentType id: Int) -> NSPoint? {
        docTypeRow.pointOnPill(id)
    }

    private func showAdvancedPanel(_ isVisible: Bool) {
        guard isVisible else {
            advancedFilterPanel?.setIsHidden(true)
            return
        }
        guard let panel = advancedFilterPanel else {
            let panel = AdvancedFilterPanelView(state: state, onRequestSaveView: onRequestSaveView)
            panel.translatesAutoresizingMaskIntoConstraints = false
            advancedFilterPanel = panel
            let index = rootStack.arrangedSubviews.firstIndex(of: errorBanner) ?? rootStack.arrangedSubviews.count
            rootStack.insertArrangedSubview(panel, at: index)
            panel.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
            present(panel)
            return
        }
        panel.refresh()
        if panel.isHidden {
            panel.isHidden = false
            present(panel)
        }
    }

    private func present(_ panel: NSView) {
        Motion.fadeIn(panel)
        Motion.slide(panel, fromY: 10)
    }

    private func updatePills(
        _ row: FilterPillRowView,
        in scroll: NSScrollView,
        allTitle: String,
        items: [(id: Int, name: String)],
        showsDots: Bool,
        filter: QuickFilter
    ) {
        scroll.setIsHidden(items.isEmpty)
        guard !items.isEmpty else { return }
        let all = FilterPill(
            id: nil, title: allTitle, showsDot: false,
            state: filter.isEmpty ? .active : .normal, hint: nil
        )
        row.show([all] + items.map { item in
            FilterPill(
                id: item.id, title: item.name, showsDot: showsDots,
                state: filter.state(of: item.id), hint: filter.hint(for: item.id)
            )
        })
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        sortContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmented, for: appearance)
        sortContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        errorBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
        errorBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
    }

    @objc private func resetFiltersClicked() {
        state.resetFilters()
    }

    @objc private func toggleSelectionModeClicked() {
        state.toggleSelectionMode()
    }

    @objc private func toggleAdvancedFilterClicked() {
        state.isAdvancedFilterOpen.toggle()
    }

    @objc private func saveViewClicked() {
        onRequestSaveView()
    }

    @objc private func sortButtonClicked(_ sender: SortSegmentButton) {
        state.selectSort(sender.field)
    }
}

private struct FilterPill: Equatable {
    /// `nil` stands for "all".
    let id: Int?
    let title: String
    let showsDot: Bool
    let state: QuickFilter.PillState
    /// Tells what the next click does.
    let hint: String?
}

/// One line of filter pills. There may be hundreds of correspondents, so only the pills
/// in the visible part exist, and they are reused while scrolling.
private final class FilterPillRowView: NSView {
    var onClick: ((_ id: Int?, _ exclude: Bool) -> Void)?

    private static let height: CGFloat = 29
    private static let spacing: CGFloat = 7
    private static let trailingInset: CGFloat = 8
    /// Pills are ready this far outside the visible part.
    private static let overscan: CGFloat = 160

    private var pills: [FilterPill] = []
    private var frames: [NSRect] = []
    private var shownPills: [Int: FilterPillButton] = [:]
    private var sparePills: [FilterPillButton] = []

    override var isFlipped: Bool { true }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func install(in scroll: NSScrollView) {
        scroll.documentView = self
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(visiblePartChanged), name: name, object: clip)
        }
    }

    func show(_ newPills: [FilterPill]) {
        guard newPills != pills else { return }
        pills = newPills
        var x: CGFloat = 0
        frames = pills.map { pill in
            let width = FilterPillButton.width(of: pill)
            defer { x += width + Self.spacing }
            return NSRect(x: x, y: 0, width: width, height: Self.height)
        }
        setFrameSize(NSSize(width: max(0, x - Self.spacing) + Self.trailingInset, height: Self.height))
        for (index, button) in shownPills where index < pills.count {
            button.configure(pills[index])
            button.frame = frames[index]
        }
        visiblePartChanged()
    }

    @objc private func visiblePartChanged() {
        guard let clip = enclosingScrollView?.contentView, clip.bounds.width > 0 else { return }
        let visible = clip.bounds.insetBy(dx: -Self.overscan, dy: 0)
        for (index, button) in shownPills where index >= frames.count || !isVisible(index, in: visible) {
            button.isHidden = true
            sparePills.append(button)
            shownPills[index] = nil
        }
        for index in frames.indices where shownPills[index] == nil && isVisible(index, in: visible) {
            let button = sparePills.popLast() ?? makePill()
            button.configure(pills[index])
            button.frame = frames[index]
            button.isHidden = false
            shownPills[index] = button
        }
    }

    func pointOnPill(_ id: Int) -> NSPoint? {
        guard let index = pills.firstIndex(where: { $0.id == id }), shownPills[index] != nil else { return nil }
        return convert(NSPoint(x: frames[index].midX, y: frames[index].midY), to: nil)
    }

    private func isVisible(_ index: Int, in visible: NSRect) -> Bool {
        frames[index].maxX >= visible.minX && frames[index].minX <= visible.maxX
    }

    private func makePill() -> FilterPillButton {
        let button = FilterPillButton()
        button.onClick = { [weak self] pill, exclude in self?.onClick?(pill.id, exclude) }
        addSubview(button)
        return button
    }
}

private final class SortSegmentButton: NSButton {
    let field: SortField
    private var isActive = false
    private var isDescending = true

    init(field: SortField) {
        self.field = field
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 13
        title = field.title
        imagePosition = .imageTrailing
        imageHugsTitle = true
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
        update(isActive: false, descending: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + (isActive ? 26 : 22), height: 26)
    }

    private var isConfigured = false

    func update(isActive: Bool, descending: Bool) {
        guard !isConfigured || isActive != self.isActive || (isActive && descending != isDescending) else { return }
        isConfigured = true
        self.isActive = isActive
        self.isDescending = descending
        image = isActive ? VectorIcons.icon(descending ? .arrowDown : .arrowUp, size: 11, template: true) : nil
        contentTintColor = RedesignTheme.accentText
        applyColors()
        invalidateIntrinsicContentSize()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isActive {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmentedActive, for: appearance)
            attributedTitle = NSAttributedString(
                string: field.title + " ",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: RedesignTheme.textPrimary
                ]
            )
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            attributedTitle = NSAttributedString(
                string: field.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: RedesignTheme.textSecondary
                ]
            )
        }
    }
}

private final class FilterPillButton: NSView {
    var onClick: ((_ pill: FilterPill, _ exclude: Bool) -> Void)?

    private static let regularFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let boldFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private static let sizingLabel = NSTextField(labelWithString: "")
    private static var textWidths: [NSFont: [String: CGFloat]] = [:]

    private let dotView = NSView()
    /// Few pills are ever excluded, so it is made when first needed.
    private var excludedIcon: NSImageView?
    private let label = NSTextField(labelWithString: "")
    private var pill: FilterPill?
    private var isHovered = false
    private var tracking: NSTrackingArea?

    static func width(of pill: FilterPill) -> CGFloat {
        textX(of: pill) + textWidth(of: pill) + 11
    }

    private static func font(of pill: FilterPill) -> NSFont {
        pill.state == .normal ? regularFont : boldFont
    }

    private static func hasDot(_ pill: FilterPill) -> Bool {
        pill.showsDot && pill.state != .excluded
    }

    private static func textX(of pill: FilterPill) -> CGFloat {
        if pill.state == .excluded { return 11 + excludedIconSize + 6 }
        return hasDot(pill) ? 11 + 8 + 6 : 11
    }

    private static let excludedIconSize: CGFloat = 12

    private static func textWidth(of pill: FilterPill) -> CGFloat {
        let font = self.font(of: pill)
        if let known = textWidths[font]?[pill.title] { return known }
        sizingLabel.font = font
        sizingLabel.stringValue = pill.title
        let width = sizingLabel.intrinsicContentSize.width
        if textWidths[font, default: [:]].count > 2000 { textWidths[font] = [:] }
        textWidths[font, default: [:]][pill.title] = width
        return width
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14.5
        layer?.borderWidth = 1

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 2.5
        addSubview(dotView)

        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ new: FilterPill) {
        guard new != pill else { return }
        if new.id != pill?.id { isHovered = false }
        pill = new
        toolTip = new.hint
        dotView.isHidden = !Self.hasDot(new)
        showExcludedIcon(new.state == .excluded)
        applyColors()
        needsLayout = true
    }

    private func showExcludedIcon(_ isShown: Bool) {
        if isShown, excludedIcon == nil {
            let icon = NSImageView()
            icon.image = VectorIcons.icon(.minusCircle, size: Self.excludedIconSize, template: true)
            icon.contentTintColor = RedesignTheme.danger
            addSubview(icon)
            excludedIcon = icon
        }
        excludedIcon?.isHidden = !isShown
    }

    private var laidOutScale: CGFloat = 0

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if laidOutScale != pixelsPerPoint { needsLayout = true }
    }

    override func layout() {
        super.layout()
        laidOutScale = pixelsPerPoint
        guard let pill = pill else { return }
        dotView.frame = roundedToPixels(NSRect(x: 11, y: 10.5, width: 8, height: 8))
        excludedIcon?.frame = roundedToPixels(NSRect(
            x: 11, y: (29 - Self.excludedIconSize) / 2, width: Self.excludedIconSize, height: Self.excludedIconSize
        ))
        let height = label.intrinsicContentSize.height
        label.place(NSRect(
            x: Self.textX(of: pill), y: (29 - height) / 2, width: Self.textWidth(of: pill), height: height
        ))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        // Pills move under the resting mouse, which sends no event for it.
        if isHovered, !isUnderMouse { isHovered = false; applyColors() }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }

    /// The pill takes every click itself, also those on its label and icon.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    /// Like the buttons next to it, also if the window was in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Both presses end here. Passed on, they would search for a context menu or move the window,
    // and the release that filters might never arrive.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        // On a trackpad ctrl-click is the right click.
        click(event, exclude: !event.modifierFlags.isDisjoint(with: [.option, .control]))
    }

    override func rightMouseUp(with event: NSEvent) {
        click(event, exclude: true)
    }

    private func click(_ event: NSEvent, exclude: Bool) {
        guard let pill = pill, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?(pill, exclude)
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityLabel() -> String? { pill?.title }
    override func accessibilityHelp() -> String? { pill?.hint }
    override func accessibilityChildren() -> [Any]? { nil }

    override func accessibilityValue() -> Any? {
        switch pill?.state {
        case .active?: return 1
        case .excluded?: return 2 // Neither on nor off
        default: return 0
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let pill = pill else { return false }
        onClick?(pill, false)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let pill = pill, pill.id != nil else { return false }
        onClick?(pill, true)
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        guard let pill = pill else { return }
        let appearance = effectiveAppearance
        if let id = pill.id, pill.showsDot {
            dotView.layer?.backgroundColor = RedesignTheme.correspondentColor(for: id).cgColor
        }
        var attributes: [NSAttributedString.Key: Any] = [.font: Self.font(of: pill)]
        switch pill.state {
        case .normal:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = NSColor.clear.cgColor
            attributes[.foregroundColor] = RedesignTheme.textPrimary
        case .active:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPillActive, for: appearance)
            layer?.borderColor = NSColor.clear.cgColor
            attributes[.foregroundColor] = RedesignTheme.textPillActive
        case .excluded:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
            attributes[.foregroundColor] = RedesignTheme.danger
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        label.attributedStringValue = NSAttributedString(string: pill.title, attributes: attributes)
    }
}
