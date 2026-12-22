import AppKit
import PaperlessCore

/// Scrollable 3-section Studium Settings view:
/// 1. Kalender-Synchronisation (status, manual sync, unmapped calendar entries)
/// 2. Serien (Veranstaltungsreihen) with CRUD + Level-2 dry-run preview alerts
/// 3. Vorlesungsfreie Zeiten with CRUD + Level-2 dry-run preview alerts
final class StudiumSettingsViewController: NSViewController {
    private let state: AppState

    private var syncState: StudiumSyncState?
    private var seriesList: [StudiumSeries] = []
    private var lectureFreePeriods: [StudiumLectureFreePeriod] = []
    private var isSyncing: Bool = false
    private var loadGeneration: Int = 0

    private struct SeriesRow: Equatable {
        let series: StudiumSeries
        let moduleName: String?
    }
    private var shownUnmapped: [StudiumUnmappedEvent] = []
    private var shownSeries: [SeriesRow]?
    private var shownPeriods: [StudiumLectureFreePeriod]?

    // Layout
    private let rootStack = NSStackView()
    private let serverBanner = StudiumServerBannerView()
    private let titleLabel = NSTextField(labelWithString: "Studium · Einstellungen")
    private let subtitleLabel = NSTextField(labelWithString: "Kalender-Synchronisation, Veranstaltungsreihen und vorlesungsfreie Zeiten")
    private let spinner = NSProgressIndicator()
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)

    private let scrollView = OverlayScrollView()
    private let documentContainer = StudiumFlippedView()
    private let sectionsStack = NSStackView()

    // Section 1: Sync
    private let syncCard = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusMD)
    private let syncStatusChip = StudiumChipView()
    private let syncFactsLabel = NSTextField(wrappingLabelWithString: "")
    private let syncErrorBox = StudiumCardView(background: RedesignTheme.dangerSoft, border: RedesignTheme.dangerBorder, cornerRadius: RedesignTheme.radiusXS)
    private let syncErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let syncNowButton = StudiumActionPillButton(title: "Jetzt synchronisieren", style: .primary, icon: .refresh)
    private let unmappedHeading = NSTextField(labelWithString: "Unzugeordnete Kalendereinträge")
    private let unmappedStack = NSStackView()

    // Section 2: Series
    private let seriesCard = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusMD)
    private let newSeriesButton = StudiumActionPillButton(title: "Neue Serie…", style: .accentSoft, icon: .plus)
    private let seriesListStack = NSStackView()

    // Section 3: Lecture-free periods
    private let periodsCard = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusMD)
    private let newPeriodButton = StudiumActionPillButton(title: "Hinzufügen…", style: .accentSoft, icon: .plus)
    private let periodsListStack = NSStackView()

    init(state: AppState) {
        self.state = state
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
        var loadedSync: StudiumSyncState?
        var loadedSeries: [StudiumSeries]?
        var loadedPeriods: [StudiumLectureFreePeriod]?
        var firstError: String?

        group.enter()
        state.fetchStudiumSyncState { result in
            switch result {
            case .success(let s): loadedSync = s
            case .failure(let err): firstError = firstError ?? err.userMessage
            }
            group.leave()
        }

        group.enter()
        state.fetchStudiumSeries { result in
            switch result {
            case .success(let list): loadedSeries = list
            case .failure(let err): firstError = firstError ?? err.userMessage
            }
            group.leave()
        }

        group.enter()
        state.fetchStudiumLectureFreePeriods { result in
            switch result {
            case .success(let list): loadedPeriods = list
            case .failure(let err): firstError = firstError ?? err.userMessage
            }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, gen == self.loadGeneration else { return }
            self.spinner.stopAnimation(nil)
            if let err = firstError {
                self.state.showToast(err, isError: true)
            }
            if let sync = loadedSync { self.syncState = sync }
            if let series = loadedSeries { self.seriesList = series }
            if let periods = loadedPeriods { self.lectureFreePeriods = periods }
            self.renderSyncSection()
            self.renderSeriesSection()
            self.renderPeriodsSection()
        }
    }

    /// A failed request keeps what is shown, so data of the former account has to go right away,
    /// even while the page is hidden. Answers that are still on their way no longer count.
    @objc private func sessionDidChange() {
        loadGeneration += 1
        spinner.stopAnimation(nil)
        syncState = nil
        isSyncing = false
        seriesList = []
        lectureFreePeriods = []
        renderSyncSection()
        renderSeriesSection()
        renderPeriodsSection()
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

        let rightControls = NSStackView(views: [spinner, refreshButton])
        rightControls.orientation = .horizontal
        rightControls.alignment = .centerY
        rightControls.spacing = 6
        rightControls.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rightControls)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            rightControls.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            rightControls.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            refreshButton.widthAnchor.constraint(equalToConstant: 30),
            refreshButton.heightAnchor.constraint(equalToConstant: 30)
        ])

        // Scrollable 3 sections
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

        sectionsStack.orientation = .vertical
        sectionsStack.alignment = .leading
        sectionsStack.spacing = 14
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false
        documentContainer.addSubview(sectionsStack)

        NSLayoutConstraint.activate([
            documentContainer.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentContainer.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentContainer.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentContainer.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            sectionsStack.topAnchor.constraint(equalTo: documentContainer.topAnchor, constant: 4),
            sectionsStack.leadingAnchor.constraint(equalTo: documentContainer.leadingAnchor),
            sectionsStack.trailingAnchor.constraint(equalTo: documentContainer.trailingAnchor),
            sectionsStack.bottomAnchor.constraint(equalTo: documentContainer.bottomAnchor, constant: -20)
        ])

        setupSyncSection()
        setupSeriesSection()
        setupPeriodsSection()
    }

    private func setupSyncSection() {
        syncCard.translatesAutoresizingMaskIntoConstraints = false
        sectionsStack.addArrangedSubview(syncCard)
        syncCard.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(labelWithString: "1. Kalender-Synchronisation")
        heading.font = RedesignTheme.fontSectionTitle
        heading.textColor = RedesignTheme.textPrimary
        heading.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(heading)

        syncStatusChip.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(syncStatusChip)

        syncNowButton.pillHeight = 28
        syncNowButton.target = self
        syncNowButton.action = #selector(syncNowClicked)
        syncNowButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(syncNowButton)

        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            heading.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            syncStatusChip.leadingAnchor.constraint(equalTo: heading.trailingAnchor, constant: 8),
            syncStatusChip.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            syncNowButton.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            syncNowButton.topAnchor.constraint(equalTo: header.topAnchor),
            syncNowButton.bottomAnchor.constraint(equalTo: header.bottomAnchor)
        ])

        syncFactsLabel.font = RedesignTheme.fontMeta
        syncFactsLabel.textColor = RedesignTheme.textSecondary

        syncErrorBox.isHidden = true
        syncErrorBox.translatesAutoresizingMaskIntoConstraints = false
        syncErrorLabel.font = RedesignTheme.fontMeta
        syncErrorLabel.textColor = RedesignTheme.danger
        syncErrorLabel.translatesAutoresizingMaskIntoConstraints = false
        syncErrorBox.addSubview(syncErrorLabel)
        NSLayoutConstraint.activate([
            syncErrorLabel.topAnchor.constraint(equalTo: syncErrorBox.topAnchor, constant: 8),
            syncErrorLabel.leadingAnchor.constraint(equalTo: syncErrorBox.leadingAnchor, constant: 10),
            syncErrorLabel.trailingAnchor.constraint(equalTo: syncErrorBox.trailingAnchor, constant: -10),
            syncErrorLabel.bottomAnchor.constraint(equalTo: syncErrorBox.bottomAnchor, constant: -8)
        ])

        unmappedHeading.font = RedesignTheme.fontCardTitle
        unmappedHeading.textColor = RedesignTheme.textPrimary
        unmappedHeading.isHidden = true

        unmappedStack.orientation = .vertical
        unmappedStack.alignment = .leading
        unmappedStack.spacing = 6
        unmappedStack.translatesAutoresizingMaskIntoConstraints = false

        let outer = NSStackView(views: [header, syncFactsLabel, syncErrorBox, unmappedHeading, unmappedStack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.detachesHiddenViews = true
        outer.translatesAutoresizingMaskIntoConstraints = false
        syncCard.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: syncCard.topAnchor, constant: 14),
            outer.leadingAnchor.constraint(equalTo: syncCard.leadingAnchor, constant: 16),
            outer.trailingAnchor.constraint(equalTo: syncCard.trailingAnchor, constant: -16),
            outer.bottomAnchor.constraint(equalTo: syncCard.bottomAnchor, constant: -14),

            header.widthAnchor.constraint(equalTo: outer.widthAnchor),
            syncErrorBox.widthAnchor.constraint(equalTo: outer.widthAnchor),
            unmappedStack.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
    }

    private func setupSeriesSection() {
        seriesCard.translatesAutoresizingMaskIntoConstraints = false
        sectionsStack.addArrangedSubview(seriesCard)
        seriesCard.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(labelWithString: "2. Serien (Veranstaltungsreihen)")
        heading.font = RedesignTheme.fontSectionTitle
        heading.textColor = RedesignTheme.textPrimary
        heading.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(heading)

        newSeriesButton.pillHeight = 28
        newSeriesButton.target = self
        newSeriesButton.action = #selector(newSeriesClicked)
        newSeriesButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(newSeriesButton)

        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            heading.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            newSeriesButton.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            newSeriesButton.topAnchor.constraint(equalTo: header.topAnchor),
            newSeriesButton.bottomAnchor.constraint(equalTo: header.bottomAnchor)
        ])

        seriesListStack.orientation = .vertical
        seriesListStack.alignment = .leading
        seriesListStack.spacing = 8
        seriesListStack.translatesAutoresizingMaskIntoConstraints = false

        let outer = NSStackView(views: [header, seriesListStack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.translatesAutoresizingMaskIntoConstraints = false
        seriesCard.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: seriesCard.topAnchor, constant: 14),
            outer.leadingAnchor.constraint(equalTo: seriesCard.leadingAnchor, constant: 16),
            outer.trailingAnchor.constraint(equalTo: seriesCard.trailingAnchor, constant: -16),
            outer.bottomAnchor.constraint(equalTo: seriesCard.bottomAnchor, constant: -14),

            header.widthAnchor.constraint(equalTo: outer.widthAnchor),
            seriesListStack.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
    }

    private func setupPeriodsSection() {
        periodsCard.translatesAutoresizingMaskIntoConstraints = false
        sectionsStack.addArrangedSubview(periodsCard)
        periodsCard.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(labelWithString: "3. Vorlesungsfreie Zeiten")
        heading.font = RedesignTheme.fontSectionTitle
        heading.textColor = RedesignTheme.textPrimary
        heading.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(heading)

        newPeriodButton.pillHeight = 28
        newPeriodButton.target = self
        newPeriodButton.action = #selector(newPeriodClicked)
        newPeriodButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(newPeriodButton)

        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            heading.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            newPeriodButton.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            newPeriodButton.topAnchor.constraint(equalTo: header.topAnchor),
            newPeriodButton.bottomAnchor.constraint(equalTo: header.bottomAnchor)
        ])

        periodsListStack.orientation = .vertical
        periodsListStack.alignment = .leading
        periodsListStack.spacing = 8
        periodsListStack.translatesAutoresizingMaskIntoConstraints = false

        let outer = NSStackView(views: [header, periodsListStack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.translatesAutoresizingMaskIntoConstraints = false
        periodsCard.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: periodsCard.topAnchor, constant: 14),
            outer.leadingAnchor.constraint(equalTo: periodsCard.leadingAnchor, constant: 16),
            outer.trailingAnchor.constraint(equalTo: periodsCard.trailingAnchor, constant: -16),
            outer.bottomAnchor.constraint(equalTo: periodsCard.bottomAnchor, constant: -14),

            header.widthAnchor.constraint(equalTo: outer.widthAnchor),
            periodsListStack.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
    }

    // MARK: - Rendering Sections

    private func renderSyncSection() {
        showUnmappedEvents(syncState?.unmapped ?? [])
        syncNowButton.isEnabled = !isSyncing
        syncNowButton.title = isSyncing ? "Synchronisiere …" : "Jetzt synchronisieren"

        guard let sync = syncState else {
            syncStatusChip.configure(text: "Unbekannt", tone: .neutral)
            syncFactsLabel.setText("Synchronisationsstatus wird geladen …")
            syncErrorBox.setIsHidden(true)
            return
        }

        syncStatusChip.configure(
            text: sync.enabled ? "Aktiviert" : "Deaktiviert",
            tone: sync.enabled ? .success : .neutral
        )

        let lastSuccessText = formatTimestamp(sync.lastSuccess)
        let lastAttemptText = formatTimestamp(sync.lastAttempt)
        syncFactsLabel.setText("Termine im Kalender: \(sync.eventCount) · Letzter Erfolg: \(lastSuccessText) · Letzter Versuch: \(lastAttemptText)")

        let errTrimmed = sync.lastError.trimmingCharacters(in: .whitespacesAndNewlines)
        if !errTrimmed.isEmpty { syncErrorLabel.setText("Letzter Fehler: \(errTrimmed)") }
        syncErrorBox.setIsHidden(errTrimmed.isEmpty)
    }

    private func showUnmappedEvents(_ entries: [StudiumUnmappedEvent]) {
        guard entries != shownUnmapped else { return }
        shownUnmapped = entries
        clearStack(unmappedStack)
        unmappedHeading.setIsHidden(entries.isEmpty)
        unmappedHeading.setText("Unzugeordnete Kalendereinträge (\(entries.count))")
        for entry in entries {
            let row = makeUnmappedRow(entry)
            unmappedStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: unmappedStack.widthAnchor).isActive = true
        }
    }

    private func makeUnmappedRow(_ entry: StudiumUnmappedEvent) -> NSView {
        let card = StudiumCardView(background: RedesignTheme.bgSurfaceSubtle, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusXS)
        card.translatesAutoresizingMaskIntoConstraints = false

        let nameLbl = NSTextField(labelWithString: entry.summary)
        nameLbl.font = RedesignTheme.fontCardTitle
        nameLbl.textColor = RedesignTheme.textPrimary
        nameLbl.lineBreakMode = .byTruncatingTail
        nameLbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(nameLbl)

        let slot = StudiumLogic.describeRuleSlot(weekday: entry.weekday, startTime: entry.startTime)
        let metaLbl = NSTextField(labelWithString: "\(slot) · \(entry.count)× im Kalender")
        metaLbl.font = RedesignTheme.fontMicro
        metaLbl.textColor = RedesignTheme.textSecondary
        metaLbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(metaLbl)

        let createBtn = SettingsClosureButton(title: "Als Serie anlegen…", style: .accentSoft) { [weak self] in
            self?.openSeriesEditor(existing: nil, prefillUnmapped: entry)
        }
        createBtn.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(createBtn)

        NSLayoutConstraint.activate([
            nameLbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            nameLbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            nameLbl.trailingAnchor.constraint(lessThanOrEqualTo: createBtn.leadingAnchor, constant: -10),

            metaLbl.topAnchor.constraint(equalTo: nameLbl.bottomAnchor, constant: 2),
            metaLbl.leadingAnchor.constraint(equalTo: nameLbl.leadingAnchor),
            metaLbl.trailingAnchor.constraint(lessThanOrEqualTo: createBtn.leadingAnchor, constant: -10),
            metaLbl.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),

            createBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            createBtn.centerYAnchor.constraint(equalTo: card.centerYAnchor)
        ])
        return card
    }

    private func renderSeriesSection() {
        let content = seriesList.map {
            SeriesRow(series: $0, moduleName: state.correspondentName(for: $0.correspondent))
        }
        guard content != shownSeries else { return }
        shownSeries = content
        clearStack(seriesListStack)

        if seriesList.isEmpty {
            let empty = NSTextField(labelWithString: "Noch keine Veranstaltungsreihen angelegt.")
            empty.font = RedesignTheme.fontMeta
            empty.textColor = RedesignTheme.textTertiary
            seriesListStack.addArrangedSubview(empty)
            return
        }

        let sorted = seriesList.sorted { lhs, rhs in
            let mL = lhs.correspondentName ?? state.correspondentName(for: lhs.correspondent) ?? ""
            let mR = rhs.correspondentName ?? state.correspondentName(for: rhs.correspondent) ?? ""
            if mL != mR { return mL.localizedCaseInsensitiveCompare(mR) == .orderedAscending }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        for series in sorted {
            let row = makeSeriesRow(series)
            seriesListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: seriesListStack.widthAnchor).isActive = true
        }
    }

    private func makeSeriesRow(_ series: StudiumSeries) -> NSView {
        let card = StudiumCardView(background: RedesignTheme.bgSurfaceSubtle, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusSM)
        card.translatesAutoresizingMaskIntoConstraints = false

        let dot = StudiumColorDotView(
            color: RedesignTheme.studiumColor(hex: series.color, fallbackID: series.correspondent),
            diameter: 10
        )
        card.addSubview(dot)

        let moduleName = series.correspondentName ?? state.correspondentName(for: series.correspondent) ?? StudiumConstants.noModuleLabel
        let short = StudiumLogic.seriesDisplayShortName(shortName: series.shortName, code: series.code, name: series.name)
        let titleText = short.isEmpty || short == series.name
            ? "\(moduleName) · \(series.name)"
            : "\(moduleName) · \(short) – \(series.name)"

        let titleLbl = NSTextField(labelWithString: titleText)
        titleLbl.font = RedesignTheme.fontRowTitle
        titleLbl.textColor = RedesignTheme.textPrimary
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(titleLbl)

        let chipsRow = NSStackView()
        chipsRow.orientation = .horizontal
        chipsRow.alignment = .centerY
        chipsRow.spacing = 5
        chipsRow.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(chipsRow)

        let ruleCount = series.rules.count
        chipsRow.addArrangedSubview(StudiumChipView(
            text: ruleCount == 1 ? "1 Regel" : "\(ruleCount) Regeln",
            tone: .neutral
        ))
        chipsRow.addArrangedSubview(StudiumChipView(
            text: series.requiresDocument ? "Dokument-Pflicht" : "Kein Dokument nötig",
            tone: series.requiresDocument ? .accent : .neutral
        ))
        chipsRow.addArrangedSubview(StudiumChipView(
            text: series.assignBy.germanLabel,
            tone: .neutral
        ))
        if let defAtt = series.defaultAttendance {
            chipsRow.addArrangedSubview(StudiumChipView(
                text: "Standard: \(defAtt.germanLabel)",
                tone: defAtt == .present ? .success : .warning
            ))
        }

        let editBtn = SettingsClosureButton(title: "Bearbeiten", style: .neutral) { [weak self] in
            self?.openSeriesEditor(existing: series, prefillUnmapped: nil)
        }
        let deleteBtn = SettingsClosureButton(title: "Löschen", style: .danger) { [weak self] in
            self?.requestDeleteSeries(series)
        }

        let btnStack = NSStackView(views: [editBtn, deleteBtn])
        btnStack.orientation = .horizontal
        btnStack.spacing = 6
        btnStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(btnStack)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            dot.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),

            titleLbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            titleLbl.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: btnStack.leadingAnchor, constant: -10),

            chipsRow.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 6),
            chipsRow.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            chipsRow.trailingAnchor.constraint(lessThanOrEqualTo: btnStack.leadingAnchor, constant: -10),
            chipsRow.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9),

            btnStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            btnStack.centerYAnchor.constraint(equalTo: card.centerYAnchor)
        ])

        return card
    }

    private func renderPeriodsSection() {
        guard lectureFreePeriods != shownPeriods else { return }
        shownPeriods = lectureFreePeriods
        clearStack(periodsListStack)

        if lectureFreePeriods.isEmpty {
            let empty = NSTextField(labelWithString: "Keine vorlesungsfreien Zeiten eingetragen.")
            empty.font = RedesignTheme.fontMeta
            empty.textColor = RedesignTheme.textTertiary
            periodsListStack.addArrangedSubview(empty)
            return
        }

        let sorted = lectureFreePeriods.sorted { $0.startDate < $1.startDate }
        for period in sorted {
            let row = makePeriodRow(period)
            periodsListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: periodsListStack.widthAnchor).isActive = true
        }
    }

    private func makePeriodRow(_ period: StudiumLectureFreePeriod) -> NSView {
        let card = StudiumCardView(background: RedesignTheme.bgSurfaceSubtle, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusSM)
        card.translatesAutoresizingMaskIntoConstraints = false

        let nameLbl = NSTextField(labelWithString: period.label)
        nameLbl.font = RedesignTheme.fontRowTitle
        nameLbl.textColor = RedesignTheme.textPrimary
        nameLbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(nameLbl)

        let rangeStr = "\(DateFormatting.formatMediumGermanDate(period.startDate)) – \(DateFormatting.formatMediumGermanDate(period.endDate))"
        let rangeLbl = NSTextField(labelWithString: rangeStr)
        rangeLbl.font = RedesignTheme.fontMeta
        rangeLbl.textColor = RedesignTheme.textSecondary
        rangeLbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(rangeLbl)

        let editBtn = SettingsClosureButton(title: "Bearbeiten", style: .neutral) { [weak self] in
            self?.openPeriodEditor(existing: period)
        }
        let deleteBtn = SettingsClosureButton(title: "Löschen", style: .danger) { [weak self] in
            self?.requestDeletePeriod(period)
        }

        let btnStack = NSStackView(views: [editBtn, deleteBtn])
        btnStack.orientation = .horizontal
        btnStack.spacing = 6
        btnStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(btnStack)

        NSLayoutConstraint.activate([
            nameLbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            nameLbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            nameLbl.trailingAnchor.constraint(lessThanOrEqualTo: btnStack.leadingAnchor, constant: -10),

            rangeLbl.topAnchor.constraint(equalTo: nameLbl.bottomAnchor, constant: 2),
            rangeLbl.leadingAnchor.constraint(equalTo: nameLbl.leadingAnchor),
            rangeLbl.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9),

            btnStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            btnStack.centerYAnchor.constraint(equalTo: card.centerYAnchor)
        ])

        return card
    }

    // MARK: - Actions & Dry-Run Preview Flow

    @objc private func studiumDidChange() {
        updateBanner()
    }

    @objc private func refreshClicked() {
        refresh()
    }

    @objc private func syncNowClicked() {
        guard !isSyncing else { return }
        isSyncing = true
        renderSyncSection()

        state.runStudiumSync { [weak self] result in
            guard let self = self else { return }
            self.isSyncing = false
            switch result {
            case .success(let updated):
                self.syncState = updated
                self.state.showToast("Kalender-Synchronisation abgeschlossen.")
                self.refresh()
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                self.renderSyncSection()
            }
        }
    }

    @objc private func newSeriesClicked() {
        openSeriesEditor(existing: nil, prefillUnmapped: nil)
    }

    @objc private func newPeriodClicked() {
        openPeriodEditor(existing: nil)
    }

    private func openSeriesEditor(existing: StudiumSeries?, prefillUnmapped: StudiumUnmappedEvent?) {
        let editor = StudiumSeriesEditorSheetController(
            state: state,
            existing: existing,
            prefillUnmapped: prefillUnmapped
        ) { [weak self] payload in
            self?.confirmAndSaveSeries(existing: existing, payload: payload)
        }
        editor.presentSheet(from: view.window)
    }

    private func confirmAndSaveSeries(existing: StudiumSeries?, payload: StudiumSeriesPayload) {
        let executeSave = { [weak self] in
            guard let self = self else { return }
            if let existing = existing {
                self.state.updateStudiumSeries(id: existing.id, payload) { result in
                    switch result {
                    case .success:
                        self.state.showToast("Serie gespeichert.")
                        self.refresh()
                    case .failure(let err):
                        self.state.showToast(err.userMessage, isError: true)
                    }
                }
            } else {
                self.state.createStudiumSeries(payload) { result in
                    switch result {
                    case .success:
                        self.state.showToast("Neue Serie angelegt.")
                        self.refresh()
                    case .failure(let err):
                        self.state.showToast(err.userMessage, isError: true)
                    }
                }
            }
        }

        guard state.studiumApiState.isLevel2 else {
            executeSave()
            return
        }

        let handlePreview: (Result<StudiumPreview?, PaperlessAPIError>) -> Void = { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let maybePreview):
                guard let preview = maybePreview else {
                    executeSave()
                    return
                }
                let summary = StudiumLogic.summarizePreview(preview)
                if summary.hasChanges {
                    self.presentPreviewConfirmation(
                        title: existing == nil ? "Serie anlegen?" : "Änderungen an Serie speichern?",
                        summary: summary,
                        confirmTitle: "Trotzdem speichern",
                        isDestructive: false,
                        onConfirm: executeSave
                    )
                } else {
                    executeSave()
                }
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
            }
        }

        if let existing = existing {
            state.previewUpdateStudiumSeries(id: existing.id, payload, completion: handlePreview)
        } else {
            state.previewCreateStudiumSeries(payload, completion: handlePreview)
        }
    }

    private func requestDeleteSeries(_ series: StudiumSeries) {
        let executeDelete = { [weak self] in
            guard let self = self else { return }
            self.state.deleteStudiumSeries(id: series.id) { result in
                switch result {
                case .success:
                    self.state.showToast("Serie „\(series.name)“ gelöscht.")
                    self.refresh()
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        }

        if state.studiumApiState.isLevel2 {
            state.previewDeleteStudiumSeries(id: series.id) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let maybePreview):
                    let summary = maybePreview.map { StudiumLogic.summarizePreview($0) }
                    self.presentDeleteConfirmation(
                        title: "Serie „\(series.name)“ wirklich löschen?",
                        summary: summary,
                        onConfirm: executeDelete
                    )
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        } else {
            presentDeleteConfirmation(
                title: "Serie „\(series.name)“ wirklich löschen?",
                summary: nil,
                onConfirm: executeDelete
            )
        }
    }

    private func openPeriodEditor(existing: StudiumLectureFreePeriod?) {
        let editor = StudiumLectureFreeEditorSheetController(existing: existing) { [weak self] payload in
            self?.confirmAndSavePeriod(existing: existing, payload: payload)
        }
        editor.presentSheet(from: view.window)
    }

    private func confirmAndSavePeriod(existing: StudiumLectureFreePeriod?, payload: StudiumLectureFreePeriodPayload) {
        let executeSave = { [weak self] in
            guard let self = self else { return }
            if let existing = existing {
                self.state.updateStudiumLectureFreePeriod(id: existing.id, payload) { result in
                    switch result {
                    case .success:
                        self.state.showToast("Vorlesungsfreie Zeit gespeichert.")
                        self.refresh()
                    case .failure(let err):
                        self.state.showToast(err.userMessage, isError: true)
                    }
                }
            } else {
                self.state.createStudiumLectureFreePeriod(payload) { result in
                    switch result {
                    case .success:
                        self.state.showToast("Vorlesungsfreie Zeit hinzugefügt.")
                        self.refresh()
                    case .failure(let err):
                        self.state.showToast(err.userMessage, isError: true)
                    }
                }
            }
        }

        guard state.studiumApiState.isLevel2 else {
            executeSave()
            return
        }

        let handlePreview: (Result<StudiumPreview?, PaperlessAPIError>) -> Void = { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let maybePreview):
                guard let preview = maybePreview else {
                    executeSave()
                    return
                }
                let summary = StudiumLogic.summarizePreview(preview)
                if summary.hasChanges {
                    self.presentPreviewConfirmation(
                        title: existing == nil ? "Vorlesungsfreie Zeit hinzufügen?" : "Vorlesungsfreie Zeit ändern?",
                        summary: summary,
                        confirmTitle: "Trotzdem speichern",
                        isDestructive: false,
                        onConfirm: executeSave
                    )
                } else {
                    executeSave()
                }
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
            }
        }

        if let existing = existing {
            if state.isDemoMode {
                let preview = state.studiumDemoStore.previewUpdateLectureFreePeriod(id: existing.id, payload)
                handlePreview(.success(preview))
            } else {
                state.studiumClient.previewUpdateLectureFreePeriod(id: existing.id, payload) { res in
                    DispatchQueue.main.async { handlePreview(res) }
                }
            }
        } else {
            state.previewCreateStudiumLectureFreePeriod(payload, completion: handlePreview)
        }
    }

    private func requestDeletePeriod(_ period: StudiumLectureFreePeriod) {
        let executeDelete = { [weak self] in
            guard let self = self else { return }
            self.state.deleteStudiumLectureFreePeriod(id: period.id) { result in
                switch result {
                case .success:
                    self.state.showToast("Zeitraum „\(period.label)“ gelöscht.")
                    self.refresh()
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        }

        if state.studiumApiState.isLevel2 {
            state.previewDeleteStudiumLectureFreePeriod(id: period.id) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let maybePreview):
                    let summary = maybePreview.map { StudiumLogic.summarizePreview($0) }
                    self.presentDeleteConfirmation(
                        title: "Vorlesungsfreie Zeit „\(period.label)“ löschen?",
                        summary: summary,
                        onConfirm: executeDelete
                    )
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        } else {
            presentDeleteConfirmation(
                title: "Vorlesungsfreie Zeit „\(period.label)“ löschen?",
                summary: nil,
                onConfirm: executeDelete
            )
        }
    }

    private func presentPreviewConfirmation(
        title: String,
        summary: StudiumPreviewSummary,
        confirmTitle: String,
        isDestructive: Bool,
        onConfirm: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = isDestructive ? .critical : .warning
        alert.messageText = title
        alert.informativeText = summary.summaryText
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Abbrechen")

        if let win = view.window {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn {
                    onConfirm()
                }
            }
        } else {
            if alert.runModal() == .alertFirstButtonReturn {
                onConfirm()
            }
        }
    }

    private func presentDeleteConfirmation(
        title: String,
        summary: StudiumPreviewSummary?,
        onConfirm: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        if let summary = summary {
            alert.informativeText = summary.summaryText
        } else {
            alert.informativeText = "Dieser Vorgang kann nicht rückgängig gemacht werden."
        }
        alert.addButton(withTitle: "Löschen")
        alert.addButton(withTitle: "Abbrechen")

        if let win = view.window {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn {
                    onConfirm()
                }
            }
        } else {
            if alert.runModal() == .alertFirstButtonReturn {
                onConfirm()
            }
        }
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

    private func formatTimestamp(_ raw: String?) -> String {
        guard let raw = raw, !raw.isEmpty else { return "Noch nie" }
        guard let date = DateFormatting.parsePaperlessDate(raw) else { return raw }
        return Self.timestampFormatter.string(from: date)
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy, HH:mm"
        return formatter
    }()

    private func clearStack(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }
}

// MARK: - Private Series Editor Sheet

private final class StudiumSeriesEditorSheetController: NSWindowController {
    private static var activeSheets: [ObjectIdentifier: StudiumSeriesEditorSheetController] = [:]

    private let state: AppState
    private let existing: StudiumSeries?
    private let onSubmit: (StudiumSeriesPayload) -> Void

    private var rules: [StudiumSeriesRule]
    private var selectedDocTypes: Set<Int>
    private var selectedTags: Set<Int>

    private let modulePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let nameField = NSTextField()
    private let shortNameField = NSTextField()
    private let codeField = NSTextField()
    private let titleCodesField = NSTextField()
    private let colorWell = NSColorWell()
    private let useModuleColorCheckbox = NSButton(checkboxWithTitle: "Modulfarbe verwenden", target: nil, action: nil)
    private let startNumberSegment = NSSegmentedControl(labels: ["00", "01"], trackingMode: .selectOne, target: nil, action: nil)
    private let numberPreviewLabel = NSTextField(labelWithString: "")
    private let assignByPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let requiresDocCheckbox = NSButton(checkboxWithTitle: "Dokument erforderlich (sonst Lücke)", target: nil, action: nil)
    private let defaultAttendancePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let noteImpliesPresentCheckbox = NSButton(checkboxWithTitle: "Mitschrift zählt automatisch als anwesend", target: nil, action: nil)
    private let rulesStack = NSStackView()
    private let newRuleSummaryField = NSTextField()
    private let newRuleWeekdayPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let newRuleTimeField = NSTextField()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(
        state: AppState,
        existing: StudiumSeries?,
        prefillUnmapped: StudiumUnmappedEvent?,
        onSubmit: @escaping (StudiumSeriesPayload) -> Void
    ) {
        self.state = state
        self.existing = existing
        self.onSubmit = onSubmit

        if let existing = existing {
            self.rules = existing.rules
            self.selectedDocTypes = Set(existing.noteDocumentTypes)
            self.selectedTags = Set(existing.noteTags)
        } else if let unmapped = prefillUnmapped {
            self.rules = [StudiumSeriesRule(summary: unmapped.summary, weekday: unmapped.weekday, startTime: unmapped.startTime)]
            self.selectedDocTypes = []
            self.selectedTags = []
        } else {
            self.rules = []
            self.selectedDocTypes = []
            self.selectedTags = []
        }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = existing == nil ? "Neue Serie anlegen" : "Serie bearbeiten"
        panel.minSize = NSSize(width: 500, height: 500)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false

        super.init(window: panel)
        setupUI(prefillUnmapped: prefillUnmapped)
    }

    required init?(coder: NSCoder) { fatalError() }

    func presentSheet(from hostWindow: NSWindow?) {
        guard let sheetWindow = window else { return }
        let key = ObjectIdentifier(self)
        Self.activeSheets[key] = self
        if let host = hostWindow {
            host.beginSheet(sheetWindow) { _ in
                Self.activeSheets.removeValue(forKey: key)
            }
        } else {
            sheetWindow.center()
            NSApp.runModal(for: sheetWindow)
            Self.activeSheets.removeValue(forKey: key)
        }
    }

    private func closeSheet() {
        guard let sheetWindow = window else { return }
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            NSApp.stopModal()
            sheetWindow.close()
        }
    }

    private func setupUI(prefillUnmapped: StudiumUnmappedEvent?) {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true

        let scroll = OverlayScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scroll)

        let doc = StudiumFlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 10
        form.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(form)

        // Module
        for mod in state.studiumModules {
            let item = NSMenuItem(title: mod.name, action: nil, keyEquivalent: "")
            item.tag = mod.id
            modulePopup.menu?.addItem(item)
        }
        if let ex = existing, let idx = modulePopup.menu?.indexOfItem(withTag: ex.correspondent), idx >= 0 {
            modulePopup.selectItem(at: idx)
        }
        form.addArrangedSubview(makeFormRow("Modul:", modulePopup))

        nameField.placeholderString = "z. B. Vorlesung"
        nameField.stringValue = existing?.name ?? prefillUnmapped?.summary ?? ""
        form.addArrangedSubview(makeFormRow("Name:", nameField))

        shortNameField.placeholderString = "z. B. VL"
        shortNameField.stringValue = existing?.shortName ?? ""
        form.addArrangedSubview(makeFormRow("Kurzname:", shortNameField))

        codeField.placeholderString = "z. B. VL"
        codeField.stringValue = existing?.code ?? ""
        codeField.target = self
        codeField.action = #selector(updateNumberPreview)
        form.addArrangedSubview(makeFormRow("Code:", codeField))

        titleCodesField.placeholderString = "Optional, z. B. VL, V (kommagetrennt)"
        titleCodesField.stringValue = existing?.titleCodes.joined(separator: ", ") ?? ""
        form.addArrangedSubview(makeFormRow("Titel-Kürzel:", titleCodesField))

        // Color
        let hasCustomColor = !(existing?.color.isEmpty ?? true)
        useModuleColorCheckbox.state = hasCustomColor ? .off : .on
        useModuleColorCheckbox.target = self
        useModuleColorCheckbox.action = #selector(colorModeToggled)
        colorWell.color = NSColor.fromHex(existing?.color) ?? RedesignTheme.accent
        colorWell.isEnabled = hasCustomColor
        let colorRow = NSStackView(views: [useModuleColorCheckbox, colorWell])
        colorRow.orientation = .horizontal
        colorRow.spacing = 10
        colorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true
        form.addArrangedSubview(makeFormRow("Farbe:", colorRow))

        // Start number
        startNumberSegment.selectedSegment = (existing?.startNumber == 0) ? 0 : 1
        startNumberSegment.target = self
        startNumberSegment.action = #selector(updateNumberPreview)
        numberPreviewLabel.font = RedesignTheme.fontMeta
        numberPreviewLabel.textColor = RedesignTheme.textSecondary
        let startRow = NSStackView(views: [startNumberSegment, numberPreviewLabel])
        startRow.orientation = .horizontal
        startRow.spacing = 10
        form.addArrangedSubview(makeFormRow("Erste Nummer:", startRow))
        updateNumberPreview()

        // Assign by
        for mode in StudiumAssignBy.allCases {
            let item = NSMenuItem(title: mode.germanLabel, action: nil, keyEquivalent: "")
            item.representedObject = mode.rawValue
            assignByPopup.menu?.addItem(item)
        }
        if let ex = existing,
           let idx = assignByPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == ex.assignBy.rawValue }) {
            assignByPopup.selectItem(at: idx)
        }
        form.addArrangedSubview(makeFormRow("Zuordnung:", assignByPopup))

        // Default attendance
        let openItem = NSMenuItem(title: "Offen (kein Standard)", action: nil, keyEquivalent: "")
        openItem.representedObject = nil
        defaultAttendancePopup.menu?.addItem(openItem)
        for def in StudiumDefaultAttendance.allCases {
            let item = NSMenuItem(title: def.germanLabel, action: nil, keyEquivalent: "")
            item.representedObject = def.rawValue
            defaultAttendancePopup.menu?.addItem(item)
        }
        if let def = existing?.defaultAttendance,
           let idx = defaultAttendancePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == def.rawValue }) {
            defaultAttendancePopup.selectItem(at: idx)
        }
        form.addArrangedSubview(makeFormRow("Standard-Anw.:", defaultAttendancePopup))

        requiresDocCheckbox.state = (existing?.requiresDocument ?? true) ? .on : .off
        form.addArrangedSubview(requiresDocCheckbox)

        noteImpliesPresentCheckbox.state = (existing?.noteImpliesPresent ?? true) ? .on : .off
        form.addArrangedSubview(noteImpliesPresentCheckbox)

        // Document types checkboxes
        if !state.documentTypes.isEmpty {
            let dtHeading = NSTextField(labelWithString: "Mitschrift-Dokumenttypen")
            dtHeading.font = RedesignTheme.fontCardTitle
            dtHeading.textColor = RedesignTheme.textPrimary
            form.addArrangedSubview(dtHeading)

            let dtStack = NSStackView()
            dtStack.orientation = .vertical
            dtStack.alignment = .leading
            dtStack.spacing = 4
            for dt in state.documentTypes {
                let cb = NSButton(checkboxWithTitle: dt.name, target: self, action: #selector(docTypeToggled(_:)))
                cb.tag = dt.id
                cb.state = selectedDocTypes.contains(dt.id) ? .on : .off
                dtStack.addArrangedSubview(cb)
            }
            form.addArrangedSubview(dtStack)
        }

        // Optional tag checkboxes
        if !state.tags.isEmpty {
            let tagHeading = NSTextField(labelWithString: "Mitschrift-Tags (optional)")
            tagHeading.font = RedesignTheme.fontCardTitle
            tagHeading.textColor = RedesignTheme.textPrimary
            form.addArrangedSubview(tagHeading)

            let tagStack = NSStackView()
            tagStack.orientation = .vertical
            tagStack.alignment = .leading
            tagStack.spacing = 4
            for tag in state.tags where tag.isInboxTag != true {
                let cb = NSButton(checkboxWithTitle: tag.name, target: self, action: #selector(tagToggled(_:)))
                cb.tag = tag.id
                cb.state = selectedTags.contains(tag.id) ? .on : .off
                tagStack.addArrangedSubview(cb)
            }
            form.addArrangedSubview(tagStack)
        }

        // Rules section
        let rulesHeading = NSTextField(labelWithString: "Kalender-Regeln")
        rulesHeading.font = RedesignTheme.fontCardTitle
        rulesHeading.textColor = RedesignTheme.textPrimary
        form.addArrangedSubview(rulesHeading)

        rulesStack.orientation = .vertical
        rulesStack.alignment = .leading
        rulesStack.spacing = 4
        rulesStack.translatesAutoresizingMaskIntoConstraints = false
        form.addArrangedSubview(rulesStack)
        rulesStack.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true
        rebuildRulesList()

        // Add rule row
        newRuleSummaryField.placeholderString = "Kalendertitel (Summary)"
        newRuleSummaryField.widthAnchor.constraint(equalToConstant: 200).isActive = true

        let anyDay = NSMenuItem(title: "Jeder Tag", action: nil, keyEquivalent: "")
        anyDay.tag = -1
        newRuleWeekdayPopup.menu?.addItem(anyDay)
        for (idx, wd) in StudiumLogic.weekdaysLong.enumerated() {
            let item = NSMenuItem(title: wd, action: nil, keyEquivalent: "")
            item.tag = idx
            newRuleWeekdayPopup.menu?.addItem(item)
        }

        newRuleTimeField.placeholderString = "HH:MM"
        newRuleTimeField.widthAnchor.constraint(equalToConstant: 70).isActive = true

        let addRuleBtn = StudiumActionPillButton(title: "Regel +", style: .neutral)
        addRuleBtn.target = self
        addRuleBtn.action = #selector(addRuleClicked)

        let addRuleRow = NSStackView(views: [newRuleSummaryField, newRuleWeekdayPopup, newRuleTimeField, addRuleBtn])
        addRuleRow.orientation = .horizontal
        addRuleRow.alignment = .centerY
        addRuleRow.spacing = 6
        form.addArrangedSubview(addRuleRow)

        errorLabel.font = RedesignTheme.fontMeta
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.isHidden = true
        form.addArrangedSubview(errorLabel)

        // Footer
        let cancelBtn = StudiumActionPillButton(title: "Abbrechen", style: .neutral)
        cancelBtn.pillHeight = 30
        cancelBtn.keyEquivalent = "\u{1b}"
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelClicked)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cancelBtn)

        let saveBtn = StudiumActionPillButton(title: existing == nil ? "Anlegen" : "Speichern", style: .primary)
        saveBtn.pillHeight = 30
        saveBtn.keyEquivalent = "\r"
        saveBtn.target = self
        saveBtn.action = #selector(saveClicked)
        saveBtn.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(saveBtn)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            scroll.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            scroll.bottomAnchor.constraint(equalTo: saveBtn.topAnchor, constant: -12),

            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            form.topAnchor.constraint(equalTo: doc.topAnchor),
            form.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            form.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -10),

            saveBtn.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            saveBtn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),

            cancelBtn.trailingAnchor.constraint(equalTo: saveBtn.leadingAnchor, constant: -8),
            cancelBtn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func makeFormRow(_ label: String, _ control: NSView) -> NSStackView {
        let lbl = NSTextField(labelWithString: label)
        lbl.font = RedesignTheme.fontMetaMedium
        lbl.textColor = RedesignTheme.textSecondary
        lbl.alignment = .right
        lbl.widthAnchor.constraint(equalToConstant: 105).isActive = true

        if control is NSTextField || control is NSPopUpButton {
            control.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        }

        let row = NSStackView(views: [lbl, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func rebuildRulesList() {
        for view in rulesStack.arrangedSubviews {
            rulesStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if rules.isEmpty {
            let empty = NSTextField(labelWithString: "Keine Regeln hinterlegt.")
            empty.font = RedesignTheme.fontMeta
            empty.textColor = RedesignTheme.textTertiary
            rulesStack.addArrangedSubview(empty)
            return
        }
        for (idx, rule) in rules.enumerated() {
            let slot = StudiumLogic.describeRuleSlot(weekday: rule.weekday, startTime: rule.startTime)
            let lbl = NSTextField(labelWithString: "• \(rule.summary) (\(slot))")
            lbl.font = RedesignTheme.fontMeta
            lbl.textColor = RedesignTheme.textPrimary

            let removeBtn = SettingsClosureButton(title: "Entfernen", style: .danger) { [weak self] in
                guard let self = self, idx < self.rules.count else { return }
                self.rules.remove(at: idx)
                self.rebuildRulesList()
            }

            let row = NSStackView(views: [lbl, removeBtn])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            rulesStack.addArrangedSubview(row)
        }
    }

    @objc private func colorModeToggled() {
        colorWell.isEnabled = (useModuleColorCheckbox.state == .off)
    }

    @objc private func updateNumberPreview() {
        let startNum = (startNumberSegment.selectedSegment == 0) ? 0 : 1
        let code = codeField.stringValue.isEmpty ? shortNameField.stringValue : codeField.stringValue
        numberPreviewLabel.stringValue = StudiumLogic.numberPreview(code: code, startNumber: startNum)
    }

    @objc private func docTypeToggled(_ sender: NSButton) {
        if sender.state == .on {
            selectedDocTypes.insert(sender.tag)
        } else {
            selectedDocTypes.remove(sender.tag)
        }
    }

    @objc private func tagToggled(_ sender: NSButton) {
        if sender.state == .on {
            selectedTags.insert(sender.tag)
        } else {
            selectedTags.remove(sender.tag)
        }
    }

    @objc private func addRuleClicked() {
        let summary = newRuleSummaryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return }
        let wdTag = newRuleWeekdayPopup.selectedTag()
        let weekday: Int? = (wdTag >= 0) ? wdTag : nil
        let rawTime = newRuleTimeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let startTime: String? = rawTime.isEmpty ? nil : rawTime

        rules.append(StudiumSeriesRule(summary: summary, weekday: weekday, startTime: startTime))
        newRuleSummaryField.stringValue = ""
        newRuleTimeField.stringValue = ""
        newRuleWeekdayPopup.selectItem(at: 0)
        rebuildRulesList()
    }

    @objc private func cancelClicked() {
        closeSheet()
    }

    @objc private func saveClicked() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorLabel.stringValue = "Bitte gib einen Namen für die Serie ein."
            errorLabel.isHidden = false
            return
        }
        guard let selectedModuleItem = modulePopup.selectedItem else {
            errorLabel.stringValue = "Bitte wähle ein Modul (Korrespondent) aus."
            errorLabel.isHidden = false
            return
        }

        let correspondent = selectedModuleItem.tag
        let shortName = shortNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleCodes = StudiumLogic.parseTitleCodes(titleCodesField.stringValue)
        let colorHex: String = (useModuleColorCheckbox.state == .on) ? "" : Self.hexString(from: colorWell.color)
        let startNumber = (startNumberSegment.selectedSegment == 0) ? 0 : 1

        let assignByRaw = assignByPopup.selectedItem?.representedObject as? String
        let assignBy = assignByRaw.flatMap { StudiumAssignBy(rawValue: $0) } ?? .note

        let defAttRaw = defaultAttendancePopup.selectedItem?.representedObject as? String
        let defAtt = defAttRaw.flatMap { StudiumDefaultAttendance(rawValue: $0) }

        let payload = StudiumSeriesPayload(
            correspondent: correspondent,
            shortName: shortName,
            code: code.isEmpty ? shortName : code,
            titleCodes: titleCodes,
            name: name,
            noteDocumentTypes: selectedDocTypes.sorted(),
            noteTags: selectedTags.sorted(),
            color: colorHex,
            order: existing?.order ?? 0,
            rules: rules,
            requiresDocument: requiresDocCheckbox.state == .on,
            startNumber: startNumber,
            defaultAttendance: defAtt,
            noteImpliesPresent: noteImpliesPresentCheckbox.state == .on,
            assignBy: assignBy
        )

        closeSheet()
        onSubmit(payload)
    }

    private static func hexString(from color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "" }
        let r = Int((rgb.redComponent * 255.0).rounded())
        let g = Int((rgb.greenComponent * 255.0).rounded())
        let b = Int((rgb.blueComponent * 255.0).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}

// MARK: - Private Lecture-Free Period Editor Sheet

private final class StudiumLectureFreeEditorSheetController: NSWindowController {
    private static var activeSheets: [ObjectIdentifier: StudiumLectureFreeEditorSheetController] = [:]

    private let onSubmit: (StudiumLectureFreePeriodPayload) -> Void

    private let labelField = NSTextField()
    private let startPicker = NSDatePicker()
    private let endPicker = NSDatePicker()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(
        existing: StudiumLectureFreePeriod?,
        onSubmit: @escaping (StudiumLectureFreePeriodPayload) -> Void
    ) {
        self.onSubmit = onSubmit

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = existing == nil ? "Vorlesungsfreie Zeit hinzufügen" : "Vorlesungsfreie Zeit bearbeiten"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false

        super.init(window: panel)
        setupUI(existing: existing)
    }

    required init?(coder: NSCoder) { fatalError() }

    func presentSheet(from hostWindow: NSWindow?) {
        guard let sheetWindow = window else { return }
        let key = ObjectIdentifier(self)
        Self.activeSheets[key] = self
        if let host = hostWindow {
            host.beginSheet(sheetWindow) { _ in
                Self.activeSheets.removeValue(forKey: key)
            }
        } else {
            sheetWindow.center()
            NSApp.runModal(for: sheetWindow)
            Self.activeSheets.removeValue(forKey: key)
        }
    }

    private func closeSheet() {
        guard let sheetWindow = window else { return }
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            NSApp.stopModal()
            sheetWindow.close()
        }
    }

    private func setupUI(existing: StudiumLectureFreePeriod?) {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true

        labelField.placeholderString = "z. B. Weihnachtsferien"
        labelField.stringValue = existing?.label ?? ""

        startPicker.datePickerStyle = .textFieldAndStepper
        startPicker.datePickerElements = .yearMonthDay
        startPicker.dateValue = StudiumLogic.parseDateKey(existing?.startDate) ?? Date()

        endPicker.datePickerStyle = .textFieldAndStepper
        endPicker.datePickerElements = .yearMonthDay
        endPicker.dateValue = StudiumLogic.parseDateKey(existing?.endDate) ?? Date()

        errorLabel.font = RedesignTheme.fontMeta
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.isHidden = true

        let form = NSStackView(views: [
            makeRow("Bezeichnung:", labelField),
            makeRow("Startdatum:", startPicker),
            makeRow("Enddatum:", endPicker),
            errorLabel
        ])
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 12
        form.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(form)

        let cancelBtn = StudiumActionPillButton(title: "Abbrechen", style: .neutral)
        cancelBtn.pillHeight = 30
        cancelBtn.keyEquivalent = "\u{1b}"
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelClicked)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cancelBtn)

        let saveBtn = StudiumActionPillButton(title: existing == nil ? "Hinzufügen" : "Speichern", style: .primary)
        saveBtn.pillHeight = 30
        saveBtn.keyEquivalent = "\r"
        saveBtn.target = self
        saveBtn.action = #selector(saveClicked)
        saveBtn.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(saveBtn)

        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            form.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            form.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            saveBtn.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            saveBtn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),

            cancelBtn.trailingAnchor.constraint(equalTo: saveBtn.leadingAnchor, constant: -8),
            cancelBtn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])
    }

    private func makeRow(_ caption: String, _ control: NSView) -> NSStackView {
        let lbl = NSTextField(labelWithString: caption)
        lbl.font = RedesignTheme.fontMetaMedium
        lbl.textColor = RedesignTheme.textSecondary
        lbl.alignment = .right
        lbl.widthAnchor.constraint(equalToConstant: 96).isActive = true

        if control is NSTextField {
            control.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        }

        let row = NSStackView(views: [lbl, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    @objc private func cancelClicked() {
        closeSheet()
    }

    @objc private func saveClicked() {
        let label = labelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            errorLabel.stringValue = "Bitte gib eine Bezeichnung ein."
            errorLabel.isHidden = false
            return
        }
        let startKey = StudiumLogic.toDateKey(startPicker.dateValue)
        let endKey = StudiumLogic.toDateKey(endPicker.dateValue)
        guard startKey <= endKey else {
            errorLabel.stringValue = "Das Enddatum darf nicht vor dem Startdatum liegen."
            errorLabel.isHidden = false
            return
        }

        let payload = StudiumLectureFreePeriodPayload(startDate: startKey, endDate: endKey, label: label)
        closeSheet()
        onSubmit(payload)
    }
}

// MARK: - Private Settings Button Helper

private final class SettingsClosureButton: NSButton {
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
        return NSSize(width: base.width + 18, height: 25)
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
        layer?.cornerRadius = 12.5

        let bg: NSColor
        let border: NSColor
        let fg: NSColor

        switch style {
        case .accentSoft:
            bg = isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.28)
            fg = RedesignTheme.accentText
        case .danger:
            bg = isHovered ? RedesignTheme.danger.faded(0.20) : RedesignTheme.dangerSoft
            border = RedesignTheme.dangerBorder
            fg = RedesignTheme.danger
        default:
            bg = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.textPrimary
        }

        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        layer?.borderWidth = 1
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: style == .neutral ? .medium : .semibold),
                .foregroundColor: fg
            ]
        )
    }

    @objc private func clicked() { handler() }
}
