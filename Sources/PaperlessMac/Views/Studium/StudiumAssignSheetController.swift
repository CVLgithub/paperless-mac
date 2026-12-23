import AppKit
import PaperlessCore

/// Modal sheet dialog for manually assigning a document to a Studium event
/// or explicitly marking it as "Ohne Termin", with live title preview and rename toggle.
final class StudiumAssignSheetController: DialogController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("StudiumAssignEventCell")

    private enum SelectionChoice: Equatable {
        case none
        case unassigned
        case event(StudiumEvent)

        var eventId: Int? {
            switch self {
            case .event(let ev): return ev.id
            case .unassigned, .none: return nil
            }
        }
    }

    private let state: AppState
    private let documentId: Int
    private let documentTitle: String
    private let documentCreated: String?
    private let correspondentId: Int?
    private let currentEventId: Int?
    private let onCompleted: (StudiumDocumentAssignment) -> Void

    private var allEvents: [StudiumEvent] = []
    private var allSeries: [StudiumSeries] = []
    private var filteredEvents: [StudiumEvent] = []
    private var selection: SelectionChoice = .none
    private var proposedTitle: String?
    private var previewGeneration: Int = 0
    private var isSaving: Bool = false

    // UI elements
    private let searchField = PillSearchField(placeholder: "Termine suchen (Name, Titel, Datum)")
    private let unassignedOptionCard = AssignUnassignedOptionView()
    private let scrollView = OverlayScrollView()
    private let listArea = NSView()
    private let tableView = FullWidthTableView()
    private let loadingSpinner = NSProgressIndicator()
    private let emptyStateLabel = NSTextField(labelWithString: "")

    private let previewCard = StudiumCardView(
        background: RedesignTheme.bgSurfaceSubtle,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusSM
    )
    private let previewHeadingLabel = NSTextField(labelWithString: "Titel-Vorschau")
    private let previewValueLabel = NSTextField(wrappingLabelWithString: "Wähle einen Termin aus, um die Titel-Vorschau zu sehen.")
    private let renameCheckbox = RoundCheckbox(title: "Dokumenttitel anpassen")

    private lazy var resetAutoButton = dialog.addSideButton(title: "Auf Automatisch zurücksetzen", style: .neutral)

    init(
        state: AppState,
        documentId: Int,
        documentTitle: String,
        documentCreated: String?,
        correspondentId: Int?,
        currentEventId: Int?,
        onCompleted: @escaping (StudiumDocumentAssignment) -> Void
    ) {
        self.state = state
        self.documentId = documentId
        self.documentTitle = documentTitle
        self.documentCreated = documentCreated
        self.correspondentId = correspondentId
        self.currentEventId = currentEventId
        self.onCompleted = onCompleted

        var about = [documentTitle]
        if let created = documentCreated, !created.isEmpty {
            about.append(DateFormatting.formatMediumGermanDate(created))
        }
        if let name = state.correspondentName(for: correspondentId), !name.isEmpty { about.append(name) }
        super.init(
            title: "Termin zuordnen", message: about.joined(separator: " · "),
            confirmTitle: "Zuordnung speichern", width: 560
        )
        setupContents()
        window?.initialFirstResponder = searchField.field
        loadCandidates()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Presents this sheet attached to `hostWindow` (or alone if nil).
    func presentSheet(from hostWindow: NSWindow?) { present(from: hostWindow) }

    // MARK: - Setup

    private func setupContents() {
        searchField.onTextChange = { [weak self] _ in self?.applyFilter() }
        searchField.onClear = { [weak self] in self?.applyFilter() }
        searchField.onCancel = { [weak self] in self?.cancel() }
        dialog.add(searchField)

        unassignedOptionCard.onSelect = { [weak self] in self?.selectUnassigned() }
        unassignedOptionCard.heightAnchor.constraint(equalToConstant: 42).isActive = true
        dialog.add(unassignedOptionCard, gap: 8)

        setupList()
        dialog.add(listArea)
        setupPreview()
        dialog.add(previewCard)

        resetAutoButton.target = self
        resetAutoButton.action = #selector(resetAutoClicked)
        dialog.confirmButton.isEnabled = false
    }

    private func setupList() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CandidateEventCol"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 4)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(tableDoubleClicked)
        tableView.target = self
        tableView.setAccessibilityLabel("Mögliche Termine")

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .small
        loadingSpinner.isDisplayedWhenStopped = false

        emptyStateLabel.font = RedesignTheme.fontMeta
        emptyStateLabel.textColor = RedesignTheme.textSecondary
        emptyStateLabel.alignment = .center
        emptyStateLabel.isHidden = true

        for part in [scrollView, loadingSpinner, emptyStateLabel] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            listArea.addSubview(part)
        }
        NSLayoutConstraint.activate([
            listArea.heightAnchor.constraint(equalToConstant: 204),
            scrollView.topAnchor.constraint(equalTo: listArea.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: listArea.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: listArea.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: listArea.trailingAnchor),
            loadingSpinner.centerXAnchor.constraint(equalTo: listArea.centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: listArea.centerYAnchor),
            emptyStateLabel.centerXAnchor.constraint(equalTo: listArea.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: listArea.centerYAnchor),
            emptyStateLabel.widthAnchor.constraint(lessThanOrEqualTo: listArea.widthAnchor, constant: -32)
        ])
    }

    private func setupPreview() {
        previewHeadingLabel.font = RedesignTheme.fontMicro
        previewHeadingLabel.textColor = RedesignTheme.textSecondary
        previewValueLabel.font = RedesignTheme.fontCardTitle
        previewValueLabel.textColor = RedesignTheme.textSecondary
        previewValueLabel.maximumNumberOfLines = 2
        previewValueLabel.preferredMaxLayoutWidth = dialog.contentWidth - 24
        renameCheckbox.isEnabled = false

        for part in [previewHeadingLabel, previewValueLabel, renameCheckbox] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            previewCard.addSubview(part)
        }
        NSLayoutConstraint.activate([
            previewHeadingLabel.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 10),
            previewHeadingLabel.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 12),
            previewHeadingLabel.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -12),

            previewValueLabel.topAnchor.constraint(equalTo: previewHeadingLabel.bottomAnchor, constant: 3),
            previewValueLabel.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 12),
            previewValueLabel.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -12),

            renameCheckbox.topAnchor.constraint(equalTo: previewValueLabel.bottomAnchor, constant: 8),
            renameCheckbox.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 12),
            renameCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: previewCard.trailingAnchor, constant: -12),
            renameCheckbox.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -10)
        ])
    }

    // MARK: - Data Loading

    private func loadCandidates() {
        loadingSpinner.startAnimation(nil)
        emptyStateLabel.isHidden = true

        let group = DispatchGroup()
        var moduleEvents: [StudiumEvent] = []
        var neutralEvents: [StudiumEvent] = []
        var loadedSeries: [StudiumSeries] = []
        var loadError: String?

        if let corrId = correspondentId {
            group.enter()
            state.fetchStudiumEvents(query: StudiumEventQuery(correspondent: corrId)) { result in
                switch result {
                case .success(let list): moduleEvents = list
                case .failure(let err): loadError = err.userMessage
                }
                group.leave()
            }

            group.enter()
            state.fetchStudiumEvents(query: StudiumEventQuery(status: .neutral)) { result in
                if case .success(let list) = result {
                    neutralEvents = list.filter { $0.series == nil }
                }
                group.leave()
            }
        } else {
            group.enter()
            state.fetchStudiumEvents(query: StudiumEventQuery(unmapped: true)) { result in
                switch result {
                case .success(let list): moduleEvents = list
                case .failure(let err): loadError = err.userMessage
                }
                group.leave()
            }
        }

        group.enter()
        state.fetchStudiumSeries { result in
            if case .success(let list) = result {
                loadedSeries = list
            }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.loadingSpinner.stopAnimation(nil)
            self.allSeries = loadedSeries

            // Deduplicate combined events
            var seen = Set<Int>()
            var combined: [StudiumEvent] = []
            for ev in moduleEvents + neutralEvents {
                if seen.insert(ev.id).inserted {
                    combined.append(ev)
                }
            }

            let candidateDoc = StudiumCandidateDocument(
                id: self.documentId,
                created: self.documentCreated,
                correspondent: self.correspondentId
            )
            self.allEvents = StudiumLogic.rankAssignmentCandidates(
                events: combined,
                document: candidateDoc,
                series: loadedSeries
            )

            if let err = loadError, self.allEvents.isEmpty {
                self.showError(err)
            }

            self.applyFilter()

            if let currentId = self.currentEventId,
               let match = self.filteredEvents.first(where: { $0.id == currentId }) {
                self.selectEvent(match, scrollIntoView: true)
            }
        }
    }

    private func applyFilter() {
        let query = searchField.stringValue
        filteredEvents = StudiumLogic.filterEventsBySearch(allEvents, query: query)
        tableView.reloadData()

        if filteredEvents.isEmpty {
            emptyStateLabel.stringValue = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Keine passenden Termine gefunden."
                : "Keine Termine für „\(query)“."
            emptyStateLabel.isHidden = false
        } else {
            emptyStateLabel.isHidden = true
        }

        if case .event(let selectedEv) = selection,
           let idx = filteredEvents.firstIndex(where: { $0.id == selectedEv.id }) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
        updateSaveButtonState()
    }

    // MARK: - Selection & Live Preview

    private func selectUnassigned() {
        if case .unassigned = selection { return }
        selection = .unassigned
        tableView.deselectAll(nil)
        unassignedOptionCard.isSelectedState = true
        refreshRowSelectionVisuals()
        updateSaveButtonState()
        requestPreview(forEventId: nil)
    }

    private func selectEvent(_ event: StudiumEvent, scrollIntoView: Bool = false) {
        // The search moves the row of the chosen event; that must not touch the title option.
        var isSameEvent = false
        if case .event(let current) = selection { isSameEvent = current.id == event.id }
        selection = .event(event)
        unassignedOptionCard.isSelectedState = false
        if let idx = filteredEvents.firstIndex(where: { $0.id == event.id }) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            if scrollIntoView {
                tableView.scrollRowToVisible(idx)
            }
        }
        refreshRowSelectionVisuals()
        updateSaveButtonState()
        if !isSameEvent { requestPreview(forEventId: event.id) }
    }

    private func updateSaveButtonState() {
        switch selection {
        case .none:
            dialog.confirmButton.isEnabled = false
        case .unassigned:
            dialog.confirmButton.isEnabled = !isSaving
        case .event(let event):
            // Never save something the search has just hidden.
            dialog.confirmButton.isEnabled = !isSaving && filteredEvents.contains { $0.id == event.id }
        }
    }

    private func requestPreview(forEventId eventId: Int?) {
        previewGeneration += 1
        let gen = previewGeneration
        proposedTitle = nil
        previewValueLabel.stringValue = "Titel-Vorschau wird geladen …"
        previewValueLabel.textColor = RedesignTheme.textSecondary
        renameCheckbox.isEnabled = false
        renameCheckbox.isOn = false

        state.previewStudiumDocumentAssignment(documentId: documentId, eventId: eventId) { [weak self] result in
            guard let self = self, gen == self.previewGeneration else { return }
            defer { self.fitHeight() }
            switch result {
            case .success(let preview):
                let proposed = preview.proposedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let proposed = proposed, !proposed.isEmpty, proposed != self.documentTitle {
                    self.proposedTitle = proposed
                    self.previewValueLabel.stringValue = proposed
                    self.previewValueLabel.textColor = RedesignTheme.textPrimary
                    self.renameCheckbox.isEnabled = true
                    self.renameCheckbox.isOn = true
                } else if let proposed = proposed, !proposed.isEmpty {
                    self.proposedTitle = proposed
                    self.previewValueLabel.stringValue = "\(proposed) (entspricht aktuellem Titel)"
                    self.previewValueLabel.textColor = RedesignTheme.textSecondary
                    self.renameCheckbox.isEnabled = false
                    self.renameCheckbox.isOn = false
                } else {
                    self.previewValueLabel.stringValue = "Kein geänderter Titelvorschlag für diese Auswahl."
                    self.previewValueLabel.textColor = RedesignTheme.textSecondary
                    self.renameCheckbox.isEnabled = false
                    self.renameCheckbox.isOn = false
                }
            case .failure:
                self.previewValueLabel.stringValue = "Titel-Vorschau nicht verfügbar."
                self.previewValueLabel.textColor = RedesignTheme.textSecondary
                self.renameCheckbox.isEnabled = false
                self.renameCheckbox.isOn = false
            }
        }
    }

    private func refreshRowSelectionVisuals() {
        let selectedEventId: Int?
        if case .event(let ev) = selection {
            selectedEventId = ev.id
        } else {
            selectedEventId = nil
        }

        for row in 0..<filteredEvents.count {
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? AssignCandidateRowView {
                cell.setSelectedVisual(filteredEvents[row].id == selectedEventId)
            }
        }
    }

    // MARK: - Actions

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < filteredEvents.count else { return }
        selectEvent(filteredEvents[row])
    }

    override func confirm() {
        guard !isSaving else { return }
        let targetEventId: Int?
        switch selection {
        case .none:
            return
        case .unassigned:
            targetEventId = nil
        case .event(let ev):
            targetEventId = ev.id
        }

        let shouldRename = renameCheckbox.isEnabled && renameCheckbox.isOn
        setSaving(true)
        showError(nil)

        state.setStudiumDocumentAssignment(
            documentId: documentId,
            eventId: targetEventId,
            renameTitle: shouldRename
        ) { [weak self] result in
            guard let self = self else { return }
            self.setSaving(false)
            switch result {
            case .success(let assignment):
                self.state.showToast(targetEventId == nil ? "Als „Ohne Termin“ gespeichert." : "Zuordnung gespeichert.")
                self.onCompleted(assignment)
                self.closeDialog()
            case .failure(let err):
                self.showError(err.userMessage)
            }
        }
    }

    @objc private func resetAutoClicked() {
        guard !isSaving else { return }
        setSaving(true)
        showError(nil)

        state.resetStudiumDocumentAssignment(documentId: documentId) { [weak self] result in
            guard let self = self else { return }
            self.setSaving(false)
            switch result {
            case .success(let assignment):
                self.state.showToast("Zuordnung auf Automatisch zurückgesetzt.")
                self.onCompleted(assignment)
                self.closeDialog()
            case .failure(let err):
                self.showError(err.userMessage)
            }
        }
    }

    private func setSaving(_ saving: Bool) {
        isSaving = saving
        resetAutoButton.isEnabled = !saving
        dialog.cancelButton.isEnabled = !saving
        updateSaveButtonState()
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredEvents.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        56
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? AssignCandidateRowView)
            ?? AssignCandidateRowView()
        cell.identifier = Self.rowCellID
        let event = filteredEvents[row]
        let isSelected: Bool
        if case .event(let sel) = selection {
            isSelected = (sel.id == event.id)
        } else {
            isSelected = false
        }
        cell.configure(
            event: event,
            isCurrent: event.id == currentEventId,
            isSelected: isSelected
        )
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < filteredEvents.count else { return }
        selectEvent(filteredEvents[row])
    }
}

// MARK: - Private Sheet Subviews

private final class AssignUnassignedOptionView: PlainButton {
    var onSelect: (() -> Void)?
    var isSelectedState: Bool = false {
        didSet {
            updateColors()
            setAccessibilityValue(isSelectedState ? "Ausgewählt" : "")
        }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Ohne Termin (bewusst nicht zuordnen)")
    private let checkView = NSImageView()

    init() {
        super.init(cornerRadius: RedesignTheme.radiusSM)
        layer?.borderWidth = 1
        target = self
        action = #selector(picked)
        setAccessibilityLabel(titleLabel.stringValue)

        iconView.image = VectorIcons.icon(.close, size: 12, template: true)
        iconView.contentTintColor = RedesignTheme.textSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        titleLabel.font = RedesignTheme.fontCardTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        checkView.image = VectorIcons.icon(.check, size: 13, template: true)
        checkView.contentTintColor = RedesignTheme.accentText
        checkView.isHidden = true
        checkView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkView)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: checkView.leadingAnchor, constant: -8),

            checkView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            checkView.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkView.widthAnchor.constraint(equalToConstant: 14),
            checkView.heightAnchor.constraint(equalToConstant: 14)
        ])

        updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    @objc private func picked() { onSelect?() }

    override func updateColors() {
        let appearance = effectiveAppearance
        checkView.isHidden = !isSelectedState
        if isSelectedState {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        }
    }
}

private final class AssignCandidateRowView: NSTableCellView {
    private let card = NSView()
    private let dot = StudiumColorDotView(diameter: 8)
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let currentChip = StudiumChipView(text: "Aktuell", tone: .accent)
    private let statusChip = StudiumChipView()
    private var isSelectedVisual: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func configure(event: StudiumEvent, isCurrent: Bool, isSelected: Bool) {
        isSelectedVisual = isSelected
        let colorHex = StudiumLogic.seriesColor(event.series)
        dot.dotColor = RedesignTheme.studiumColor(hex: colorHex, fallbackID: event.series?.correspondent ?? event.id)

        let title = StudiumLogic.eventTitle(event)
        titleLabel.stringValue = event.label != nil && !event.summary.isEmpty && event.summary != title
            ? "\(title) — \(event.summary)"
            : title

        let dateStr = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(event))
        let timeStr = StudiumLogic.formatTimeRange(event)
        let moduleStr = event.series?.correspondentName ?? StudiumConstants.oneOffGroupTitle
        metaLabel.stringValue = "\(dateStr), \(timeStr) · \(moduleStr)"

        currentChip.isHidden = !isCurrent

        let statusTone: StudiumChipView.Tone
        switch event.status {
        case .documented: statusTone = .success
        case .gap: statusTone = .warning
        case .cancelled: statusTone = .danger
        case .pending: statusTone = .warning
        default: statusTone = .neutral
        }
        statusChip.configure(text: event.status.germanLabel, tone: statusTone)
        applyAppearance()
    }

    func setSelectedVisual(_ selected: Bool) {
        isSelectedVisual = selected
        applyAppearance()
    }

    private func setup() {
        wantsLayer = true

        card.wantsLayer = true
        card.layer?.cornerRadius = RedesignTheme.radiusSM
        card.layer?.borderWidth = 1
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        card.addSubview(dot)

        titleLabel.font = RedesignTheme.fontCardTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(titleLabel)

        metaLabel.font = RedesignTheme.fontMeta
        metaLabel.textColor = RedesignTheme.textSecondary
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(metaLabel)

        let trailingStack = NSStackView(views: [currentChip, statusChip])
        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 6
        trailingStack.detachesHiddenViews = true
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(trailingStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),

            dot.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            dot.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -8),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -8),

            trailingStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            trailingStack.centerYAnchor.constraint(equalTo: card.centerYAnchor)
        ])

        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        if isSelectedVisual {
            card.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            card.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            card.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
            card.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        }
    }
}
