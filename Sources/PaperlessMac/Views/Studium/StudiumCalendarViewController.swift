import AppKit
import PaperlessCore

/// Studium Calendar view supporting Week (7-day time grid + all-day + unassigned docs)
/// and Month (7×5/6 grid with compact event chips) modes, paired with a collapsible
/// right-hand `StudiumEventPanelView`.
final class StudiumCalendarViewController: NSViewController {
    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void
    private let onOpenSettings: () -> Void

    private(set) var calendarView: StudiumCalendarView = .week
    private var anchorDate: Date = Date()
    private var events: [StudiumEvent] = []
    private var unassignedDocuments: [StudiumUnassignedDocument] = []
    private var selectedEventID: Int?
    /// To be selected as soon as it is loaded.
    private var wantedEventID: Int?
    private var loadGeneration: Int = 0
    /// Days that were loaded before, so changing the view does not wait for the server.
    private var memory = CalendarMemory()
    private var memoryVersion = 0
    /// The days around the ones on screen are loaded ahead, one request at a time.
    private var isLoadingAround = false
    private var aroundGeneration = 0

    /// Everything that is built: the page shown and, hidden, the ones a gesture or click can lead to.
    private var pages: [CalendarGridPage] = []
    private var shownPage: CalendarGridPage?
    private var lastDirection = 1
    /// When the pages for the next gesture are built.
    private var preparation: (work: DispatchWorkItem, time: DispatchTime)?
    /// The size they were built for.
    private var preparedSize = NSSize.zero

    // Layout & Header UI
    private let rootStack = NSStackView()
    private let serverBanner = StudiumServerBannerView()
    private let periodView = CalendarPeriodView()
    private let viewModeControl = PillSegmentedControl<StudiumCalendarView>(accessibilityLabel: "Zeitraum")
    private let todayButton = PillTextButton(title: "Heute", style: .surface)
    private let spinner = StudiumPageHeaderView.makeSpinner()
    private lazy var header = StudiumPageHeaderView(titles: [], detail: periodView, controls: [
        spinner,
        viewModeControl,
        StudiumPageHeaderView.makeButton(.chevronLeft, toolTip: "Zurück", target: self, action: #selector(prevClicked)),
        todayButton,
        StudiumPageHeaderView.makeButton(.chevronRight, toolTip: "Weiter", target: self, action: #selector(nextClicked)),
        StudiumPageHeaderView.makeButton(.refresh, toolTip: "Aktualisieren", target: self, action: #selector(refreshClicked)),
        StudiumPageHeaderView.makeButton(
            .settings, toolTip: "Studium-Einstellungen öffnen", target: self, action: #selector(settingsClicked)
        )
    ])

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
    private let calendarShadow = CardShadowView(cornerRadius: RedesignTheme.radiusLG)
    private let calendarBodyHost = CalendarGestureView()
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

    /// Panel and gap, the hours, and at least 56 pt for each day.
    private static let widthBesidePanel: CGFloat = 332 + 48 + 7 * 56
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

    /// What is known of the days on screen is shown right away; the answer of the server follows.
    func refresh() { load(showsProgress: false) }

    private func load(showsProgress: Bool) {
        updateBanner()
        updateHeading()

        let version = state.studiumDataVersion
        if memoryVersion != version {
            memoryVersion = version
            expireMemory()
        }
        let days = visibleDays
        let isKnown = memory.knows(days)
        // Without a change of the days, an empty grid must not replace what is shown.
        if isKnown || !isGridShowing(days) { showKnownDays() }

        loadGeneration += 1
        let gen = loadGeneration
        if isKnown && !showsProgress { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }

        state.fetchStudiumCalendar(start: days.start, end: days.end) { [weak self] result in
            guard let self = self, gen == self.loadGeneration else { return }
            // Something has changed since then; the page loads again right away.
            guard version == self.state.studiumDataVersion else { return }
            self.spinner.stopAnimation(nil)

            switch result {
            case .success(let response):
                self.errorBanner.setIsHidden(true)
                self.memory.store(response, for: days)
                self.showKnownDays(updatesPanel: true)
                self.loadDaysAround()
                if let wanted = self.wantedEventID {
                    self.wantedEventID = nil
                    if let event = self.events.first(where: { $0.id == wanted }) { self.selectEvent(event) }
                }

            case .failure(let err):
                self.errorLabel.setText(err.userMessage)
                self.errorBanner.setIsHidden(false)
            }
        }
    }

    /// Loads what the next click can lead to. If that fails, the click loads it.
    private func loadDaysAround() {
        guard !isLoadingAround, let days = memory.missing(of: StudiumLogic.daysAround(anchorDate)) else { return }
        isLoadingAround = true
        let gen = aroundGeneration, version = state.studiumDataVersion
        state.fetchStudiumCalendar(start: days.start, end: days.end) { [weak self] result in
            guard let self = self, gen == self.aroundGeneration else { return }
            self.isLoadingAround = false
            // Something has changed since then; the page loads again right away.
            guard version == self.state.studiumDataVersion else { return }
            guard case .success(let response) = result else { return }
            var extended = self.memory
            extended.store(response, for: days)
            // After a jump to another year, a late answer must not push out the days on screen.
            if extended.knows(self.visibleDays) || !self.memory.knows(self.visibleDays) {
                self.memory = extended
                self.showKnownDays()
            }
            // The user may have moved on in the meantime.
            self.loadDaysAround()
        }
    }

    /// Everything is loaded again; until then, what is known may still be shown.
    private func expireMemory() {
        memory.expire()
        isLoadingAround = false
        aroundGeneration += 1
    }

    private var visibleDays: CalendarMemory.Days {
        StudiumLogic.visibleDays(view: calendarView, date: anchorDate)
    }

    private func isGridShowing(_ days: CalendarMemory.Days) -> Bool {
        shownPage.map { $0.content.view == calendarView && $0.content.days == days } ?? false
    }

    private func showKnownDays(updatesPanel: Bool = false) {
        let content = memory.content(of: visibleDays)
        events = content.events
        unassignedDocuments = content.unassignedDocuments
        if let id = selectedEventID {
            if let event = events.first(where: { $0.id == id }) {
                if updatesPanel { eventPanel.showEvent(event, unassignedCandidates: unassignedDocuments) }
            } else if updatesPanel || memory.knows(visibleDays) {
                selectEvent(nil)
            }
        }
        showCalendarGrid()
        prepareSoon()
    }

    /// A failed request keeps what is shown, so data of the former account has to go right away,
    /// even while the page is hidden. Answers that are still on their way no longer count.
    @objc private func sessionDidChange() {
        loadGeneration += 1
        spinner.stopAnimation(nil)
        expireMemory()
        memory = CalendarMemory()
        wantedEventID = nil
        events = []
        unassignedDocuments = []
        errorBanner.setIsHidden(true)
        selectEvent(nil)
        showCalendarGrid()
        calendarBodyHost.letGo()
        forgetPages { $0 !== shownPage }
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

        todayButton.toolTip = "Zum heutigen Tag"
        todayButton.onClick = { [weak self] in
            self?.show(day: Date())
            self?.refresh()
        }
        viewModeControl.onSelect = { [weak self] in self?.showView($0) }
        updateViewModeControl()
        rootStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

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

        for view in [calendarShadow, calendarCard] {
            view.translatesAutoresizingMaskIntoConstraints = false
            splitContainer.addSubview(view)
        }

        calendarBodyHost.translatesAutoresizingMaskIntoConstraints = false
        calendarCard.addSubview(calendarBodyHost)
        calendarBodyHost.onTurn = { [weak self] direction in
            guard let self = self else { return }
            self.step(direction)
            // The page has to be in its place before it begins to move.
            self.view.layoutSubtreeIfNeeded()
            self.prepareSoon(after: 0.05)
        }
        calendarBodyHost.onChangeView = { [weak self] in
            self?.changeView(to: $0, at: $1)
            self?.view.layoutSubtreeIfNeeded()
        }
        calendarBodyHost.onPinch = { [weak self] in self?.prepareOtherView(at: $0) }
        calendarBodyHost.pageBeside = { [weak self] in self?.pageBeside($0) }
        calendarBodyHost.onHide = { [weak self] in self?.prepareSoon(after: 2) }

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

            calendarShadow.topAnchor.constraint(equalTo: calendarCard.topAnchor),
            calendarShadow.leadingAnchor.constraint(equalTo: calendarCard.leadingAnchor),
            calendarShadow.trailingAnchor.constraint(equalTo: calendarCard.trailingAnchor),
            calendarShadow.bottomAnchor.constraint(equalTo: calendarCard.bottomAnchor),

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

    /// Only chooses what to show. The page loads it when it is opened, or with `refresh`.
    func show(day: Date, selecting eventID: Int? = nil) {
        anchorDate = day
        wantedEventID = eventID
    }

    /// For the check in the demo.
    var demoSelectedEvent: Int? { selectedEventID }

    func showView(_ newView: StudiumCalendarView) {
        guard newView != calendarView else { return }
        calendarView = newView
        updateViewModeControl()
        refresh()
    }

    private func updateViewModeControl() {
        calendarBodyHost.shownView = calendarView
        viewModeControl.update(
            segments: [.init(value: .week, title: "Woche"), .init(value: .month, title: "Monat")], selected: calendarView
        )
    }

    @objc private func prevClicked() { step(-1) }
    @objc private func nextClicked() { step(1) }

    /// To the week or month before or after.
    func step(_ direction: Int) {
        lastDirection = direction
        anchorDate = StudiumLogic.shiftDate(view: calendarView, date: anchorDate, direction: direction)
        refresh()
    }

    /// Two fingers over a day of the month open the week of that day, like a click on its number.
    private func changeView(to newView: StudiumCalendarView, at place: NSPoint) {
        if newView == .week, let day = day(at: place) { anchorDate = day }
        showView(newView)
    }

    private func day(at place: NSPoint) -> Date? {
        guard let page = shownPage, let clip = page.scrollView?.contentView,
              clip.bounds.contains(clip.convert(place, from: nil)) else { return nil }
        return page.monthCells.first { $0.bounds.contains($0.convert(place, from: nil)) }?.date
    }

    @objc private func refreshClicked() {
        expireMemory()
        load(showsProgress: true)
    }

    @objc private func settingsClicked() {
        onOpenSettings()
    }

    private func updateBanner() {
        serverBanner.update(apiState: state.studiumApiState) { [weak self] in
            self?.state.reloadStudiumApiState { self?.refresh() }
        }
    }

    private func updateHeading() {
        let heading = StudiumLogic.calendarHeading(view: calendarView, date: anchorDate)
        header.setTitles([heading.main] + heading.shorter)
        periodView.show(week: heading.week, days: heading.days, relative: heading.relative, isCurrent: heading.isCurrent)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        placeEventPanel()
        if calendarBodyHost.bounds.size != preparedSize { prepareSoon() }
    }

    /// In a narrow window seven days next to the panel could not be read, so it covers some of them.
    private func placeEventPanel() {
        let isBeside = selectedEventID != nil && splitContainer.bounds.width >= Self.widthBesidePanel
        guard let toPanel = calendarTrailingToPanel, let toEdge = calendarTrailingToEdge,
              toPanel.isActive != isBeside else { return }
        (isBeside ? toEdge : toPanel).isActive = false
        (isBeside ? toPanel : toEdge).isActive = true
    }

    private func selectEvent(_ event: StudiumEvent?) {
        let formerID = selectedEventID
        selectedEventID = event?.id
        if let event = event {
            eventPanel.setIsHidden(false)
            placeEventPanel()
            eventPanel.showEvent(event, unassignedCandidates: unassignedDocuments)
        } else {
            eventPanel.setIsHidden(true)
            placeEventPanel()
            eventPanel.showEvent(nil)
        }
        guard formerID != selectedEventID else { return }
        for id in [formerID, selectedEventID].compactMap({ $0 }) {
            shownPage?.eventViews[id]?.forEach { $0.isSelected = id == selectedEventID }
        }
    }

    private func handleEventUpdated(_ updated: StudiumEvent) {
        if let idx = events.firstIndex(where: { $0.id == updated.id }) {
            events[idx] = updated
        }
        memory.replace(updated)
        if selectedEventID == updated.id {
            eventPanel.showEvent(updated, unassignedCandidates: unassignedDocuments)
        }
        showCalendarGrid()
    }

    // MARK: - Pages

    /// Shows another page only if it would look different.
    private func showCalendarGrid() {
        let content = CalendarGridPage.Content(
            view: calendarView,
            days: visibleDays,
            today: StudiumLogic.toDateKey(Date()),
            events: events,
            documents: unassignedDocuments
        )
        let former = shownPage
        guard content != former?.content else { return }
        let isSameView = former?.content.view == content.view
        let formerPosition = isSameView ? former?.position ?? 0 : 0
        let new = page(with: content, around: anchorDate)
        shownPage = new
        calendarBodyHost.show(new, goesOn: isSameView && former?.content.days == content.days)
        new.select(selectedEventID)
        new.scroll(to: formerPosition)
    }

    /// The page that was built before, or a new one.
    private func page(with content: CalendarGridPage.Content, around date: Date) -> CalendarGridPage {
        if let page = pages.first(where: { $0.content == content }) { return page }
        let page = CalendarGridPage(content)
        switch content.view {
        case .week: buildWeek(on: page, around: date)
        case .month: buildMonth(on: page, around: date)
        }
        page.followScroller()
        pages.append(page)
        return page
    }

    /// What is known of the days around `date`.
    private func content(of view: StudiumCalendarView, around date: Date) -> CalendarGridPage.Content {
        let days = StudiumLogic.visibleDays(view: view, date: date)
        let known = memory.content(of: days)
        return CalendarGridPage.Content(
            view: view, days: days, today: StudiumLogic.toDateKey(Date()),
            events: known.events, documents: known.unassignedDocuments
        )
    }

    /// The fingers begin to pull this page into view.
    private func pageBeside(_ direction: Int) -> CalendarPage? {
        let date = StudiumLogic.shiftDate(view: calendarView, date: anchorDate, direction: direction)
        let page = self.page(with: content(of: calendarView, around: date), around: date)
        calendarBodyHost.keep(page)
        page.select(selectedEventID)
        page.scroll(to: shownPage?.position ?? 0)
        return page
    }

    /// Two fingers begin to pinch. Only now it is known which week they may open.
    private func prepareOtherView(at place: NSPoint) {
        let other: StudiumCalendarView = calendarView == .week ? .month : .week
        let date = other == .week ? day(at: place) ?? anchorDate : anchorDate
        calendarBodyHost.keep(page(with: content(of: other, around: date), around: date))
    }

    /// Builds the pages the next gesture can lead to as soon as nothing moves under the fingers.
    private func prepareSoon(after delay: TimeInterval = 0.3) {
        let time = DispatchTime.now() + delay
        if let former = preparation {
            guard time < former.time else { return }
            former.work.cancel()
        }
        let work = DispatchWorkItem { [weak self] in
            self?.preparation = nil
            self?.prepareNextPage()
        }
        preparation = (work, time)
        DispatchQueue.main.asyncAfter(deadline: time, execute: work)
    }

    /// One page at a time, so that clicks and keys never wait for more than one.
    private func prepareNextPage() {
        // Out of sight, the pages would only take memory.
        guard view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return forgetPages { $0 !== shownPage } }
        guard !calendarBodyHost.isInUse, !view.inLiveResize else { return prepareSoon() }
        preparedSize = calendarBodyHost.bounds.size
        guard !calendarBodyHost.bounds.isEmpty else { return }

        let wanted = datesAround().map { (content: content(of: $0.view, around: $0.date), date: $0.date) }
        forgetPages { page in
            page !== shownPage && page.isHidden && !wanted.contains { $0.content == page.content }
        }
        // Days that are not known yet follow as soon as they are loaded.
        guard let next = wanted.first(where: { item in
            memory.knows(item.content.days)
                && !pages.contains { $0.content == item.content && calendarBodyHost.isKept($0) }
        }) else { return }
        let page = self.page(with: next.content, around: next.date)
        calendarBodyHost.keep(page)
        // A page that is just leaving keeps its size until it is gone.
        prepareSoon(after: calendarBodyHost.isKept(page) ? 0.05 : 0.3)
    }

    /// Where one gesture can lead, the likeliest first.
    private func datesAround() -> [(view: StudiumCalendarView, date: Date)] {
        let beside = [lastDirection, -lastDirection].map {
            (view: calendarView, date: StudiumLogic.shiftDate(view: calendarView, date: anchorDate, direction: $0))
        }
        return beside + [(view: calendarView == .week ? .month : .week, date: anchorDate)]
    }

    private func forgetPages(where isForgotten: (CalendarGridPage) -> Bool) {
        pages.filter(isForgotten).forEach { $0.removeFromSuperview() }
        pages.removeAll(where: isForgotten)
    }

    /// For the check in CI: do the columns of all rows have the same edges?
    var areColumnsAligned: Bool {
        view.layoutSubtreeIfNeeded()
        guard let page = shownPage, let edges = page.scrollingRow?.columnEdges(in: calendarBodyHost),
              edges.count == 7 else { return false }
        return page.headRows.allSatisfy { row in
            let own = row.columnEdges(in: calendarBodyHost)
            return own.count == 7 && zip(own, edges).allSatisfy { abs($0 - $1) <= 1 }
        }
    }

    /// For the check in CI: takes room for a scroller that is always visible.
    func setDemoScrollerWidth(_ width: CGFloat) {
        guard let scrollView = shownPage?.scrollView else { return }
        scrollView.contentView.setFrameSize(NSSize(
            width: scrollView.bounds.width - width, height: scrollView.contentView.frame.height
        ))
    }

    var areEventsTidy: Bool {
        view.layoutSubtreeIfNeeded()
        let tiles = shownPage?.eventViews.values.flatMap { $0 } ?? []
        return !tiles.isEmpty && tiles.allSatisfy { $0.isTidy } && header.isTitleComplete && viewModeControl.areSegmentsTidy
    }

    func showForDemo(_ view: StudiumCalendarView, date: Date = Date()) {
        anchorDate = date
        calendarView = view
        updateViewModeControl()
        refresh()
    }

    /// For the check in CI: what is built ahead, and what is seen.
    var demoPages: (ready: Int, visible: Int) {
        (pages.filter { $0 !== shownPage && calendarBodyHost.isKept($0) }.count, pages.filter { !$0.isHidden }.count)
    }

    func startDemoTurn() { calendarBodyHost.startDemoTurn() }

    /// For the check in CI: milliseconds for which the screen stands still when the fingers let go, with
    /// the next page ready and without.
    func demoTurnTimes(_ view: StudiumCalendarView) -> (ready: Double, built: Double) {
        showForDemo(view)
        func turn(_ direction: Int, isReady: Bool) -> Double {
            calendarBodyHost.letGo()
            forgetPages { $0 !== shownPage }
            if isReady { _ = pageBeside(direction) }
            self.view.layoutSubtreeIfNeeded()
            self.view.displayIfNeeded()
            let start = CACurrentMediaTime()
            calendarBodyHost.onTurn?(direction)
            self.view.displayIfNeeded()
            return (CACurrentMediaTime() - start) * 1000
        }
        func median(isReady: Bool) -> Double {
            [1, -1, -1, 1, 1, -1, -1, 1, 1].map { turn($0, isReady: isReady) }.sorted()[4]
        }
        return (median(isReady: true), median(isReady: false))
    }

    /// For the check in CI: fingers on the trackpad, from the event to the days on screen. Leaves the
    /// calendar as it was. Returns what went wrong.
    func failedGestures() -> [String] {
        let former = (view: calendarView, date: anchorDate)
        var failures: [String] = []
        /// Lays the fingers down, moves them ten times and lifts them, all over the grid of the hours.
        func move(x: Int32, y: Int32) {
            let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
            for phase in [began] + Array(repeating: changed, count: 10) + [ended] {
                let isMoving = phase == changed
                guard let event = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                    wheel1: isMoving ? y : 0, wheel2: isMoving ? x : 0, wheel3: 0
                ) else { continue }
                event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                if let event = NSEvent(cgEvent: event) { shownPage?.scrollView?.scrollWheel(with: event) }
            }
        }
        func pinch(by magnification: Double, at place: NSPoint) {
            calendarBodyHost.handlePinch(.began, by: 0, at: place)
            calendarBodyHost.handlePinch(.moved, by: magnification, at: place)
            calendarBodyHost.handlePinch(.ended, by: 0, at: place)
        }
        func check(_ name: String, _ view: StudiumCalendarView, _ date: Date) {
            let days = StudiumLogic.visibleDays(view: view, date: date)
            if !isGridShowing(days) || calendarView != view { failures.append("\(name): \(visibleDays) instead of \(days)") }
        }

        let day = Date()
        showForDemo(.week, date: day)
        move(x: -30, y: 0)
        check("next week", .week, StudiumLogic.addDays(day, days: 7))
        // Both weeks go on from where the fingers have pulled them: 300 points to the left.
        let starts = calendarBodyHost.demoStarts, width = Double(calendarBodyHost.bounds.width)
        if !Motion.isReduced, starts.count != 2 || abs(starts[0] - (width - 300)) > 1 || abs(starts[1] + 300) > 1 {
            failures.append("jump at the turn: \(starts) of \(width)")
        }
        move(x: 30, y: 0)
        check("week before", .week, day)
        move(x: 0, y: -30)
        check("scrolling keeps the week", .week, day)
        move(x: -1, y: 0)
        check("a short way keeps the week", .week, day)
        pinch(by: -0.3, at: .zero)
        check("month", .month, day)
        view.layoutSubtreeIfNeeded()
        if let cell = shownPage?.monthCells.dropFirst(8).first {
            pinch(by: 0.3, at: cell.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: nil))
            check("week of the day under the fingers", .week, cell.date)
        } else {
            failures.append("no days in the month")
        }
        showForDemo(former.view, date: former.date)
        return failures
    }

    // MARK: - Grid Rendering

    private func buildWeek(on page: CalendarGridPage, around date: Date) {
        let days = StudiumLogic.weekDays(date)
        let todayKey = page.content.today
        let eventsByDay = StudiumLogic.groupEventsByDay(page.content.events)
        let docsByDay = StudiumLogic.groupDocumentsByDay(page.content.documents)

        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 0
        vStack.detachesHiddenViews = true
        vStack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: page.topAnchor),
            vStack.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            vStack.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            vStack.bottomAnchor.constraint(equalTo: page.bottomAnchor)
        ])

        let gutterWidth: CGFloat = 48

        // 1. Day header row
        let dayHeaderRow = CalendarGridRowView(gutterWidth: gutterWidth, showBottomBorder: true)
        dayHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(dayHeaderRow)
        dayHeaderRow.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true
        dayHeaderRow.heightAnchor.constraint(equalToConstant: 37).isActive = true
        page.headRows.append(dayHeaderRow)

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
            page.headRows.append(allDayRow)

            for dayEvents in allDayPerDay {
                let stack = NSStackView()
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 3
                stack.edgeInsets = NSEdgeInsets(top: 4, left: 3, bottom: 4, right: 3)

                for ev in dayEvents {
                    let chip = CalendarEventTile(
                        event: ev, kind: .line, isSelected: ev.id == selectedEventID
                    ) { [weak self] in
                        self?.selectEvent(ev)
                    }
                    page.register([(id: ev.id, view: chip)])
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
            page.headRows.append(docsRow)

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

        let timeScroll = CalendarScrollView(gestures: calendarBodyHost)
        timeScroll.drawsBackground = false
        timeScroll.hasVerticalScroller = true
        timeScroll.autohidesScrollers = true
        timeScroll.borderType = .noBorder
        timeScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        timeScroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        timeScroll.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(timeScroll)
        page.scrollView = timeScroll
        timeScroll.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true

        let docView = StudiumFlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        timeScroll.documentView = docView

        let gridRow = CalendarGridRowView(gutterWidth: gutterWidth, showBottomBorder: false)
        gridRow.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(gridRow)
        page.scrollingRow = gridRow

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
            page.register(colView.eventViews)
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
    }

    private func buildMonth(on page: CalendarGridPage, around date: Date) {
        let weeks = StudiumLogic.monthGrid(date)
        let todayKey = page.content.today
        let currentMonth = Calendar.current.component(.month, from: date)
        let eventsByDay = StudiumLogic.groupEventsByDay(page.content.events)
        let docsByDay = StudiumLogic.groupDocumentsByDay(page.content.documents)

        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 0
        vStack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: page.topAnchor),
            vStack.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            vStack.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            vStack.bottomAnchor.constraint(equalTo: page.bottomAnchor)
        ])

        // Weekday header
        let headRow = CalendarGridRowView(gutterWidth: 0, showBottomBorder: true)
        headRow.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(headRow)
        headRow.widthAnchor.constraint(equalTo: vStack.widthAnchor).isActive = true
        headRow.heightAnchor.constraint(equalToConstant: 28).isActive = true
        page.headRows.append(headRow)

        for wd in StudiumLogic.weekdaysShort {
            headRow.addColumnView(CalendarWeekdayCell(name: wd))
        }

        // Scrollable month weeks
        let scroll = CalendarScrollView(gestures: calendarBodyHost)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        vStack.addArrangedSubview(scroll)
        page.scrollView = scroll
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
            // Few weeks in a tall window fill the whole card.
            docView.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),

            weeksStack.topAnchor.constraint(equalTo: docView.topAnchor),
            weeksStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            weeksStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            weeksStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])

        for week in weeks {
            let weekRow = CalendarGridRowView(gutterWidth: 0, showBottomBorder: false)
            page.scrollingRow = page.scrollingRow ?? weekRow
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
                        self?.showView(.week)
                    },
                    onSelectEvent: { [weak self] ev in
                        self?.selectEvent(ev)
                    },
                    onOpenDocumentID: onOpenDocumentID
                )
                page.register(cell.eventViews)
                page.monthCells.append(cell)
                weekRow.addColumnView(cell)
            }
        }
    }
}

// MARK: - A Week or a Month

private final class CalendarGridPage: CalendarPage {
    /// Everything it is drawn from, apart from the selection.
    struct Content: Equatable {
        let view: StudiumCalendarView
        let days: CalendarMemory.Days
        let today: String
        let events: [StudiumEvent]
        let documents: [StudiumUnassignedDocument]
    }

    let content: Content
    var scrollView: NSScrollView?
    /// Several views can stand for one event, for example over more than one day.
    private(set) var eventViews: [Int: [CalendarEventTile]] = [:]
    /// Rows above the scrolling part, which leave room for its scroller (K4).
    var headRows: [CalendarGridRowView] = []
    var scrollingRow: CalendarGridRowView?
    var monthCells: [CalendarMonthDayCell] = []

    init(_ content: Content) {
        self.content = content
        super.init()
    }

    required init?(coder: NSCoder) { fatalError() }

    func register(_ views: [(id: Int, view: CalendarEventTile)]) {
        for entry in views {
            eventViews[entry.id, default: []].append(entry.view)
        }
    }

    func select(_ selectedID: Int?) {
        for (id, tiles) in eventViews {
            tiles.forEach { $0.isSelected = id == selectedID }
        }
    }

    /// Points from the top.
    var position: CGFloat { scrollView?.contentView.bounds.origin.y ?? 0 }

    func scroll(to position: CGFloat) {
        guard position != self.position, let scrollView = scrollView else { return }
        superview?.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let lowest = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: min(max(0, position), lowest)))
        scrollView.reflectScrolledClipView(clip)
    }

    /// K4: a scroller that is always visible takes its width from the scrolling part only. The rows
    /// above give up the same width, so the columns stay on top of each other.
    func followScroller() {
        guard let clip = scrollView?.contentView else { return }
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollerDidChange), name: NSView.frameDidChangeNotification, object: clip
        )
        scrollerDidChange()
    }

    @objc private func scrollerDidChange() {
        guard let scrollView = scrollView else { return }
        let width = max(0, scrollView.bounds.width - scrollView.contentView.frame.maxX)
        headRows.forEach { $0.trailingInset = width }
    }
}

// MARK: - Calendar Helper Views (No NSVisualEffectView)

private final class CalendarGridRowView: NSView {
    private var trailingConstraint: NSLayoutConstraint?
    /// Room for the scroller of the part below.
    var trailingInset: CGFloat = 0 {
        didSet { if trailingInset != oldValue { trailingConstraint?.constant = -trailingInset } }
    }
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

        let trailing = columnsStack.trailingAnchor.constraint(equalTo: trailingAnchor)
        trailingConstraint = trailing
        NSLayoutConstraint.activate([
            gutterView.topAnchor.constraint(equalTo: topAnchor),
            gutterView.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutterView.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutterView.widthAnchor.constraint(equalToConstant: gutterWidth),

            columnsStack.topAnchor.constraint(equalTo: topAnchor),
            columnsStack.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            trailing,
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

    func columnEdges(in other: NSView) -> [CGFloat] {
        columnsStack.arrangedSubviews.map { $0.convert($0.bounds, to: other).minX }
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

/// Head of a day in the week. Today is blue text only (K3); the tinted column below shows the rest.
private final class CalendarWeekDayHeaderCell: NSView {
    private let leftBorder = CALayer()

    init(weekday: String, dayText: String, isToday: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(leftBorder)

        let text = NSMutableAttributedString(string: weekday, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5),
            .foregroundColor: isToday ? RedesignTheme.accentText : RedesignTheme.textSecondary
        ])
        text.append(NSAttributedString(string: "  \(dayText)", attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .bold),
            .foregroundColor: isToday ? RedesignTheme.accentText : RedesignTheme.textPrimary
        ]))
        let label = NSTextField(labelWithAttributedString: text)
        label.alignment = .center
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 3)
        ])
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leftBorder.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        leftBorder.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}

/// `Mo` above a column of the month.
private final class CalendarWeekdayCell: NSView {
    init(name: String) {
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: name)
        label.font = NSFont.systemFont(ofSize: 12.5)
        label.textColor = RedesignTheme.textSecondary
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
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
    private var cards: [(item: StudiumPositionedEvent, view: CalendarEventTile)] = []

    var eventViews: [(id: Int, view: CalendarEventTile)] {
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
            let card = CalendarEventTile(
                event: item.event, kind: .block, isSelected: item.event.id == selectedEventID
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

/// A document without an event on its day.
private final class CalendarDocChip: PlainButton {
    private let hasProblem: Bool
    private let onClick: () -> Void
    private let label = NSTextField(labelWithString: "")
    private static let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)

    init(document: StudiumUnassignedDocument, onClick: @escaping () -> Void) {
        hasProblem = document.problem != nil
        self.onClick = onClick
        super.init(cornerRadius: 5)
        layer?.borderWidth = 1
        label.stringValue = document.title
        label.font = Self.font
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        let description = "\(document.title) · \(document.problem?.germanLabel ?? "ohne Termin")"
        toolTip = description
        setAccessibilityLabel(description)
        target = self
        action = #selector(clicked)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onClick() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: CalendarEventTile.lineHeight)
    }

    override func layout() {
        super.layout()
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(x: 6, y: (bounds.height - height) / 2, width: max(0, bounds.width - 12), height: height))
    }

    override func updateColors() {
        let appearance = effectiveAppearance
        let fill = hasProblem
            ? (isHovered ? RedesignTheme.danger.faded(0.18) : RedesignTheme.dangerSoft)
            : (isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill)
        layer?.backgroundColor = RedesignTheme.resolveCGColor(fill, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(
            hasProblem ? RedesignTheme.dangerBorder : RedesignTheme.borderSubtle, for: appearance
        )
        label.textColor = hasProblem ? RedesignTheme.danger : RedesignTheme.textSecondary
    }
}

private final class CalendarMonthDayCell: NSView {
    let date: Date
    private let inCurrentMonth: Bool
    private let isToday: Bool
    private let onOpenDayWeek: (Date) -> Void

    private let dateButton = RingButton()
    private let eventsStack = NSStackView()
    private(set) var eventViews: [(id: Int, view: CalendarEventTile)] = []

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
            let chip = CalendarEventTile(event: ev, kind: .line, isSelected: ev.id == selectedEventID) {
                onSelectEvent(ev)
            }
            eventViews.append((id: ev.id, view: chip))
            eventsStack.addArrangedSubview(chip)
            chip.widthAnchor.constraint(equalTo: eventsStack.widthAnchor).isActive = true
        }
        if let firstDoc = unassignedDocs.first {
            let docChip = CalendarDocChip(document: firstDoc) {
                onOpenDocumentID(firstDoc.id)
            }
            eventsStack.addArrangedSubview(docChip)
            docChip.widthAnchor.constraint(equalTo: eventsStack.widthAnchor).isActive = true
        }
        let hiddenCount = max(0, events.count - maxVisible) + max(0, unassignedDocs.count - 1)
        if hiddenCount > 0 {
            let more = RingButton()
            more.isBordered = false
            more.attributedTitle = NSAttributedString(string: "+\(hiddenCount) weitere", attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: RedesignTheme.textSecondary
            ])
            more.toolTip = "Alle Termine und Dokumente in der Woche zeigen"
            more.target = self
            more.action = #selector(dayClicked)
            eventsStack.addArrangedSubview(more)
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

        // As in the week, today is blue text on its tinted day (K3).
        let fg = isToday
            ? RedesignTheme.accentText
            : (inCurrentMonth ? RedesignTheme.textPrimary : RedesignTheme.textTertiary)
        dateButton.attributedTitle = NSAttributedString(
            string: dateButton.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: isToday ? .bold : .medium),
                .foregroundColor: fg
            ]
        )
    }
}
