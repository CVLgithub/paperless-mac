import AppKit
import PaperlessCore

/// Studium Calendar view supporting Week (7-day time grid + all-day + unassigned docs)
/// and Month (7×5/6 grid with compact event chips) modes, paired with a collapsible
/// right-hand `StudiumEventPanelView`.
final class StudiumCalendarViewController: NSViewController {
    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void
    private let onOpenSettings: () -> Void

    private var calendarView: StudiumCalendarView = .week
    private var anchorDate: Date = Date()
    private var events: [StudiumEvent] = []
    private var unassignedDocuments: [StudiumUnassignedDocument] = []
    private var selectedEventID: Int?
    private var isLoading: Bool = false
    private var errorMessage: String?
    private var loadGeneration: Int = 0

    /// Everything the grid is drawn from, apart from the selection.
    private struct GridContent: Equatable {
        let view: StudiumCalendarView
        let start: String
        let end: String
        let today: String
        let events: [StudiumEvent]
        let documents: [StudiumUnassignedDocument]
    }
    private var shownGrid: GridContent?
    private var gridScrollView: NSScrollView?
    /// Several views can stand for one event, for example over more than one day.
    private var eventViews: [Int: [CalendarEventView]] = [:]

    // Layout & Header UI
    private let rootStack = NSStackView()
    private let serverBanner = StudiumServerBannerView()
    private let pageTitleLabel = NSTextField(labelWithString: "Studium · Kalender")
    private let rangeMainLabel = NSTextField(labelWithString: "")
    private let rangeSubLabel = NSTextField(labelWithString: "")
    private let viewModeControl = NSSegmentedControl(labels: ["Woche", "Monat"], trackingMode: .selectOne, target: nil, action: nil)
    private let prevButton = PillIconButton(icon: .chevronLeft, title: nil)
    private let todayButton = StudiumActionPillButton(title: "Heute", style: .neutral)
    private let nextButton = PillIconButton(icon: .chevronRight, title: nil)
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)
    private let settingsButton = PillIconButton(icon: .settings, title: "Einstellungen")
    private let spinner = NSProgressIndicator()

    private let errorBanner = StudiumCardView(
        background: RedesignTheme.dangerSoft,
        border: RedesignTheme.dangerBorder,
        cornerRadius: RedesignTheme.radiusSM
    )
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    // Main split (calendar left + detail panel right)
    private let splitContainer = NSView()
    private let calendarCard = StudiumCardView(
        background: RedesignTheme.bgSurface,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusLG
    )
    private let calendarBodyHost = NSView()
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

    private var calendarTrailingToPanel: NSLayoutConstraint?
    private var calendarTrailingToEdge: NSLayoutConstraint?
    private var panelWidthConstraint: NSLayoutConstraint?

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
        updateHeading()
        updateBanner()
    }

    func refresh() {
        updateBanner()
        updateHeading()

        let range = StudiumLogic.visibleRange(view: calendarView, date: anchorDate)
        let startKey = StudiumLogic.toDateKey(range.start)
        let endKey = StudiumLogic.toDateKey(range.end)

        loadGeneration += 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        spinner.startAnimation(nil)

        state.fetchStudiumCalendar(start: startKey, end: endKey) { [weak self] result in
            guard let self = self, gen == self.loadGeneration else { return }
            self.isLoading = false
            self.spinner.stopAnimation(nil)

            switch result {
            case .success(let response):
                self.events = response.events
                self.unassignedDocuments = response.unassignedDocuments
                self.errorMessage = nil
                self.errorBanner.setIsHidden(true)

                if let selectedId = self.selectedEventID {
                    if let updated = self.events.first(where: { $0.id == selectedId }) {
                        self.eventPanel.showEvent(updated, unassignedCandidates: self.unassignedDocuments)
                    } else {
                        self.selectEvent(nil)
                    }
                }
                self.showCalendarGrid()

            case .failure(let err):
                self.errorMessage = err.userMessage
                self.errorLabel.setText(err.userMessage)
                self.errorBanner.setIsHidden(false)
                self.showCalendarGrid()
            }
        }
    }

    /// A failed request keeps what is shown, so data of the former account has to go right away,
    /// even while the page is hidden. Answers that are still on their way no longer count.
    @objc private func sessionDidChange() {
        loadGeneration += 1
        spinner.stopAnimation(nil)
        isLoading = false
        events = []
        unassignedDocuments = []
        errorMessage = nil
        errorBanner.setIsHidden(true)
        selectEvent(nil)
        showCalendarGrid()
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

        // Banner
        serverBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(serverBanner)
        serverBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // Header Row
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        pageTitleLabel.font = RedesignTheme.fontPageTitle
        pageTitleLabel.textColor = RedesignTheme.textPrimary
        pageTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(pageTitleLabel)

        rangeMainLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        rangeMainLabel.textColor = RedesignTheme.textPrimary
        rangeMainLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rangeMainLabel)

        rangeSubLabel.font = RedesignTheme.fontMeta
        rangeSubLabel.textColor = RedesignTheme.textSecondary
        rangeSubLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rangeSubLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(spinner)

        viewModeControl.selectedSegment = 0
        viewModeControl.target = self
        viewModeControl.action = #selector(viewModeChanged)

        prevButton.toolTip = "Zurück"
        prevButton.target = self
        prevButton.action = #selector(prevClicked)

        todayButton.pillHeight = 30
        todayButton.horizontalPadding = 12
        todayButton.target = self
        todayButton.action = #selector(todayClicked)

        nextButton.toolTip = "Weiter"
        nextButton.target = self
        nextButton.action = #selector(nextClicked)

        refreshButton.toolTip = "Aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)

        settingsButton.toolTip = "Studium-Einstellungen öffnen"
        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)

        let controlsStack = NSStackView(views: [
            spinner,
            viewModeControl,
            prevButton,
            todayButton,
            nextButton,
            refreshButton,
            settingsButton
        ])
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = 6
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(controlsStack)

        NSLayoutConstraint.activate([
            pageTitleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            pageTitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),

            rangeMainLabel.topAnchor.constraint(equalTo: pageTitleLabel.bottomAnchor, constant: 2),
            rangeMainLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            rangeMainLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            rangeSubLabel.centerYAnchor.constraint(equalTo: rangeMainLabel.centerYAnchor),
            rangeSubLabel.leadingAnchor.constraint(equalTo: rangeMainLabel.trailingAnchor, constant: 8),
            rangeSubLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -12),

            controlsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            controlsStack.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            prevButton.widthAnchor.constraint(equalToConstant: 30),
            prevButton.heightAnchor.constraint(equalToConstant: 30),
            nextButton.widthAnchor.constraint(equalToConstant: 30),
            nextButton.heightAnchor.constraint(equalToConstant: 30),
            refreshButton.widthAnchor.constraint(equalToConstant: 30),
            refreshButton.heightAnchor.constraint(equalToConstant: 30),
            settingsButton.heightAnchor.constraint(equalToConstant: 30)
        ])

        // Error banner
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(errorBanner)
        errorBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        errorLabel.font = RedesignTheme.fontMeta
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBanner.addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 8),
            errorLabel.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 12),
            errorLabel.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -12),
            errorLabel.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -8)
        ])

        // Split container
        splitContainer.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        splitContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        rootStack.addArrangedSubview(splitContainer)
        splitContainer.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        calendarCard.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.addSubview(calendarCard)

        calendarBodyHost.translatesAutoresizingMaskIntoConstraints = false
        calendarCard.addSubview(calendarBodyHost)

        eventPanel.isHidden = true
        eventPanel.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.addSubview(eventPanel)

        let toPanel = calendarCard.trailingAnchor.constraint(equalTo: eventPanel.leadingAnchor, constant: -12)
        let toEdge = calendarCard.trailingAnchor.constraint(equalTo: splitContainer.trailingAnchor)
        let panelW = eventPanel.widthAnchor.constraint(equalToConstant: 320)
        calendarTrailingToPanel = toPanel
        calendarTrailingToEdge = toEdge
        panelWidthConstraint = panelW

        NSLayoutConstraint.activate([
            calendarCard.topAnchor.constraint(equalTo: splitContainer.topAnchor),
            calendarCard.leadingAnchor.constraint(equalTo: splitContainer.leadingAnchor),
            calendarCard.bottomAnchor.constraint(equalTo: splitContainer.bottomAnchor),

            calendarBodyHost.topAnchor.constraint(equalTo: calendarCard.topAnchor),
            calendarBodyHost.leadingAnchor.constraint(equalTo: calendarCard.leadingAnchor),
            calendarBodyHost.trailingAnchor.constraint(equalTo: calendarCard.trailingAnchor),
            calendarBodyHost.bottomAnchor.constraint(equalTo: calendarCard.bottomAnchor),

            eventPanel.topAnchor.constraint(equalTo: splitContainer.topAnchor),
            eventPanel.trailingAnchor.constraint(equalTo: splitContainer.trailingAnchor),
            eventPanel.bottomAnchor.constraint(equalTo: splitContainer.bottomAnchor),
            panelW,
            toEdge
        ])
    }

    // MARK: - Actions

    @objc private func studiumDidChange() {
        updateBanner()
    }

    @objc private func viewModeChanged() {
        calendarView = (viewModeControl.selectedSegment == 1) ? .month : .week
        refresh()
    }

    @objc private func prevClicked() {
        anchorDate = StudiumLogic.shiftDate(view: calendarView, date: anchorDate, direction: -1)
        refresh()
    }

    @objc private func nextClicked() {
        anchorDate = StudiumLogic.shiftDate(view: calendarView, date: anchorDate, direction: 1)
        refresh()
    }

    @objc private func todayClicked() {
        anchorDate = Date()
        refresh()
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

    private func updateHeading() {
        let heading = StudiumLogic.calendarHeading(view: calendarView, date: anchorDate)
        rangeMainLabel.setText(heading.main)
        var subParts: [String] = []
        if !heading.week.isEmpty { subParts.append(heading.week) }
        if !heading.days.isEmpty { subParts.append(heading.days) }
        if !heading.relative.isEmpty { subParts.append(heading.relative) }
        rangeSubLabel.setText(subParts.joined(separator: " · "))
    }

    private func selectEvent(_ event: StudiumEvent?) {
        let formerID = selectedEventID
        selectedEventID = event?.id
        if let event = event {
            eventPanel.setIsHidden(false)
            calendarTrailingToEdge?.isActive = false
            calendarTrailingToPanel?.isActive = true
            eventPanel.showEvent(event, unassignedCandidates: unassignedDocuments)
        } else {
            eventPanel.setIsHidden(true)
            calendarTrailingToPanel?.isActive = false
            calendarTrailingToEdge?.isActive = true
            eventPanel.showEvent(nil)
        }
        guard formerID != selectedEventID else { return }
        for id in [formerID, selectedEventID].compactMap({ $0 }) {
            eventViews[id]?.forEach { $0.isSelected = id == selectedEventID }
        }
    }

    private func handleEventUpdated(_ updated: StudiumEvent) {
        if let idx = events.firstIndex(where: { $0.id == updated.id }) {
            events[idx] = updated
        }
        if selectedEventID == updated.id {
            eventPanel.showEvent(updated, unassignedCandidates: unassignedDocuments)
        }
        showCalendarGrid()
    }

    // MARK: - Grid Rendering

    /// Builds the grid only if it would look different.
    private func showCalendarGrid() {
        let range = StudiumLogic.visibleRange(view: calendarView, date: anchorDate)
        let content = GridContent(
            view: calendarView,
            start: StudiumLogic.toDateKey(range.start),
            end: StudiumLogic.toDateKey(range.end),
            today: StudiumLogic.toDateKey(Date()),
            events: events,
            documents: unassignedDocuments
        )
        guard content != shownGrid else { return }
        let formerPosition = shownGrid?.view == content.view
            ? gridScrollView?.contentView.bounds.origin.y ?? 0
            : 0
        shownGrid = content
        rebuildCalendarGrid()

        guard formerPosition > 0, let scrollView = gridScrollView else { return }
        calendarBodyHost.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: formerPosition))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func rebuildCalendarGrid() {
        for sub in calendarBodyHost.subviews {
            sub.removeFromSuperview()
        }
        eventViews = [:]
        gridScrollView = nil

        let gridView: NSView
        switch calendarView {
        case .week:
            gridView = buildWeekView()
        case .month:
            gridView = buildMonthView()
        }

        gridView.translatesAutoresizingMaskIntoConstraints = false
        calendarBodyHost.addSubview(gridView)
        NSLayoutConstraint.activate([
            gridView.topAnchor.constraint(equalTo: calendarBodyHost.topAnchor),
            gridView.leadingAnchor.constraint(equalTo: calendarBodyHost.leadingAnchor),
            gridView.trailingAnchor.constraint(equalTo: calendarBodyHost.trailingAnchor),
            gridView.bottomAnchor.constraint(equalTo: calendarBodyHost.bottomAnchor)
        ])
    }

    private func register(_ views: [(id: Int, view: CalendarEventView)]) {
        for entry in views {
            eventViews[entry.id, default: []].append(entry.view)
        }
    }

    private func buildWeekView() -> NSView {
        let days = StudiumLogic.weekDays(anchorDate)
        let todayKey = StudiumLogic.toDateKey(Date())
        let eventsByDay = StudiumLogic.groupEventsByDay(events)
        let docsByDay = StudiumLogic.groupDocumentsByDay(unassignedDocuments)

        let weekContainer = NSView()
        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 0
        vStack.detachesHiddenViews = true
        vStack.translatesAutoresizingMaskIntoConstraints = false
        weekContainer.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: weekContainer.topAnchor),
            vStack.leadingAnchor.constraint(equalTo: weekContainer.leadingAnchor),
            vStack.trailingAnchor.constraint(equalTo: weekContainer.trailingAnchor),
            vStack.bottomAnchor.constraint(equalTo: weekContainer.bottomAnchor)
        ])

        let gutterWidth: CGFloat = 48

        // 1. Day header row
        let dayHeaderRow = CalendarGridRowView(gutterWidth: gutterWidth, showBottomBorder: true)
        dayHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(dayHeaderRow)
        dayHeaderRow.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true
        dayHeaderRow.heightAnchor.constraint(equalToConstant: 42).isActive = true

        let cal = Calendar.current
        for (idx, day) in days.enumerated() {
            let key = StudiumLogic.toDateKey(day)
            let isToday = (key == todayKey)
            let dayNum = cal.component(.day, from: day)
            let monthIdx = cal.component(.month, from: day) - 1
            let suffix = dayNum == 1 ? " \(StudiumLogic.shortMonth(monthIdx))" : ""

            let cell = CalendarWeekDayHeaderCell(
                weekday: StudiumLogic.weekdaysShort[idx],
                dayText: "\(dayNum).\(suffix)",
                isToday: isToday
            )
            dayHeaderRow.addColumnView(cell)
        }

        // 2. All-day row (if any)
        let allDayPerDay: [[StudiumEvent]] = days.map { day in
            let key = StudiumLogic.toDateKey(day)
            return (eventsByDay[key] ?? []).filter { $0.allDay }
        }
        let hasAllDay = allDayPerDay.contains { !$0.isEmpty }
        if hasAllDay {
            let allDayRow = CalendarGridRowView(gutterWidth: gutterWidth, showBottomBorder: true, gutterText: "Ganzt.")
            allDayRow.translatesAutoresizingMaskIntoConstraints = false
            vStack.addArrangedSubview(allDayRow)
            allDayRow.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true

            for dayEvents in allDayPerDay {
                let stack = NSStackView()
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 3
                stack.edgeInsets = NSEdgeInsets(top: 4, left: 3, bottom: 4, right: 3)

                for ev in dayEvents {
                    let chip = CalendarCompactEventChip(
                        event: ev,
                        isSelected: ev.id == selectedEventID
                    ) { [weak self] in
                        self?.selectEvent(ev)
                    }
                    register([(id: ev.id, view: chip)])
                    stack.addArrangedSubview(chip)
                    chip.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -6).isActive = true
                }
                allDayRow.addColumnView(stack)
            }
        }

        // 3. Unassigned documents row (if any)
        let docsPerDay: [[StudiumUnassignedDocument]] = days.map { day in
            docsByDay[StudiumLogic.toDateKey(day)] ?? []
        }
        let hasUnassigned = docsPerDay.contains { !$0.isEmpty }
        if hasUnassigned {
            let docsRow = CalendarGridRowView(gutterWidth: gutterWidth, showBottomBorder: true, gutterText: "Dok.")
            docsRow.translatesAutoresizingMaskIntoConstraints = false
            vStack.addArrangedSubview(docsRow)
            docsRow.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true

            for dayDocs in docsPerDay {
                let stack = NSStackView()
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 3
                stack.edgeInsets = NSEdgeInsets(top: 4, left: 3, bottom: 4, right: 3)

                for doc in dayDocs.prefix(3) {
                    let chip = CalendarDocChip(document: doc) { [weak self] in
                        self?.onOpenDocumentID(doc.id)
                    }
                    stack.addArrangedSubview(chip)
                    chip.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -6).isActive = true
                }
                if dayDocs.count > 3 {
                    let more = NSTextField(labelWithString: "+\(dayDocs.count - 3) weitere")
                    more.font = NSFont.systemFont(ofSize: 10, weight: .medium)
                    more.textColor = RedesignTheme.textTertiary
                    stack.addArrangedSubview(more)
                }
                docsRow.addColumnView(stack)
            }
        }

        // 4. Scrollable time grid
        let hourHeight: CGFloat = 54
        let totalHours = StudiumLogic.gridEndHour - StudiumLogic.gridStartHour
        let gridHeight = CGFloat(totalHours) * hourHeight

        let timeScroll = OverlayScrollView()
        timeScroll.drawsBackground = false
        timeScroll.hasVerticalScroller = true
        timeScroll.autohidesScrollers = true
        timeScroll.borderType = .noBorder
        timeScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        timeScroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        timeScroll.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(timeScroll)
        gridScrollView = timeScroll
        timeScroll.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true

        let docView = StudiumFlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        timeScroll.documentView = docView

        let gridRow = CalendarGridRowView(gutterWidth: gutterWidth, showBottomBorder: false)
        gridRow.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(gridRow)

        let hourGutter = CalendarHourGutterView(
            startHour: StudiumLogic.gridStartHour,
            endHour: StudiumLogic.gridEndHour,
            hourHeight: hourHeight
        )
        gridRow.setGutterContent(hourGutter)

        for day in days {
            let key = StudiumLogic.toDateKey(day)
            let timedEvents = (eventsByDay[key] ?? []).filter { !$0.allDay }
            let positioned = StudiumLogic.layoutDayEvents(timedEvents)
            let colView = CalendarWeekDayColumnView(
                positioned: positioned,
                hourHeight: hourHeight,
                totalHours: totalHours,
                isToday: key == todayKey,
                selectedEventID: selectedEventID
            ) { [weak self] ev in
                self?.selectEvent(ev)
            }
            register(colView.eventViews)
            gridRow.addColumnView(colView)
        }

        NSLayoutConstraint.activate([
            docView.topAnchor.constraint(equalTo: timeScroll.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: timeScroll.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: timeScroll.contentView.trailingAnchor),
            docView.widthAnchor.constraint(equalTo: timeScroll.contentView.widthAnchor),
            docView.heightAnchor.constraint(equalToConstant: gridHeight + 12),

            gridRow.topAnchor.constraint(equalTo: docView.topAnchor),
            gridRow.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            gridRow.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            gridRow.heightAnchor.constraint(equalToConstant: gridHeight)
        ])

        return weekContainer
    }

    private func buildMonthView() -> NSView {
        let weeks = StudiumLogic.monthGrid(anchorDate)
        let todayKey = StudiumLogic.toDateKey(Date())
        let currentMonth = Calendar.current.component(.month, from: anchorDate)
        let eventsByDay = StudiumLogic.groupEventsByDay(events)
        let docsByDay = StudiumLogic.groupDocumentsByDay(unassignedDocuments)

        let container = NSView()
        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 0
        vStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: container.topAnchor),
            vStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            vStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            vStack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        // Weekday header
        let headRow = NSStackView()
        headRow.orientation = .horizontal
        headRow.distribution = .fillEqually
        headRow.spacing = 0
        headRow.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(headRow)
        headRow.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true
        headRow.heightAnchor.constraint(equalToConstant: 28).isActive = true

        for wd in StudiumLogic.weekdaysShort {
            let lbl = NSTextField(labelWithString: wd)
            lbl.font = RedesignTheme.fontSidebarSection
            lbl.textColor = RedesignTheme.textSecondary
            lbl.alignment = .center
            headRow.addArrangedSubview(lbl)
        }

        // Scrollable month weeks
        let scroll = OverlayScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(scroll)
        gridScrollView = scroll
        scroll.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true

        let docView = StudiumFlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = docView

        let weeksStack = NSStackView()
        weeksStack.orientation = .vertical
        weeksStack.alignment = .leading
        weeksStack.distribution = .fillEqually
        weeksStack.spacing = 0
        weeksStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(weeksStack)

        let rowHeight: CGFloat = 112
        let totalHeight = max(CGFloat(weeks.count) * rowHeight, 520)

        NSLayoutConstraint.activate([
            docView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            docView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            docView.heightAnchor.constraint(greaterThanOrEqualToConstant: totalHeight),

            weeksStack.topAnchor.constraint(equalTo: docView.topAnchor),
            weeksStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            weeksStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            weeksStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])

        for week in weeks {
            let weekRow = NSStackView()
            weekRow.orientation = .horizontal
            weekRow.distribution = .fillEqually
            weekRow.spacing = 0
            weekRow.translatesAutoresizingMaskIntoConstraints = false
            weeksStack.addArrangedSubview(weekRow)
            weekRow.widthAnchor.constraint(equalTo: weeksStack.widthAnchor).isActive = true
            weekRow.heightAnchor.constraint(greaterThanOrEqualToConstant: rowHeight).isActive = true

            for day in week {
                let key = StudiumLogic.toDateKey(day)
                let dayMonth = Calendar.current.component(.month, from: day)
                let dayEvents = eventsByDay[key] ?? []
                let dayDocs = docsByDay[key] ?? []

                let cell = CalendarMonthDayCell(
                    date: day,
                    inCurrentMonth: dayMonth == currentMonth,
                    isToday: key == todayKey,
                    events: dayEvents,
                    unassignedDocs: dayDocs,
                    selectedEventID: selectedEventID,
                    onOpenDayWeek: { [weak self] clickedDate in
                        self?.anchorDate = clickedDate
                        self?.calendarView = .week
                        self?.viewModeControl.selectedSegment = 0
                        self?.refresh()
                    },
                    onSelectEvent: { [weak self] ev in
                        self?.selectEvent(ev)
                    },
                    onOpenDocumentID: onOpenDocumentID
                )
                register(cell.eventViews)
                weekRow.addArrangedSubview(cell)
                cell.topAnchor.constraint(equalTo: weekRow.topAnchor).isActive = true
                cell.bottomAnchor.constraint(equalTo: weekRow.bottomAnchor).isActive = true
            }
        }

        return container
    }
}

// MARK: - Calendar Helper Views (No NSVisualEffectView)

/// A card or chip that stands for an event and can be marked as selected.
private protocol CalendarEventView: AnyObject {
    var isSelected: Bool { get set }
}

private final class CalendarGridRowView: NSView {
    private let gutterView = NSView()
    private let columnsStack = NSStackView()
    private let bottomHairline = NSView()
    private let showBottomBorder: Bool

    init(gutterWidth: CGFloat, showBottomBorder: Bool, gutterText: String? = nil) {
        self.showBottomBorder = showBottomBorder
        super.init(frame: .zero)
        wantsLayer = true

        gutterView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(gutterView)

        if let text = gutterText {
            let lbl = NSTextField(labelWithString: text)
            lbl.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            lbl.textColor = RedesignTheme.textTertiary
            lbl.alignment = .right
            lbl.translatesAutoresizingMaskIntoConstraints = false
            gutterView.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.trailingAnchor.constraint(equalTo: gutterView.trailingAnchor, constant: -6),
                lbl.centerYAnchor.constraint(equalTo: gutterView.centerYAnchor)
            ])
        }

        columnsStack.orientation = .horizontal
        columnsStack.distribution = .fillEqually
        columnsStack.spacing = 0
        columnsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(columnsStack)

        bottomHairline.wantsLayer = true
        bottomHairline.isHidden = !showBottomBorder
        bottomHairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomHairline)

        NSLayoutConstraint.activate([
            gutterView.topAnchor.constraint(equalTo: topAnchor),
            gutterView.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutterView.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutterView.widthAnchor.constraint(equalToConstant: gutterWidth),

            columnsStack.topAnchor.constraint(equalTo: topAnchor),
            columnsStack.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            columnsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            columnsStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomHairline.heightAnchor.constraint(equalToConstant: 1)
        ])

        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setGutterContent(_ view: NSView) {
        for sub in gutterView.subviews { sub.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        gutterView.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: gutterView.topAnchor),
            view.leadingAnchor.constraint(equalTo: gutterView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: gutterView.bottomAnchor)
        ])
    }

    func addColumnView(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        columnsStack.addArrangedSubview(view)
        view.topAnchor.constraint(equalTo: columnsStack.topAnchor).isActive = true
        view.bottomAnchor.constraint(equalTo: columnsStack.bottomAnchor).isActive = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        bottomHairline.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}

private final class CalendarWeekDayHeaderCell: NSView {
    private let weekdayLabel = NSTextField(labelWithString: "")
    private let dayPill = NSView()
    private let dayLabel = NSTextField(labelWithString: "")
    private let leftBorder = NSView()
    private let isToday: Bool

    init(weekday: String, dayText: String, isToday: Bool) {
        self.isToday = isToday
        super.init(frame: .zero)
        wantsLayer = true

        leftBorder.wantsLayer = true
        leftBorder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leftBorder)

        weekdayLabel.stringValue = weekday
        weekdayLabel.font = RedesignTheme.fontMicro
        weekdayLabel.textColor = isToday ? RedesignTheme.accentText : RedesignTheme.textSecondary
        weekdayLabel.translatesAutoresizingMaskIntoConstraints = false

        dayPill.wantsLayer = true
        dayPill.layer?.cornerRadius = 10
        dayPill.translatesAutoresizingMaskIntoConstraints = false

        dayLabel.stringValue = dayText
        dayLabel.font = NSFont.systemFont(ofSize: 12.5, weight: isToday ? .bold : .semibold)
        dayLabel.textColor = isToday ? .white : RedesignTheme.textPrimary
        dayLabel.translatesAutoresizingMaskIntoConstraints = false
        dayPill.addSubview(dayLabel)

        let stack = NSStackView(views: [weekdayLabel, dayPill])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            leftBorder.topAnchor.constraint(equalTo: topAnchor),
            leftBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftBorder.widthAnchor.constraint(equalToConstant: 1),

            dayLabel.topAnchor.constraint(equalTo: dayPill.topAnchor, constant: 2),
            dayLabel.bottomAnchor.constraint(equalTo: dayPill.bottomAnchor, constant: -2),
            dayLabel.leadingAnchor.constraint(equalTo: dayPill.leadingAnchor, constant: 6),
            dayLabel.trailingAnchor.constraint(equalTo: dayPill.trailingAnchor, constant: -6),

            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        leftBorder.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        dayPill.layer?.backgroundColor = isToday
            ? RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
            : NSColor.clear.cgColor
    }
}

private final class CalendarHourGutterView: NSView {
    override var isFlipped: Bool { true }

    private let startHour: Int
    private let endHour: Int
    private let hourHeight: CGFloat

    init(startHour: Int, endHour: Int, hourHeight: CGFloat) {
        self.startHour = startHour
        self.endHour = endHour
        self.hourHeight = hourHeight
        super.init(frame: .zero)
        for hour in startHour..<endHour {
            let lbl = NSTextField(labelWithString: "\(StudiumLogic.pad2(hour)):00")
            lbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
            lbl.textColor = RedesignTheme.textTertiary
            lbl.alignment = .right
            lbl.frame = NSRect(x: 2, y: CGFloat(hour - startHour) * hourHeight + 2, width: 40, height: 14)
            addSubview(lbl)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class CalendarWeekDayColumnView: NSView {
    override var isFlipped: Bool { true }

    private let positioned: [StudiumPositionedEvent]
    private let hourHeight: CGFloat
    private let totalHours: Int
    private let isToday: Bool
    private var cards: [(item: StudiumPositionedEvent, view: CalendarWeekEventCardView)] = []

    var eventViews: [(id: Int, view: CalendarEventView)] {
        cards.map { (id: $0.item.event.id, view: $0.view) }
    }

    init(
        positioned: [StudiumPositionedEvent],
        hourHeight: CGFloat,
        totalHours: Int,
        isToday: Bool,
        selectedEventID: Int?,
        onSelect: @escaping (StudiumEvent) -> Void
    ) {
        self.positioned = positioned
        self.hourHeight = hourHeight
        self.totalHours = totalHours
        self.isToday = isToday
        super.init(frame: .zero)
        wantsLayer = true

        for item in positioned {
            let card = CalendarWeekEventCardView(
                event: item.event,
                isSelected: item.event.id == selectedEventID
            ) {
                onSelect(item.event)
            }
            addSubview(card)
            cards.append((item, card))
        }
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width
        let horizontalInset: CGFloat = 3
        let usableWidth = max(20, w - horizontalInset * 2)

        for entry in cards {
            let cols = CGFloat(max(1, entry.item.columns))
            let colW = usableWidth / cols
            let x = horizontalInset + CGFloat(entry.item.column) * colW
            let y = CGFloat(entry.item.top) * hourHeight / 60.0
            let h = max(24, CGFloat(entry.item.height) * hourHeight / 60.0 - 2)
            entry.view.frame = NSRect(x: x + 1, y: y + 1, width: max(18, colW - 2), height: h)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let borderColor = RedesignTheme.borderSubtle
        borderColor.setStroke()

        // Left column separator
        let leftPath = NSBezierPath()
        leftPath.move(to: NSPoint(x: 0.5, y: 0))
        leftPath.line(to: NSPoint(x: 0.5, y: bounds.height))
        leftPath.lineWidth = 1
        leftPath.stroke()

        // Hour gridlines
        for idx in 0...totalHours {
            let y = floor(CGFloat(idx) * hourHeight) + 0.5
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 0, y: y))
            line.line(to: NSPoint(x: bounds.width, y: y))
            line.lineWidth = 1
            line.stroke()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        needsDisplay = true
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = isToday
            ? RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.045), for: appearance)
            : NSColor.clear.cgColor
    }
}

private final class CalendarWeekEventCardView: NSView, CalendarEventView {
    private let event: StudiumEvent
    var isSelected: Bool {
        didSet { if isSelected != oldValue { applyAppearance() } }
    }
    private let onClick: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    private let colorStripe = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let statusDot = NSView()

    init(event: StudiumEvent, isSelected: Bool, onClick: @escaping () -> Void) {
        self.event = event
        self.isSelected = isSelected
        self.onClick = onClick
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusXS
        layer?.masksToBounds = true
        alphaValue = event.cancelled ? 0.56 : 1.0

        colorStripe.wantsLayer = true
        colorStripe.translatesAutoresizingMaskIntoConstraints = false
        addSubview(colorStripe)

        titleLabel.stringValue = StudiumLogic.eventTitle(event)
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusDot)

        timeLabel.stringValue = StudiumLogic.formatTimeRange(event)
        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        timeLabel.textColor = RedesignTheme.textSecondary
        timeLabel.lineBreakMode = .byTruncatingTail
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(timeLabel)

        let showSummary = (event.label != nil && !event.summary.isEmpty && event.summary != StudiumLogic.eventTitle(event))
        summaryLabel.stringValue = showSummary ? event.summary : ""
        summaryLabel.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        summaryLabel.textColor = RedesignTheme.textTertiary
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.isHidden = !showSummary
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(summaryLabel)

        let tooltipParts = [
            StudiumLogic.eventTitle(event),
            event.summary,
            StudiumLogic.formatTimeRange(event),
            event.status.germanLabel
        ].filter { !$0.isEmpty }
        toolTip = tooltipParts.joined(separator: " · ")

        NSLayoutConstraint.activate([
            colorStripe.topAnchor.constraint(equalTo: topAnchor),
            colorStripe.bottomAnchor.constraint(equalTo: bottomAnchor),
            colorStripe.leadingAnchor.constraint(equalTo: leadingAnchor),
            colorStripe.widthAnchor.constraint(equalToConstant: 4),

            statusDot.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            statusDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),

            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            titleLabel.leadingAnchor.constraint(equalTo: colorStripe.trailingAnchor, constant: 5),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusDot.leadingAnchor, constant: -4),

            timeLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            timeLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            timeLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),

            summaryLabel.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 1),
            summaryLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            summaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        ])

        applyAppearance()
    }

    override func layout() {
        super.layout()
        timeLabel.setIsHidden(bounds.height < 34)
        summaryLabel.setIsHidden(summaryLabel.stringValue.isEmpty || bounds.height < 52)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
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

    override func mouseDown(with event: NSEvent) {
        onClick()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        let seriesHex = StudiumLogic.seriesColor(event.series)
        let accentColor = RedesignTheme.studiumColor(hex: seriesHex, fallbackID: event.series?.correspondent ?? event.id)
        colorStripe.layer?.backgroundColor = RedesignTheme.resolveCGColor(accentColor, for: appearance)

        let bg: NSColor
        if isSelected {
            bg = accentColor.faded(0.20)
        } else if isHovered {
            bg = accentColor.faded(0.14)
        } else {
            bg = accentColor.faded(0.09)
        }
        layer?.borderWidth = isSelected ? 1.5 : 1
        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(
            isSelected ? accentColor : accentColor.faded(0.28),
            for: appearance
        )

        let dotColor: NSColor?
        switch event.status {
        case .documented: dotColor = RedesignTheme.success
        case .gap, .pending: dotColor = RedesignTheme.warning
        case .cancelled: dotColor = RedesignTheme.danger
        case .done, .optional: dotColor = RedesignTheme.accent
        default: dotColor = nil
        }
        if let dc = dotColor {
            statusDot.isHidden = false
            statusDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(dc, for: appearance)
        } else {
            statusDot.isHidden = true
        }
    }
}

private final class CalendarCompactEventChip: NSView, CalendarEventView {
    private let event: StudiumEvent
    var isSelected: Bool {
        didSet { if isSelected != oldValue { applyAppearance() } }
    }
    private let onClick: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    private let stripe = NSView()
    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()

    init(event: StudiumEvent, isSelected: Bool, onClick: @escaping () -> Void) {
        self.event = event
        self.isSelected = isSelected
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.masksToBounds = true
        alphaValue = event.cancelled ? 0.55 : 1.0
        translatesAutoresizingMaskIntoConstraints = false

        stripe.wantsLayer = true
        stripe.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stripe)

        let timePrefix = event.allDay ? "" : "\(StudiumLogic.formatTime(event.start)) "
        label.stringValue = "\(timePrefix)\(StudiumLogic.eventTitle(event))"
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        label.textColor = RedesignTheme.textPrimary
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)

        toolTip = "\(StudiumLogic.eventTitle(event)) · \(StudiumLogic.formatTimeRange(event)) · \(event.status.germanLabel)"

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20),

            stripe.topAnchor.constraint(equalTo: topAnchor),
            stripe.bottomAnchor.constraint(equalTo: bottomAnchor),
            stripe.leadingAnchor.constraint(equalTo: leadingAnchor),
            stripe.widthAnchor.constraint(equalToConstant: 3),

            dot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),

            label.leadingAnchor.constraint(equalTo: stripe.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: dot.leadingAnchor, constant: -3),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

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
    override func mouseDown(with event: NSEvent) { onClick() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyAppearance() }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        let seriesHex = StudiumLogic.seriesColor(event.series)
        let color = RedesignTheme.studiumColor(hex: seriesHex, fallbackID: event.series?.correspondent ?? event.id)
        stripe.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: appearance)

        layer?.borderWidth = isSelected ? 1.25 : 0.75
        let bgAlpha: CGFloat = isSelected ? 0.22 : (isHovered ? 0.15 : 0.10)
        layer?.backgroundColor = RedesignTheme.resolveCGColor(color.faded(bgAlpha), for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(
            isSelected ? color : color.faded(0.25),
            for: appearance
        )

        let statusColor: NSColor?
        switch event.status {
        case .documented: statusColor = RedesignTheme.success
        case .gap, .pending: statusColor = RedesignTheme.warning
        case .cancelled: statusColor = RedesignTheme.danger
        default: statusColor = nil
        }
        if let sc = statusColor {
            dot.isHidden = false
            dot.layer?.backgroundColor = RedesignTheme.resolveCGColor(sc, for: appearance)
        } else {
            dot.isHidden = true
        }
    }
}

private final class CalendarDocChip: NSView {
    private let document: StudiumUnassignedDocument
    private let onClick: () -> Void
    private let label = NSTextField(labelWithString: "")

    init(document: StudiumUnassignedDocument, onClick: @escaping () -> Void) {
        self.document = document
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = document.title
        label.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        toolTip = document.problem != nil
            ? "\(document.title) · \(document.problem!.germanLabel)"
            : "\(document.title) (ohne Termin)"

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 19),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onClick() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyAppearance() }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        let hasProblem = (document.problem != nil)
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            hasProblem ? RedesignTheme.dangerSoft : RedesignTheme.bgPill,
            for: appearance
        )
        layer?.borderColor = RedesignTheme.resolveCGColor(
            hasProblem ? RedesignTheme.dangerBorder : RedesignTheme.borderSubtle,
            for: appearance
        )
        label.textColor = hasProblem ? RedesignTheme.danger : RedesignTheme.textSecondary
    }
}

private final class CalendarMonthDayCell: NSView {
    private let date: Date
    private let inCurrentMonth: Bool
    private let isToday: Bool
    private let onOpenDayWeek: (Date) -> Void

    private let dateButton = NSButton()
    private let eventsStack = NSStackView()
    private(set) var eventViews: [(id: Int, view: CalendarEventView)] = []

    init(
        date: Date,
        inCurrentMonth: Bool,
        isToday: Bool,
        events: [StudiumEvent],
        unassignedDocs: [StudiumUnassignedDocument],
        selectedEventID: Int?,
        onOpenDayWeek: @escaping (Date) -> Void,
        onSelectEvent: @escaping (StudiumEvent) -> Void,
        onOpenDocumentID: @escaping (Int) -> Void
    ) {
        self.date = date
        self.inCurrentMonth = inCurrentMonth
        self.isToday = isToday
        self.onOpenDayWeek = onOpenDayWeek
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = 0.5

        let dayNum = Calendar.current.component(.day, from: date)
        dateButton.isBordered = false
        dateButton.wantsLayer = true
        dateButton.layer?.cornerRadius = 10
        dateButton.title = "\(dayNum)"
        dateButton.toolTip = "Woche von \(dayNum). öffnen"
        dateButton.target = self
        dateButton.action = #selector(dayClicked)
        dateButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dateButton)

        eventsStack.orientation = .vertical
        eventsStack.alignment = .leading
        eventsStack.spacing = 2
        eventsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(eventsStack)

        let maxVisible = 3
        for ev in events.prefix(maxVisible) {
            let chip = CalendarCompactEventChip(
                event: ev,
                isSelected: ev.id == selectedEventID
            ) {
                onSelectEvent(ev)
            }
            eventViews.append((id: ev.id, view: chip))
            eventsStack.addArrangedSubview(chip)
            chip.widthAnchor.constraint(equalTo: eventsStack.widthAnchor).isActive = true
        }
        if events.count > maxVisible {
            let more = NSTextField(labelWithString: "+\(events.count - maxVisible) weitere")
            more.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            more.textColor = RedesignTheme.textSecondary
            eventsStack.addArrangedSubview(more)
        }
        if let firstDoc = unassignedDocs.first {
            let docChip = CalendarDocChip(document: firstDoc) {
                onOpenDocumentID(firstDoc.id)
            }
            eventsStack.addArrangedSubview(docChip)
            docChip.widthAnchor.constraint(equalTo: eventsStack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            dateButton.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            dateButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            dateButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
            dateButton.heightAnchor.constraint(equalToConstant: 20),

            eventsStack.topAnchor.constraint(equalTo: dateButton.bottomAnchor, constant: 3),
            eventsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            eventsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            eventsStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4)
        ])

        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func dayClicked() {
        onOpenDayWeek(date)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        if isToday {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.05), for: appearance)
        } else if !inCurrentMonth {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle.faded(0.45), for: appearance)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }

        let fg: NSColor
        if isToday {
            dateButton.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
            fg = .white
        } else {
            dateButton.layer?.backgroundColor = NSColor.clear.cgColor
            fg = inCurrentMonth ? RedesignTheme.textPrimary : RedesignTheme.textTertiary
        }

        dateButton.attributedTitle = NSAttributedString(
            string: dateButton.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: isToday ? .bold : .medium),
                .foregroundColor: fg
            ]
        )
    }
}
