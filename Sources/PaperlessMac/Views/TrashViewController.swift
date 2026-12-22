import AppKit
import PaperlessCore

/// Trash management view with multi-select restore, per-row restore/permanent delete,
/// and mandatory `NSAlert` confirmations before destructive deletion.
final class TrashViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("TrashRowCell")

    private let state: AppState

    private let titleLabel = NSTextField(labelWithString: "Papierkorb")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let refreshButton = PillIconButton(icon: .refresh, title: "Aktualisieren")
    private let restoreSelectedButton = PillIconButton(icon: .restore, title: "Ausgewählte wiederherstellen")
    private let emptyTrashButton = TrashDangerButton(icon: .trash, title: "Papierkorb leeren")

    private let selectionBar = NSView()
    private let selectAllCheckbox = CircularCheckboxButton(surfaceStyle: .surface)
    private let selectAllLabelButton = NSButton()
    private let selectionHintLabel = NSTextField(labelWithString: "Versionen werden zusammen mit ihrem Hauptdokument wiederhergestellt.")
    private let deleteSelectedButton = TrashDangerButton(icon: .trash, title: "Ausgewählte löschen")

    private let scrollView = OverlayScrollView()
    private let tableView = FullWidthTableView()

    private let emptyContainer = NSView()
    private let emptyIconBox = NSView()
    private let emptyIconView = NSImageView()
    private let emptyTitleLabel = NSTextField(labelWithString: "Der Papierkorb ist leer.")
    private let emptySubtitleLabel = NSTextField(labelWithString: "Gelöschte Dokumente erscheinen hier, bis sie wiederhergestellt oder endgültig entfernt werden.")

    private struct Row: Equatable {
        let document: PaperlessDocument
        let meta: String
        let isSelected: Bool
        let isBusy: Bool
    }

    private var trashedDocs: [PaperlessDocument] = []
    private var rows: [Row] = []
    private var selectedIDs: Set<Int> = []
    private var isBusy = false

    init(state: AppState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = TrashRootView()
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        self.view = root

        // Header
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerRow)

        titleLabel.setPageTitle("Papierkorb")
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

        refreshButton.toolTip = "Papierkorb aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(refreshButton)

        restoreSelectedButton.toolTip = "Ausgewählte Dokumente wiederherstellen"
        restoreSelectedButton.target = self
        restoreSelectedButton.action = #selector(restoreSelectedClicked)
        restoreSelectedButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(restoreSelectedButton)

        emptyTrashButton.toolTip = "Alle Dokumente im Papierkorb unwiderruflich löschen"
        emptyTrashButton.target = self
        emptyTrashButton.action = #selector(emptyTrashClicked)
        emptyTrashButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(emptyTrashButton)

        // Selection & Hint Bar
        selectionBar.wantsLayer = true
        selectionBar.layer?.cornerRadius = RedesignTheme.radiusSM
        selectionBar.layer?.borderWidth = 1
        selectionBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(selectionBar)

        selectAllCheckbox.target = self
        selectAllCheckbox.action = #selector(selectAllToggled)
        selectAllCheckbox.toolTip = "Alle auswählen"
        selectAllCheckbox.setAccessibilityLabel("Alle auswählen")
        selectAllCheckbox.translatesAutoresizingMaskIntoConstraints = false
        selectionBar.addSubview(selectAllCheckbox)

        selectAllLabelButton.isBordered = false
        selectAllLabelButton.attributedTitle = NSAttributedString(
            string: "Alle auswählen",
            attributes: [
                .font: RedesignTheme.fontMetaMedium,
                .foregroundColor: RedesignTheme.textPrimary
            ]
        )
        selectAllLabelButton.setAccessibilityLabel("Alle auswählen")
        selectAllLabelButton.target = self
        selectAllLabelButton.action = #selector(selectAllToggled)
        selectAllLabelButton.translatesAutoresizingMaskIntoConstraints = false
        selectionBar.addSubview(selectAllLabelButton)

        selectionHintLabel.font = RedesignTheme.fontMeta
        selectionHintLabel.textColor = RedesignTheme.textSecondary
        selectionHintLabel.lineBreakMode = .byTruncatingTail
        selectionHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        selectionHintLabel.translatesAutoresizingMaskIntoConstraints = false
        selectionBar.addSubview(selectionHintLabel)

        deleteSelectedButton.target = self
        deleteSelectedButton.action = #selector(deleteSelectedClicked)
        deleteSelectedButton.isHidden = true
        deleteSelectedButton.translatesAutoresizingMaskIntoConstraints = false
        selectionBar.addSubview(deleteSelectedButton)

        // TableView (Catalina-compatible)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TrashMainColumn"))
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
            restoreSelectedButton.heightAnchor.constraint(equalToConstant: 32),
            emptyTrashButton.heightAnchor.constraint(equalToConstant: 32),

            selectionBar.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            selectionBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            selectionBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            selectionBar.heightAnchor.constraint(equalToConstant: 40),

            selectAllCheckbox.leadingAnchor.constraint(equalTo: selectionBar.leadingAnchor, constant: 12),
            selectAllCheckbox.centerYAnchor.constraint(equalTo: selectionBar.centerYAnchor),
            selectAllCheckbox.widthAnchor.constraint(equalToConstant: CircularCheckboxButton.circleDiameter),
            selectAllCheckbox.heightAnchor.constraint(equalToConstant: CircularCheckboxButton.circleDiameter),

            selectAllLabelButton.leadingAnchor.constraint(equalTo: selectAllCheckbox.trailingAnchor, constant: 8),
            selectAllLabelButton.centerYAnchor.constraint(equalTo: selectionBar.centerYAnchor),

            selectionHintLabel.leadingAnchor.constraint(equalTo: selectAllLabelButton.trailingAnchor, constant: 14),
            selectionHintLabel.centerYAnchor.constraint(equalTo: selectionBar.centerYAnchor),
            selectionHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: deleteSelectedButton.leadingAnchor, constant: -12),

            deleteSelectedButton.trailingAnchor.constraint(equalTo: selectionBar.trailingAnchor, constant: -10),
            deleteSelectedButton.centerYAnchor.constraint(equalTo: selectionBar.centerYAnchor),
            deleteSelectedButton.heightAnchor.constraint(equalToConstant: 26),

            scrollView.topAnchor.constraint(equalTo: selectionBar.bottomAnchor, constant: 12),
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

        emptyIconView.image = VectorIcons.icon(.trash, size: 24, template: true)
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
            emptyContainer.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor, constant: -24),

            emptyIconBox.topAnchor.constraint(equalTo: emptyContainer.topAnchor),
            emptyIconBox.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyIconBox.widthAnchor.constraint(equalToConstant: 52),
            emptyIconBox.heightAnchor.constraint(equalToConstant: 52),

            emptyIconView.centerXAnchor.constraint(equalTo: emptyIconBox.centerXAnchor),
            emptyIconView.centerYAnchor.constraint(equalTo: emptyIconBox.centerYAnchor),

            emptyTitleLabel.topAnchor.constraint(equalTo: emptyIconBox.bottomAnchor, constant: 12),
            emptyTitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),

            emptySubtitleLabel.topAnchor.constraint(equalTo: emptyTitleLabel.bottomAnchor, constant: 6),
            emptySubtitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptySubtitleLabel.bottomAnchor.constraint(equalTo: emptyContainer.bottomAnchor)
        ])
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        selectionBar.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        selectionBar.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        emptyIconBox.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
    }

    // MARK: - Refresh

    func refresh() {
        guard isViewLoaded else { return }

        trashedDocs = state.trashedDocuments
        let validIDs = Set(trashedDocs.map { $0.id })
        selectedIDs = selectedIDs.intersection(validIDs)

        let total = max(state.trashedTotalCount, trashedDocs.count)
        if state.isLoadingTrash && trashedDocs.isEmpty {
            subtitleLabel.setText("Papierkorb wird geladen …")
        } else if total == 0 {
            subtitleLabel.setText("Keine gelöschten Dokumente")
        } else {
            let base = total == 1 ? "1 gelöschtes Dokument" : "\(total) gelöschte Dokumente"
            if !selectedIDs.isEmpty {
                subtitleLabel.setText("\(base) · \(selectedIDs.count) ausgewählt")
            } else {
                subtitleLabel.setText(base)
            }
        }

        let hasItems = !trashedDocs.isEmpty
        let hasSelection = !selectedIDs.isEmpty

        for (button, isEnabled) in [
            (restoreSelectedButton as NSButton, hasSelection && !isBusy),
            (emptyTrashButton as NSButton, hasItems && !isBusy),
            (deleteSelectedButton as NSButton, hasSelection && !isBusy)
        ] where button.isEnabled != isEnabled {
            button.isEnabled = isEnabled
        }
        selectionBar.setIsHidden(!hasItems)
        deleteSelectedButton.setIsHidden(!hasSelection)

        selectAllCheckbox.isChecked = hasItems && !selectedIDs.isEmpty && selectedIDs.count == trashedDocs.count

        let old = rows
        rows = trashedDocs.map {
            Row(document: $0, meta: meta(for: $0), isSelected: selectedIDs.contains($0.id), isBusy: isBusy)
        }
        tableView.showRows(rows, replacing: old) { [weak self] view, row in
            if let self = self, let cell = view as? TrashRowCellView { self.configure(cell, with: self.rows[row]) }
        }

        let showEmpty = trashedDocs.isEmpty
        emptyContainer.setIsHidden(!showEmpty)
        if showEmpty {
            if state.isLoadingTrash {
                emptyTitleLabel.setText("Papierkorb wird geladen …")
                emptySubtitleLabel.setText("Bitte einen Moment Geduld.")
            } else {
                emptyTitleLabel.setText("Der Papierkorb ist leer.")
                emptySubtitleLabel.setText("Gelöschte Dokumente erscheinen hier, bis sie wiederhergestellt oder endgültig entfernt werden.")
            }
        }
    }

    private func meta(for document: PaperlessDocument) -> String {
        let parts = [
            state.correspondentName(for: document.correspondent),
            state.documentTypeName(for: document.documentType)
        ].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Kein Korrespondent" : parts.joined(separator: " · ")
    }

    // MARK: - Actions

    @objc private func refreshClicked() {
        state.refreshTrash()
    }

    @objc private func selectAllToggled() {
        if selectedIDs.count == trashedDocs.count {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(trashedDocs.map { $0.id })
        }
        refresh()
    }

    @objc private func restoreSelectedClicked() {
        let ids = Array(selectedIDs).sorted()
        guard !ids.isEmpty else { return }
        performRestore(ids: ids)
    }

    @objc private func deleteSelectedClicked() {
        let ids = Array(selectedIDs).sorted()
        guard !ids.isEmpty else { return }
        let title = ids.count == 1
            ? "Dokument endgültig löschen?"
            : "\(ids.count) Dokumente endgültig löschen?"
        let info = ids.count == 1
            ? "Das ausgewählte Dokument wird unwiderruflich vom Server gelöscht. Diese Aktion kann nicht rückgängig gemacht werden."
            : "Die \(ids.count) ausgewählten Dokumente werden unwiderruflich vom Server gelöscht. Diese Aktion kann nicht rückgängig gemacht werden."
        presentDestructiveConfirmation(title: title, informativeText: info, confirmTitle: "Endgültig löschen") { [weak self] in
            self?.performPermanentDelete(ids: ids)
        }
    }

    @objc private func emptyTrashClicked() {
        guard !trashedDocs.isEmpty else { return }
        presentDestructiveConfirmation(
            title: "Papierkorb leeren?",
            informativeText: "Alle Dokumente im Papierkorb werden unwiderruflich gelöscht.",
            confirmTitle: "Papierkorb leeren"
        ) { [weak self] in
            self?.performPermanentDelete(ids: nil)
        }
    }

    private func toggleSelection(for docID: Int) {
        if selectedIDs.contains(docID) {
            selectedIDs.remove(docID)
        } else {
            selectedIDs.insert(docID)
        }
        refresh()
    }

    private func confirmDeleteSingle(_ doc: PaperlessDocument) {
        presentDestructiveConfirmation(
            title: "Dokument endgültig löschen?",
            informativeText: "„\(doc.displayTitle)“ wird unwiderruflich vom Server gelöscht. Diese Aktion kann nicht rückgängig gemacht werden.",
            confirmTitle: "Endgültig löschen"
        ) { [weak self] in
            self?.performPermanentDelete(ids: [doc.id])
        }
    }

    private func presentDestructiveConfirmation(
        title: String,
        informativeText: String,
        confirmTitle: String,
        onConfirm: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = informativeText
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Abbrechen")

        if let window = view.window {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    onConfirm()
                }
            }
        } else {
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                onConfirm()
            }
        }
    }

    private func performRestore(ids: [Int]) {
        guard !isBusy, !ids.isEmpty else { return }
        isBusy = true
        refresh()

        state.restoreFromTrash(documentIds: ids) { [weak self] result in
            guard let self = self else { return }
            self.isBusy = false
            switch result {
            case .success:
                for id in ids { self.selectedIDs.remove(id) }
                let msg = ids.count == 1
                    ? "Dokument wiederhergestellt."
                    : "\(ids.count) Dokumente wiederhergestellt."
                self.state.showToast(msg)
            case .failure(let error):
                let raw = error.userMessage
                if raw.range(of: "restore the root document", options: .caseInsensitive) != nil {
                    self.state.showToast("Stelle das Hauptdokument wieder her – einzelne Versionen kommen mit ihm zurück.", isError: true)
                } else {
                    self.state.showToast(raw, isError: true)
                }
            }
            self.refresh()
        }
    }

    private func performPermanentDelete(ids: [Int]?) {
        guard !isBusy else { return }
        isBusy = true
        refresh()

        state.emptyTrash(documentIds: ids) { [weak self] result in
            guard let self = self else { return }
            self.isBusy = false
            switch result {
            case .success:
                if let ids = ids {
                    for id in ids { self.selectedIDs.remove(id) }
                    let msg = ids.count == 1
                        ? "Dokument endgültig gelöscht."
                        : "\(ids.count) Dokumente endgültig gelöscht."
                    self.state.showToast(msg)
                } else {
                    self.selectedIDs.removeAll()
                    self.state.showToast("Papierkorb geleert.")
                }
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
        74
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? TrashRowCellView)
            ?? TrashRowCellView()
        cell.identifier = Self.rowCellID
        configure(cell, with: rows[row])
        return cell
    }

    private func configure(_ cell: TrashRowCellView, with row: Row) {
        let doc = row.document
        cell.configure(
            document: doc,
            meta: row.meta,
            state: state,
            isSelected: row.isSelected,
            isBusy: row.isBusy,
            onToggleSelect: { [weak self] in self?.toggleSelection(for: doc.id) },
            onRestore: { [weak self] in self?.performRestore(ids: [doc.id]) },
            onDeletePermanently: { [weak self] in self?.confirmDeleteSingle(doc) }
        )
    }
}

// MARK: - Helper Subviews

private final class TrashRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class TrashDangerButton: NSButton {
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(icon: VectorIcons.Name, title: String) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.borderWidth = 1
        image = VectorIcons.icon(icon, size: 13.5, template: true)
        imagePosition = .imageLeading
        imageHugsTitle = true
        self.title = " \(title) "
        font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isEnabled: Bool {
        didSet { applyColors() }
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 16, height: 30)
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
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        alphaValue = isEnabled ? 1.0 : 0.45
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            (isHovered && isEnabled) ? RedesignTheme.dangerBorder : RedesignTheme.dangerSoft,
            for: appearance
        )
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
        contentTintColor = RedesignTheme.danger
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: RedesignTheme.danger
            ]
        )
    }
}

private final class TrashRowCellView: NSTableCellView {
    private static let deletedDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "dd.MM.yyyy, HH:mm"
        return f
    }()

    private let cardView = NSView()
    private let checkbox = CircularCheckboxButton(surfaceStyle: .surface)
    private let thumbWrap = NSView()
    private let thumbView = AspectFillTopImageView(cornerRadius: RedesignTheme.radiusXS)

    private let titleRowStack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let versionBadge = NSView()
    private let versionLabel = NSTextField(labelWithString: "Version")
    private let metaLabel = NSTextField(labelWithString: "")
    private let deletedDateLabel = NSTextField(labelWithString: "")
    private let pagesLabel = NSTextField(labelWithString: "")

    private let actionsStack = NSStackView()
    private let restoreButton = PillIconButton(icon: .restore, title: "Wiederherstellen")
    private let deleteButton = TrashDangerButton(icon: .trash, title: "Endgültig löschen")

    private static let thumbnailSize: CGFloat = 96
    private var documentID: Int?
    private lazy var thumbnail = DocumentThumbnailLoader(maxPixelSize: Self.thumbnailSize) { [weak self] image in
        self?.thumbView.image = image
        self?.applyColors()
    }
    private var isRowSelected = false
    private var onToggleSelect: (() -> Void)?
    private var onRestore: (() -> Void)?
    private var onDeletePermanently: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = RedesignTheme.radiusMD
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        checkbox.target = self
        checkbox.action = #selector(checkboxToggled)
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(checkbox)

        thumbWrap.wantsLayer = true
        thumbWrap.layer?.cornerRadius = RedesignTheme.radiusXS
        thumbWrap.layer?.borderWidth = 1
        thumbWrap.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(thumbWrap)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbWrap.addSubview(thumbView)

        titleRowStack.orientation = .horizontal
        titleRowStack.alignment = .centerY
        titleRowStack.spacing = 7
        titleRowStack.detachesHiddenViews = true
        titleRowStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(titleRowStack)

        titleLabel.font = RedesignTheme.fontRowTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleRowStack.addArrangedSubview(titleLabel)

        versionBadge.wantsLayer = true
        versionBadge.layer?.cornerRadius = 8
        versionBadge.isHidden = true
        versionBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        versionBadge.setContentHuggingPriority(.required, for: .horizontal)
        versionBadge.translatesAutoresizingMaskIntoConstraints = false
        titleRowStack.addArrangedSubview(versionBadge)

        versionLabel.font = RedesignTheme.fontMicro
        versionLabel.textColor = RedesignTheme.textSecondary
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        versionBadge.addSubview(versionLabel)

        metaLabel.font = RedesignTheme.fontMeta
        metaLabel.textColor = RedesignTheme.textSecondary
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(metaLabel)

        deletedDateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        deletedDateLabel.textColor = RedesignTheme.textTertiary
        deletedDateLabel.lineBreakMode = .byTruncatingTail
        deletedDateLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        deletedDateLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(deletedDateLabel)

        pagesLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        pagesLabel.textColor = RedesignTheme.textTertiary
        pagesLabel.alignment = .right
        pagesLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        pagesLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(pagesLabel)

        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 8
        actionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionsStack.setContentHuggingPriority(.required, for: .horizontal)
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(actionsStack)

        restoreButton.target = self
        restoreButton.action = #selector(restoreClicked)
        restoreButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(restoreButton)

        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(deleteButton)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),

            checkbox.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            checkbox.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: CircularCheckboxButton.circleDiameter),
            checkbox.heightAnchor.constraint(equalToConstant: CircularCheckboxButton.circleDiameter),

            thumbWrap.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 10),
            thumbWrap.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            thumbWrap.widthAnchor.constraint(equalToConstant: 36),
            thumbWrap.heightAnchor.constraint(equalToConstant: 46),

            thumbView.topAnchor.constraint(equalTo: thumbWrap.topAnchor),
            thumbView.bottomAnchor.constraint(equalTo: thumbWrap.bottomAnchor),
            thumbView.leadingAnchor.constraint(equalTo: thumbWrap.leadingAnchor),
            thumbView.trailingAnchor.constraint(equalTo: thumbWrap.trailingAnchor),

            titleRowStack.leadingAnchor.constraint(equalTo: thumbWrap.trailingAnchor, constant: 12),
            titleRowStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 11),
            titleRowStack.trailingAnchor.constraint(lessThanOrEqualTo: pagesLabel.leadingAnchor, constant: -12),

            versionBadge.heightAnchor.constraint(equalToConstant: 18),

            versionLabel.leadingAnchor.constraint(equalTo: versionBadge.leadingAnchor, constant: 6),
            versionLabel.trailingAnchor.constraint(equalTo: versionBadge.trailingAnchor, constant: -6),
            versionLabel.centerYAnchor.constraint(equalTo: versionBadge.centerYAnchor),

            metaLabel.leadingAnchor.constraint(equalTo: titleRowStack.leadingAnchor),
            metaLabel.topAnchor.constraint(equalTo: titleRowStack.bottomAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: pagesLabel.leadingAnchor, constant: -12),

            deletedDateLabel.leadingAnchor.constraint(equalTo: titleRowStack.leadingAnchor),
            deletedDateLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 2),
            deletedDateLabel.trailingAnchor.constraint(lessThanOrEqualTo: pagesLabel.leadingAnchor, constant: -12),

            actionsStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            actionsStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            restoreButton.heightAnchor.constraint(equalToConstant: 30),
            deleteButton.heightAnchor.constraint(equalToConstant: 30),

            pagesLabel.trailingAnchor.constraint(equalTo: actionsStack.leadingAnchor, constant: -14),
            pagesLabel.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            pagesLabel.widthAnchor.constraint(equalToConstant: 46)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail.cancel()
        onToggleSelect = nil
        onRestore = nil
        onDeletePermanently = nil
    }

    func configure(
        document: PaperlessDocument,
        meta: String,
        state: AppState,
        isSelected: Bool,
        isBusy: Bool,
        onToggleSelect: @escaping () -> Void,
        onRestore: @escaping () -> Void,
        onDeletePermanently: @escaping () -> Void
    ) {
        let isSameDocument = documentID == document.id
        documentID = document.id
        self.isRowSelected = isSelected
        self.onToggleSelect = onToggleSelect
        self.onRestore = onRestore
        self.onDeletePermanently = onDeletePermanently

        checkbox.isChecked = isSelected
        checkbox.isEnabled = !isBusy
        restoreButton.isEnabled = !isBusy
        deleteButton.isEnabled = !isBusy

        let title = document.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let title = title, !title.isEmpty {
            titleLabel.stringValue = title
        } else if let orig = document.originalFileName, !orig.isEmpty {
            titleLabel.stringValue = orig
        } else {
            titleLabel.stringValue = "Dokument #\(document.id)"
        }

        versionBadge.isHidden = (document.rootDocument == nil)

        metaLabel.stringValue = meta

        if let deletedRaw = document.deletedAt, !deletedRaw.isEmpty {
            if let date = DateFormatting.parsePaperlessDate(deletedRaw) {
                deletedDateLabel.stringValue = "Gelöscht am \(Self.deletedDateFormatter.string(from: date))"
            } else {
                deletedDateLabel.stringValue = "Gelöscht am \(DateFormatting.formatMediumGermanDate(deletedRaw))"
            }
        } else {
            deletedDateLabel.stringValue = "Im Papierkorb"
        }

        if let pages = document.pageCount, pages > 0 {
            pagesLabel.stringValue = "\(pages) S."
        } else {
            pagesLabel.stringValue = "–"
        }

        applyColors()
        thumbnail.load(
            document,
            key: ThumbnailCache.shared.key(for: document, maxPixelSize: Self.thumbnailSize),
            isSameDocument: isSameDocument,
            state: state
        )
    }

    @objc private func checkboxToggled() { onToggleSelect?() }
    @objc private func restoreClicked() { onRestore?() }
    @objc private func deleteClicked() { onDeletePermanently?() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isRowSelected {
            cardView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            cardView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            cardView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
            cardView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        }
        thumbWrap.layer?.backgroundColor = (thumbView.image != nil)
            ? NSColor.white.cgColor
            : RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
        thumbWrap.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        versionBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
    }
}
