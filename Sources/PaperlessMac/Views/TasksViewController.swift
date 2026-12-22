import AppKit
import PaperlessCore

/// Background task status monitor with filter pills, reused `NSTableView` rows,
/// document deep-links, and single/bulk acknowledgement.
final class TasksViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("TaskRowCell")

    private enum FilterTab: CaseIterable {
        case all
        case active
        case attention
        case completed

        var title: String {
            switch self {
            case .all: return "Alle"
            case .active: return "Aktiv"
            case .attention: return "Aufmerksamkeit"
            case .completed: return "Abgeschlossen"
            }
        }
    }

    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void

    private let titleLabel = NSTextField(labelWithString: "Aufgaben")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let refreshButton = PillIconButton(icon: .refresh, title: "Aktualisieren")
    private let acknowledgeAllButton = PillIconButton(icon: .checkCircle, title: "Alle quittieren")

    private let filterStack = NSStackView()
    private var filterButtons: [FilterTab: TaskFilterPillButton] = [:]
    private var selectedFilter: FilterTab = .all

    private let scrollView = OverlayScrollView()
    private let tableView = NSTableView()

    private let emptyContainer = NSView()
    private let emptyIconBox = NSView()
    private let emptyIconView = NSImageView()
    private let emptyTitleLabel = NSTextField(labelWithString: "Keine Aufgaben")
    private let emptySubtitleLabel = NSTextField(labelWithString: "Hintergrundaufgaben des Servers erscheinen hier.")

    private struct Row: Equatable {
        let task: PaperlessTask
        let isAcknowledging: Bool
    }

    private var rows: [Row] = []
    private var acknowledgingTaskIDs: Set<Int> = []
    private var isAcknowledgingAll = false

    init(state: AppState, onOpenDocumentID: @escaping (Int) -> Void) {
        self.state = state
        self.onOpenDocumentID = onOpenDocumentID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = TasksRootView()
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        self.view = root

        // Header
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerRow)

        titleLabel.font = RedesignTheme.fontPageTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(subtitleLabel)

        let controlsStack = NSStackView()
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = 8
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(controlsStack)

        refreshButton.toolTip = "Aufgaben aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(refreshButton)

        acknowledgeAllButton.toolTip = "Alle unquittierten Aufgaben quittieren"
        acknowledgeAllButton.target = self
        acknowledgeAllButton.action = #selector(acknowledgeAllClicked)
        acknowledgeAllButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(acknowledgeAllButton)

        // Filter Pills
        filterStack.orientation = .horizontal
        filterStack.alignment = .centerY
        filterStack.spacing = 8
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(filterStack)

        for tab in FilterTab.allCases {
            let btn = TaskFilterPillButton(title: tab.title)
            btn.onClick = { [weak self] in
                self?.selectedFilter = tab
                self?.refresh()
            }
            btn.translatesAutoresizingMaskIntoConstraints = false
            filterButtons[tab] = btn
            filterStack.addArrangedSubview(btn)
        }

        // TableView (Catalina-compatible)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TasksMainColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 8)
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        setupEmptyState(in: root)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            headerRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -16),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -16),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            controlsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            controlsStack.topAnchor.constraint(equalTo: headerRow.topAnchor, constant: 4),
            refreshButton.heightAnchor.constraint(equalToConstant: 32),
            acknowledgeAllButton.heightAnchor.constraint(equalToConstant: 32),

            filterStack.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            filterStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            filterStack.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            filterStack.heightAnchor.constraint(equalToConstant: 32),

            scrollView.topAnchor.constraint(equalTo: filterStack.bottomAnchor, constant: 14),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])

        applyColors()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refresh()
    }

    private func setupEmptyState(in root: NSView) {
        emptyContainer.isHidden = true
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyContainer)

        emptyIconBox.wantsLayer = true
        emptyIconBox.layer?.cornerRadius = RedesignTheme.radiusMD
        emptyIconBox.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.addSubview(emptyIconBox)

        emptyIconView.image = VectorIcons.icon(.tasks, size: 22, template: true)
        emptyIconView.contentTintColor = RedesignTheme.textSecondary
        emptyIconView.translatesAutoresizingMaskIntoConstraints = false
        emptyIconBox.addSubview(emptyIconView)

        emptyTitleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        emptyTitleLabel.textColor = RedesignTheme.textPrimary
        emptyTitleLabel.alignment = .center
        emptyTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.addSubview(emptyTitleLabel)

        emptySubtitleLabel.font = RedesignTheme.fontBody
        emptySubtitleLabel.textColor = RedesignTheme.textSecondary
        emptySubtitleLabel.alignment = .center
        emptySubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.addSubview(emptySubtitleLabel)

        NSLayoutConstraint.activate([
            emptyContainer.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyContainer.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor, constant: -20),

            emptyIconBox.topAnchor.constraint(equalTo: emptyContainer.topAnchor),
            emptyIconBox.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyIconBox.widthAnchor.constraint(equalToConstant: 48),
            emptyIconBox.heightAnchor.constraint(equalToConstant: 48),

            emptyIconView.centerXAnchor.constraint(equalTo: emptyIconBox.centerXAnchor),
            emptyIconView.centerYAnchor.constraint(equalTo: emptyIconBox.centerYAnchor),

            emptyTitleLabel.topAnchor.constraint(equalTo: emptyIconBox.bottomAnchor, constant: 12),
            emptyTitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),

            emptySubtitleLabel.topAnchor.constraint(equalTo: emptyTitleLabel.bottomAnchor, constant: 5),
            emptySubtitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptySubtitleLabel.bottomAnchor.constraint(equalTo: emptyContainer.bottomAnchor)
        ])
    }

    private func applyColors() {
        emptyIconBox.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            RedesignTheme.bgSurfaceSubtle,
            for: view.effectiveAppearance
        )
    }

    // MARK: - Refresh

    func refresh() {
        guard isViewLoaded else { return }

        let counts = state.taskCounts
        let allCount = max(counts.all, state.allTasks.count)
        let hasUnacknowledged = state.allTasks.contains { !$0.acknowledged } || counts.needsAttention > 0

        if state.isLoadingTasks && state.allTasks.isEmpty {
            subtitleLabel.setText("Aufgaben werden geladen …")
        } else {
            var parts: [String] = []
            parts.append(allCount == 1 ? "1 Aufgabe" : "\(allCount) Aufgaben")
            if counts.inProgress > 0 {
                parts.append("\(counts.inProgress) aktiv")
            }
            if counts.needsAttention > 0 {
                parts.append("\(counts.needsAttention) mit Aufmerksamkeit")
            }
            if !state.isLoadingTasks, state.tasksTotalCount > state.allTasks.count {
                parts.append("die neuesten \(state.allTasks.count) werden angezeigt")
            }
            subtitleLabel.setText(parts.joined(separator: " · "))
        }

        let canAcknowledge = hasUnacknowledged && !isAcknowledgingAll
        if acknowledgeAllButton.isEnabled != canAcknowledge { acknowledgeAllButton.isEnabled = canAcknowledge }

        filterButtons[.all]?.configure(count: allCount, selected: selectedFilter == .all, emphasizeDanger: false)
        filterButtons[.active]?.configure(count: counts.inProgress, selected: selectedFilter == .active, emphasizeDanger: false)
        filterButtons[.attention]?.configure(count: counts.needsAttention, selected: selectedFilter == .attention, emphasizeDanger: counts.needsAttention > 0)
        filterButtons[.completed]?.configure(count: counts.completed, selected: selectedFilter == .completed, emphasizeDanger: false)

        showRows()

        let isEmpty = rows.isEmpty
        emptyContainer.setIsHidden(!isEmpty)
        if isEmpty {
            let text = emptyText
            emptyTitleLabel.setText(text.title)
            emptySubtitleLabel.setText(text.subtitle)
        }
    }

    private func showRows() {
        let old = rows
        rows = state.allTasks.filter { task in
            switch selectedFilter {
            case .all:
                return true
            case .active:
                return task.status == .pending || task.status == .started
            case .attention:
                return !task.acknowledged && (task.status == .failure || task.status == .revoked)
            case .completed:
                return task.status == .success
            }
        }.map { Row(task: $0, isAcknowledging: acknowledgingTaskIDs.contains($0.id)) }
        tableView.showRows(rows, replacing: old, hasVariableHeights: true) { [weak self] view, row in
            if let self = self, let cell = view as? TaskRowCellView { self.configure(cell, with: self.rows[row]) }
        }
    }

    private var emptyText: (title: String, subtitle: String) {
        if state.isLoadingTasks { return ("Aufgaben werden geladen …", "Bitte einen Moment Geduld.") }
        switch selectedFilter {
        case .all:
            return ("Keine Aufgaben", "Hintergrundaufgaben des Servers erscheinen hier.")
        case .active:
            return ("Gerade läuft nichts", "Alle aktiven Verarbeitungen wurden abgeschlossen.")
        case .attention:
            return ("Alles in Ordnung", "Es gibt keine unquittierten Fehler oder Abbrüche.")
        case .completed:
            return ("Keine abgeschlossenen Aufgaben", "Erfolgreiche Aufgaben werden hier aufgelistet.")
        }
    }

    // MARK: - Actions

    @objc private func refreshClicked() {
        state.refreshTasks()
    }

    @objc private func acknowledgeAllClicked() {
        guard !isAcknowledgingAll else { return }
        isAcknowledgingAll = true
        acknowledgeAllButton.isEnabled = false
        state.acknowledgeAllTasks { [weak self] result in
            guard let self = self else { return }
            self.isAcknowledgingAll = false
            switch result {
            case .success:
                self.state.showToast("Alle Aufgaben quittiert.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
            self.refresh()
        }
    }

    private func acknowledgeSingleTask(_ task: PaperlessTask) {
        guard !acknowledgingTaskIDs.contains(task.id) else { return }
        acknowledgingTaskIDs.insert(task.id)
        showRows()
        state.acknowledgeTasks(ids: [task.id]) { [weak self] result in
            guard let self = self else { return }
            self.acknowledgingTaskIDs.remove(task.id)
            switch result {
            case .success:
                self.state.showToast("Aufgabe quittiert.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
            self.refresh()
        }
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 86 }
        return TaskPresentation.message(for: rows[row].task) != nil ? 108 : 82
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? TaskRowCellView)
            ?? TaskRowCellView()
        cell.identifier = Self.rowCellID
        configure(cell, with: rows[row])
        return cell
    }

    private func configure(_ cell: TaskRowCellView, with row: Row) {
        cell.configure(
            task: row.task,
            isAcknowledging: row.isAcknowledging,
            onOpenDocument: { [weak self] docID in self?.onOpenDocumentID(docID) },
            onAcknowledge: { [weak self] in self?.acknowledgeSingleTask(row.task) }
        )
    }
}

// MARK: - Presentation Formatting Helpers

private enum TaskPresentation {
    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "dd.MM.yyyy, HH:mm"
        return f
    }()

    private static let typeLabels: [String: String] = [
        "consume_file": "Dokument verarbeiten",
        "train_classifier": "Klassifizierer trainieren",
        "sanity_check": "Integritätsprüfung",
        "mail_fetch": "E-Mails abrufen",
        "llm_index": "KI-Index aktualisieren",
        "empty_trash": "Papierkorb leeren",
        "check_workflows": "Workflows prüfen",
        "bulk_update": "Dokumente aktualisieren",
        "reprocess_document": "Dokument neu verarbeiten",
        "build_share_link": "Freigabelink erstellen",
        "bulk_delete": "Dokumente löschen",
        "apply_ai_suggestions": "KI-Vorschläge anwenden"
    ]

    static func typeTitle(for task: PaperlessTask) -> String {
        if let mapped = typeLabels[task.taskType] {
            return mapped
        }
        if let display = task.taskTypeDisplay?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
            return display
        }
        return task.taskType
    }

    static func fileName(for task: PaperlessTask) -> String? {
        if let fromInput = task.inputData?["filename"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fromInput.isEmpty {
            return fromInput
        }
        if let legacy = task.taskFileName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !legacy.isEmpty {
            return legacy
        }
        return nil
    }

    static func relatedDocumentID(for task: PaperlessTask) -> Int? {
        if let first = task.relatedDocumentIds?.first {
            return first
        }
        if let raw = task.relatedDocument?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = Int(raw) {
            return parsed
        }
        if let fromResult = task.resultData?["document_id"]?.intValue {
            return fromResult
        }
        return nil
    }

    static func timestampAndDuration(for task: PaperlessTask) -> String {
        var parts: [String] = []
        if let date = DateFormatting.parsePaperlessDate(task.dateCreated) {
            parts.append(dateTimeFormatter.string(from: date))
        } else if !task.dateCreated.isEmpty {
            parts.append(task.dateCreated)
        }
        if let duration = formatDuration(task.durationSeconds) {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    static func formatDuration(_ seconds: Double?) -> String? {
        guard let seconds = seconds, seconds.isFinite, seconds >= 0 else { return nil }
        if seconds > 0 && seconds < 9.95 {
            let formatted = String(format: "%.1f", seconds)
                .replacingOccurrences(of: ".", with: ",")
                .replacingOccurrences(of: ",0", with: "")
            return "\(formatted) s"
        }
        let total = Int(seconds.rounded())
        if total < 60 {
            return "\(total) s"
        }
        let minutes = total / 60
        let remSeconds = total % 60
        if minutes < 60 {
            return remSeconds > 0 ? "\(minutes) Min. \(remSeconds) s" : "\(minutes) Min."
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes > 0 ? "\(hours) Std. \(remMinutes) Min." : "\(hours) Std."
    }

    static func message(for task: PaperlessTask) -> String? {
        if let data = task.resultData, !data.isEmpty {
            var lines: [String] = []
            func appendLine(_ value: String?) {
                guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !trimmed.isEmpty,
                      !lines.contains(trimmed) else { return }
                lines.append(trimmed)
            }

            let errType = data["error_type"]?.stringValue
            let errMsg = data["error_message"]?.stringValue
            if let t = errType, !t.isEmpty, let m = errMsg, !m.isEmpty {
                appendLine("\(t): \(m)")
            } else {
                appendLine(errMsg)
            }
            appendLine(data["error"]?.stringValue)
            appendLine(data["reason"]?.stringValue)
            appendLine(data["message"]?.stringValue)
            appendLine(data["result"]?.stringValue)
            if let dup = data["duplicate_of"], !dup.isNull {
                appendLine("Duplikat von Dokument #\(dup.displayString)")
            }
            if !lines.isEmpty {
                return lines.joined(separator: " · ")
            }
        }
        if let raw = task.result?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        return nil
    }
}

// MARK: - Subviews

private final class TasksRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class TaskFilterPillButton: NSView {
    var onClick: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "0")

    private var isSelected = false
    private var emphasizeDanger = false
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.borderWidth = 1

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(count: Int, selected: Bool, emphasizeDanger: Bool) {
        countLabel.setText(String(count))
        guard selected != isSelected || emphasizeDanger != self.emphasizeDanger else { return }
        isSelected = selected
        self.emphasizeDanger = emphasizeDanger
        applyColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isSelected {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPillActive, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPillActive, for: appearance)
            titleLabel.textColor = RedesignTheme.textPillActive
            countLabel.textColor = RedesignTheme.textPillActive.faded(0.85)
        } else if emphasizeDanger {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.dangerBorder : RedesignTheme.dangerSoft,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
            titleLabel.textColor = RedesignTheme.danger
            countLabel.textColor = RedesignTheme.danger
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            titleLabel.textColor = RedesignTheme.textPrimary
            countLabel.textColor = RedesignTheme.textSecondary
        }
    }
}

private final class TaskRowCellView: NSTableCellView {
    private let cardView = NSView()
    private let statusBadge = NSView()
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")

    private let primaryTitleLabel = NSTextField(labelWithString: "")
    private let secondarySubLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")

    private let actionsStack = NSStackView()
    private let openDocButton = PillIconButton(icon: .document, title: "Dokument öffnen")
    private let acknowledgeButton = PillIconButton(icon: .check, title: "Quittieren")

    private var currentStatus: PaperlessTaskStatus = .pending
    private var relatedDocumentID: Int?
    private var onOpenDocument: ((Int) -> Void)?
    private var onAcknowledge: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = RedesignTheme.radiusMD
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        statusBadge.wantsLayer = true
        statusBadge.layer?.cornerRadius = 10
        statusBadge.layer?.borderWidth = 1
        statusBadge.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(statusBadge)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusBadge.addSubview(statusDot)

        statusLabel.font = RedesignTheme.fontMicro
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBadge.addSubview(statusLabel)

        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        timeLabel.textColor = RedesignTheme.textTertiary
        timeLabel.lineBreakMode = .byTruncatingTail
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(timeLabel)

        primaryTitleLabel.font = RedesignTheme.fontRowTitle
        primaryTitleLabel.textColor = RedesignTheme.textPrimary
        primaryTitleLabel.lineBreakMode = .byTruncatingTail
        primaryTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        primaryTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(primaryTitleLabel)

        secondarySubLabel.font = RedesignTheme.fontMeta
        secondarySubLabel.textColor = RedesignTheme.textSecondary
        secondarySubLabel.lineBreakMode = .byTruncatingTail
        secondarySubLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        secondarySubLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(secondarySubLabel)

        messageLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        messageLabel.textColor = RedesignTheme.textSecondary
        messageLabel.maximumNumberOfLines = 2
        // Any truncating mode would keep the text on one line; the cell shortens the second one.
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.cell?.truncatesLastVisibleLine = true
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(messageLabel)

        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 8
        actionsStack.detachesHiddenViews = true
        actionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionsStack.setContentHuggingPriority(.required, for: .horizontal)
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(actionsStack)

        openDocButton.target = self
        openDocButton.action = #selector(openDocClicked)
        openDocButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(openDocButton)

        acknowledgeButton.target = self
        acknowledgeButton.action = #selector(acknowledgeClicked)
        acknowledgeButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(acknowledgeButton)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),

            statusBadge.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 11),
            statusBadge.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            statusBadge.heightAnchor.constraint(equalToConstant: 21),

            statusDot.leadingAnchor.constraint(equalTo: statusBadge.leadingAnchor, constant: 7),
            statusDot.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 5),
            statusLabel.trailingAnchor.constraint(equalTo: statusBadge.trailingAnchor, constant: -8),
            statusLabel.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),

            timeLabel.leadingAnchor.constraint(equalTo: statusBadge.trailingAnchor, constant: 10),
            timeLabel.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),
            timeLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -12),

            primaryTitleLabel.topAnchor.constraint(equalTo: statusBadge.bottomAnchor, constant: 7),
            primaryTitleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            primaryTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -14),

            secondarySubLabel.leadingAnchor.constraint(equalTo: primaryTitleLabel.trailingAnchor, constant: 8),
            secondarySubLabel.firstBaselineAnchor.constraint(equalTo: primaryTitleLabel.firstBaselineAnchor),
            secondarySubLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -14),

            messageLabel.topAnchor.constraint(equalTo: primaryTitleLabel.bottomAnchor, constant: 4),
            messageLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -14),

            actionsStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            actionsStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            openDocButton.heightAnchor.constraint(equalToConstant: 30),
            acknowledgeButton.heightAnchor.constraint(equalToConstant: 30)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        relatedDocumentID = nil
        onOpenDocument = nil
        onAcknowledge = nil
    }

    func configure(
        task: PaperlessTask,
        isAcknowledging: Bool,
        onOpenDocument: @escaping (Int) -> Void,
        onAcknowledge: @escaping () -> Void
    ) {
        self.currentStatus = task.status
        self.relatedDocumentID = TaskPresentation.relatedDocumentID(for: task)
        self.onOpenDocument = onOpenDocument
        self.onAcknowledge = onAcknowledge

        statusLabel.stringValue = task.status.displayLabel
        timeLabel.stringValue = TaskPresentation.timestampAndDuration(for: task)

        let typeTitle = TaskPresentation.typeTitle(for: task)
        if let fileName = TaskPresentation.fileName(for: task) {
            primaryTitleLabel.stringValue = fileName
            secondarySubLabel.stringValue = "· \(typeTitle)"
            secondarySubLabel.isHidden = false
        } else {
            primaryTitleLabel.stringValue = typeTitle
            secondarySubLabel.stringValue = ""
            secondarySubLabel.isHidden = true
        }

        if let msg = TaskPresentation.message(for: task) {
            messageLabel.stringValue = msg
            messageLabel.toolTip = msg
            messageLabel.isHidden = false
        } else {
            messageLabel.stringValue = ""
            messageLabel.toolTip = nil
            messageLabel.isHidden = true
        }

        openDocButton.isHidden = (relatedDocumentID == nil)
        acknowledgeButton.isHidden = task.acknowledged
        acknowledgeButton.isEnabled = !isAcknowledging

        applyColors()
    }

    @objc private func openDocClicked() {
        if let docID = relatedDocumentID {
            onOpenDocument?(docID)
        }
    }

    @objc private func acknowledgeClicked() {
        onAcknowledge?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        cardView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        cardView.layer?.borderColor = RedesignTheme.resolveCGColor(
            currentStatus == .failure ? RedesignTheme.dangerBorder : RedesignTheme.borderSubtle,
            for: appearance
        )

        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        switch currentStatus {
        case .pending:
            bg = RedesignTheme.bgSurfaceSubtle
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.textSecondary
        case .started:
            bg = RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.30)
            fg = RedesignTheme.accentText
        case .success:
            bg = RedesignTheme.successSoft
            border = RedesignTheme.successBorder
            fg = RedesignTheme.success
        case .failure:
            bg = RedesignTheme.dangerSoft
            border = RedesignTheme.dangerBorder
            fg = RedesignTheme.danger
        case .revoked:
            bg = RedesignTheme.warningSoft
            border = RedesignTheme.warningBorder
            fg = RedesignTheme.warning
        }

        statusBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        statusBadge.layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        statusDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(fg, for: appearance)
        statusLabel.textColor = fg

        messageLabel.textColor = currentStatus == .failure ? RedesignTheme.danger : RedesignTheme.textSecondary
    }
}
