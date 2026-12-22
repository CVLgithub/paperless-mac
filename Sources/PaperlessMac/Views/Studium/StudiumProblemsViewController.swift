import AppKit
import PaperlessCore

/// Studium Problems & Hints management view with 4 tabs:
/// Probleme, Hinweise, Ausgeblendet (Level 2), and Manuell (Level 2).
final class StudiumProblemsViewController: NSViewController {
    private enum Tab: Int, CaseIterable {
        case problems = 0
        case hints = 1
        case dismissed = 2
        case manual = 3

        var title: String {
            switch self {
            case .problems: return "Probleme"
            case .hints: return "Hinweise"
            case .dismissed: return "Ausgeblendet"
            case .manual: return "Manuell"
            }
        }

        var requiresLevel2: Bool {
            self == .dismissed || self == .manual
        }
    }

    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void
    private let onOpenSettings: () -> Void

    private var activeTab: Tab = .problems
    private var problemItems: [StudiumProblemItem] = []
    private var pendingEvents: [StudiumEvent] = []
    private var dismissedItems: [StudiumProblemItem] = []
    private var manualItems: [StudiumManualAssignment] = []
    /// Events to offer, by document. Nothing as long as they are loading.
    private var suggestions: [Int: [StudiumEvent]]?
    private var haveSuggestionsFailed = false
    private var busyDocumentIDs: Set<Int> = []
    private var busyEventIDs: Set<Int> = []
    private var loadGeneration: Int = 0

    /// One line of the list with everything its look depends on.
    private enum Row: Equatable {
        case header(title: String, count: Int, isWarning: Bool)
        case explanation(String)
        case empty(title: String, subtitle: String)
        case pending(StudiumEvent)
        case problem(StudiumProblemItem, CardDisplayMode, Offer, isLevel2: Bool)
        case manual(StudiumManualAssignment)

        enum Key: Hashable {
            case header(String), explanation, empty, event(Int), document(Int)
        }

        var key: Key {
            switch self {
            case .header(let title, _, _): return .header(title)
            case .explanation: return .explanation
            case .empty: return .empty
            case .pending(let event): return .event(event.id)
            case .problem(let item, _, _, _): return .document(item.document.id)
            case .manual(let item): return .document(item.document.id)
            }
        }
    }

    /// Events a card offers.
    private enum Offer: Equatable {
        case notNeeded, loading, failed
        case events([StudiumEvent])
    }

    private var shownRows: [Row]?
    private var rowViews: [NSView] = []

    // UI
    private let rootStack = NSStackView()
    private let serverBanner = StudiumServerBannerView()
    private let spinner = StudiumPageHeaderView.makeSpinner()
    private lazy var header = StudiumPageHeaderView(
        title: "Probleme",
        subtitle: NSTextField(labelWithString: "Was du einmal entscheiden oder korrigieren solltest"),
        controls: [
            spinner,
            StudiumPageHeaderView.makeButton(.refresh, toolTip: "Aktualisieren", target: self, action: #selector(refreshClicked)),
            StudiumPageHeaderView.makeButton(
                .settings, toolTip: "Studium-Einstellungen öffnen", target: self, action: #selector(settingsClicked)
            )
        ]
    )
    private let tabControl = PillSegmentedControl<Tab>(accessibilityLabel: "Anzeige")

    private let scrollView = OverlayScrollView()
    private let documentContainer = StudiumFlippedView()
    private let listStack = NSStackView()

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

    /// Runs by itself when the page opens and after every change of study data, so actions do not call it.
    func refresh() {
        updateBanner()
        loadGeneration += 1
        let gen = loadGeneration, version = state.studiumDataVersion
        spinner.startAnimation(nil)

        let isLevel2 = state.studiumApiState.isLevel2
        let group = DispatchGroup()

        // What fails to load keeps its last state.
        var loadedProblems: [StudiumProblemItem]?
        var loadedPending: [StudiumEvent]?
        var loadedDismissed: [StudiumProblemItem]?
        var loadedManual: [StudiumManualAssignment]?
        var firstError: String?

        group.enter()
        state.fetchStudiumProblems { result in
            switch result {
            case .success(let items): loadedProblems = items
            case .failure(let err): firstError = firstError ?? err.userMessage
            }
            group.leave()
        }

        group.enter()
        state.fetchStudiumPendingEvents { result in
            if case .success(let events) = result {
                loadedPending = events
            }
            group.leave()
        }

        if isLevel2 {
            group.enter()
            state.fetchStudiumDismissedHints { result in
                if case .success(let items) = result {
                    loadedDismissed = items
                }
                group.leave()
            }

            group.enter()
            state.fetchStudiumManualAssignments { result in
                if case .success(let items) = result {
                    loadedManual = items
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, gen == self.loadGeneration else { return }
            // Something has changed since then; the page loads again right away.
            guard version == self.state.studiumDataVersion else { return }
            self.spinner.stopAnimation(nil)
            if let err = firstError {
                self.state.showToast(err, isError: true)
            }
            if let items = loadedProblems { self.problemItems = items }
            if let events = loadedPending { self.pendingEvents = events }
            if let items = loadedDismissed { self.dismissedItems = items }
            if let items = loadedManual { self.manualItems = items }
            self.updateTabs()
            self.rebuildList()
            if loadedProblems != nil { self.loadSuggestions(generation: gen) }
        }
    }

    /// The cards appear without them first; what was offered before stays until the new ones are there.
    private func loadSuggestions(generation: Int) {
        state.fetchStudiumSuggestions(for: problemItems) { [weak self] found in
            guard let self = self, generation == self.loadGeneration else { return }
            self.haveSuggestionsFailed = found == nil
            if let found = found { self.suggestions = found }
            self.rebuildList()
        }
    }

    /// A failed request keeps what is shown, so data of the former account has to go right away,
    /// even while the page is hidden. Answers that are still on their way no longer count.
    @objc private func sessionDidChange() {
        loadGeneration += 1
        spinner.stopAnimation(nil)
        problemItems = []
        pendingEvents = []
        dismissedItems = []
        manualItems = []
        suggestions = nil
        haveSuggestionsFailed = false
        busyDocumentIDs = []
        busyEventIDs = []
        updateTabs()
        rebuildList()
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
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20)
        ])

        serverBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(serverBanner)
        serverBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        rootStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        tabControl.onSelect = { [weak self] in self?.showTab($0) }
        updateTabs()
        rootStack.addArrangedSubview(tabControl)

        // Scrollable content area
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        documentContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentContainer

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 12
        listStack.translatesAutoresizingMaskIntoConstraints = false
        documentContainer.addSubview(listStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: rootStack.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20 - Self.shadowRoom),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: Self.shadowRoom - 20),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),

            documentContainer.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentContainer.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentContainer.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentContainer.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            listStack.topAnchor.constraint(equalTo: documentContainer.topAnchor, constant: 8),
            // Room for the shadows of the cards.
            listStack.leadingAnchor.constraint(equalTo: documentContainer.leadingAnchor, constant: Self.shadowRoom),
            listStack.trailingAnchor.constraint(equalTo: documentContainer.trailingAnchor, constant: -Self.shadowRoom),
            listStack.bottomAnchor.constraint(equalTo: documentContainer.bottomAnchor, constant: -16)
        ])
    }

    // MARK: - Rendering

    private static let shadowRoom: CGFloat = 8

    private func updateTabs() {
        let split = StudiumLogic.splitProblemItems(problemItems)
        let isLevel2 = state.studiumApiState.isLevel2
        let counts: [Tab: Int] = [
            .problems: split.problems.count + pendingEvents.count,
            .hints: split.hints.count,
            .dismissed: dismissedItems.count,
            .manual: manualItems.count
        ]
        tabControl.update(segments: Tab.allCases.map { tab in
            let isMissing = tab.requiresLevel2 && !isLevel2
            let count = counts[tab] ?? 0
            return .init(
                value: tab, title: tab.title, count: isMissing ? nil : count,
                isWarningCount: tab == .problems && count > 0,
                toolTip: isMissing ? StudiumConstants.outdatedMessage : nil
            )
        }, selected: activeTab)
    }

    private func showTab(_ tab: Tab) {
        guard tab != activeTab else { return }
        activeTab = tab
        updateTabs()
        rebuildList()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Builds only the cards that look different now. The others stay, and with them the place in the
    /// list and the keyboard focus.
    private func rebuildList() {
        let rows = makeRows()
        if rows != shownRows { show(rows) }
        for (row, view) in zip(rows, rowViews) { (view as? StudiumProblemCardView)?.isBusy = isBusy(row) }
    }

    private func show(_ rows: [Row]) {
        let plan = KeyedRowPlan(from: shownRows ?? [], to: rows) { $0.key }
        let formerViews = rowViews
        var focus: (card: StudiumProblemCardView, position: StudiumProblemCardView.FocusPosition)?
        rowViews = zip(rows, plan.sources).map { row, source in
            switch source {
            case .kept(let index):
                return formerViews[index]
            case .built(let replaced):
                let view = makeView(for: row)
                if let card = view as? StudiumProblemCardView, let index = replaced,
                   let former = formerViews[index] as? StudiumProblemCardView {
                    // Cards find their height while they are laid out; until then the list must not get shorter.
                    card.startHeight = former.bounds.height
                    if let position = former.focusPosition { focus = (card, position) }
                }
                return view
            }
        }
        shownRows = rows

        for index in plan.removed {
            listStack.removeArrangedSubview(formerViews[index])
            formerViews[index].removeFromSuperview()
        }
        for (index, view) in rowViews.enumerated() {
            if index >= listStack.arrangedSubviews.count || listStack.arrangedSubviews[index] !== view {
                let isNew = view.superview == nil
                listStack.insertArrangedSubview(view, at: index)
                if isNew { pinWidth(of: view, in: rows[index]) }
            }
            listStack.setCustomSpacing(spacing(after: index, in: rows), after: view)
        }
        if let focus = focus { focus.card.restoreFocus(at: focus.position) }
    }

    private func makeRows() -> [Row] {
        let isLevel2 = state.studiumApiState.isLevel2
        if activeTab.requiresLevel2 && !isLevel2 {
            return [.empty(title: "Funktion erfordert Studium API Level 2", subtitle: StudiumConstants.outdatedMessage)]
        }

        func rows<Item: Equatable>(_ groups: [StudiumProblemGroup<Item>], _ card: (Item) -> Row) -> [Row] {
            groups.flatMap { group -> [Row] in
                let header = Row.header(title: group.title, count: group.items.count, isWarning: false)
                return [header] + group.items.map(card)
            }
        }
        let split = StudiumLogic.splitProblemItems(problemItems)

        switch activeTab {
        case .problems:
            var result: [Row] = []
            if !pendingEvents.isEmpty {
                result = [
                    .header(title: "Nachgetragene Termine", count: pendingEvents.count, isWarning: true),
                    .explanation(Self.pendingText)
                ] + pendingEvents.map { .pending($0) }
            }
            let groups = StudiumLogic.groupProblemsByModule(split.problems)
            if groups.isEmpty && pendingEvents.isEmpty {
                return [.empty(title: "Keine Probleme", subtitle: "Alle Mitschriften sind eindeutig einem Termin zugeordnet.")]
            }
            return result + rows(groups) { .problem($0, .problem, offer(for: $0), isLevel2: isLevel2) }

        case .hints:
            let groups = StudiumLogic.groupProblemsByModule(split.hints)
            if groups.isEmpty {
                return [.empty(title: "Keine Hinweise", subtitle: "Derzeit gibt es keine Datums-, Duplikat- oder Titel-Hinweise.")]
            }
            return [.explanation("Hinweise sind keine Fehler, die Zuordnung ist trotzdem gültig.")]
                + rows(groups) { .problem($0, .hint, .notNeeded, isLevel2: isLevel2) }

        case .dismissed:
            let groups = StudiumLogic.groupProblemsByModule(dismissedItems)
            if groups.isEmpty {
                return [.empty(title: "Keine ausgeblendeten Hinweise", subtitle: "Ausgeblendete Hinweise erscheinen hier und können jederzeit wieder eingeblendet werden.")]
            }
            return rows(groups) { .problem($0, .dismissed, .notNeeded, isLevel2: isLevel2) }

        case .manual:
            let groups = StudiumLogic.groupManualAssignmentsByModule(manualItems)
            if groups.isEmpty {
                return [.empty(title: "Keine manuellen Zuordnungen", subtitle: "Dokumente, die du selbst einem Termin oder „Ohne Termin“ zugeordnet hast, erscheinen hier.")]
            }
            return rows(groups) { .manual($0) }
        }
    }

    private static let pendingText = "Diese vergangenen Termine stehen erst jetzt im Kalender, nach schon nummerierten Terminen "
        + "ihrer Veranstaltung. Wähle einmal, welche Nummer sie bekommen."

    private func offer(for item: StudiumProblemItem) -> Offer {
        guard StudiumLogic.offersEvents(item.problem) else { return .notNeeded }
        if let found = suggestions?[item.document.id], !found.isEmpty { return .events(found) }
        if haveSuggestionsFailed { return .failed }
        return suggestions == nil ? .loading : .events([])
    }

    private func isBusy(_ row: Row) -> Bool {
        switch row {
        case .pending(let event): return busyEventIDs.contains(event.id)
        case .problem(let item, _, _, _): return busyDocumentIDs.contains(item.document.id)
        case .manual(let item): return busyDocumentIDs.contains(item.document.id)
        case .header, .explanation, .empty: return false
        }
    }

    private func makeView(for row: Row) -> NSView {
        switch row {
        case .header(let title, let count, let isWarning): return sectionHeader(title, count: count, isWarning: isWarning)
        case .explanation(let text): return explanationLabel(text)
        case .empty(let title, let subtitle): return StudiumProblemCardView(.init(title: title, meta: subtitle))
        case .pending(let event): return pendingEventCard(event)
        case .problem(let item, let mode, let offer, let isLevel2):
            return problemCard(item, mode: mode, offer: offer, isLevel2: isLevel2)
        case .manual(let item): return manualAssignmentCard(item)
        }
    }

    private func pinWidth(of view: NSView, in row: Row) {
        switch row {
        case .header: break
        case .explanation: view.widthAnchor.constraint(lessThanOrEqualTo: listStack.widthAnchor).isActive = true
        case .empty, .pending, .problem, .manual: view.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    /// More room above a new group than between its cards.
    private func spacing(after index: Int, in rows: [Row]) -> CGFloat {
        let next = index + 1 < rows.count ? rows[index + 1] : nil
        if case .header? = next { return 26 }
        switch rows[index] {
        case .header:
            if case .explanation? = next { return 4 }
            return 9
        case .explanation: return 9
        case .empty, .pending, .problem, .manual: return NSStackView.useDefaultSpacing
        }
    }

    private func sectionHeader(_ title: String, count: Int, isWarning: Bool) -> NSView {
        let label = NSTextField(labelWithString: "")
        label.setSectionTitle(title)
        let row = NSStackView(views: [label, StudiumChipView(text: "\(count)", tone: isWarning ? .warning : .neutral)])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    private func explanationLabel(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = RedesignTheme.fontMeta
        label.textColor = RedesignTheme.textSecondary
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    // MARK: - Cards

    private func button(
        _ title: String, _ style: RedesignTheme.ButtonStyle = .neutral, toolTip: String? = nil,
        onClick: @escaping () -> Void
    ) -> PillTextButton {
        let button = PillTextButton(title: title, style: style)
        button.onClick = onClick
        button.toolTip = toolTip
        return button
    }

    private func pendingEventCard(_ event: StudiumEvent) -> StudiumProblemCardView {
        let day = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(event))
        let module = event.series?.correspondentName ?? StudiumConstants.noModuleLabel
        return StudiumProblemCardView(.init(
            title: StudiumLogic.eventTitle(event),
            meta: "\(day), \(StudiumLogic.formatTimeRange(event)) · \(module)",
            actions: [
                button(
                    "Hinten anhängen",
                    toolTip: "Bekommt die nächste freie Nummer; die übrigen Nummern bleiben"
                ) { [weak self] in self?.resolvePendingEvent(event, action: .append) },
                button(
                    "Einsortieren", .primary,
                    toolTip: "Bekommt seinen Platz nach Datum; spätere Termine rücken bis zur nächsten freien Nummer weiter"
                ) { [weak self] in self?.resolvePendingEvent(event, action: .insert) }
            ]
        ))
    }

    private enum CardDisplayMode: Equatable {
        case problem
        case hint
        case dismissed
    }

    private func problemCard(
        _ item: StudiumProblemItem, mode: CardDisplayMode, offer: Offer, isLevel2: Bool
    ) -> StudiumProblemCardView {
        let id = item.document.id
        let hints = mode == .dismissed ? item.dismissedHints ?? [] : item.activeHints
        var offered: [StudiumEvent] = []
        if case .events(let found) = offer { offered = found }

        var content = StudiumProblemCardView.Content(
            title: item.document.title,
            onOpen: { [weak self] in self?.onOpenDocumentID(id) },
            meta: metaText(for: item.document, event: item.event)
        )
        if let problem = item.problem, mode != .dismissed {
            content.messages.append(.init(text: problem.explanation, isProblem: true))
        }
        content.messages += hints.map { .init(text: $0.explanation, isProblem: false) }
        if offer != .notNeeded {
            content.suggestions = offered.map { event in
                let pill = PillTextButton(
                    title: StudiumLogic.suggestionTitle(event, for: item.problem),
                    note: StudiumLogic.suggestionNote(event, documentId: id), style: .neutral
                )
                pill.toolTip = "Diesem Termin zuordnen"
                pill.onClick = { [weak self] in self?.assign(item.document, to: event) }
                return pill
            }
            if offer == .events([]) {
                content.note = item.problem == .ambiguous
                    ? "Kein passender Termin an diesem Tag."
                    : "Kein passender Termin \(StudiumLogic.dateCandidateWindowDays) Tage vor oder nach dem Datum."
            }
        }

        content.openButton = button("Dokument öffnen") { [weak self] in self?.onOpenDocumentID(id) }
        if !hints.isEmpty, isLevel2 {
            let title = mode == .dismissed ? "Wieder einblenden" : (hints.count == 1 ? "Hinweis ausblenden" : "Hinweise ausblenden")
            let change = PillTextButton(title: title, style: .neutral)
            change.onClick = { [weak self, weak change] in
                self?.changeHints(hints, of: item, isDismissing: mode != .dismissed, from: change)
            }
            content.actions.append(change)
        }
        if mode != .dismissed, item.activeHints.contains(.titleNumber), item.event != nil {
            content.actions.append(button(
                "Titel anpassen", toolTip: "Nummer im Titel an den Termin anpassen"
            ) { [weak self] in self?.renameDocument(id: id) })
        }
        if mode == .problem, item.problem != nil {
            content.actions.append(button(
                "Ohne Termin lassen", toolTip: "Das Dokument bleibt ohne Termin, das Problem verschwindet"
            ) { [weak self] in self?.assign(item.document, to: nil) })
        }
        // Blue only if there is nothing else to click; while the events are loading that is not known.
        let isMainAction = mode != .dismissed && offered.isEmpty && offer != .loading
        content.actions.append(button("Termin wählen …", isMainAction ? .primary : .neutral) { [weak self] in
            self?.chooseEvent(for: item.document, current: item.event)
        })
        return StudiumProblemCardView(content)
    }

    private func manualAssignmentCard(_ item: StudiumManualAssignment) -> StudiumProblemCardView {
        let id = item.document.id
        let manual = item.event.map { StudiumLogic.eventLongLabel($0) } ?? "Ohne Termin"
        var content = StudiumProblemCardView.Content(
            title: item.document.title,
            onOpen: { [weak self] in self?.onOpenDocumentID(id) },
            meta: metaText(for: item.document, event: nil),
            messages: [
                .init(text: "Manuell: \(manual)", isProblem: false),
                .init(text: "Automatisch: \(StudiumLogic.automaticText(for: item))", isProblem: false)
            ]
        )
        if item.same { content.titleChip = StudiumChipView(text: "Identisch", tone: .success, icon: .check) }
        content.openButton = button("Dokument öffnen") { [weak self] in self?.onOpenDocumentID(id) }
        content.actions = [
            button("Termin wählen …") { [weak self] in
                self?.chooseEvent(for: item.document, current: item.event)
            },
            button("Zurück auf Automatisch", .primary) { [weak self] in
                self?.resetManualAssignment(documentId: id)
            }
        ]
        return StudiumProblemCardView(content)
    }

    private func metaText(for document: StudiumDocumentSummary, event: StudiumEvent?) -> String {
        var parts = [document.correspondentName ?? "", DateFormatting.formatMediumGermanDate(document.created)]
        if let event = event { parts.append("Termin: \(StudiumLogic.eventLongLabel(event))") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func correspondentID(named name: String?) -> Int? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        return state.studiumModules.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.id
    }

    // MARK: - Actions

    @objc private func studiumDidChange() {
        updateBanner()
        updateTabs()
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

    private func chooseEvent(for document: StudiumDocumentSummary, current: StudiumEvent?) {
        let sheet = StudiumAssignSheetController(
            state: state,
            documentId: document.id,
            documentTitle: document.title,
            documentCreated: document.created,
            correspondentId: current?.series?.correspondent ?? correspondentID(named: document.correspondentName),
            currentEventId: current?.id
        ) { _ in }
        sheet.presentSheet(from: view.window)
    }

    /// One click: to one of the offered events, or to none at all.
    private func assign(_ document: StudiumDocumentSummary, to event: StudiumEvent?) {
        busyDocumentIDs.insert(document.id)
        rebuildList()
        state.setStudiumDocumentAssignment(documentId: document.id, eventId: event?.id, renameTitle: false) { [weak self] result in
            guard let self = self else { return }
            self.busyDocumentIDs.remove(document.id)
            switch result {
            case .success:
                self.state.showToast(
                    event.map { "Zugeordnet: \(StudiumLogic.eventTitle($0))" } ?? "Das Dokument bleibt ohne Termin."
                )
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.rebuildList()
            }
        }
    }

    /// Several hints are listed to choose from.
    private func changeHints(_ hints: [StudiumHint], of item: StudiumProblemItem, isDismissing: Bool, from anchor: NSView?) {
        guard hints.count > 1, let anchor = anchor else {
            guard let hint = hints.first else { return }
            if isDismissing { dismissHint(hint, for: item) } else { restoreHint(hint, for: item) }
            return
        }
        let menu = NSMenu()
        for hint in hints {
            let entry = HintMenuItem(title: hint.shortLabel) { [weak self] in
                if isDismissing { self?.dismissHint(hint, for: item) } else { self?.restoreHint(hint, for: item) }
            }
            entry.toolTip = hint.explanation
            menu.addItem(entry)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 4 : -4), in: anchor)
    }

    // MARK: - For the check in CI

    /// What a tab shows: cards, offered events, and whether everything has its own room.
    var demoState: (cards: Int, suggestions: Int, isTidy: Bool) {
        view.layoutSubtreeIfNeeded()
        let cards = listStack.arrangedSubviews.compactMap { $0 as? StudiumProblemCardView }
        return (
            cards.count, cards.reduce(0) { $0 + $1.suggestionCount },
            cards.allSatisfy { $0.isTidy } && tabControl.areSegmentsTidy && header.isTitleComplete
        )
    }

    func showTabForDemo(_ index: Int) {
        if let tab = Tab(rawValue: index) { showTab(tab) }
    }

    private func renameDocument(id: Int) {
        busyDocumentIDs.insert(id)
        rebuildList()

        state.renameStudiumDocument(documentId: id) { [weak self] result in
            guard let self = self else { return }
            self.busyDocumentIDs.remove(id)
            switch result {
            case .success:
                self.state.showToast("Dokumenttitel angepasst.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.rebuildList()
            }
        }
    }

    private func dismissHint(_ hint: StudiumHint, for item: StudiumProblemItem) {
        let docId = item.document.id
        busyDocumentIDs.insert(docId)
        rebuildList()

        var next = item.dismissedHints ?? []
        if !next.contains(hint) {
            next.append(hint)
        }
        state.setStudiumDismissedHints(documentId: docId, hints: next) { [weak self] result in
            guard let self = self else { return }
            self.busyDocumentIDs.remove(docId)
            switch result {
            case .success:
                self.state.showToast("Hinweis ausgeblendet.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.rebuildList()
            }
        }
    }

    private func restoreHint(_ hint: StudiumHint, for item: StudiumProblemItem) {
        let docId = item.document.id
        busyDocumentIDs.insert(docId)
        rebuildList()

        let next = (item.dismissedHints ?? []).filter { $0 != hint }
        state.setStudiumDismissedHints(documentId: docId, hints: next) { [weak self] result in
            guard let self = self else { return }
            self.busyDocumentIDs.remove(docId)
            switch result {
            case .success:
                self.state.showToast("Hinweis wieder eingeblendet.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.rebuildList()
            }
        }
    }

    private func resetManualAssignment(documentId: Int) {
        busyDocumentIDs.insert(documentId)
        rebuildList()

        state.resetStudiumDocumentAssignment(documentId: documentId) { [weak self] result in
            guard let self = self else { return }
            self.busyDocumentIDs.remove(documentId)
            switch result {
            case .success:
                self.state.showToast("Zuordnung auf Automatisch zurückgesetzt.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.rebuildList()
            }
        }
    }

    private func resolvePendingEvent(_ event: StudiumEvent, action: StudiumIndexAction) {
        busyEventIDs.insert(event.id)
        rebuildList()

        state.patchStudiumEvent(id: event.id, patch: StudiumEventPatch(indexAction: action)) { [weak self] result in
            guard let self = self else { return }
            self.busyEventIDs.remove(event.id)
            switch result {
            case .success:
                self.state.showToast("Terminnummer aktualisiert.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.rebuildList()
            }
        }
    }
}

private final class HintMenuItem: NSMenuItem {
    private let onPick: () -> Void

    init(title: String, onPick: @escaping () -> Void) {
        self.onPick = onPick
        super.init(title: title, action: #selector(picked), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func picked() { onPick() }
}
