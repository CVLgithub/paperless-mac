import AppKit
import PaperlessCore

/// Page title (G2), document count, sort segmented control Datum · Name · Typ (B2/F2),
/// three round white icon controls Refresh / Filter / Views menu (F1/F5),
/// quick filter pill rows with overflow-aware wrapping correspondents (F3),
/// generous web-matching spacing (F4), and collapsible AdvancedFilterPanelView.
final class FilterBarView: NSView {
    private let state: AppState
    private let onRequestSaveView: () -> Void

    /// Called when the bar's height may have changed (advanced filter, correspondents expand, error banner).
    var onHeightMayHaveChanged: (() -> Void)?
    /// Forwards vertical scroll wheel gestures over the filter header to the document scroll view (X5).
    var scrollForwardTarget: (() -> NSScrollView?)?

    private let rootStack = NSStackView()
    private var rootWidthConstraint: NSLayoutConstraint?

    private let headerRow = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let resetLinkButton = NSButton()

    private let rightControlsStack = NSStackView()
    private let sortControl = PillSegmentedControl<SortField>(height: 32, accessibilityLabel: "Sortierung")
    private let refreshButton = PillIconButton(icon: .refresh, title: nil, style: .surface, height: 32, iconSize: 14)
    private let advancedFilterButton = PillIconButton(icon: .filter, title: nil, style: .surface, height: 32, iconSize: 14)
    private let viewsButton = PillIconButton(icon: .bookmark, title: nil, style: .surface, height: 32, iconSize: 14)

    private let docTypeScroll = OverlayScrollView()
    private let docTypeRow = FilterPillRowView()

    private let correspondentRow = WrappingCorrespondentRowView()
    private var correspondentHeightConstraint: NSLayoutConstraint?

    /// Built when it is opened for the first time; it then keeps its unsaved input.
    private(set) var advancedFilterPanel: AdvancedFilterPanelView?
    private var advancedHeightConstraint: NSLayoutConstraint?

    private let errorBanner = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    private var lastContentWidth: CGFloat = 0

    init(state: AppState, onRequestSaveView: @escaping () -> Void) {
        self.state = state
        self.onRequestSaveView = onRequestSaveView
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func scrollWheel(with event: NSEvent) {
        // Let vertical wheel/trackpad scrolling over the title and pills scroll the document list (X5).
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
           let target = scrollForwardTarget?() {
            target.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }

    /// Computes exact height for a given container width so `MainWindowController` can update
    /// the scroll view's top content inset without Auto Layout re-solving during scrolling.
    func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        let contentWidth = max(200, width - 40)
        if abs(contentWidth - lastContentWidth) > 0.5 {
            lastContentWidth = contentWidth
            rootWidthConstraint?.constant = contentWidth
        }
        correspondentRow.setAvailableWidth(contentWidth, notify: false)
        updateCorrespondentHeight()
        updateAdvancedHeight()
        layoutSubtreeIfNeeded()
        return ceil(fittingSize.height)
    }

    /// Expands or collapses the correspondents row programmatically (used in demo screenshots & checks).
    func setCorrespondentsExpanded(_ expanded: Bool) {
        correspondentRow.setExpanded(expanded)
    }

    var hasHiddenActiveCorrespondent: Bool { correspondentRow.hasHiddenActive }
    var hasCorrespondentOverflow: Bool { correspondentRow.hasOverflow }

    private func setup() {
        wantsLayer = true

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 8
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        let widthConstraint = rootStack.widthAnchor.constraint(equalToConstant: 800)
        widthConstraint.priority = NSLayoutConstraint.Priority(rawValue: 999)
        rootWidthConstraint = widthConstraint

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            // F4: 14 pt bottom + 8 pt inside first section header = ~22 pt from pills to first group title.
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            widthConstraint
        ])

        // Header Row (Title + Subtitle left, Sort + 3 white round icon buttons right)
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        titleLabel.setPageTitle("Alle Dokumente")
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
        resetLinkButton.toolTip = "Alle aktiven Filter zurücksetzen (⌘0)"
        resetLinkButton.setAccessibilityLabel("Filter zurücksetzen")
        resetLinkButton.target = self
        resetLinkButton.action = #selector(resetFiltersClicked)
        resetLinkButton.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(resetLinkButton)

        rightControlsStack.orientation = .horizontal
        rightControlsStack.alignment = .centerY
        rightControlsStack.spacing = 8
        rightControlsStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rightControlsStack)

        sortControl.onSelect = { [weak self] field in
            self?.state.selectSort(field)
        }
        sortControl.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(sortControl)

        refreshButton.toolTip = "Aktualisieren (⌘R)"
        refreshButton.setAccessibilityLabel("Aktualisieren")
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(refreshButton)

        advancedFilterButton.toolTip = "Erweiterte Filter"
        advancedFilterButton.setAccessibilityLabel("Erweiterte Filter")
        advancedFilterButton.target = self
        advancedFilterButton.action = #selector(toggleAdvancedFilterClicked)
        advancedFilterButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(advancedFilterButton)

        viewsButton.toolTip = "Ansichten"
        viewsButton.setAccessibilityLabel("Ansichten")
        viewsButton.target = self
        viewsButton.action = #selector(viewsMenuClicked)
        viewsButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(viewsButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightControlsStack.leadingAnchor, constant: -14),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            resetLinkButton.leadingAnchor.constraint(equalTo: subtitleLabel.trailingAnchor, constant: 10),
            resetLinkButton.centerYAnchor.constraint(equalTo: subtitleLabel.centerYAnchor),

            rightControlsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            rightControlsStack.topAnchor.constraint(equalTo: headerRow.topAnchor, constant: 4),

            refreshButton.widthAnchor.constraint(equalToConstant: 32),
            refreshButton.heightAnchor.constraint(equalToConstant: 32),
            advancedFilterButton.widthAnchor.constraint(equalToConstant: 32),
            advancedFilterButton.heightAnchor.constraint(equalToConstant: 32),
            viewsButton.widthAnchor.constraint(equalToConstant: 32),
            viewsButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        // F4: 20 pt gap between title block and filter pills.
        rootStack.setCustomSpacing(20, after: headerRow)

        // Document types pill row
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
        // F4: 8 pt gap between pill rows.
        rootStack.setCustomSpacing(8, after: docTypeScroll)

        // Correspondents wrapping pill row (F3: complete pills only + round expand button)
        correspondentRow.onClick = { [weak self] id, exclude in
            guard let id = id else {
                self?.state.clearCorrespondentFilters()
                return
            }
            self?.state.toggleCorrespondent(id, exclude: exclude)
        }
        correspondentRow.onHeightChanged = { [weak self] in
            self?.updateCorrespondentHeight()
            self?.onHeightMayHaveChanged?()
        }
        correspondentRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(correspondentRow)
        correspondentRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        let corrHeight = correspondentRow.heightAnchor.constraint(equalToConstant: 29)
        corrHeight.isActive = true
        correspondentHeightConstraint = corrHeight
        rootStack.setCustomSpacing(12, after: correspondentRow)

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

    private func updateCorrespondentHeight() {
        let target = correspondentRow.preferredHeight
        if let constraint = correspondentHeightConstraint, abs(constraint.constant - target) > 0.5 {
            constraint.constant = target
        }
    }

    private func updateAdvancedHeight() {
        guard let panel = advancedFilterPanel, lastContentWidth > 0 else { return }
        let height = panel.preferredHeight(forWidth: lastContentWidth)
        if let constraint = advancedHeightConstraint, constraint.constant != height { constraint.constant = height }
    }

    /// Changes only what differs from what is shown.
    func refresh() {
        let hadDocTypesHidden = docTypeScroll.isHidden
        let hadCorrsHidden = correspondentRow.isHidden
        let hadAdvHidden = advancedFilterPanel?.isHidden ?? true
        let hadErrorHidden = errorBanner.isHidden

        titleLabel.setPageTitle(state.pageTitle)

        if state.isLoading {
            subtitleLabel.setText("Dokumente werden geladen …")
        } else {
            let count = state.totalCount
            let countText = count == 1 ? "1 Dokument" : "\(count) Dokumente"
            subtitleLabel.setText(countText + (state.hasActiveFilters ? " ·" : ""))
        }

        resetLinkButton.setIsHidden(!state.hasActiveFilters)

        let hasAdv = !state.advancedFilter.isEmpty || state.moreLikeDocumentID != nil
            || (state.advancedFilter.searchKind != .titleContent && !state.searchText.isEmpty)
        advancedFilterButton.isActiveState = state.isAdvancedFilterOpen || hasAdv
        showAdvancedPanel(state.isAdvancedFilterOpen || state.moreLikeDocumentID != nil)

        if case .savedView = state.destination {
            viewsButton.isActiveState = true
        } else {
            viewsButton.isActiveState = false
        }

        refreshSortControl()
        refreshDocumentTypePills()
        refreshCorrespondentPills()

        let error = state.errorMessage ?? ""
        if !error.isEmpty { errorLabel.setText(error) }
        errorBanner.setIsHidden(error.isEmpty)

        let structureChanged = hadDocTypesHidden != docTypeScroll.isHidden
            || hadCorrsHidden != correspondentRow.isHidden
            || hadAdvHidden != (advancedFilterPanel?.isHidden ?? true)
            || hadErrorHidden != errorBanner.isHidden
        if structureChanged {
            onHeightMayHaveChanged?()
        }
    }

    private func refreshSortControl() {
        let activeField = state.sortField
        let isDesc = state.sortReverse
        let segments = SortField.barCases.map { field -> PillSegmentedControl<SortField>.Segment in
            let isActive = (field == activeField)
            let tip: String
            if !isActive {
                tip = "Nach \(field.title) sortieren"
            } else if isDesc {
                tip = "Sortiert nach \(field.title), absteigend – klicken für aufsteigend"
            } else {
                tip = "Sortiert nach \(field.title), aufsteigend – klicken für absteigend"
            }
            return PillSegmentedControl<SortField>.Segment(
                value: field,
                title: field.title,
                icon: isActive ? (isDesc ? .arrowDown : .arrowUp) : nil,
                toolTip: tip
            )
        }
        let selected: SortField? = SortField.barCases.contains(activeField) ? activeField : nil
        sortControl.update(segments: segments, selected: selected)
    }

    private func refreshDocumentTypePills() {
        let items = state.documentTypes
        var isTypePage = false
        if case .documentType = state.destination { isTypePage = true }
        docTypeScroll.setIsHidden(items.isEmpty || isTypePage)
        guard !docTypeScroll.isHidden else { return }
        let filter = state.documentTypeFilter
        let all = FilterPill(
            id: nil, title: "Alle Typen", showsDot: false,
            state: filter.isEmpty ? .active : .normal, hint: nil
        )
        docTypeRow.show([all] + items.map { item in
            FilterPill(
                id: item.id, title: item.name, showsDot: false,
                state: filter.state(of: item.id), hint: filter.hint(for: item.id)
            )
        })
    }

    private func refreshCorrespondentPills() {
        let items = state.correspondents
        var isCorrespondentPage = false
        if case .correspondent = state.destination { isCorrespondentPage = true }
        correspondentRow.setIsHidden(items.isEmpty || isCorrespondentPage)
        guard !correspondentRow.isHidden else { return }
        let filter = state.correspondentFilter
        let all = FilterPill(
            id: nil, title: "Alle Korrespondenten", showsDot: false,
            state: filter.isEmpty ? .active : .normal, hint: nil
        )
        correspondentRow.show([all] + items.map { item in
            FilterPill(
                id: item.id, title: item.name, showsDot: true,
                state: filter.state(of: item.id), hint: filter.hint(for: item.id)
            )
        })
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
            let panel = AdvancedFilterPanelView(state: state)
            panel.translatesAutoresizingMaskIntoConstraints = false
            advancedFilterPanel = panel
            let index = rootStack.arrangedSubviews.firstIndex(of: errorBanner) ?? rootStack.arrangedSubviews.count
            rootStack.insertArrangedSubview(panel, at: index)
            panel.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
            let height = panel.heightAnchor.constraint(equalToConstant: 148)
            height.isActive = true
            advancedHeightConstraint = height
            updateAdvancedHeight()
            panel.onHeightChanged = { [weak self] in
                self?.updateAdvancedHeight()
                self?.onHeightMayHaveChanged?()
            }
            // F4: as much room below the pill rows as above them.
            rootStack.setCustomSpacing(18, after: correspondentRow)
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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        errorBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
        errorBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
    }

    @objc private func resetFiltersClicked() {
        state.resetFilters()
    }

    @objc private func refreshClicked() {
        state.refreshAll()
    }

    @objc private func toggleAdvancedFilterClicked() {
        state.isAdvancedFilterOpen.toggle()
    }

    /// F5: Views menu at the bookmark button (saved views, save as favorite, manage views, sort by Added).
    @objc private func viewsMenuClicked() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if !state.savedViews.isEmpty {
            let header = NSMenuItem(title: "Gespeicherte Ansichten", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for view in state.savedViews {
                let item = NSMenuItem(
                    title: view.name,
                    action: #selector(openSavedViewMenuItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = view.id
                item.image = VectorIcons.icon(.bookmark, size: 13, template: true)
                if case .savedView(let activeID) = state.destination, activeID == view.id {
                    item.state = .on
                }
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let saveItem = NSMenuItem(
            title: "Als Favorit speichern …",
            action: #selector(saveViewClicked),
            keyEquivalent: ""
        )
        saveItem.target = self
        saveItem.image = VectorIcons.icon(.plus, size: 13, template: true)
        menu.addItem(saveItem)

        let manageItem = NSMenuItem(
            title: "Ansichten verwalten",
            action: #selector(manageViewsClicked),
            keyEquivalent: ""
        )
        manageItem.target = self
        manageItem.image = VectorIcons.icon(.sliders, size: 13, template: true)
        menu.addItem(manageItem)

        menu.addItem(.separator())

        // F2: "Hinzugefügt" remains reachable from the views menu.
        let addedTitle = state.sortField == .added
            ? (state.sortReverse ? "Nach Hinzugefügt (neueste zuerst)" : "Nach Hinzugefügt (älteste zuerst)")
            : "Nach Hinzugefügt sortieren"
        let sortAddedItem = NSMenuItem(
            title: addedTitle,
            action: #selector(sortByAddedClicked),
            keyEquivalent: ""
        )
        sortAddedItem.target = self
        sortAddedItem.image = VectorIcons.icon(.clock, size: 13, template: true)
        sortAddedItem.state = (state.sortField == .added) ? .on : .off
        menu.addItem(sortAddedItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: viewsButton.bounds.height + 6), in: viewsButton)
    }

    @objc private func openSavedViewMenuItem(_ sender: NSMenuItem) {
        guard let viewID = sender.representedObject as? Int else { return }
        state.selectDestination(.savedView(viewID))
    }

    @objc private func saveViewClicked() {
        onRequestSaveView()
    }

    @objc private func manageViewsClicked() {
        state.selectDestination(.manage(.savedViews))
    }

    @objc private func sortByAddedClicked() {
        state.selectSort(.added)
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

/// F3: Wrapping correspondents pill row.
/// Collapsed: renders only completely fitting pills on row 1 (never clips the last pill),
/// and places a round chevron button on the right that highlights blue if a hidden pill is active or excluded.
/// Expanded: wraps all pills cleanly across rows and notifies the parent of its new height.
private final class WrappingCorrespondentRowView: NSView {
    var onClick: ((_ id: Int?, _ exclude: Bool) -> Void)?
    var onHeightChanged: (() -> Void)?

    private static let pillHeight: CGFloat = 29
    private static let hSpacing: CGFloat = 7
    private static let vSpacing: CGFloat = 7
    private static let expandSize: CGFloat = 29
    private static let expandGap: CGFloat = 8

    private var pills: [FilterPill] = []
    private var pillWidths: [CGFloat] = []
    private var availableWidth: CGFloat = 800
    private var isExpanded = false
    private var currentLayout = PillRowLayout.compute(widths: [], availableWidth: 800, isExpanded: false)

    private var shownPills: [Int: FilterPillButton] = [:]
    private var sparePills: [FilterPillButton] = []
    private let expandButton = CorrespondentsExpandButton()

    private(set) var preferredHeight: CGFloat = 29

    var hasOverflow: Bool { currentLayout.hasOverflow }
    var hasHiddenActive: Bool {
        guard !isExpanded else { return false }
        return currentLayout.hiddenRange.contains { $0 < pills.count && pills[$0].state != .normal }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        expandButton.target = self
        expandButton.action = #selector(toggleExpandClicked)
        expandButton.isHidden = true
        addSubview(expandButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setAvailableWidth(_ width: CGFloat, notify: Bool = false) {
        let clamped = max(120, width)
        guard abs(clamped - availableWidth) > 0.5 else { return }
        availableWidth = clamped
        recomputeLayout(notifyHeight: notify)
    }

    func setExpanded(_ expanded: Bool) {
        let target = expanded && (currentLayout.hasOverflow || isExpanded)
        guard target != isExpanded else { return }
        isExpanded = target
        recomputeLayout(notifyHeight: true)
    }

    func show(_ newPills: [FilterPill]) {
        guard newPills != pills else { return }
        pills = newPills
        pillWidths = newPills.map { FilterPillButton.width(of: $0) }
        recomputeLayout(notifyHeight: true)
    }

    override func layout() {
        super.layout()
        if bounds.width > 120, abs(bounds.width - availableWidth) > 0.5 {
            availableWidth = bounds.width
            recomputeLayout(notifyHeight: true)
            return
        }
        placeExpandButton()
    }

    private func recomputeLayout(notifyHeight: Bool) {
        let next = PillRowLayout.compute(
            widths: pillWidths,
            availableWidth: availableWidth,
            isExpanded: isExpanded,
            pillHeight: Self.pillHeight,
            horizontalSpacing: Self.hSpacing,
            verticalSpacing: Self.vSpacing,
            expandButtonWidth: Self.expandSize,
            expandGap: Self.expandGap
        )
        // Auto-collapse if window grew wide enough that all pills fit on one line.
        if !next.hasOverflow && isExpanded {
            isExpanded = false
        }
        currentLayout = next

        let visibleCount = next.frames.count
        for (index, button) in shownPills where index >= visibleCount {
            button.isHidden = true
            sparePills.append(button)
            shownPills[index] = nil
        }
        for index in 0..<visibleCount {
            let button: FilterPillButton
            if let existing = shownPills[index] {
                button = existing
            } else {
                button = sparePills.popLast() ?? makePill()
                button.isHidden = false
                shownPills[index] = button
            }
            button.configure(pills[index])
            let targetFrame = NSRect(
                x: next.frames[index].origin.x,
                y: next.frames[index].origin.y,
                width: next.frames[index].size.width,
                height: next.frames[index].size.height
            )
            if button.frame != targetFrame {
                button.frame = targetFrame
            }
        }

        let showExpand = next.hasOverflow || isExpanded
        expandButton.setIsHidden(!showExpand)
        expandButton.configure(isExpanded: isExpanded, hasHiddenActive: hasHiddenActive)
        placeExpandButton()

        let newHeight = max(Self.pillHeight, next.height)
        if abs(newHeight - preferredHeight) > 0.5 {
            preferredHeight = newHeight
            if notifyHeight {
                onHeightChanged?()
            }
        }
    }

    private func placeExpandButton() {
        guard !expandButton.isHidden else { return }
        let width = bounds.width > 0 ? bounds.width : availableWidth
        let frame = NSRect(x: max(0, width - Self.expandSize), y: 0, width: Self.expandSize, height: Self.expandSize)
        if expandButton.frame != frame {
            expandButton.frame = frame
        }
    }

    private func makePill() -> FilterPillButton {
        let button = FilterPillButton()
        button.onClick = { [weak self] pill, exclude in self?.onClick?(pill.id, exclude) }
        addSubview(button)
        return button
    }

    @objc private func toggleExpandClicked() {
        isExpanded.toggle()
        recomputeLayout(notifyHeight: true)
    }
}

private final class CorrespondentsExpandButton: RingButton {
    private var isExpandedState = false
    private var hasHiddenActiveState = false
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 14.5
        layer?.borderWidth = 1
        imagePosition = .imageOnly
        configure(isExpanded: false, hasHiddenActive: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(isExpanded: Bool, hasHiddenActive: Bool) {
        isExpandedState = isExpanded
        hasHiddenActiveState = hasHiddenActive
        image = VectorIcons.icon(isExpanded ? .chevronUp : .chevronDown, size: 12, template: true)
        let tip = isExpanded ? "Weitere Korrespondenten einklappen" : "Weitere Korrespondenten ausklappen"
        toolTip = tip
        setAccessibilityLabel(tip)
        setAccessibilityValue(isExpanded ? 1 : 0)
        applyColors()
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
        if isHovered, !isUnderMouse {
            isHovered = false
            applyColors()
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        if hasHiddenActiveState && !isExpandedState {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.24), for: appearance)
            contentTintColor = RedesignTheme.accentText
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            contentTintColor = isHovered ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
        }
    }
}

/// One line of filter pills (used for document types). Only visible pills exist and are reused.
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

private final class FilterPillButton: RingView {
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
        let textX = Self.textX(of: pill)
        let availableTextW = max(12, bounds.width - textX - 11)
        label.place(NSRect(
            x: textX, y: (29 - height) / 2, width: min(Self.textWidth(of: pill), availableTextW), height: height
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

    /// Space or Return filters, with ⌥ it leaves out.
    override func clickedWithKeyboard() {
        guard let pill = pill else { return }
        onClick?(pill, NSApp.currentEvent?.modifierFlags.contains(.option) == true)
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
