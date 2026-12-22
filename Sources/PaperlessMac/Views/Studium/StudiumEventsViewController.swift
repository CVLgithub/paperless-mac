import AppKit
import PaperlessCore

/// Filterable list of Studium events with quick-filter pills, Module/Series/Status
/// dropdowns, compact attendance-quota summary cards, `NSTableView`, and right-hand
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
    private let titleLabel = NSTextField(labelWithString: "Studium · Termine")
    private let countLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let sortButton = StudiumActionPillButton(title: "Neueste zuerst", style: .neutral, icon: .arrowDown)
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)
    private let settingsButton = PillIconButton(icon: .settings, title: "Einstellungen")

    private let filterCard = StudiumCardView(
        background: RedesignTheme.bgSurface,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusMD
    )
    private var quickPillButtons: [QuickPill: StudiumActionPillButton] = [:]
    private let modulePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let seriesPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let statusPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let resetFiltersButton = StudiumActionPillButton(title: "Zurücksetzen", style: .neutral)

    private let summaryScroll = OverlayScrollView()
    private let summaryStack = NSStackView()

    private let splitContainer = NSView()
    private let tableCard = StudiumCardView(
        background: RedesignTheme.bgSurface,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusLG
    )
    private let scrollView = OverlayScrollView()
    private let tableView = NSTableView()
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

    private lazy var moduleMenu = PopUpMenuFiller(modulePopup, placeholder: "Alle Module")
    private lazy var seriesMenu = PopUpMenuFiller(seriesPopup, placeholder: "Alle Serien")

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
        let gen = loadGeneration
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
            self.spinner.stopAnimation(nil)
            if let err = errorMsg {
                self.state.showToast(err, isError: true)
            }
            if let events = loadedEvents { self.allEvents = events }
            if let series = loadedSeries { self.allSeries = series }
            self.populateFilterPopups()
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
        populateFilterPopups()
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

        // Header
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        titleLabel.font = RedesignTheme.fontPageTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        countLabel.font = RedesignTheme.fontMeta
        countLabel.textColor = RedesignTheme.textSecondary
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(countLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        sortButton.pillHeight = 30
        sortButton.target = self
        sortButton.action = #selector(toggleSortClicked)

        refreshButton.toolTip = "Aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)

        settingsButton.toolTip = "Studium-Einstellungen öffnen"
        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)

        let rightControls = NSStackView(views: [spinner, sortButton, refreshButton, settingsButton])
        rightControls.orientation = .horizontal
        rightControls.alignment = .centerY
        rightControls.spacing = 6
        rightControls.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rightControls)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),

            countLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            countLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            countLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            rightControls.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            rightControls.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            refreshButton.widthAnchor.constraint(equalToConstant: 30),
            refreshButton.heightAnchor.constraint(equalToConstant: 30),
            settingsButton.heightAnchor.constraint(equalToConstant: 30)
        ])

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

        tableCard.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.addSubview(tableCard)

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
            let btn = StudiumActionPillButton(title: pill.title, style: pill == .all ? .activePill : .neutral)
            btn.tag = pill.rawValue
            btn.pillHeight = 26
            btn.target = self
            btn.action = #selector(quickPillClicked(_:))
            quickPillButtons[pill] = btn
            pillsRow.addArrangedSubview(btn)
        }

        let dropdownsRow = NSStackView()
        dropdownsRow.orientation = .horizontal
        dropdownsRow.alignment = .centerY
        dropdownsRow.spacing = 10

        modulePopup.controlSize = .small
        modulePopup.font = RedesignTheme.fontMeta
        modulePopup.target = self
        modulePopup.action = #selector(moduleFilterChanged)
        modulePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        seriesPopup.controlSize = .small
        seriesPopup.font = RedesignTheme.fontMeta
        seriesPopup.target = self
        seriesPopup.action = #selector(seriesFilterChanged)
        seriesPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true

        statusPopup.controlSize = .small
        statusPopup.font = RedesignTheme.fontMeta
        statusPopup.target = self
        statusPopup.action = #selector(statusFilterChanged)
        statusPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 145).isActive = true

        resetFiltersButton.pillHeight = 24
        resetFiltersButton.isHidden = true
        resetFiltersButton.target = self
        resetFiltersButton.action = #selector(resetFiltersClicked)

        dropdownsRow.addArrangedSubview(makeLabeledPopup("Modul:", modulePopup))
        dropdownsRow.addArrangedSubview(makeLabeledPopup("Serie:", seriesPopup))
        dropdownsRow.addArrangedSubview(makeLabeledPopup("Status:", statusPopup))
        dropdownsRow.addArrangedSubview(resetFiltersButton)

        let vStack = NSStackView(views: [pillsRow, dropdownsRow])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 8
        vStack.translatesAutoresizingMaskIntoConstraints = false
        filterCard.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: filterCard.topAnchor, constant: 10),
            vStack.leadingAnchor.constraint(equalTo: filterCard.leadingAnchor, constant: 12),
            vStack.trailingAnchor.constraint(lessThanOrEqualTo: filterCard.trailingAnchor, constant: -12),
            vStack.bottomAnchor.constraint(equalTo: filterCard.bottomAnchor, constant: -10)
        ])

        let allStatusItem = PopUpMenuFiller.item(title: "Alle Status", tag: -1)
        statusPopup.menu?.addItem(allStatusItem)
        for status in StudiumEventStatus.allCases {
            let item = PopUpMenuFiller.item(title: status.germanLabel, tag: 0)
            item.representedObject = status.rawValue
            statusPopup.menu?.addItem(item)
        }
        moduleMenu.onMissedUpdate = { [weak self] in self?.populateFilterPopups() }
        seriesMenu.onMissedUpdate = { [weak self] in self?.populateFilterPopups() }
        populateFilterPopups()
    }

    private func makeLabeledPopup(_ caption: String, _ popup: NSPopUpButton) -> NSStackView {
        let lbl = NSTextField(labelWithString: caption)
        lbl.font = RedesignTheme.fontMetaMedium
        lbl.textColor = RedesignTheme.textSecondary
        let row = NSStackView(views: [lbl, popup])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        return row
    }

    private func populateFilterPopups() {
        let modules = state.studiumModules
        if let id = selectedModuleID, !modules.contains(where: { $0.id == id }) { selectedModuleID = nil }
        moduleMenu.show(modules.map { .init(id: $0.id, title: $0.name) }, selectedID: selectedModuleID)

        // Scoped by the selected module if there is one
        let scopedSeries = allSeries.filter { selectedModuleID == nil || $0.correspondent == selectedModuleID }
        if let id = selectedSeriesID, !scopedSeries.contains(where: { $0.id == id }) { selectedSeriesID = nil }
        let seriesEntries: [PopUpMenuFiller.Entry] = scopedSeries.map { series in
            let short = StudiumLogic.seriesDisplayShortName(shortName: series.shortName, code: series.code, name: series.name)
            let module = series.correspondentName ?? state.correspondentName(for: series.correspondent) ?? ""
            let title = module.isEmpty ? "\(short) – \(series.name)" : "\(module) · \(short)"
            return .init(id: series.id, title: title)
        }
        seriesMenu.show(seriesEntries, selectedID: selectedSeriesID)

        let statusIndex = selectedStatusFilter.flatMap { status in
            statusPopup.itemArray.firstIndex { ($0.representedObject as? String) == status.rawValue }
        } ?? 0
        if statusPopup.indexOfSelectedItem != statusIndex { statusPopup.selectItem(at: statusIndex) }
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
            btn.pillStyle = (activeQuickPill == pill) ? .activePill : .neutral
        }

        let isFiltered = (activeQuickPill != .all) || selectedModuleID != nil || selectedSeriesID != nil || selectedStatusFilter != nil
        resetFiltersButton.setIsHidden(!isFiltered)

        countLabel.setText("\(filteredEvents.count) von \(allEvents.count) Terminen")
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
                self?.populateFilterPopups()
                self?.applyFiltersAndReload()
            }
            summaryStack.addArrangedSubview(card)
        }
    }

    // MARK: - Actions

    @objc private func studiumDidChange() {
        updateBanner()
    }

    @objc private func quickPillClicked(_ sender: NSButton) {
        guard let pill = QuickPill(rawValue: sender.tag) else { return }
        activeQuickPill = pill
        if pill != .all {
            selectedStatusFilter = nil
            statusPopup.selectItem(at: 0)
        }
        applyFiltersAndReload()
    }

    @objc private func moduleFilterChanged() {
        let tag = modulePopup.selectedTag()
        selectedModuleID = (tag == -1) ? nil : tag
        selectedSeriesID = nil
        populateFilterPopups()
        applyFiltersAndReload()
    }

    @objc private func seriesFilterChanged() {
        let tag = seriesPopup.selectedTag()
        selectedSeriesID = (tag == -1) ? nil : tag
        applyFiltersAndReload()
    }

    @objc private func statusFilterChanged() {
        if let raw = statusPopup.selectedItem?.representedObject as? String,
           let status = StudiumEventStatus(rawValue: raw) {
            selectedStatusFilter = status
            activeQuickPill = nil
        } else {
            selectedStatusFilter = nil
            if activeQuickPill == nil {
                activeQuickPill = .all
            }
        }
        applyFiltersAndReload()
    }

    @objc private func resetFiltersClicked() {
        activeQuickPill = .all
        selectedModuleID = nil
        selectedSeriesID = nil
        selectedStatusFilter = nil
        populateFilterPopups()
        applyFiltersAndReload()
    }

    @objc private func toggleSortClicked() {
        sortOrder = (sortOrder == .desc) ? .asc : .desc
        sortButton.title = (sortOrder == .desc) ? "Neueste zuerst" : "Älteste zuerst"
        sortButton.image = VectorIcons.icon(sortOrder == .desc ? .arrowDown : .arrowUp, size: 12, template: true)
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
            guard let self = self else { return }
            self.state.studiumClient.loadApiState(force: true) { _ in
                DispatchQueue.main.async {
                    self.refresh()
                }
            }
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

private final class EventsSeriesSummaryCardView: NSView {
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
        statsLabel.textColor = summary.gaps > 0 ? RedesignTheme.warning : RedesignTheme.textSecondary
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
