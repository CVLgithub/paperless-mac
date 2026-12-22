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

    private struct ListContent: Equatable {
        let tab: Tab
        let isLevel2: Bool
        let problems: [StudiumProblemItem]
        let pending: [StudiumEvent]
        let dismissed: [StudiumProblemItem]
        let manual: [StudiumManualAssignment]
        let suggestions: [Int: [StudiumEvent]]?
        let haveSuggestionsFailed: Bool
        let busyDocuments: Set<Int>
        let busyEvents: Set<Int>
    }
    private var shownList: ListContent?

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

    func refresh() {
        updateBanner()
        loadGeneration += 1
        let gen = loadGeneration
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

    /// Builds the cards only if they would look different.
    private func rebuildList() {
        let content = ListContent(
            tab: activeTab,
            isLevel2: state.studiumApiState.isLevel2,
            problems: problemItems,
            pending: pendingEvents,
            dismissed: dismissedItems,
            manual: manualItems,
            suggestions: suggestions,
            haveSuggestionsFailed: haveSuggestionsFailed,
            busyDocuments: busyDocumentIDs,
            busyEvents: busyEventIDs
        )
        guard content != shownList else { return }
        shownList = content

        for view in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let isLevel2 = state.studiumApiState.isLevel2
        if activeTab.requiresLevel2 && !isLevel2 {
            addEmptyStateCard(title: "Funktion erfordert Studium API Level 2", subtitle: StudiumConstants.outdatedMessage)
            return
        }

        let split = StudiumLogic.splitProblemItems(problemItems)

        switch activeTab {
        case .problems:
            if !pendingEvents.isEmpty {
                addSectionHeader("Nachgetragene Termine", count: pendingEvents.count, isWarning: true, explanation: Self.pendingText)
                pendingEvents.forEach { addCard(pendingEventCard($0)) }
            }
            let groups = StudiumLogic.groupProblemsByModule(split.problems)
            if groups.isEmpty && pendingEvents.isEmpty {
                addEmptyStateCard(title: "Keine Probleme", subtitle: "Alle Mitschriften sind eindeutig einem Termin zugeordnet.")
            }
            show(groups) { problemCard($0, mode: .problem) }

        case .hints:
            let groups = StudiumLogic.groupProblemsByModule(split.hints)
            if groups.isEmpty {
                addEmptyStateCard(title: "Keine Hinweise", subtitle: "Derzeit gibt es keine Datums-, Duplikat- oder Titel-Hinweise.")
            } else {
                addExplanation("Hinweise sind keine Fehler, die Zuordnung ist trotzdem gültig.")
            }
            show(groups) { problemCard($0, mode: .hint) }

        case .dismissed:
            let groups = StudiumLogic.groupProblemsByModule(dismissedItems)
            if groups.isEmpty {
                addEmptyStateCard(title: "Keine ausgeblendeten Hinweise", subtitle: "Ausgeblendete Hinweise erscheinen hier und können jederzeit wieder eingeblendet werden.")
            }
            show(groups) { problemCard($0, mode: .dismissed) }

        case .manual:
            let groups = StudiumLogic.groupManualAssignmentsByModule(manualItems)
            if groups.isEmpty {
                addEmptyStateCard(title: "Keine manuellen Zuordnungen", subtitle: "Dokumente, die du selbst einem Termin oder „Ohne Termin“ zugeordnet hast, erscheinen hier.")
            }
            show(groups) { manualAssignmentCard($0) }
        }
    }

    private static let pendingText = "Diese vergangenen Termine stehen erst jetzt im Kalender, nach schon nummerierten Terminen "
        + "ihrer Veranstaltung. Wähle einmal, welche Nummer sie bekommen."

    private func show<Item: Equatable>(_ groups: [StudiumProblemGroup<Item>], card: (Item) -> NSView) {
        for group in groups {
            addSectionHeader(group.title, count: group.items.count)
            group.items.forEach { addCard(card($0)) }
        }
    }

    private func addCard(_ card: NSView) {
        listStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
    }

    private func addSectionHeader(_ title: String, count: Int, isWarning: Bool = false, explanation: String? = nil) {
        // More room above a new group than between its cards.
        if let last = listStack.arrangedSubviews.last { listStack.setCustomSpacing(26, after: last) }

        let label = NSTextField(labelWithString: "")
        label.setSectionTitle(title)
        let row = NSStackView(views: [label, StudiumChipView(text: "\(count)", tone: isWarning ? .warning : .neutral)])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        listStack.addArrangedSubview(row)
        guard let explanation = explanation else { return listStack.setCustomSpacing(9, after: row) }
        listStack.setCustomSpacing(4, after: row)
        addExplanation(explanation)
    }

    private func addExplanation(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = RedesignTheme.fontMeta
        label.textColor = RedesignTheme.textSecondary
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        listStack.addArrangedSubview(label)
        label.widthAnchor.constraint(lessThanOrEqualTo: listStack.widthAnchor).isActive = true
        listStack.setCustomSpacing(9, after: label)
    }

    private func addEmptyStateCard(title: String, subtitle: String) {
        addCard(StudiumProblemCardView(.init(title: title, meta: subtitle)))
    }

    // MARK: - Cards

    private func button(
        _ title: String, _ style: RedesignTheme.ButtonStyle = .neutral, isEnabled: Bool = true, toolTip: String? = nil,
        onClick: @escaping () -> Void
    ) -> PillTextButton {
        let button = PillTextButton(title: title, style: style)
        button.onClick = onClick
        button.isEnabled = isEnabled
        button.toolTip = toolTip
        return button
    }

    private func pendingEventCard(_ event: StudiumEvent) -> StudiumProblemCardView {
        let isFree = !busyEventIDs.contains(event.id)
        let day = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(event))
        let module = event.series?.correspondentName ?? StudiumConstants.noModuleLabel
        return StudiumProblemCardView(.init(
            title: StudiumLogic.eventTitle(event),
            meta: "\(day), \(StudiumLogic.formatTimeRange(event)) · \(module)",
            actions: [
                button(
                    "Hinten anhängen", isEnabled: isFree,
                    toolTip: "Bekommt die nächste freie Nummer; die übrigen Nummern bleiben"
                ) { [weak self] in self?.resolvePendingEvent(event, action: .append) },
                button(
                    "Einsortieren", .primary, isEnabled: isFree,
                    toolTip: "Bekommt seinen Platz nach Datum; spätere Termine rücken bis zur nächsten freien Nummer weiter"
                ) { [weak self] in self?.resolvePendingEvent(event, action: .insert) }
            ]
        ))
    }

    private enum CardDisplayMode {
        case problem
        case hint
        case dismissed
    }

    private func problemCard(_ item: StudiumProblemItem, mode: CardDisplayMode) -> StudiumProblemCardView {
        let id = item.document.id
        let isFree = !busyDocumentIDs.contains(id)
        let hints = mode == .dismissed ? item.dismissedHints ?? [] : item.activeHints
        let offered = suggestions?[id] ?? []
        let offersEvents = mode == .problem && StudiumLogic.offersEvents(item.problem)

        var content = StudiumProblemCardView.Content(
            title: item.document.title,
            onOpen: { [weak self] in self?.onOpenDocumentID(id) },
            meta: metaText(for: item.document, event: item.event)
        )
        if let problem = item.problem, mode != .dismissed {
            content.messages.append(.init(text: problem.explanation, isProblem: true))
        }
        content.messages += hints.map { .init(text: $0.explanation, isProblem: false) }
        if offersEvents {
            content.suggestions = offered.map { event in
                let pill = PillTextButton(
                    title: StudiumLogic.suggestionTitle(event, for: item.problem),
                    note: StudiumLogic.suggestionNote(event, documentId: id), style: .neutral
                )
                pill.isEnabled = isFree
                pill.toolTip = "Diesem Termin zuordnen"
                pill.onClick = { [weak self] in self?.assign(item.document, to: event) }
                return pill
            }
            if offered.isEmpty, suggestions != nil, !haveSuggestionsFailed {
                content.note = item.problem == .ambiguous
                    ? "Kein passender Termin an diesem Tag."
                    : "Kein passender Termin \(StudiumLogic.dateCandidateWindowDays) Tage vor oder nach dem Datum."
            }
        }

        content.actions.append(button("Dokument öffnen") { [weak self] in self?.onOpenDocumentID(id) })
        if !hints.isEmpty, state.studiumApiState.isLevel2 {
            let title = mode == .dismissed ? "Wieder einblenden" : (hints.count == 1 ? "Hinweis ausblenden" : "Hinweise ausblenden")
            let change = PillTextButton(title: title, style: .neutral)
            change.isEnabled = isFree
            change.onClick = { [weak self, weak change] in
                self?.changeHints(hints, of: item, isDismissing: mode != .dismissed, from: change)
            }
            content.actions.append(change)
        }
        if mode != .dismissed, item.activeHints.contains(.titleNumber), item.event != nil {
            content.actions.append(button(
                "Titel anpassen", isEnabled: isFree, toolTip: "Nummer im Titel an den Termin anpassen"
            ) { [weak self] in self?.renameDocument(id: id) })
        }
        if mode == .problem, item.problem != nil {
            content.actions.append(button(
                "Ohne Termin lassen", isEnabled: isFree, toolTip: "Das Dokument bleibt ohne Termin, das Problem verschwindet"
            ) { [weak self] in self?.assign(item.document, to: nil) })
        }
        // Blue only if there is nothing else to click; while the events are loading that is not known.
        let isLoadingEvents = offersEvents && suggestions == nil && !haveSuggestionsFailed
        let isMainAction = mode != .dismissed && offered.isEmpty && !isLoadingEvents
        content.actions.append(button("Termin wählen …", isMainAction ? .primary : .neutral, isEnabled: isFree) { [weak self] in
            self?.chooseEvent(for: item.document, current: item.event)
        })
        return StudiumProblemCardView(content)
    }

    private func manualAssignmentCard(_ item: StudiumManualAssignment) -> StudiumProblemCardView {
        let id = item.document.id
        let isFree = !busyDocumentIDs.contains(id)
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
        content.actions = [
            button("Dokument öffnen") { [weak self] in self?.onOpenDocumentID(id) },
            button("Termin wählen …", isEnabled: isFree) { [weak self] in
                self?.chooseEvent(for: item.document, current: item.event)
            },
            button("Zurück auf Automatisch", .primary, isEnabled: isFree) { [weak self] in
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
            guard let self = self else { return }
            self.state.studiumClient.loadApiState(force: true) { _ in
                DispatchQueue.main.async {
                    self.refresh()
                }
            }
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
        ) { [weak self] _ in
            self?.refresh()
        }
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
                self.refresh()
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
                self.refresh()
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
                self.refresh()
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
                self.refresh()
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
                self.refresh()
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
                self.refresh()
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
