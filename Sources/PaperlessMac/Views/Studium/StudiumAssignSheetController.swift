import AppKit
import PaperlessCore

/// Modal sheet dialog (~560×540pt) for manually assigning a document to a Studium event
/// or explicitly marking it as "Ohne Termin", with live title preview and rename toggle.
final class StudiumAssignSheetController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("StudiumAssignEventCell")
    private static var activeControllers: [ObjectIdentifier: StudiumAssignSheetController] = [:]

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
    private let rootView = AssignSheetRootView()
    private let titleLabel = NSTextField(labelWithString: "Termin zuordnen")
    private let docSubtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let searchField = NSSearchField()
    private let unassignedOptionCard = AssignUnassignedOptionView()
    private let scrollView = OverlayScrollView()
    private let tableView = NSTableView()
    private let loadingSpinner = NSProgressIndicator()
    private let emptyStateLabel = NSTextField(labelWithString: "")

    private let previewCard = StudiumCardView(
        background: RedesignTheme.bgSurfaceSubtle,
        border: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusSM
    )
    private let previewHeadingLabel = NSTextField(labelWithString: "Titel-Vorschau")
    private let previewValueLabel = NSTextField(wrappingLabelWithString: "Wähle einen Termin aus, um die Titel-Vorschau zu sehen.")
    private let renameCheckbox = NSButton(checkboxWithTitle: "Dokumenttitel anpassen", target: nil, action: nil)

    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let resetAutoButton = StudiumActionPillButton(title: "Auf Automatisch zurücksetzen", style: .neutral, icon: .restore)
    private let cancelButton = StudiumActionPillButton(title: "Abbrechen", style: .neutral)
    private let saveButton = StudiumActionPillButton(title: "Zuordnung speichern", style: .primary)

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

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 540),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Termin zuordnen"
        panel.minSize = NSSize(width: 480, height: 460)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false

        super.init(window: panel)
        setupUI()
        loadCandidates()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Presents this sheet attached to `hostWindow` (or centered modally if nil) and retains the controller until closed.
    func presentSheet(from hostWindow: NSWindow?) {
        guard let sheetWindow = window else { return }
        let key = ObjectIdentifier(self)
        Self.activeControllers[key] = self

        if let host = hostWindow {
            host.beginSheet(sheetWindow) { _ in
                Self.activeControllers.removeValue(forKey: key)
            }
        } else {
            sheetWindow.center()
            NSApp.runModal(for: sheetWindow)
            Self.activeControllers.removeValue(forKey: key)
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

    // MARK: - Setup

    private func setupUI() {
        guard let panel = window else { return }
        panel.contentView = rootView

        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(titleLabel)

        var subtitleParts: [String] = [documentTitle]
        if let created = documentCreated, !created.isEmpty {
            subtitleParts.append(DateFormatting.formatMediumGermanDate(created))
        }
        if let corrName = state.correspondentName(for: correspondentId), !corrName.isEmpty {
            subtitleParts.append(corrName)
        }
        docSubtitleLabel.stringValue = subtitleParts.joined(separator: " · ")
        docSubtitleLabel.font = RedesignTheme.fontMeta
        docSubtitleLabel.textColor = RedesignTheme.textSecondary
        docSubtitleLabel.maximumNumberOfLines = 2
        docSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(docSubtitleLabel)

        searchField.placeholderString = "Termine suchen (Label, Titel, Datum) …"
        searchField.font = RedesignTheme.fontBody
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(searchField)

        unassignedOptionCard.onSelect = { [weak self] in
            self?.selectUnassigned()
        }
        unassignedOptionCard.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(unassignedOptionCard)

        // Event candidate table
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

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(scrollView)

        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .small
        loadingSpinner.isDisplayedWhenStopped = false
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(loadingSpinner)

        emptyStateLabel.font = RedesignTheme.fontMeta
        emptyStateLabel.textColor = RedesignTheme.textSecondary
        emptyStateLabel.alignment = .center
        emptyStateLabel.isHidden = true
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(emptyStateLabel)

        // Preview Card
        previewCard.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(previewCard)

        previewHeadingLabel.font = RedesignTheme.fontMicro
        previewHeadingLabel.textColor = RedesignTheme.textSecondary
        previewHeadingLabel.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(previewHeadingLabel)

        previewValueLabel.font = RedesignTheme.fontCardTitle
        previewValueLabel.textColor = RedesignTheme.textPrimary
        previewValueLabel.maximumNumberOfLines = 2
        previewValueLabel.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(previewValueLabel)

        renameCheckbox.font = RedesignTheme.fontMetaMedium
        renameCheckbox.state = .off
        renameCheckbox.isEnabled = false
        renameCheckbox.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(renameCheckbox)

        NSLayoutConstraint.activate([
            previewHeadingLabel.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 8),
            previewHeadingLabel.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 12),
            previewHeadingLabel.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -12),

            previewValueLabel.topAnchor.constraint(equalTo: previewHeadingLabel.bottomAnchor, constant: 3),
            previewValueLabel.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 12),
            previewValueLabel.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -12),

            renameCheckbox.topAnchor.constraint(equalTo: previewValueLabel.bottomAnchor, constant: 6),
            renameCheckbox.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 10),
            renameCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: previewCard.trailingAnchor, constant: -12),
            renameCheckbox.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -8)
        ])

        errorLabel.font = RedesignTheme.fontMeta
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(errorLabel)

        // Footer buttons
        resetAutoButton.pillHeight = 30
        resetAutoButton.target = self
        resetAutoButton.action = #selector(resetAutoClicked)
        resetAutoButton.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(resetAutoButton)

        cancelButton.pillHeight = 30
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(cancelButton)

        saveButton.pillHeight = 30
        saveButton.keyEquivalent = "\r"
        saveButton.isEnabled = false
        saveButton.target = self
        saveButton.action = #selector(saveClicked)
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(saveButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),

            docSubtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            docSubtitleLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            docSubtitleLabel.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),

            searchField.topAnchor.constraint(equalTo: docSubtitleLabel.bottomAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),

            unassignedOptionCard.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            unassignedOptionCard.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            unassignedOptionCard.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            unassignedOptionCard.heightAnchor.constraint(equalToConstant: 42),

            scrollView.topAnchor.constraint(equalTo: unassignedOptionCard.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: previewCard.topAnchor, constant: -10),

            loadingSpinner.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            emptyStateLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyStateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.leadingAnchor, constant: 16),
            emptyStateLabel.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -16),

            previewCard.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            previewCard.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            previewCard.bottomAnchor.constraint(equalTo: errorLabel.topAnchor, constant: -6),

            errorLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            errorLabel.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            errorLabel.bottomAnchor.constraint(equalTo: saveButton.topAnchor, constant: -10),

            resetAutoButton.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            resetAutoButton.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -16),

            saveButton.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            saveButton.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -16),

            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
            cancelButton.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -16)
        ])
    }

    // MARK: - Data Loading

    private func loadCandidates() {
        loadingSpinner.startAnimation(nil)
        emptyStateLabel.isHidden = true
        errorLabel.isHidden = true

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
                self.errorLabel.stringValue = err
                self.errorLabel.isHidden = false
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
    }

    // MARK: - Selection & Live Preview

    private func selectUnassigned() {
        selection = .unassigned
        tableView.deselectAll(nil)
        unassignedOptionCard.isSelectedState = true
        refreshRowSelectionVisuals()
        updateSaveButtonState()
        requestPreview(forEventId: nil)
    }

    private func selectEvent(_ event: StudiumEvent, scrollIntoView: Bool = false) {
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
        requestPreview(forEventId: event.id)
    }

    private func updateSaveButtonState() {
        switch selection {
        case .none:
            saveButton.isEnabled = false
        case .unassigned, .event:
            saveButton.isEnabled = !isSaving
        }
    }

    private func requestPreview(forEventId eventId: Int?) {
        previewGeneration += 1
        let gen = previewGeneration
        proposedTitle = nil
        previewValueLabel.stringValue = "Titel-Vorschau wird geladen …"
        previewValueLabel.textColor = RedesignTheme.textSecondary
        renameCheckbox.isEnabled = false
        renameCheckbox.state = .off

        state.previewStudiumDocumentAssignment(documentId: documentId, eventId: eventId) { [weak self] result in
            guard let self = self, gen == self.previewGeneration else { return }
            switch result {
            case .success(let preview):
                let proposed = preview.proposedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let proposed = proposed, !proposed.isEmpty, proposed != self.documentTitle {
                    self.proposedTitle = proposed
                    self.previewValueLabel.stringValue = proposed
                    self.previewValueLabel.textColor = RedesignTheme.textPrimary
                    self.renameCheckbox.isEnabled = true
                    self.renameCheckbox.state = .on
                } else if let proposed = proposed, !proposed.isEmpty {
                    self.proposedTitle = proposed
                    self.previewValueLabel.stringValue = "\(proposed) (entspricht aktuellem Titel)"
                    self.previewValueLabel.textColor = RedesignTheme.textSecondary
                    self.renameCheckbox.isEnabled = false
                    self.renameCheckbox.state = .off
                } else {
                    self.previewValueLabel.stringValue = "Kein geänderter Titelvorschlag für diese Auswahl."
                    self.previewValueLabel.textColor = RedesignTheme.textSecondary
                    self.renameCheckbox.isEnabled = false
                    self.renameCheckbox.state = .off
                }
            case .failure:
                self.previewValueLabel.stringValue = "Titel-Vorschau nicht verfügbar."
                self.previewValueLabel.textColor = RedesignTheme.textSecondary
                self.renameCheckbox.isEnabled = false
                self.renameCheckbox.state = .off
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

    @objc private func saveClicked() {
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

        let shouldRename = renameCheckbox.isEnabled && renameCheckbox.state == .on
        setSaving(true)
        errorLabel.isHidden = true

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
                self.closeSheet()
            case .failure(let err):
                self.errorLabel.stringValue = err.userMessage
                self.errorLabel.isHidden = false
            }
        }
    }

    @objc private func resetAutoClicked() {
        guard !isSaving else { return }
        setSaving(true)
        errorLabel.isHidden = true

        state.resetStudiumDocumentAssignment(documentId: documentId) { [weak self] result in
            guard let self = self else { return }
            self.setSaving(false)
            switch result {
            case .success(let assignment):
                self.state.showToast("Zuordnung auf Automatisch zurückgesetzt.")
                self.onCompleted(assignment)
                self.closeSheet()
            case .failure(let err):
                self.errorLabel.stringValue = err.userMessage
                self.errorLabel.isHidden = false
            }
        }
    }

    @objc private func cancelClicked() {
        closeSheet()
    }

    private func setSaving(_ saving: Bool) {
        isSaving = saving
        resetAutoButton.isEnabled = !saving
        cancelButton.isEnabled = !saving
        updateSaveButtonState()
    }

    // MARK: - NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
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

private final class AssignSheetRootView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgCanvas, for: effectiveAppearance)
    }
}

private final class AssignUnassignedOptionView: NSView {
    var onSelect: (() -> Void)?
    var isSelectedState: Bool = false {
        didSet { applyAppearance() }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Ohne Termin (bewusst nicht zuordnen)")
    private let checkView = NSImageView()
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1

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

        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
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
        onSelect?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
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
