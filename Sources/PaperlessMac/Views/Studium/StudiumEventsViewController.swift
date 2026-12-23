import AppKit
import PaperlessCore

/// Filterable list of Studium events with quick-filter pills, lists for module, series and status, compact attendance-quota summary cards, `NSTableView`, and right-hand
/// `StudiumEventPanelView`.
final class StudiumEventsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("StudiumEventTableRow")

    private enum QuickPill: Int, CaseIterable {
        case all = 0
        case gaps = 1
        case upcoming = 2
        case attendanceOpen = 3
        case indexPending = 4

        var title: String {
            switch self {
            case .all: return "Alle"
            case .gaps: return "Lücken"
            case .upcoming: return "Bevorstehend"
            case .attendanceOpen: return "Anwesenheit offen"
            case .indexPending: return "Nummer offen"
            }
        }
    }

    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void
    private let onOpenSettings: () -> Void

    private var allEvents: [StudiumEvent] = []
    private var allSeries: [StudiumSeries] = []
    private var filteredEvents: [StudiumEvent] = []
    private var shownSummaries: [StudiumSeriesSummary]?
    private var selectedEventID: Int?
    private var loadGeneration: Int = 0

    // Filter state
    private var activeQuickPill: QuickPill? = .all
    private var selectedModuleID: Int?
    private var selectedSeriesID: Int?
    private var selectedStatusFilter: StudiumEventStatus?
    private var sortOrder: StudiumEventSort = .desc

    // UI
    private let rootStack = NSStackView()
    private let serverBanner = StudiumServerBannerView()
    private static let subtitle = "Alle Termine mit Status, Anwesenheit und Dokumenten"
    private let subtitleLabel = NSTextField(labelWithString: StudiumEventsViewController.subtitle)
    private let spinner = StudiumPageHeaderView.makeSpinner()
    private let sortButton = PillIconButton(icon: .arrowDown, title: "Neueste zuerst", style: .surface)
    private lazy var header = StudiumPageHeaderView(title: "Termine", subtitle: subtitleLabel, controls: [
        spinner,
        sortButton,
        StudiumPageHeaderView.makeButton(.refresh, toolTip: "Aktualisieren", target: self, action: #selector(refreshClicked)),
        StudiumPageHeaderView.makeButton(
            .settings, toolTip: "Studium-Einstellungen öffnen", target: self, action: #selector(settingsClicked)
        )
    ])

    private let filterCard = StudiumCardView(
        background: RedesignTheme.bgSurface,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusLG,
        hasShadow: true
    )
    private var quickPillButtons: [QuickPill: PillTextButton] = [:]
    private let moduleChoice = ChoiceButton(style: .pill, placeholder: "Alle", accessibilityLabel: "Modul")
    private let seriesChoice = ChoiceButton(style: .pill, placeholder: "Alle", accessibilityLabel: "Veranstaltung")
    private let statusChoice = ChoiceButton(style: .pill, placeholder: "Alle", accessibilityLabel: "Status")
    private let resetFiltersButton = PillIconButton(icon: .close, title: "Zurücksetzen", height: 28, iconSize: 10)

    private let summaryScroll = OverlayScrollView()
    private let summaryStack = NSStackView()

    private let splitContainer = NSView()
    private let tableCard = StudiumCardView(
        background: RedesignTheme.bgSurface,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusLG
    )
    private let tableShadow = CardShadowView(cornerRadius: RedesignTheme.radiusLG)
    private let scrollView = OverlayScrollView()
    private let tableView = FullWidthTableView()
    private let emptyLabel = NSTextField(labelWithString: "Keine Termine für die gewählten Filter.")

    private lazy var eventPanel: StudiumEventPanelView = {
        StudiumEventPanelView(
            state: state,
            onOpenDocumentID: onOpenDocumentID,
            onEventUpdated: { [weak self] updated in
                self?.handleEventUpdated(updated)
            },
            onClose: { [weak self] in
                self?.selectEvent(nil)
            }
        )
    }()

    private var tableTrailingToPanel: NSLayoutConstraint?
    private var tableTrailingToEdge: NSLayoutConstraint?

    init(
        state: AppState,
        onOpenDocumentID: @escaping (Int) -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.state = state
        self.onOpenDocumentID = onOpenDocumentID
        self.onOpenSettings = onOpenSettings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        self.view = root

        setupUI(in: root)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(studiumDidChange),
            name: .paperlessStudiumDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionDidChange),
            name: .paperlessSessionDidChange,
            object: nil
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        updateBanner()
    }

    func refresh() {
        updateBanner()
        loadGeneration += 1
        let gen = loadGeneration, version = state.studiumDataVersion
        spinner.startAnimation(nil)

        let group = DispatchGroup()
        // What fails to load keeps its last state.
        var loadedEvents: [StudiumEvent]?
        var loadedSeries: [StudiumSeries]?
        var errorMsg: String?

        group.enter()
        state.fetchStudiumEvents(query: StudiumEventQuery(unmapped: true)) { result in
            switch result {
            case .success(let list): loadedEvents = list
            case .failure(let err): errorMsg = err.userMessage
            }
            group.leave()
        }

        group.enter()
        state.fetchStudiumSeries { result in
            if case .success(let list) = result {
                loadedSeries = list
            }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, gen == self.loadGeneration else { return }
            // Something has changed since then; the page loads again right away.
            guard version == self.state.studiumDataVersion else { return }
            self.spinner.stopAnimation(nil)
            if let err = errorMsg {
                self.state.showToast(err, isError: true)
            }
            if let events = loadedEvents { self.allEvents = events }
            if let series = loadedSeries { self.allSeries = series }
            self.updateFilterChoices()
            self.applyFiltersAndReload()

            if let selectedId = self.selectedEventID {
                if let updated = self.allEvents.first(where: { $0.id == selectedId }) {
                    self.eventPanel.showEvent(updated)
                } else {
                    self.selectEvent(nil)
                }
            }
        }
    }

    /// A failed request keeps what is shown, so data of the former account has to go right away,
    /// even while the page is hidden. Answers that are still on their way no longer count.
    @objc private func sessionDidChange() {
        loadGeneration += 1
        spinner.stopAnimation(nil)
        allEvents = []
        allSeries = []
        selectedModuleID = nil
        selectedSeriesID = nil
        selectEvent(nil)
        updateFilterChoices()
        applyFiltersAndReload()
    }

    // MARK: - Setup UI

    private func setupUI(in root: NSView) {
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 10
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            rootStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
        ])

        serverBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(serverBanner)
        serverBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        sortButton.toolTip = "Reihenfolge umkehren"
        sortButton.target = self
        sortButton.action = #selector(toggleSortClicked)
        rootStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // Filter Card
        setupFilterCard()
        rootStack.addArrangedSubview(filterCard)
        filterCard.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // Attendance Summary Row
        let summaryDoc = StudiumFlippedView()
        summaryDoc.translatesAutoresizingMaskIntoConstraints = false

        summaryStack.orientation = .horizontal
        summaryStack.alignment = .centerY
        summaryStack.spacing = 8
        summaryStack.translatesAutoresizingMaskIntoConstraints = false
        summaryDoc.addSubview(summaryStack)

        summaryScroll.documentView = summaryDoc
        summaryScroll.drawsBackground = false
        summaryScroll.hasHorizontalScroller = true
        summaryScroll.hasVerticalScroller = false
        summaryScroll.autohidesScrollers = true
        summaryScroll.borderType = .noBorder
        summaryScroll.isHidden = true
        summaryScroll.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(summaryScroll)
        summaryScroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        summaryScroll.heightAnchor.constraint(equalToConstant: 74).isActive = true

        NSLayoutConstraint.activate([
            summaryDoc.topAnchor.constraint(equalTo: summaryScroll.contentView.topAnchor),
            summaryDoc.leadingAnchor.constraint(equalTo: summaryScroll.contentView.leadingAnchor),
            summaryDoc.bottomAnchor.constraint(equalTo: summaryScroll.contentView.bottomAnchor),
            summaryDoc.heightAnchor.constraint(equalTo: summaryScroll.contentView.heightAnchor),

            summaryStack.topAnchor.constraint(equalTo: summaryDoc.topAnchor, constant: 2),
            summaryStack.bottomAnchor.constraint(equalTo: summaryDoc.bottomAnchor, constant: -2),
            summaryStack.leadingAnchor.constraint(equalTo: summaryDoc.leadingAnchor),
            summaryStack.trailingAnchor.constraint(equalTo: summaryDoc.trailingAnchor)
        ])

        // Split container
        splitContainer.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        splitContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        rootStack.addArrangedSubview(splitContainer)
        splitContainer.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        for view in [tableShadow, tableCard] {
            view.translatesAutoresizingMaskIntoConstraints = false
            splitContainer.addSubview(view)
        }

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("EventsMainCol"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 4)
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        tableCard.addSubview(scrollView)

        emptyLabel.font = RedesignTheme.fontMeta
        emptyLabel.textColor = RedesignTheme.textSecondary
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        tableCard.addSubview(emptyLabel)

        eventPanel.isHidden = true
        eventPanel.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.addSubview(eventPanel)

        let toPanel = tableCard.trailingAnchor.constraint(equalTo: eventPanel.leadingAnchor, constant: -12)
        let toEdge = tableCard.trailingAnchor.constraint(equalTo: splitContainer.trailingAnchor)
        tableTrailingToPanel = toPanel
        tableTrailingToEdge = toEdge

        NSLayoutConstraint.activate([
            tableCard.topAnchor.constraint(equalTo: splitContainer.topAnchor),
            tableCard.leadingAnchor.constraint(equalTo: splitContainer.leadingAnchor),
            tableCard.bottomAnchor.constraint(equalTo: splitContainer.bottomAnchor),

            tableShadow.topAnchor.constraint(equalTo: tableCard.topAnchor),
            tableShadow.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor),
            tableShadow.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor),
            tableShadow.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: tableCard.topAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: tableCard.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: tableCard.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: tableCard.bottomAnchor, constant: -8),

            emptyLabel.centerXAnchor.constraint(equalTo: tableCard.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: tableCard.centerYAnchor),

            eventPanel.topAnchor.constraint(equalTo: splitContainer.topAnchor),
            eventPanel.trailingAnchor.constraint(equalTo: splitContainer.trailingAnchor),
            eventPanel.bottomAnchor.constraint(equalTo: splitContainer.bottomAnchor),
            eventPanel.widthAnchor.constraint(equalToConstant: 320),
            toEdge
        ])
    }

    private func setupFilterCard() {
        filterCard.translatesAutoresizingMaskIntoConstraints = false

        let pillsRow = NSStackView()
        pillsRow.orientation = .horizontal
        pillsRow.alignment = .centerY
        pillsRow.spacing = 6
        for pill in QuickPill.allCases {
            let button = PillTextButton(title: pill.title, style: pill == .all ? .accentSoft : .neutral, height: 28)
            button.onClick = { [weak self] in self?.pickQuickFilter(pill) }
            quickPillButtons[pill] = button
            pillsRow.addArrangedSubview(button)
        }
        resetFiltersButton.isHidden = true
        resetFiltersButton.toolTip = "Alle Filter aufheben"
        resetFiltersButton.target = self
        resetFiltersButton.action = #selector(resetFiltersClicked)
        pillsRow.addArrangedSubview(resetFiltersButton)

        moduleChoice.onSelect = { [weak self] in
            self?.selectedModuleID = $0
            self?.selectedSeriesID = nil
            self?.updateFilterChoices()
            self?.applyFiltersAndReload()
        }
        seriesChoice.onSelect = { [weak self] in
            self?.selectedSeriesID = $0
            self?.applyFiltersAndReload()
        }
        statusChoice.onSelect = { [weak self] in self?.pickStatus($0.map { StudiumEventStatus.allCases[$0] }) }

        let choicesRow = NSStackView(views: [
            labeled("Modul", moduleChoice), labeled("Veranstaltung", seriesChoice), labeled("Status", statusChoice)
        ])
        choicesRow.orientation = .horizontal
        choicesRow.alignment = .top
        choicesRow.distribution = .fillEqually
        choicesRow.spacing = DialogMetrics.narrow

        let rows = NSStackView(views: [choicesRow, pillsRow])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = DialogMetrics.narrow
        rows.translatesAutoresizingMaskIntoConstraints = false
        filterCard.addSubview(rows)
        // As wide as in the web interface, narrower if the window is.
        let width = choicesRow.widthAnchor.constraint(equalToConstant: 804)
        // Below the priority with which the window keeps its size, or it would grow for this row.
        width.priority = NSLayoutConstraint.Priority(490)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: filterCard.topAnchor, constant: DialogMetrics.narrow),
            rows.leadingAnchor.constraint(equalTo: filterCard.leadingAnchor, constant: DialogMetrics.wide),
            rows.trailingAnchor.constraint(lessThanOrEqualTo: filterCard.trailingAnchor, constant: -DialogMetrics.wide),
            rows.bottomAnchor.constraint(equalTo: filterCard.bottomAnchor, constant: -DialogMetrics.narrow - 2),
            width
        ])
        updateFilterChoices()
    }

    private func labeled(_ caption: String, _ choice: ChoiceButton) -> NSView {
        let label = NSTextField(labelWithString: caption)
        label.font = DialogMetrics.labelFont
        label.textColor = RedesignTheme.textSecondary
        choice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let field = NSStackView(views: [label, choice])
        field.orientation = .vertical
        field.alignment = .leading
        field.spacing = 5
        choice.widthAnchor.constraint(equalTo: field.widthAnchor).isActive = true
        return field
    }

    private func updateFilterChoices() {
        let modules = state.studiumModules
        if let id = selectedModuleID, !modules.contains(where: { $0.id == id }) { selectedModuleID = nil }
        moduleChoice.show(
            modules.map { ChoiceEntry(id: $0.id, title: $0.name, color: nil) }, selectedID: selectedModuleID
        )

        // Scoped by the selected module if there is one
        let scopedSeries = allSeries.filter { selectedModuleID == nil || $0.correspondent == selectedModuleID }
        if let id = selectedSeriesID, !scopedSeries.contains(where: { $0.id == id }) { selectedSeriesID = nil }
        let seriesEntries = scopedSeries.map { series -> ChoiceEntry in
            let short = StudiumLogic.seriesDisplayShortName(shortName: series.shortName, code: series.code, name: series.name)
            let module = series.correspondentName ?? state.correspondentName(for: series.correspondent) ?? ""
            return ChoiceEntry(
                id: series.id, title: module.isEmpty ? "\(short) – \(series.name)" : "\(module) · \(short)", color: nil
            )
        }
        seriesChoice.show(seriesEntries, selectedID: selectedSeriesID)
        updateStatusChoice()
    }

    private func updateStatusChoice() {
        statusChoice.show(
            StudiumEventStatus.allCases.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.germanLabel, color: nil) },
            selectedID: selectedStatusFilter.flatMap { StudiumEventStatus.allCases.firstIndex(of: $0) }
        )
    }

    // MARK: - Filtering & Summaries

    private func applyFiltersAndReload() {
        var filterState = StudiumEventFilterState(
            correspondent: selectedModuleID,
            series: selectedSeriesID,
            statuses: [],
            attendance: .all,
            from: "",
            to: "",
            onlyPast: false,
            showUnmapped: selectedModuleID == nil && selectedSeriesID == nil,
            sort: sortOrder
        )

        var requireIndexPending = false
        if let pill = activeQuickPill {
            switch pill {
            case .all:
                break
            case .gaps:
                filterState.statuses = [.gap]
            case .upcoming:
                filterState.statuses = [.upcoming]
            case .attendanceOpen:
                filterState.statuses = [.documented, .gap, .done, .optional, .pending]
                filterState.attendance = .open
            case .indexPending:
                requireIndexPending = true
            }
        }

        if let explicitStatus = selectedStatusFilter {
            filterState.statuses = [explicitStatus]
            if explicitStatus == .neutral {
                filterState.showUnmapped = true
            }
        }

        var result = StudiumLogic.filterEvents(allEvents, state: filterState)
        if requireIndexPending {
            result = result.filter { $0.indexPending || $0.status == .pending }
        }
        let formerEvents = filteredEvents
        filteredEvents = result

        // Update quick pill styles
        for (pill, btn) in quickPillButtons {
            btn.style = (activeQuickPill == pill) ? .accentSoft : .neutral
        }

        let isFiltered = (activeQuickPill != .all) || selectedModuleID != nil || selectedSeriesID != nil || selectedStatusFilter != nil
        resetFiltersButton.setIsHidden(!isFiltered)

        subtitleLabel.setText("\(Self.subtitle) · \(filteredEvents.count) von \(allEvents.count)")
        emptyLabel.setIsHidden(!filteredEvents.isEmpty)

        // Summaries based on module/series scope (so quota reflects the series, not just gaps)
        let summaryScope = allEvents.filter { ev in
            if let modId = selectedModuleID, ev.series?.correspondent != modId { return false }
            if let serId = selectedSeriesID, ev.series?.id != serId { return false }
            return true
        }
        rebuildSummaries(StudiumLogic.summarizeSeries(summaryScope))

        tableView.showRows(filteredEvents, replacing: formerEvents) { cell, row in
            let event = filteredEvents[row]
            (cell as? StudiumEventRowCellView)?.configure(event: event, isSelected: event.id == selectedEventID)
        }
        if let index = filteredEvents.firstIndex(where: { $0.id == selectedEventID }) {
            if tableView.selectedRow != index {
                tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
        } else if tableView.selectedRow >= 0 {
            tableView.deselectAll(nil)
        }
    }

    private func rebuildSummaries(_ summaries: [StudiumSeriesSummary]) {
        guard summaries != shownSummaries else { return }
        shownSummaries = summaries
        for view in summaryStack.arrangedSubviews {
            summaryStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        summaryScroll.setIsHidden(summaries.isEmpty)
        guard !summaries.isEmpty else { return }

        for summary in summaries {
            let card = EventsSeriesSummaryCardView(summary: summary) { [weak self] seriesId in
                self?.selectedSeriesID = (self?.selectedSeriesID == seriesId) ? nil : seriesId
                self?.updateFilterChoices()
                self?.applyFiltersAndReload()
            }
            summaryStack.addArrangedSubview(card)
        }
    }

    // MARK: - Actions

    @objc private func studiumDidChange() {
        updateBanner()
    }

    private func pickQuickFilter(_ pill: QuickPill) {
        activeQuickPill = pill
        if pill != .all {
            selectedStatusFilter = nil
            updateStatusChoice()
        }
        applyFiltersAndReload()
    }

    private func pickStatus(_ status: StudiumEventStatus?) {
        selectedStatusFilter = status
        if status != nil {
            activeQuickPill = nil
        } else if activeQuickPill == nil {
            activeQuickPill = .all
        }
        applyFiltersAndReload()
    }

    @objc private func resetFiltersClicked() {
        activeQuickPill = .all
        selectedModuleID = nil
        selectedSeriesID = nil
        selectedStatusFilter = nil
        updateFilterChoices()
        applyFiltersAndReload()
    }

    @objc private func toggleSortClicked() {
        sortOrder = (sortOrder == .desc) ? .asc : .desc
        sortButton.setTitle((sortOrder == .desc) ? "Neueste zuerst" : "Älteste zuerst")
        sortButton.image = VectorIcons.icon(sortOrder == .desc ? .arrowDown : .arrowUp, size: 14, template: true)
        applyFiltersAndReload()
    }

    @objc private func refreshClicked() {
        refresh()
    }

    @objc private func settingsClicked() {
        onOpenSettings()
    }

    private func updateBanner() {
        serverBanner.update(apiState: state.studiumApiState) { [weak self] in
            self?.state.reloadStudiumApiState { self?.refresh() }
        }
    }

    private func selectEvent(_ event: StudiumEvent?) {
        selectedEventID = event?.id
        if let event = event {
            eventPanel.setIsHidden(false)
            tableTrailingToEdge?.isActive = false
            tableTrailingToPanel?.isActive = true
            eventPanel.showEvent(event)
        } else {
            eventPanel.setIsHidden(true)
            tableTrailingToPanel?.isActive = false
            tableTrailingToEdge?.isActive = true
            eventPanel.showEvent(nil)
            tableView.deselectAll(nil)
        }
        refreshRowSelectionVisuals()
    }

    private func handleEventUpdated(_ updated: StudiumEvent) {
        if let idx = allEvents.firstIndex(where: { $0.id == updated.id }) {
            allEvents[idx] = updated
        }
        applyFiltersAndReload()
        if selectedEventID == updated.id {
            eventPanel.showEvent(updated)
        }
    }

    private func refreshRowSelectionVisuals() {
        for idx in 0..<filteredEvents.count {
            if let cell = tableView.view(atColumn: 0, row: idx, makeIfNecessary: false) as? StudiumEventRowCellView {
                cell.setRowSelected(filteredEvents[idx].id == selectedEventID)
            }
        }
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredEvents.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        60
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? StudiumEventRowCellView)
            ?? StudiumEventRowCellView()
        cell.identifier = Self.rowCellID
        let ev = filteredEvents[row]
        cell.configure(event: ev, isSelected: ev.id == selectedEventID)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < filteredEvents.count else { return }
        selectEvent(filteredEvents[row])
    }
}

// MARK: - Private Subviews

private final class EventsSeriesSummaryCardView: RingView {
    private let summary: StudiumSeriesSummary
    private let onSelect: (Int) -> Void

    private let dot = StudiumColorDotView(diameter: 8)
    private let titleLabel = NSTextField(labelWithString: "")
    private let quotaLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private let barTrack = NSView()
    private let barFill = NSView()
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(summary: StudiumSeriesSummary, onSelect: @escaping (Int) -> Void) {
        self.summary = summary
        self.onSelect = onSelect
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        let hex = StudiumLogic.seriesColor(summary.series)
        dot.dotColor = RedesignTheme.studiumColor(hex: hex, fallbackID: summary.series.correspondent)
        addSubview(dot)

        titleLabel.stringValue = summary.label
        titleLabel.font = RedesignTheme.fontMetaMedium
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        quotaLabel.stringValue = StudiumLogic.formatQuota(summary.quota)
        quotaLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        quotaLabel.textColor = RedesignTheme.textPrimary
        quotaLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(quotaLabel)

        var parts = ["\(summary.attended) anw.", "\(summary.documented) dok."]
        if summary.gaps > 0 {
            parts.append("\(summary.gaps) \(summary.gaps == 1 ? "Lücke" : "Lücken")")
        }
        statsLabel.stringValue = parts.joined(separator: " · ")
        statsLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        statsLabel.textColor = summary.gaps > 0 ? RedesignTheme.warningText : RedesignTheme.textSecondary
        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statsLabel)

        barTrack.wantsLayer = true
        barTrack.layer?.cornerRadius = 2.5
        barTrack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(barTrack)

        barFill.wantsLayer = true
        barFill.layer?.cornerRadius = 2.5
        barFill.translatesAutoresizingMaskIntoConstraints = false
        barTrack.addSubview(barFill)

        let fraction = CGFloat(min(1.0, max(0.0, summary.quota ?? 0.0)))

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 215),
            heightAnchor.constraint(equalToConstant: 64),

            dot.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),

            titleLabel.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: quotaLabel.leadingAnchor, constant: -6),

            quotaLabel.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            quotaLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            barTrack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            barTrack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            barTrack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            barTrack.heightAnchor.constraint(equalToConstant: 5),

            barFill.topAnchor.constraint(equalTo: barTrack.topAnchor),
            barFill.leadingAnchor.constraint(equalTo: barTrack.leadingAnchor),
            barFill.bottomAnchor.constraint(equalTo: barTrack.bottomAnchor),
            barFill.widthAnchor.constraint(equalTo: barTrack.widthAnchor, multiplier: max(0.001, fraction)),

            statsLabel.topAnchor.constraint(equalTo: barTrack.bottomAnchor, constant: 6),
            statsLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            statsLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
        ])

        toolTip = "Anwesenheitsquote \(summary.label): \(StudiumLogic.formatQuota(summary.quota)) (\(summary.attended) anwesend, \(summary.absent) abwesend, \(summary.open) offen)"
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyAppearance() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyAppearance() }
    override func mouseDown(with event: NSEvent) { onSelect(summary.seriesId) }
    override func clickedWithKeyboard() { onSelect(summary.seriesId) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyAppearance() }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface,
            for: appearance
        )
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        barTrack.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        let fillCol = summary.quota == nil ? NSColor.clear : dot.dotColor
        barFill.layer?.backgroundColor = RedesignTheme.resolveCGColor(fillCol, for: appearance)
    }
}

private final class StudiumEventRowCellView: NSTableCellView {
    private let card = NSView()
    private let colorBar = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let statusChip = StudiumChipView()
    private let attendanceChip = StudiumChipView()
    private let docCountChip = StudiumChipView()
    private var barColor: NSColor = RedesignTheme.accent
    private var isSelectedRow: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(event: StudiumEvent, isSelected: Bool) {
        isSelectedRow = isSelected
        let colorHex = StudiumLogic.seriesColor(event.series)
        barColor = RedesignTheme.studiumColor(hex: colorHex, fallbackID: event.series?.correspondent ?? event.id)

        let title = StudiumLogic.eventTitle(event)
        titleLabel.setText(title)

        var subParts: [String] = []
        if let mod = event.series?.correspondentName, !mod.isEmpty {
            subParts.append(mod)
        }
        if event.label != nil && !event.summary.isEmpty && event.summary != title {
            subParts.append(event.summary)
        }
        subtitleLabel.setText(subParts.isEmpty ? StudiumConstants.oneOffGroupTitle : subParts.joined(separator: " · "))

        let dateStr = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(event))
        let timeStr = StudiumLogic.formatTimeRange(event)
        dateLabel.setText("\(dateStr), \(timeStr)")

        let statusTone: StudiumChipView.Tone
        switch event.status {
        case .documented: statusTone = .success
        case .gap, .pending: statusTone = .warning
        case .cancelled: statusTone = .danger
        case .done, .optional: statusTone = .accent
        default: statusTone = .neutral
        }
        statusChip.configure(text: event.status.germanLabel, tone: statusTone)

        if event.allDay {
            attendanceChip.setIsHidden(true)
        } else if let eff = event.effectiveAttendance {
            attendanceChip.setIsHidden(false)
            let attTone: StudiumChipView.Tone
            switch eff {
            case .present, .madeUp: attTone = .success
            case .absent: attTone = .danger
            case .excused: attTone = .neutral
            }
            let srcHint = event.attendanceSource?.germanLabel ?? "Automatisch"
            attendanceChip.configure(text: eff.germanLabel, tone: attTone, tooltip: "Anwesenheit: \(eff.germanLabel) (\(srcHint))")
        } else {
            attendanceChip.setIsHidden(false)
            attendanceChip.configure(text: "Offen", tone: .neutral, tooltip: "Anwesenheit noch offen")
        }

        let count = event.documents.count
        docCountChip.configure(
            text: count == 1 ? "1 Dok." : "\(count) Dok.",
            tone: count > 0 ? .accent : .neutral,
            icon: .document
        )

        card.alphaValue = event.cancelled ? 0.62 : 1.0
        applyAppearance()
    }

    func setRowSelected(_ selected: Bool) {
        guard selected != isSelectedRow else { return }
        isSelectedRow = selected
        applyAppearance()
    }

    private func setup() {
        wantsLayer = true

        card.wantsLayer = true
        card.layer?.cornerRadius = RedesignTheme.radiusSM
        card.layer?.borderWidth = 1
        card.layer?.masksToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        colorBar.wantsLayer = true
        colorBar.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(colorBar)

        titleLabel.font = RedesignTheme.fontRowTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(titleLabel)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(subtitleLabel)

        dateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        dateLabel.textColor = RedesignTheme.textSecondary
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(dateLabel)

        let chipsStack = NSStackView(views: [statusChip, attendanceChip, docCountChip])
        chipsStack.orientation = .horizontal
        chipsStack.alignment = .centerY
        chipsStack.spacing = 5
        chipsStack.detachesHiddenViews = true
        chipsStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(chipsStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),

            colorBar.topAnchor.constraint(equalTo: card.topAnchor),
            colorBar.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            colorBar.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            colorBar.widthAnchor.constraint(equalToConstant: 4),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            titleLabel.leadingAnchor.constraint(equalTo: colorBar.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: dateLabel.leadingAnchor, constant: -10),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chipsStack.leadingAnchor, constant: -10),

            dateLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            dateLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            chipsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            chipsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
        ])

        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        colorBar.layer?.backgroundColor = RedesignTheme.resolveCGColor(barColor, for: appearance)
        if isSelectedRow {
            card.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            card.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            card.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
            card.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        }
    }
}
