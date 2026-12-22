import AppKit
import PaperlessCore

/// Studium Problems & Hints management view with 4 tabs:
/// Probleme, Hinweise, Ausgeblendet (Level 2), and Manuelle Zuordnungen (Level 2).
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
            case .manual: return "Manuelle Zuordnungen"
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
        let busyDocuments: Set<Int>
        let busyEvents: Set<Int>
    }
    private var shownList: ListContent?

    // UI
    private let rootStack = NSStackView()
    private let serverBanner = StudiumServerBannerView()
    private let titleLabel = NSTextField(labelWithString: "Studium · Probleme")
    private let subtitleLabel = NSTextField(labelWithString: "Offene Zuordnungen, Hinweise und manuelle Korrekturen")
    private let spinner = NSProgressIndicator()
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)
    private let settingsButton = PillIconButton(icon: .settings, title: "Einstellungen")

    private let tabsRow = NSStackView()
    private var tabButtons: [Tab: StudiumActionPillButton] = [:]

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
            self.updateTabButtons()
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
        busyDocumentIDs = []
        busyEventIDs = []
        updateTabButtons()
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

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(subtitleLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        refreshButton.toolTip = "Aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)

        settingsButton.toolTip = "Studium-Einstellungen öffnen"
        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)

        let rightStack = NSStackView(views: [spinner, refreshButton, settingsButton])
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 6
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rightStack)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            rightStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            rightStack.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            refreshButton.widthAnchor.constraint(equalToConstant: 30),
            refreshButton.heightAnchor.constraint(equalToConstant: 30),
            settingsButton.heightAnchor.constraint(equalToConstant: 30)
        ])

        // Tabs row
        tabsRow.orientation = .horizontal
        tabsRow.alignment = .centerY
        tabsRow.spacing = 6
        tabsRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(tabsRow)

        for tab in Tab.allCases {
            let btn = StudiumActionPillButton(title: tab.title, style: tab == .problems ? .activePill : .neutral)
            btn.tag = tab.rawValue
            btn.pillHeight = 28
            btn.horizontalPadding = 12
            btn.target = self
            btn.action = #selector(tabClicked(_:))
            tabButtons[tab] = btn
            tabsRow.addArrangedSubview(btn)
        }

        // Scrollable content area
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(scrollView)
        scrollView.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        documentContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentContainer

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 12
        listStack.translatesAutoresizingMaskIntoConstraints = false
        documentContainer.addSubview(listStack)

        NSLayoutConstraint.activate([
            documentContainer.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentContainer.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentContainer.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentContainer.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            listStack.topAnchor.constraint(equalTo: documentContainer.topAnchor, constant: 4),
            listStack.leadingAnchor.constraint(equalTo: documentContainer.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: documentContainer.trailingAnchor),
            listStack.bottomAnchor.constraint(equalTo: documentContainer.bottomAnchor, constant: -16)
        ])
    }

    // MARK: - Rendering

    private func updateTabButtons() {
        let split = StudiumLogic.splitProblemItems(problemItems)
        let isLevel2 = state.studiumApiState.isLevel2

        let problemCount = split.problems.count + pendingEvents.count
        let hintCount = split.hints.count
        let dismissedCount = dismissedItems.count
        let manualCount = manualItems.count

        let counts: [Tab: Int] = [
            .problems: problemCount,
            .hints: hintCount,
            .dismissed: dismissedCount,
            .manual: manualCount
        ]

        for tab in Tab.allCases {
            guard let btn = tabButtons[tab] else { continue }
            let count = counts[tab] ?? 0
            if tab.requiresLevel2 && !isLevel2 {
                btn.title = "\(tab.title) (API v2)"
                btn.isEnabled = false
                if btn.toolTip == nil { btn.toolTip = StudiumConstants.outdatedMessage }
            } else {
                btn.title = count > 0 ? "\(tab.title) (\(count))" : tab.title
                btn.isEnabled = true
                if btn.toolTip != nil { btn.toolTip = nil }
            }
            btn.pillStyle = (activeTab == tab) ? .activePill : .neutral
        }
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
                addSectionHeader("Termine mit offener Nummer", count: pendingEvents.count)
                for ev in pendingEvents {
                    let card = makePendingEventCard(ev)
                    listStack.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
            }

            let groups = StudiumLogic.groupProblemsByModule(split.problems)
            if groups.isEmpty && pendingEvents.isEmpty {
                addEmptyStateCard(title: "Keine offenen Probleme", subtitle: "Alle Mitschriften sind eindeutig einem Termin zugeordnet.")
                return
            }
            for group in groups {
                addSectionHeader(group.title, count: group.items.count)
                for item in group.items {
                    let card = makeProblemItemCard(item, mode: .problem)
                    listStack.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
            }

        case .hints:
            let groups = StudiumLogic.groupProblemsByModule(split.hints)
            if groups.isEmpty {
                addEmptyStateCard(title: "Keine aktiven Hinweise", subtitle: "Derzeit gibt es keine Datums-, Duplikat- oder Titel-Hinweise.")
                return
            }
            for group in groups {
                addSectionHeader(group.title, count: group.items.count)
                for item in group.items {
                    let card = makeProblemItemCard(item, mode: .hint)
                    listStack.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
            }

        case .dismissed:
            let groups = StudiumLogic.groupProblemsByModule(dismissedItems)
            if groups.isEmpty {
                addEmptyStateCard(title: "Keine ausgeblendeten Hinweise", subtitle: "Ausgeblendete Hinweise erscheinen hier und können jederzeit wieder eingeblendet werden.")
                return
            }
            for group in groups {
                addSectionHeader(group.title, count: group.items.count)
                for item in group.items {
                    let card = makeProblemItemCard(item, mode: .dismissed)
                    listStack.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
            }

        case .manual:
            let groups = StudiumLogic.groupManualAssignmentsByModule(manualItems)
            if groups.isEmpty {
                addEmptyStateCard(title: "Keine manuellen Zuordnungen", subtitle: "Dokumente, die manuell einem Termin oder „Ohne Termin“ zugeordnet wurden, erscheinen hier.")
                return
            }
            for group in groups {
                addSectionHeader(group.title, count: group.items.count)
                for item in group.items {
                    let card = makeManualAssignmentCard(item)
                    listStack.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
            }
        }
    }

    private func addSectionHeader(_ title: String, count: Int) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6

        let label = NSTextField(labelWithString: title)
        label.font = RedesignTheme.fontSectionTitle
        label.textColor = RedesignTheme.textPrimary

        let countChip = StudiumChipView(text: "\(count)", tone: .neutral)
        row.addArrangedSubview(label)
        row.addArrangedSubview(countChip)
        listStack.addArrangedSubview(row)
    }

    private func addEmptyStateCard(title: String, subtitle: String) {
        let card = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusMD)
        card.translatesAutoresizingMaskIntoConstraints = false

        let tLbl = NSTextField(labelWithString: title)
        tLbl.font = RedesignTheme.fontSectionTitle
        tLbl.textColor = RedesignTheme.textPrimary

        let sLbl = NSTextField(wrappingLabelWithString: subtitle)
        sLbl.font = RedesignTheme.fontMeta
        sLbl.textColor = RedesignTheme.textSecondary

        let stack = NSStackView(views: [tLbl, sLbl])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18)
        ])

        listStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
    }

    private func makePendingEventCard(_ event: StudiumEvent) -> NSView {
        let card = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.warningBorder, cornerRadius: RedesignTheme.radiusMD)
        card.translatesAutoresizingMaskIntoConstraints = false

        let dot = StudiumColorDotView(
            color: RedesignTheme.studiumColor(hex: StudiumLogic.seriesColor(event.series), fallbackID: event.series?.correspondent ?? event.id),
            diameter: 9
        )

        let titleLbl = NSTextField(labelWithString: StudiumLogic.eventTitle(event))
        titleLbl.font = RedesignTheme.fontRowTitle
        titleLbl.textColor = RedesignTheme.textPrimary

        let topRow = NSStackView(views: [dot, titleLbl, StudiumChipView(text: "Nummer offen", tone: .warning, icon: .clock)])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6

        let dateStr = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(event))
        let timeStr = StudiumLogic.formatTimeRange(event)
        let modStr = event.series?.correspondentName ?? StudiumConstants.noModuleLabel
        let metaLbl = NSTextField(labelWithString: "\(dateStr), \(timeStr) · \(modStr)")
        metaLbl.font = RedesignTheme.fontMeta
        metaLbl.textColor = RedesignTheme.textSecondary

        let isBusy = busyEventIDs.contains(event.id)
        let insertBtn = ProblemsClosureButton(title: "Chronologisch einfügen", style: .primary) { [weak self] in
            self?.resolvePendingEvent(event, action: .insert)
        }
        insertBtn.isEnabled = !isBusy

        let appendBtn = ProblemsClosureButton(title: "Hinten anhängen", style: .neutral) { [weak self] in
            self?.resolvePendingEvent(event, action: .append)
        }
        appendBtn.isEnabled = !isBusy

        let btnRow = NSStackView(views: [insertBtn, appendBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 6

        let stack = NSStackView(views: [topRow, metaLbl, btnRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
        return card
    }

    private enum CardDisplayMode {
        case problem
        case hint
        case dismissed
    }

    private func makeProblemItemCard(_ item: StudiumProblemItem, mode: CardDisplayMode) -> NSView {
        let border: NSColor = (mode == .problem) ? RedesignTheme.dangerBorder : RedesignTheme.borderSubtle
        let card = StudiumCardView(background: RedesignTheme.bgSurface, border: border, cornerRadius: RedesignTheme.radiusMD)
        card.translatesAutoresizingMaskIntoConstraints = false

        let docBtn = ProblemsLinkButton(title: item.document.title) { [weak self] in
            self?.onOpenDocumentID(item.document.id)
        }

        var metaParts = [DateFormatting.formatMediumGermanDate(item.document.created)]
        if let mod = item.document.correspondentName, !mod.isEmpty {
            metaParts.append(mod)
        }
        if let ev = item.event {
            metaParts.append("Termin: \(StudiumLogic.eventLongLabel(ev))")
        }
        let metaLbl = NSTextField(wrappingLabelWithString: metaParts.joined(separator: " · "))
        metaLbl.font = RedesignTheme.fontMeta
        metaLbl.textColor = RedesignTheme.textSecondary

        let stack = NSStackView(views: [docBtn, metaLbl])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        if let problem = item.problem {
            let probRow = NSStackView(views: [
                StudiumChipView(text: problem.germanLabel, tone: .danger, icon: .warning),
                makeWrappingNote(problem.explanation, color: RedesignTheme.danger)
            ])
            probRow.orientation = .horizontal
            probRow.alignment = .centerY
            probRow.spacing = 8
            stack.addArrangedSubview(probRow)
        }

        let isBusy = busyDocumentIDs.contains(item.document.id)
        let isLevel2 = state.studiumApiState.isLevel2

        if mode == .dismissed {
            let dismissedList = item.dismissedHints ?? []
            for hint in dismissedList {
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8
                row.addArrangedSubview(StudiumChipView(text: hint.shortLabel, tone: .neutral, tooltip: hint.explanation))
                row.addArrangedSubview(makeWrappingNote(hint.explanation, color: RedesignTheme.textSecondary))
                let restoreBtn = ProblemsClosureButton(title: "Wieder einblenden", style: .neutral) { [weak self] in
                    self?.restoreHint(hint, for: item)
                }
                restoreBtn.isEnabled = !isBusy
                row.addArrangedSubview(restoreBtn)
                stack.addArrangedSubview(row)
            }
        } else {
            for hint in item.activeHints {
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8
                row.addArrangedSubview(StudiumChipView(text: hint.shortLabel, tone: .warning, icon: .warning, tooltip: hint.explanation))
                row.addArrangedSubview(makeWrappingNote(hint.explanation, color: RedesignTheme.textPrimary))

                if isLevel2 {
                    let dismissBtn = ProblemsClosureButton(title: "Hinweis ausblenden", style: .neutral) { [weak self] in
                        self?.dismissHint(hint, for: item)
                    }
                    dismissBtn.isEnabled = !isBusy
                    row.addArrangedSubview(dismissBtn)
                }
                stack.addArrangedSubview(row)
            }
        }

        // Actions row
        let actionsRow = NSStackView()
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 6

        let assignBtn = ProblemsClosureButton(title: "Termin wählen…", style: .accentSoft) { [weak self] in
            self?.openAssignSheet(
                document: item.document,
                correspondentId: item.event?.series?.correspondent ?? self?.correspondentID(named: item.document.correspondentName),
                currentEventId: item.event?.id
            )
        }
        assignBtn.isEnabled = !isBusy
        actionsRow.addArrangedSubview(assignBtn)

        if item.activeHints.contains(.titleNumber) && item.event != nil {
            let renameBtn = ProblemsClosureButton(title: "Titel anpassen", style: .warning) { [weak self] in
                self?.renameDocument(id: item.document.id)
            }
            renameBtn.isEnabled = !isBusy
            actionsRow.addArrangedSubview(renameBtn)
        }

        stack.addArrangedSubview(actionsRow)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])

        return card
    }

    private func makeManualAssignmentCard(_ item: StudiumManualAssignment) -> NSView {
        let card = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusMD)
        card.translatesAutoresizingMaskIntoConstraints = false

        let docBtn = ProblemsLinkButton(title: item.document.title) { [weak self] in
            self?.onOpenDocumentID(item.document.id)
        }

        var metaParts = [DateFormatting.formatMediumGermanDate(item.document.created)]
        if let mod = item.document.correspondentName, !mod.isEmpty {
            metaParts.append(mod)
        }
        let metaLbl = NSTextField(labelWithString: metaParts.joined(separator: " · "))
        metaLbl.font = RedesignTheme.fontMeta
        metaLbl.textColor = RedesignTheme.textSecondary

        let currentText: String
        if let ev = item.event {
            currentText = "Manuell zugeordnet: \(StudiumLogic.eventLongLabel(ev))"
        } else {
            currentText = "Manuell zugeordnet: Ohne Termin"
        }
        let currentLbl = NSTextField(wrappingLabelWithString: currentText)
        currentLbl.font = RedesignTheme.fontCardTitle
        currentLbl.textColor = RedesignTheme.textPrimary

        let autoDesc = StudiumLogic.automaticText(for: item)
        let autoRow = NSStackView()
        autoRow.orientation = .horizontal
        autoRow.alignment = .centerY
        autoRow.spacing = 6

        let autoLbl = NSTextField(wrappingLabelWithString: "Automatik würde ergeben: \(autoDesc)")
        autoLbl.font = RedesignTheme.fontMeta
        autoLbl.textColor = RedesignTheme.textSecondary
        autoRow.addArrangedSubview(autoLbl)

        if item.same {
            autoRow.addArrangedSubview(StudiumChipView(text: "Identisch", tone: .success, icon: .check))
        }

        let isBusy = busyDocumentIDs.contains(item.document.id)
        let assignBtn = ProblemsClosureButton(title: "Termin wählen…", style: .neutral) { [weak self] in
            self?.openAssignSheet(
                document: item.document,
                correspondentId: item.event?.series?.correspondent ?? self?.correspondentID(named: item.document.correspondentName),
                currentEventId: item.event?.id
            )
        }
        assignBtn.isEnabled = !isBusy

        let resetBtn = ProblemsClosureButton(title: "Zurück auf Automatisch", style: .accentSoft) { [weak self] in
            self?.resetManualAssignment(documentId: item.document.id)
        }
        resetBtn.isEnabled = !isBusy

        let actionsRow = NSStackView(views: [resetBtn, assignBtn])
        actionsRow.orientation = .horizontal
        actionsRow.spacing = 6

        let stack = NSStackView(views: [docBtn, metaLbl, currentLbl, autoRow, actionsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])

        return card
    }

    private func makeWrappingNote(_ text: String, color: NSColor) -> NSTextField {
        let lbl = NSTextField(wrappingLabelWithString: text)
        lbl.font = RedesignTheme.fontMeta
        lbl.textColor = color
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return lbl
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
        updateTabButtons()
    }

    @objc private func tabClicked(_ sender: NSButton) {
        guard let tab = Tab(rawValue: sender.tag) else { return }
        activeTab = tab
        updateTabButtons()
        rebuildList()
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

    private func openAssignSheet(document: StudiumDocumentSummary, correspondentId: Int?, currentEventId: Int?) {
        let sheet = StudiumAssignSheetController(
            state: state,
            documentId: document.id,
            documentTitle: document.title,
            documentCreated: document.created,
            correspondentId: correspondentId,
            currentEventId: currentEventId
        ) { [weak self] _ in
            self?.refresh()
        }
        sheet.presentSheet(from: view.window)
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

// MARK: - Private Button Helpers

private final class ProblemsLinkButton: NSButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        isBordered = false
        alignment = .left
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: RedesignTheme.fontRowTitle,
                .foregroundColor: RedesignTheme.accentText
            ]
        )
        lineBreakMode = .byTruncatingTail
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { handler() }
}

private final class ProblemsClosureButton: NSButton {
    private let style: StudiumActionPillButton.Style
    private let handler: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, style: StudiumActionPillButton.Style, handler: @escaping () -> Void) {
        self.style = style
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        target = self
        action = #selector(clicked)
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 20, height: 26)
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1.0 : 0.48 }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyAppearance() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyAppearance() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyAppearance() }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.cornerRadius = 13

        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        let weight: NSFont.Weight

        switch style {
        case .primary:
            bg = isHovered ? RedesignTheme.accentHover : RedesignTheme.accent
            border = .clear
            fg = .white
            weight = .semibold
        case .accentSoft:
            bg = isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.28)
            fg = RedesignTheme.accentText
            weight = .semibold
        case .warning:
            bg = isHovered ? RedesignTheme.warning.faded(0.22) : RedesignTheme.warningSoft
            border = RedesignTheme.warningBorder
            fg = RedesignTheme.warning
            weight = .semibold
        default:
            bg = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.textPrimary
            weight = .medium
        }

        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        layer?.borderWidth = (style == .primary) ? 0 : 1
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: weight),
                .foregroundColor: fg
            ]
        )
    }

    @objc private func clicked() { handler() }
}
