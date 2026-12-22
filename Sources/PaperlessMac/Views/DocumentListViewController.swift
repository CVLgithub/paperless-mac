import AppKit
import PaperlessCore

/// Reusable `NSTableView`-based document list matching `redesign-document-list-row`,
/// supporting bulk selection mode and Studium badges.
final class DocumentListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("DocumentListRowCell")
    private static let sectionCellID = NSUserInterfaceItemIdentifier("DocumentListSectionCell")

    private enum TableRow {
        case section(title: String, count: Int)
        case document(PaperlessDocument)
    }

    private let state: AppState
    private let onOpenDocument: (PaperlessDocument) -> Void
    private let onExportDocument: (PaperlessDocument) -> Void

    private let scrollView = NSScrollView()
    private let tableView = KeyHandlingTableView()
    private var rows: [TableRow] = []

    init(
        state: AppState,
        onOpenDocument: @escaping (PaperlessDocument) -> Void,
        onExportDocument: @escaping (PaperlessDocument) -> Void
    ) {
        self.state = state
        self.onOpenDocument = onOpenDocument
        self.onExportDocument = onExportDocument
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        self.view = root

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("DocListCol"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 6)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.action = #selector(rowSingleClicked)
        tableView.doubleAction = #selector(rowDoubleClicked)
        tableView.target = self
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.onEnterOrSpace = { [weak self] in self?.openSelectedRow() }

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        tableView.menu = contextMenu

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(studiumBadgesDidChange),
            name: .paperlessStudiumDidChange,
            object: state
        )

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func studiumBadgesDidChange() {
        if !view.isHidden {
            tableView.reloadData()
        }
    }

    func refresh() {
        var flat: [TableRow] = []
        for group in state.groupedDocuments {
            if !group.label.isEmpty {
                flat.append(.section(title: group.label, count: group.documents.count))
            }
            for doc in group.documents {
                flat.append(.document(doc))
            }
        }
        rows = flat
        tableView.reloadData()
    }

    @objc private func scrollBoundsDidChange(_ notification: Notification) {
        let clip = scrollView.contentView
        let docHeight = tableView.bounds.height
        let visibleBottom = clip.bounds.origin.y + clip.bounds.height
        if docHeight > 0 && visibleBottom >= docHeight - 360 {
            state.loadNextPageIfNeeded()
        }
    }

    @objc private func rowSingleClicked() {
        guard state.isSelectionMode else { return }
        let row = tableView.clickedRow
        guard row >= 0, row < rows.count, case .document(let doc) = rows[row] else { return }
        state.toggleDocumentSelection(doc.id)
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < rows.count, case .document(let doc) = rows[row] else { return }
        if state.isSelectionMode {
            state.toggleDocumentSelection(doc.id)
        } else {
            onOpenDocument(doc)
        }
    }

    private func openSelectedRow() {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count, case .document(let doc) = rows[row] else { return }
        if state.isSelectionMode {
            state.toggleDocumentSelection(doc.id)
        } else {
            onOpenDocument(doc)
        }
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .section: return 30
        case .document: return 64
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .document = rows[row] { return true }
        return false
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let selected = tableView.selectedRow
        for idx in 0..<rows.count {
            if case .document(let doc) = rows[idx],
               let cell = tableView.view(atColumn: 0, row: idx, makeIfNecessary: false) as? DocumentListRowCellView {
                let highlighted = state.isSelectionMode
                    ? state.selectedDocumentIDs.contains(doc.id)
                    : (idx == selected)
                cell.setRowSelected(highlighted)
            }
        }
        if !state.isSelectionMode, selected >= 0, selected < rows.count, case .document(let doc) = rows[selected] {
            DragFileManager.shared.prefetchInBackground(document: doc, state: state)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .section(let title, let count):
            let cell = (tableView.makeView(withIdentifier: Self.sectionCellID, owner: self) as? DocumentListSectionCellView)
                ?? DocumentListSectionCellView()
            cell.identifier = Self.sectionCellID
            cell.configure(title: title, count: count)
            return cell

        case .document(let doc):
            let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? DocumentListRowCellView)
                ?? DocumentListRowCellView()
            cell.identifier = Self.rowCellID
            let isChecked = state.selectedDocumentIDs.contains(doc.id)
            let isHighlighted = state.isSelectionMode ? isChecked : (row == tableView.selectedRow)
            cell.configure(
                document: doc,
                state: state,
                isSelected: isHighlighted,
                selectionMode: state.isSelectionMode,
                isBulkChecked: isChecked,
                onToggleCheck: { [weak self] in
                    self?.state.toggleDocumentSelection(doc.id)
                }
            )
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0, row < rows.count, case .document(let doc) = rows[row] else { return nil }
        return DragFileManager.shared.makePasteboardWriter(for: doc, state: state)
    }
}

extension DocumentListViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard clicked >= 0, clicked < rows.count, case .document(let doc) = rows[clicked] else { return }

        let openItem = NSMenuItem(title: "PDF öffnen", action: #selector(menuOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = doc
        menu.addItem(openItem)

        let checked = state.selectedDocumentIDs.contains(doc.id)
        let selectItem = NSMenuItem(
            title: checked ? "Auswahl aufheben" : "Für Massenaktion auswählen",
            action: #selector(menuToggleSelect(_:)),
            keyEquivalent: ""
        )
        selectItem.target = self
        selectItem.representedObject = doc
        menu.addItem(selectItem)

        let exportItem = NSMenuItem(title: "Datei exportieren…", action: #selector(menuExport(_:)), keyEquivalent: "")
        exportItem.target = self
        exportItem.representedObject = doc
        menu.addItem(exportItem)

        menu.addItem(.separator())

        let title = DragFileManager.shared.localFileURLIfCached(for: doc) != nil
            ? "Im Finder zeigen"
            : "Für Browser-Drag lokal laden"
        let revealItem = NSMenuItem(title: title, action: #selector(menuReveal(_:)), keyEquivalent: "")
        revealItem.target = self
        revealItem.representedObject = doc
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let trashItem = NSMenuItem(title: "In Papierkorb verschieben", action: #selector(menuMoveToTrash(_:)), keyEquivalent: "")
        trashItem.target = self
        trashItem.representedObject = doc
        menu.addItem(trashItem)
    }

    @objc private func menuOpen(_ sender: NSMenuItem) {
        if let doc = sender.representedObject as? PaperlessDocument { onOpenDocument(doc) }
    }

    @objc private func menuToggleSelect(_ sender: NSMenuItem) {
        if let doc = sender.representedObject as? PaperlessDocument { state.toggleDocumentSelection(doc.id) }
    }

    @objc private func menuExport(_ sender: NSMenuItem) {
        if let doc = sender.representedObject as? PaperlessDocument { onExportDocument(doc) }
    }

    @objc private func menuMoveToTrash(_ sender: NSMenuItem) {
        guard let doc = sender.representedObject as? PaperlessDocument else { return }
        state.deleteDocument(id: doc.id) { [weak self] result in
            if case .success = result {
                self?.state.showToast("„\(doc.displayTitle)“ in den Papierkorb verschoben.")
            } else if case .failure(let err) = result {
                self?.state.showToast(err.userMessage, isError: true)
            }
        }
    }

    @objc private func menuReveal(_ sender: NSMenuItem) {
        guard let doc = sender.representedObject as? PaperlessDocument else { return }
        if let url = DragFileManager.shared.localFileURLIfCached(for: doc) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            DragFileManager.shared.ensureLocalFile(for: doc, state: state) { result in
                if case .success(let url) = result {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }
}

private final class KeyHandlingTableView: NSTableView {
    var onEnterOrSpace: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 {
            onEnterOrSpace?()
            return
        }
        super.keyDown(with: event)
    }
}

private final class DocumentListSectionCellView: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = RedesignTheme.fontSectionTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        countLabel.font = RedesignTheme.fontMetaMedium
        countLabel.textColor = RedesignTheme.textTertiary
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 7),
            countLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, count: Int) {
        titleLabel.stringValue = title
        countLabel.stringValue = String(count)
    }
}

private final class DocumentListRowCellView: NSTableCellView {
    private let cardView = NSView()
    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var thumbLeadingConstraint: NSLayoutConstraint?
    private let thumbWrap = NSView()
    private let thumbView = AspectFillTopImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let correspondentLabel = NSTextField(labelWithString: "")
    private let studiumBadge = StudiumBadgeView()
    private let tagsStack = NSStackView()
    private let typeBadge = NSView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let pagesLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")

    private var documentID: Int?
    private var thumbnailToken: ThumbnailToken?
    private var isRowSelected = false
    private var onToggleCheck: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = RedesignTheme.radiusMD
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        checkbox.target = self
        checkbox.action = #selector(checkboxClicked)
        checkbox.isHidden = true
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(checkbox)

        thumbWrap.wantsLayer = true
        thumbWrap.layer?.cornerRadius = RedesignTheme.radiusXS
        thumbWrap.layer?.masksToBounds = true
        thumbWrap.layer?.borderWidth = 1
        thumbWrap.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(thumbWrap)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbWrap.addSubview(thumbView)

        titleLabel.font = RedesignTheme.fontRowTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(titleLabel)

        correspondentLabel.font = RedesignTheme.fontMeta
        correspondentLabel.textColor = RedesignTheme.textSecondary
        correspondentLabel.lineBreakMode = .byTruncatingTail
        correspondentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        correspondentLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(correspondentLabel)

        studiumBadge.setContentHuggingPriority(.required, for: .horizontal)
        studiumBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        studiumBadge.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(studiumBadge)

        tagsStack.orientation = .horizontal
        tagsStack.spacing = 5
        tagsStack.alignment = .centerY
        tagsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        tagsStack.setContentHuggingPriority(.required, for: .horizontal)
        tagsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(tagsStack)

        typeBadge.wantsLayer = true
        typeBadge.layer?.cornerRadius = 10
        typeBadge.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(typeBadge)

        typeLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        typeLabel.textColor = RedesignTheme.textSecondary
        typeLabel.lineBreakMode = .byTruncatingTail
        typeLabel.translatesAutoresizingMaskIntoConstraints = false
        typeBadge.addSubview(typeLabel)

        pagesLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        pagesLabel.textColor = RedesignTheme.textTertiary
        pagesLabel.alignment = .right
        pagesLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(pagesLabel)

        dateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        dateLabel.textColor = RedesignTheme.textSecondary
        dateLabel.alignment = .right
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(dateLabel)

        let thumbLead = thumbWrap.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12)
        thumbLeadingConstraint = thumbLead

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),

            checkbox.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            checkbox.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),

            thumbLead,
            thumbWrap.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            thumbWrap.widthAnchor.constraint(equalToConstant: 34),
            thumbWrap.heightAnchor.constraint(equalToConstant: 44),

            thumbView.leadingAnchor.constraint(equalTo: thumbWrap.leadingAnchor),
            thumbView.trailingAnchor.constraint(equalTo: thumbWrap.trailingAnchor),
            thumbView.topAnchor.constraint(equalTo: thumbWrap.topAnchor),
            thumbView.bottomAnchor.constraint(equalTo: thumbWrap.bottomAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: thumbWrap.trailingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: studiumBadge.leadingAnchor, constant: -10),

            correspondentLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            correspondentLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            correspondentLabel.trailingAnchor.constraint(lessThanOrEqualTo: studiumBadge.leadingAnchor, constant: -10),

            dateLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            dateLabel.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            dateLabel.widthAnchor.constraint(equalToConstant: 82),

            pagesLabel.trailingAnchor.constraint(equalTo: dateLabel.leadingAnchor, constant: -10),
            pagesLabel.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            pagesLabel.widthAnchor.constraint(equalToConstant: 42),

            typeBadge.trailingAnchor.constraint(equalTo: pagesLabel.leadingAnchor, constant: -12),
            typeBadge.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            typeBadge.heightAnchor.constraint(equalToConstant: 21),
            typeBadge.widthAnchor.constraint(lessThanOrEqualToConstant: 112),

            typeLabel.leadingAnchor.constraint(equalTo: typeBadge.leadingAnchor, constant: 9),
            typeLabel.trailingAnchor.constraint(equalTo: typeBadge.trailingAnchor, constant: -9),
            typeLabel.centerYAnchor.constraint(equalTo: typeBadge.centerYAnchor),

            tagsStack.trailingAnchor.constraint(equalTo: typeBadge.leadingAnchor, constant: -10),
            tagsStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),

            studiumBadge.trailingAnchor.constraint(equalTo: tagsStack.leadingAnchor, constant: -8),
            studiumBadge.centerYAnchor.constraint(equalTo: cardView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func checkboxClicked() {
        onToggleCheck?()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailToken?.cancel()
        thumbnailToken = nil
        thumbView.image = nil
        documentID = nil
        studiumBadge.configure(badge: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func setRowSelected(_ selected: Bool) {
        isRowSelected = selected
        applyColors()
    }

    func configure(
        document: PaperlessDocument,
        state: AppState,
        isSelected: Bool,
        selectionMode: Bool,
        isBulkChecked: Bool,
        onToggleCheck: @escaping () -> Void
    ) {
        thumbnailToken?.cancel()
        self.documentID = document.id
        self.isRowSelected = isSelected
        self.onToggleCheck = onToggleCheck

        checkbox.isHidden = !selectionMode
        checkbox.state = isBulkChecked ? .on : .off
        thumbLeadingConstraint?.constant = selectionMode ? 36 : 12

        studiumBadge.configure(badge: state.studiumBadge(for: document.id))

        titleLabel.stringValue = document.displayTitle
        correspondentLabel.stringValue = state.correspondentName(for: document.correspondent) ?? ""
        pagesLabel.stringValue = document.pageCount.map { "\($0) S." } ?? ""
        dateLabel.stringValue = DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString)

        if let typeName = state.documentTypeName(for: document.documentType), !typeName.isEmpty {
            typeBadge.isHidden = false
            typeLabel.stringValue = typeName
        } else {
            typeBadge.isHidden = true
        }

        for sub in tagsStack.arrangedSubviews {
            tagsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for tag in state.resolvedNonInboxTags(for: document, limit: 3) {
            tagsStack.addArrangedSubview(makeTagPill(tag))
        }

        thumbView.image = nil
        applyColors()

        let expectedID = document.id
        let demoCtx: (correspondent: String?, docType: String?, tags: [String])? = state.isDemoMode
            ? (
                correspondent: state.correspondentName(for: document.correspondent),
                docType: state.documentTypeName(for: document.documentType),
                tags: state.tagNames(for: document.tags ?? [])
            )
            : nil

        thumbnailToken = ThumbnailCache.shared.loadThumbnail(
            for: document,
            maxPixelSize: 96,
            apiClient: state.apiClient,
            demoContext: demoCtx
        ) { [weak self] image in
            guard let self = self, self.documentID == expectedID else { return }
            self.thumbView.image = image
            self.applyColors()
        }
    }

    private func makeTagPill(_ tag: Tag) -> NSView {
        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 10
        pill.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: effectiveAppearance)
        pill.translatesAutoresizingMaskIntoConstraints = false

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.25
        dot.layer?.backgroundColor = (NSColor.fromHex(tag.color) ?? RedesignTheme.textSecondary).cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(dot)

        let lbl = NSTextField(labelWithString: tag.name)
        lbl.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = RedesignTheme.textPrimary
        lbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(lbl)

        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: 21),
            dot.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 7),
            dot.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 6.5),
            dot.heightAnchor.constraint(equalToConstant: 6.5),
            lbl.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 5),
            lbl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
            lbl.centerYAnchor.constraint(equalTo: pill.centerYAnchor)
        ])
        return pill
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
        typeBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
    }
}
