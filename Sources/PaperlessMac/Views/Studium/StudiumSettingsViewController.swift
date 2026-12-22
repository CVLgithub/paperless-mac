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
    private let titleLabel = NSTextField(labelWithString: "Studium-Einstellungen")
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

        titleLabel.setPageTitle("Studium-Einstellungen")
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

        let heading = NSTextField(labelWithString: "")
        heading.setSectionTitle("1. Kalender-Synchronisation")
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

        let heading = NSTextField(labelWithString: "")
        heading.setSectionTitle("2. Serien (Veranstaltungsreihen)")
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

        let heading = NSTextField(labelWithString: "")
        heading.setSectionTitle("3. Vorlesungsfreie Zeiten")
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
        editor.present(from: view.window)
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
        editor.present(from: view.window)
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
        ConfirmDialog.ask(ConfirmDialog.Question(
            title: title, message: summary.summaryText, confirmTitle: confirmTitle, isDestructive: isDestructive
        ), in: view.window) { if $0 == .confirm { onConfirm() } }
    }

    private func presentDeleteConfirmation(
        title: String,
        summary: StudiumPreviewSummary?,
        onConfirm: @escaping () -> Void
    ) {
        ConfirmDialog.askToDelete(
            title, message: summary?.summaryText ?? "Das lässt sich nicht rückgängig machen.", in: view.window, onConfirm: onConfirm
        )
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

private final class StudiumSeriesEditorSheetController: DialogController {
    private let state: AppState
    private let existing: StudiumSeries?
    private let onSubmit: (StudiumSeriesPayload) -> Void

    private var rules: [StudiumSeriesRule]
    private var selectedDocTypes: Set<Int>
    private var selectedTags: Set<Int>

    private static let width: CGFloat = 580
    private let form = DialogForm(width: StudiumSeriesEditorSheetController.width - 2 * DialogMetrics.wide, height: 430)

    private let moduleButton = ChoiceButton(style: .pill, placeholder: "Modul wählen", allowsEmpty: false, accessibilityLabel: "Modul")
    private let nameField = TextValueView(placeholder: "z. B. Vorlesung", accessibilityLabel: "Name", style: .pill)
    private let shortNameField = TextValueView(placeholder: "z. B. VL", accessibilityLabel: "Kurzname", style: .pill)
    private let codeField = TextValueView(placeholder: "z. B. VL", accessibilityLabel: "Code", style: .pill)
    private let titleCodesField = TextValueView(placeholder: "z. B. VL, V", accessibilityLabel: "Titel-Kürzel", style: .pill)
    private let colorWell = NSColorWell()
    private let useModuleColorCheckbox = RoundCheckbox(title: "Modulfarbe verwenden")
    private let startNumberControl = PillSegmentedControl<Int>(accessibilityLabel: "Erste Nummer")
    private let numberPreviewLabel = NSTextField(labelWithString: "")
    private let assignByButton = ChoiceButton(style: .pill, placeholder: "", allowsEmpty: false, accessibilityLabel: "Zuordnung")
    private let requiresDocCheckbox = RoundCheckbox(title: "Dokument erforderlich (sonst Lücke)")
    private let defaultAttendanceButton = ChoiceButton(
        style: .pill, placeholder: "Offen (kein Standard)", accessibilityLabel: "Standard-Anwesenheit"
    )
    private let noteImpliesPresentCheckbox = RoundCheckbox(title: "Mitschrift zählt automatisch als anwesend")
    private let rulesBox = DialogListBox(height: 92, spacing: 4, emptyText: "Keine Regeln hinterlegt")
    private let newRuleSummaryField = TextValueView(placeholder: "Titel im Kalender", accessibilityLabel: "Titel im Kalender", style: .pill)
    private let newRuleWeekdayButton = ChoiceButton(style: .pill, placeholder: "Jeder Tag", accessibilityLabel: "Wochentag")
    private let newRuleTimeField = TextValueView(placeholder: "HH:MM", accessibilityLabel: "Uhrzeit", style: .pill)

    init(
        state: AppState,
        existing: StudiumSeries?,
        prefillUnmapped: StudiumUnmappedEvent?,
        onSubmit: @escaping (StudiumSeriesPayload) -> Void
    ) {
        self.state = state
        self.existing = existing
        self.onSubmit = onSubmit
        if let unmapped = prefillUnmapped, existing == nil {
            rules = [StudiumSeriesRule(summary: unmapped.summary, weekday: unmapped.weekday, startTime: unmapped.startTime)]
        } else {
            rules = existing?.rules ?? []
        }
        selectedDocTypes = Set(existing?.noteDocumentTypes ?? [])
        selectedTags = Set(existing?.noteTags ?? [])
        super.init(
            title: existing == nil ? "Neue Serie anlegen" : "Serie bearbeiten",
            message: "Eine Serie fasst alle Termine einer Veranstaltung zusammen und nummeriert sie.",
            confirmTitle: existing == nil ? "Anlegen" : "Speichern", width: StudiumSeriesEditorSheetController.width
        )
        setupContents()
        showInitialValues(prefillUnmapped: prefillUnmapped)
        window?.initialFirstResponder = nameField.field
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Setup

    private func setupContents() {
        dialog.add(form)
        form.add(DialogView.columns([DialogView.labeled("Modul", moduleButton), DialogView.labeled("Name", nameField)]))
        form.add(DialogView.columns([
            DialogView.labeled("Kurzname", shortNameField), DialogView.labeled("Code", codeField),
            DialogView.labeled("Titel-Kürzel (optional)", titleCodesField)
        ]))

        numberPreviewLabel.font = RedesignTheme.fontMeta
        numberPreviewLabel.textColor = RedesignTheme.textSecondary
        numberPreviewLabel.lineBreakMode = .byTruncatingTail
        numberPreviewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        colorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true
        form.add(DialogView.columns([
            DialogView.labeled("Erste Nummer", Self.row([startNumberControl, numberPreviewLabel])),
            DialogView.labeled("Farbe", Self.row([useModuleColorCheckbox, colorWell]))
        ]), gap: DialogMetrics.wide)

        form.add(DialogView.columns([
            DialogView.labeled("Zuordnung", assignByButton), DialogView.labeled("Standard-Anwesenheit", defaultAttendanceButton)
        ]))
        form.add(requiresDocCheckbox, gap: 8)
        form.add(noteImpliesPresentCheckbox, gap: DialogMetrics.wide)

        setupRules()
        setupNoteKinds()

        codeField.onChange = { [weak self] _ in self?.updateNumberPreview() }
        shortNameField.onChange = { [weak self] _ in self?.updateNumberPreview() }
        startNumberControl.onSelect = { [weak self] number in
            self?.showStartNumber(number)
            self?.updateNumberPreview()
        }
        useModuleColorCheckbox.target = self
        useModuleColorCheckbox.action = #selector(colorModeToggled)
    }

    private func setupRules() {
        newRuleWeekdayButton.widthAnchor.constraint(equalToConstant: 124).isActive = true
        newRuleTimeField.widthAnchor.constraint(equalToConstant: 84).isActive = true
        let addButton = PillIconButton(icon: .plus, title: "Regel")
        addButton.toolTip = "Regel hinzufügen"
        addButton.target = self
        addButton.action = #selector(addRuleClicked)
        let addRow = Self.row([newRuleSummaryField, newRuleWeekdayButton, newRuleTimeField, addButton])
        form.add(DialogView.labeled("Kalender-Regeln", rulesBox), gap: 8)
        form.add(addRow, gap: DialogMetrics.wide)
        newRuleWeekdayButton.show(
            StudiumLogic.weekdaysLong.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element) }, selectedID: nil
        )
    }

    /// Which documents count as notes of the series.
    private func setupNoteKinds() {
        let types = DialogListBox(height: 116, spacing: 4, emptyText: "Keine Dokumenttypen")
        types.show(state.documentTypes.map { type in
            ClosureCheckbox(title: type.name, isOn: selectedDocTypes.contains(type.id)) { [weak self] isOn in
                if isOn { self?.selectedDocTypes.insert(type.id) } else { self?.selectedDocTypes.remove(type.id) }
            }
        })
        let tags = DialogListBox(height: 116, spacing: 4, emptyText: "Keine Tags")
        tags.show(state.tags.filter { $0.isInboxTag != true }.map { tag in
            DialogTagRow(tag: tag, isOn: selectedTags.contains(tag.id)) { [weak self] isOn in
                if isOn { self?.selectedTags.insert(tag.id) } else { self?.selectedTags.remove(tag.id) }
            }
        })
        form.add(DialogView.columns([
            DialogView.labeled("Mitschrift-Dokumenttypen", types), DialogView.labeled("Mitschrift-Tags (optional)", tags)
        ]))
    }

    private static func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func showInitialValues(prefillUnmapped: StudiumUnmappedEvent?) {
        moduleButton.show(
            state.studiumModules.map { ChoiceEntry(id: $0.id, title: $0.name) },
            selectedID: existing?.correspondent ?? state.studiumModules.first?.id
        )
        nameField.show(existing?.name ?? prefillUnmapped?.summary ?? "")
        shortNameField.show(existing?.shortName ?? "")
        codeField.show(existing?.code ?? "")
        titleCodesField.show(existing?.titleCodes.joined(separator: ", ") ?? "")

        let hasCustomColor = !(existing?.color.isEmpty ?? true)
        useModuleColorCheckbox.isOn = !hasCustomColor
        colorWell.color = NSColor.fromHex(existing?.color) ?? RedesignTheme.accent
        colorWell.isEnabled = hasCustomColor

        showStartNumber(existing?.startNumber == 0 ? 0 : 1)
        updateNumberPreview()

        assignByButton.show(
            StudiumAssignBy.allCases.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.germanLabel) },
            selectedID: existing.flatMap { StudiumAssignBy.allCases.firstIndex(of: $0.assignBy) } ?? 0
        )
        defaultAttendanceButton.show(
            StudiumDefaultAttendance.allCases.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.germanLabel) },
            selectedID: existing?.defaultAttendance.flatMap { StudiumDefaultAttendance.allCases.firstIndex(of: $0) }
        )
        requiresDocCheckbox.isOn = existing?.requiresDocument ?? true
        noteImpliesPresentCheckbox.isOn = existing?.noteImpliesPresent ?? true
        showRules()
    }

    private func showStartNumber(_ number: Int) {
        startNumberControl.update(
            segments: [
                PillSegmentedControl<Int>.Segment(value: 0, title: "00"), PillSegmentedControl<Int>.Segment(value: 1, title: "01")
            ],
            selected: number
        )
        startNumber = number
    }

    private var startNumber = 1

    private func showRules() {
        rulesBox.show(rules.enumerated().map { index, rule in
            let slot = StudiumLogic.describeRuleSlot(weekday: rule.weekday, startTime: rule.startTime)
            let label = NSTextField(labelWithString: "\(rule.summary) (\(slot))")
            label.font = RedesignTheme.fontMeta
            label.textColor = RedesignTheme.textPrimary
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let remove = SettingsClosureButton(title: "Entfernen", style: .danger) { [weak self] in
                guard let self = self, index < self.rules.count else { return }
                self.rules.remove(at: index)
                self.showRules()
            }
            remove.setAccessibilityLabel("Regel „\(rule.summary)“ entfernen")
            return Self.row([label, remove])
        })
    }

    // MARK: - Actions

    @objc private func colorModeToggled() {
        colorWell.isEnabled = !useModuleColorCheckbox.isOn
    }

    private func updateNumberPreview() {
        let code = codeField.text.isEmpty ? shortNameField.text : codeField.text
        numberPreviewLabel.setText(StudiumLogic.numberPreview(code: code, startNumber: startNumber))
    }

    @objc private func addRuleClicked() {
        let summary = newRuleSummaryField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else {
            newRuleSummaryField.focus()
            return
        }
        let time = newRuleTimeField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        rules.append(StudiumSeriesRule(
            summary: summary, weekday: newRuleWeekdayButton.selectedID, startTime: time.isEmpty ? nil : time
        ))
        newRuleSummaryField.show("")
        newRuleTimeField.show("")
        newRuleWeekdayButton.show(
            StudiumLogic.weekdaysLong.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element) }, selectedID: nil
        )
        showRules()
    }

    override func confirm() {
        let name = nameField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            showError("Bitte gib einen Namen für die Serie ein.")
            nameField.focus()
            return
        }
        guard let correspondent = moduleButton.selectedID else {
            showError("Bitte wähle ein Modul (Korrespondent) aus.")
            return
        }

        let shortName = shortNameField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = codeField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = StudiumSeriesPayload(
            correspondent: correspondent,
            shortName: shortName,
            code: code.isEmpty ? shortName : code,
            titleCodes: StudiumLogic.parseTitleCodes(titleCodesField.text),
            name: name,
            noteDocumentTypes: selectedDocTypes.sorted(),
            noteTags: selectedTags.sorted(),
            color: useModuleColorCheckbox.isOn ? "" : Self.hexString(from: colorWell.color),
            order: existing?.order ?? 0,
            rules: rules,
            requiresDocument: requiresDocCheckbox.isOn,
            startNumber: startNumber,
            defaultAttendance: defaultAttendanceButton.selectedID.map { StudiumDefaultAttendance.allCases[$0] },
            noteImpliesPresent: noteImpliesPresentCheckbox.isOn,
            assignBy: assignByButton.selectedID.map { StudiumAssignBy.allCases[$0] } ?? .note
        )

        closeDialog()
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

private final class StudiumLectureFreeEditorSheetController: DialogController {
    private let onSubmit: (StudiumLectureFreePeriodPayload) -> Void

    private let labelField = TextValueView(placeholder: "z. B. Weihnachtsferien", accessibilityLabel: "Bezeichnung", style: .pill)
    private let startField = DateValueView(isOptional: false, accessibilityLabel: "Erster Tag", style: .pill)
    private let endField = DateValueView(isOptional: false, accessibilityLabel: "Letzter Tag", style: .pill)

    init(existing: StudiumLectureFreePeriod?, onSubmit: @escaping (StudiumLectureFreePeriodPayload) -> Void) {
        self.onSubmit = onSubmit
        super.init(
            title: existing == nil ? "Vorlesungsfreie Zeit hinzufügen" : "Vorlesungsfreie Zeit bearbeiten",
            message: "In dieser Zeit werden keine Termine erwartet.",
            confirmTitle: existing == nil ? "Hinzufügen" : "Speichern", width: 420
        )
        dialog.add(DialogView.labeled("Bezeichnung", labelField))
        dialog.add(DialogView.columns([
            DialogView.labeled("Erster Tag", startField), DialogView.labeled("Letzter Tag", endField)
        ]))
        labelField.show(existing?.label ?? "")
        let today = StudiumLogic.toDateKey(Date())
        startField.show(iso: existing?.startDate ?? today)
        endField.show(iso: existing?.endDate ?? today)
        window?.initialFirstResponder = labelField.field
    }

    required init?(coder: NSCoder) { fatalError() }

    override func confirm() {
        let label = labelField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            showError("Bitte gib eine Bezeichnung ein.")
            labelField.focus()
            return
        }
        for field in [startField, endField] where !GermanDateInput.isValid(iso: field.isoValue) {
            showError("Bitte gib beide Tage als Datum ein, zum Beispiel 21.12.2026.")
            field.focus()
            return
        }
        guard startField.isoValue <= endField.isoValue else {
            showError("Der letzte Tag darf nicht vor dem ersten liegen.")
            endField.focus()
            return
        }

        let payload = StudiumLectureFreePeriodPayload(
            startDate: startField.isoValue, endDate: endField.isoValue, label: label
        )
        closeDialog()
        onSubmit(payload)
    }
}

/// A check box that calls a closure.
private final class ClosureCheckbox: RoundCheckbox {
    private let onToggle: (Bool) -> Void

    init(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        super.init(title: title)
        self.isOn = isOn
        target = self
        action = #selector(toggled)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggled() { onToggle(isOn) }
}

// MARK: - Private Settings Button Helper

private final class SettingsClosureButton: RingButton {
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
