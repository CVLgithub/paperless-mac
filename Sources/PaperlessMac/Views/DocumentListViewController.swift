import AppKit
import PaperlessCore
import QuartzCore

/// Reusable `NSTableView`-based document list matching `redesign-document-list-row`.
/// Implements L1 (one seamless card per time group via per-row `maskedCorners` + `CAShapeLayer`,
/// no group shadow for Catalina smoothness), L2 (always-visible circular selection B5),
/// L3 (Studium & version badges directly after title), L4 & L6 (fixed columns with progressive
/// narrow-window hiding keeping title >= 220 pt), L5 (`FullWidthTableView`), L7 (row hover),
/// and X3 (eye button opening standalone PDF window).
final class DocumentListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("DocumentListRowCell")
    private static let sectionCellID = NSUserInterfaceItemIdentifier("DocumentListSectionCell")

    private enum TableRow {
        case section(title: String, count: Int, isFirst: Bool)
        case document(PaperlessDocument, position: RowGroupPosition)

        var documentID: Int? {
            if case .document(let doc, _) = self { return doc.id }
            return nil
        }
    }

    /// Tells rows apart; a document that moves to another section is a new row there.
    private struct RowKey: Hashable {
        let section: DocumentTimeGroup.Key
        let documentID: Int?
    }

    private let state: AppState
    private let onOpenDocument: (PaperlessDocument) -> Void
    private let onPreviewDocument: (PaperlessDocument) -> Void
    private let onExportDocument: (PaperlessDocument) -> Void

    private let scrollView = OverlayScrollView()
    private let tableView = KeyHandlingTableView()
    private var rows: [TableRow] = []
    private var groups: [DocumentTimeGroup] = []
    private var shownListIdentity: Int?
    private var isRestoringSelection = false
    private var topContentInset: CGFloat = 0
    private var hasScrolledToInitialTop = false
    private var emptyStateCenterYConstraint: NSLayoutConstraint?
    private var simulatedHoverDocID: Int?
    private lazy var emptyState = DocumentEmptyStateView(onRetry: { [weak self] in self?.state.reloadDocuments() })

    var contentScrollView: NSScrollView { scrollView }
    var onScrollOffsetChanged: ((CGFloat) -> Void)?
    var currentScrollOffset: CGFloat { scrollView.contentView.bounds.origin.y + topContentInset }

    init(
        state: AppState,
        onOpenDocument: @escaping (PaperlessDocument) -> Void,
        onPreviewDocument: @escaping (PaperlessDocument) -> Void,
        onExportDocument: @escaping (PaperlessDocument) -> Void
    ) {
        self.state = state
        self.onOpenDocument = onOpenDocument
        self.onPreviewDocument = onPreviewDocument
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
        // L1: Zero gap between rows so each time group forms one continuous card.
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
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
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 84, right: 0)
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyState)

        let centerY = emptyState.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -24)
        emptyStateCenterYConstraint = centerY

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            emptyState.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            centerY
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !hasScrolledToInitialTop, topContentInset > 0, scrollView.contentView.bounds.height > 0 {
            hasScrolledToInitialTop = true
            scrollToTop()
        }
    }

    /// Reserves room at the top for the translucent top bar and scrolling filter header (X5).
    func setTopInset(_ inset: CGFloat) {
        let clamped = max(0, inset)
        guard abs(clamped - topContentInset) > 0.5 || abs(scrollView.contentInsets.top - clamped) > 0.5 else { return }
        let hadInset = scrollView.contentInsets.top > 0
        let oldOffset = hadInset ? (scrollView.contentView.bounds.origin.y + topContentInset) : 0
        topContentInset = clamped
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: clamped, left: 0, bottom: 84, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: RedesignTheme.topbarHeight, left: 0, bottom: 0, right: 0)
        let targetY = max(-clamped, oldOffset - clamped)
        if abs(scrollView.contentView.bounds.origin.y - targetY) > 0.5 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        emptyStateCenterYConstraint?.constant = max(0, clamped - RedesignTheme.topbarHeight) * 0.35
    }

    func scrollToOffset(_ offset: CGFloat) {
        let docHeight = tableView.bounds.height
        let visibleHeight = scrollView.contentView.bounds.height
        let maxOffset = max(0, docHeight + topContentInset + 84 - visibleHeight)
        let targetY = min(max(0, offset), maxOffset) - topContentInset
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        onScrollOffsetChanged?(currentScrollOffset)
    }

    /// Headless CI helper to render hover state on a specific row without moving the OS cursor.
    func setDemoHover(documentID: Int?) {
        simulatedHoverDocID = documentID
        tableView.enumerateAvailableRowViews { rowView, _ in
            guard let cell = rowView.view(atColumn: 0) as? DocumentListRowCellView else { return }
            let hovered = (documentID != nil && cell.shownDocumentID == documentID)
            cell.setSimulatedHover(hovered)
        }
    }

    /// Exposes the rendered title width of the first visible document row for CI layout checks (L6).
    var firstVisibleTitleColumnWidth: CGFloat {
        tableView.layoutSubtreeIfNeeded()
        var width: CGFloat = 0
        tableView.enumerateAvailableRowViews { rowView, _ in
            if width == 0, let cell = rowView.view(atColumn: 0) as? DocumentListRowCellView {
                width = cell.currentTitleColumnWidth
            }
        }
        return width
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Changes only what differs from what is shown.
    func refresh() {
        emptyState.update(state: state)
        let newGroups = state.groupedDocuments
        let isNewList = shownListIdentity != state.listIdentity
        var update = DocumentListUpdate.between(old: groups, new: newGroups)
        if case .partial = update, isNewList { update = .reload }

        switch update {
        case .unchanged:
            setGroups(newGroups)
            updateAvailableRows()
        case .partial:
            applyPartialUpdate(newGroups)
            updateAvailableRows()
        case .reload:
            reload(with: newGroups)
        }
        if isNewList && (shownListIdentity == nil || update != .unchanged) { scrollToTop() }
        shownListIdentity = state.listIdentity
    }

    private func setGroups(_ newGroups: [DocumentTimeGroup]) {
        guard groups != newGroups else { return }
        groups = newGroups
        rows = newGroups.enumerated().flatMap { sectionIndex, group -> [TableRow] in
            let count = group.documents.count
            let documents = group.documents.enumerated().map { docIndex, doc in
                TableRow.document(doc, position: RowGroupPosition.forIndex(docIndex, count: count))
            }
            guard !group.label.isEmpty else { return documents }
            return [.section(title: group.label, count: count, isFirst: sectionIndex == 0)] + documents
        }
    }

    private func rowKeys() -> [RowKey] {
        groups.flatMap { group -> [RowKey] in
            let keys = group.documents.map { RowKey(section: group.key, documentID: $0.id) }
            return group.label.isEmpty ? keys : [RowKey(section: group.key, documentID: nil)] + keys
        }
    }

    private func applyPartialUpdate(_ newGroups: [DocumentTimeGroup]) {
        let oldKeys = rowKeys()
        setGroups(newGroups)
        let newKeys = rowKeys()
        let oldSet = Set(oldKeys)
        let newSet = Set(newKeys)
        let removed = IndexSet(oldKeys.indices.filter { !newSet.contains(oldKeys[$0]) })
        let inserted = IndexSet(newKeys.indices.filter { !oldSet.contains(newKeys[$0]) })
        tableView.beginUpdates()
        if !removed.isEmpty { tableView.removeRows(at: removed, withAnimation: []) }
        if !inserted.isEmpty { tableView.insertRows(at: inserted, withAnimation: []) }
        tableView.endUpdates()
    }

    private func reload(with newGroups: [DocumentTimeGroup]) {
        let selected = tableView.selectedRow
        let selectedID = rows.indices.contains(selected) ? rows[selected].documentID : nil
        setGroups(newGroups)
        isRestoringSelection = true
        defer { isRestoringSelection = false }
        tableView.reloadData()
        // The table keeps the row number, but another document may stand there now.
        if let id = selectedID, let row = rows.firstIndex(where: { $0.documentID == id }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
    }

    /// For the check in CI: does the list show exactly what the state holds?
    var showsCurrentDocuments: Bool {
        tableView.layoutSubtreeIfNeeded()
        var visibleCount = 0
        var isCurrent = groups == state.groupedDocuments && tableView.numberOfRows == rows.count
        tableView.enumerateAvailableRowViews { rowView, row in
            visibleCount += 1
            guard rows.indices.contains(row) else {
                isCurrent = false
                return
            }
            let cell = rowView.view(atColumn: 0)
            switch rows[row] {
            case .section:
                if !(cell is DocumentListSectionCellView) { isCurrent = false }
            case .document(let document, _):
                if (cell as? DocumentListRowCellView)?.shownDocumentID != document.id { isCurrent = false }
            }
        }
        return isCurrent && (visibleCount == 0) == rows.isEmpty
    }

    /// Rows on screen and those prepared ahead of scrolling.
    private func updateAvailableRows() {
        tableView.enumerateAvailableRowViews { [weak self] rowView, row in
            guard let self = self, self.rows.indices.contains(row), let cell = rowView.view(atColumn: 0) else { return }
            self.configure(cell, row: row)
        }
    }

    private func configure(_ cell: Any, row: Int) {
        switch rows[row] {
        case .section(let title, let count, _):
            (cell as? DocumentListSectionCellView)?.configure(title: title, count: count)
        case .document(let doc, let position):
            let rowCell = cell as? DocumentListRowCellView
            rowCell?.configure(
                document: doc,
                position: position,
                state: state,
                isRowSelected: row == tableView.selectedRow,
                onToggleCheck: { [weak self] in self?.state.toggleDocumentSelection(doc.id) },
                onPreview: { [weak self] in self?.onPreviewDocument(doc) }
            )
            if let hoverID = simulatedHoverDocID {
                rowCell?.setSimulatedHover(doc.id == hoverID)
            }
        }
    }

    func scrollToTop() {
        let topY = -topContentInset
        guard abs(scrollView.contentView.bounds.origin.y - topY) > 0.5 else {
            onScrollOffsetChanged?(0)
            return
        }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: topY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        onScrollOffsetChanged?(0)
    }

    @objc private func scrollBoundsDidChange(_ notification: Notification) {
        onScrollOffsetChanged?(currentScrollOffset)
        if simulatedHoverDocID == nil {
            tableView.enumerateAvailableRowViews { rowView, _ in
                (rowView.view(atColumn: 0) as? DocumentListRowCellView)?.syncHoverWithMouse()
            }
        }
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
        guard row >= 0, row < rows.count, case .document(let doc, _) = rows[row] else { return }
        state.toggleDocumentSelection(doc.id)
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < rows.count, case .document(let doc, _) = rows[row] else { return }
        // In selection mode the first of the two clicks has already switched the document.
        if !state.isSelectionMode { onOpenDocument(doc) }
    }

    private func openSelectedRow() {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count, case .document(let doc, _) = rows[row] else { return }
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
        case .section(_, _, let isFirst): return isFirst ? 30 : 44
        case .document: return 64
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .document = rows[row] { return true }
        return false
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isRestoringSelection else { return }
        let selected = tableView.selectedRow
        updateAvailableRows()
        if !state.isSelectionMode, selected >= 0, selected < rows.count, case .document(let doc, _) = rows[selected] {
            DragFileManager.shared.prefetchInBackground(document: doc, state: state)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .section(let title, let count, _):
            let cell = (tableView.makeView(withIdentifier: Self.sectionCellID, owner: self) as? DocumentListSectionCellView)
                ?? DocumentListSectionCellView()
            cell.identifier = Self.sectionCellID
            cell.configure(title: title, count: count)
            return cell

        case .document:
            let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? DocumentListRowCellView)
                ?? DocumentListRowCellView()
            cell.identifier = Self.rowCellID
            configure(cell, row: row)
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0, row < rows.count, case .document(let doc, _) = rows[row] else { return nil }
        return DragFileManager.shared.makePasteboardWriter(for: doc, state: state)
    }
}

extension DocumentListViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = tableView.clickedRow
        guard clicked >= 0, clicked < rows.count, case .document(let doc, _) = rows[clicked] else { return }

        let openItem = NSMenuItem(title: "PDF öffnen", action: #selector(menuOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = doc
        menu.addItem(openItem)

        let previewItem = NSMenuItem(title: "In eigenem Fenster öffnen", action: #selector(menuPreview(_:)), keyEquivalent: "")
        previewItem.target = self
        previewItem.representedObject = doc
        menu.addItem(previewItem)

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

        let title = DragFileManager.shared.isCached(doc)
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

    @objc private func menuPreview(_ sender: NSMenuItem) {
        if let doc = sender.representedObject as? PaperlessDocument { onPreviewDocument(doc) }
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

private final class KeyHandlingTableView: FullWidthTableView {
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
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 7),
            countLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, count: Int) {
        titleLabel.setSectionTitle(title)
        countLabel.setText(String(count))
    }
}

private final class DocumentListRowCellView: NSTableCellView {
    private struct RowModel: Equatable {
        let card: DocumentCardModel
        let position: RowGroupPosition
    }

    private struct BorderKey: Equatable {
        let size: NSSize
        let position: RowGroupPosition
        let closed: Bool
    }

    private static let thumbnailSize: CGFloat = 96
    private static let white = NSColor.white.cgColor
    private static let typeFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private static let titleHeight: CGFloat = measureLineHeight(font: RedesignTheme.fontRowTitle)
    private static let correspondentHeight: CGFloat = measureLineHeight(font: RedesignTheme.fontMeta)
    private static let dateHeight: CGFloat = measureLineHeight(font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular))
    private static let pagesHeight: CGFloat = measureLineHeight(font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    private static let typeHeight: CGFloat = measureLineHeight(font: typeFont)

    private static let titleSizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "")
        lbl.font = RedesignTheme.fontRowTitle
        return lbl
    }()
    private static let typeSizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "")
        lbl.font = typeFont
        return lbl
    }()
    private static var titleWidthCache: [String: CGFloat] = [:]
    private static var typeWidthCache: [String: CGFloat] = [:]

    private static func measureLineHeight(font: NSFont) -> CGFloat {
        let lbl = NSTextField(labelWithString: "Ag")
        lbl.font = font
        return lbl.intrinsicContentSize.height
    }

    private static func cachedTitleTextWidth(_ text: String) -> CGFloat {
        if let known = titleWidthCache[text] { return known }
        titleSizingLabel.stringValue = text
        let w = ceil(titleSizingLabel.intrinsicContentSize.width)
        if titleWidthCache.count > 1000 { titleWidthCache.removeAll() }
        titleWidthCache[text] = w
        return w
    }

    private static func cachedTypeTextWidth(_ text: String) -> CGFloat {
        if let known = typeWidthCache[text] { return known }
        typeSizingLabel.stringValue = text
        let w = ceil(typeSizingLabel.intrinsicContentSize.width)
        if typeWidthCache.count > 500 { typeWidthCache.removeAll() }
        typeWidthCache[text] = w
        return w
    }

    private let cardView = NSView()
    private let borderLayer = CAShapeLayer()
    private let checkbox = CircularCheckboxButton(surfaceStyle: .surface)
    private let thumbWrap = NSView()
    private let thumbView = AspectFillTopImageView(cornerRadius: RedesignTheme.radiusXS)
    private let titleLabel = NSTextField(labelWithString: "")
    private let correspondentLabel = NSTextField(labelWithString: "")
    /// Most documents have none, so they are created when first needed.
    private var studiumBadge: StudiumBadgeView?
    private var versionBadge: VersionBadgeView?
    private var tagPills: [TagPillView] = []
    private var overflowTagPill: OverflowTagPillView?
    private let typeBadge = NSView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let pagesLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let eyeButton = CircularEyeButton(style: .listRow)

    private var shown: RowModel?
    fileprivate var shownDocumentID: Int? { shown?.card.documentID }
    fileprivate private(set) var currentTitleColumnWidth: CGFloat = 0
    private var isHighlighted = false
    private var isRowHovered = false
    private var isSimulatedHover = false
    private var lastBorderKey: BorderKey?
    private var tracking: NSTrackingArea?
    private var onToggleCheck: (() -> Void)?
    private var onPreview: (() -> Void)?
    private lazy var thumbnail = DocumentThumbnailLoader(
        maxPixelSize: DocumentListRowCellView.thumbnailSize
    ) { [weak self] image in
        self?.thumbView.image = image
        self?.applyThumbnailColor()
    }

    /// Placed by hand like the cards of the grid: rows appear while scrolling.
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = RedesignTheme.radiusMD
        cardView.layer?.masksToBounds = false
        addSubview(cardView)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1
        borderLayer.zPosition = 2
        cardView.layer?.addSublayer(borderLayer)

        checkbox.target = self
        checkbox.action = #selector(checkboxClicked)
        cardView.addSubview(checkbox)

        thumbWrap.wantsLayer = true
        thumbWrap.layer?.cornerRadius = RedesignTheme.radiusXS
        thumbWrap.layer?.borderWidth = 1
        cardView.addSubview(thumbWrap)
        thumbWrap.addSubview(thumbView)

        titleLabel.font = RedesignTheme.fontRowTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        cardView.addSubview(titleLabel)

        correspondentLabel.font = RedesignTheme.fontMeta
        correspondentLabel.textColor = RedesignTheme.textSecondary
        correspondentLabel.lineBreakMode = .byTruncatingTail
        cardView.addSubview(correspondentLabel)

        typeBadge.wantsLayer = true
        typeBadge.layer?.cornerRadius = 10
        typeBadge.isHidden = true
        cardView.addSubview(typeBadge)

        typeLabel.font = Self.typeFont
        typeLabel.textColor = RedesignTheme.textSecondary
        typeLabel.lineBreakMode = .byTruncatingTail
        typeBadge.addSubview(typeLabel)

        pagesLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        pagesLabel.textColor = RedesignTheme.textTertiary
        pagesLabel.alignment = .right
        cardView.addSubview(pagesLabel)

        dateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        dateLabel.textColor = RedesignTheme.textSecondary
        dateLabel.alignment = .right
        cardView.addSubview(dateLabel)

        eyeButton.target = self
        eyeButton.action = #selector(eyeClicked)
        cardView.addSubview(eyeButton)

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    private var laidOutScale: CGFloat = 0

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if laidOutScale != pixelsPerPoint { needsLayout = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isSimulatedHover else { return }
        setRowHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isSimulatedHover else { return }
        setRowHovered(false)
    }

    func syncHoverWithMouse() {
        guard isRowHovered, !isSimulatedHover, !isUnderMouse else { return }
        setRowHovered(false)
    }

    func setSimulatedHover(_ hovered: Bool) {
        isSimulatedHover = hovered
        setRowHovered(hovered)
    }

    private func setRowHovered(_ hovered: Bool) {
        guard hovered != isRowHovered else { return }
        isRowHovered = hovered
        eyeButton.setParentHovered(hovered)
        updateCheckboxOpacity()
        applyCardColors()
    }

    override func layout() {
        super.layout()
        laidOutScale = pixelsPerPoint
        cardView.frame = bounds
        let card = cardView.bounds
        guard card.width > 40, card.height > 0 else { return }

        updateCardShapeAndBorder()

        func centered(_ height: CGFloat) -> CGFloat { (card.height - height) / 2 }

        let cols = ListRowLayout.compute(rowWidth: card.width)
        currentTitleColumnWidth = cols.title.width

        // L2: Always-visible 20 pt circular checkbox with generous hit target.
        checkbox.frame = NSRect(x: cols.check.x - 4, y: centered(40), width: cols.check.width + 8, height: 40)

        // Thumbnail
        thumbWrap.frame = NSRect(x: cols.thumb.x, y: centered(44), width: cols.thumb.width, height: 44)
        thumbView.frame = thumbWrap.bounds

        // L3: Title + inline Studium & Version badges + Correspondent below.
        let hasCorrespondent = !(shown?.card.correspondent.isEmpty ?? true)
        let titleY: CGFloat = hasCorrespondent ? (card.height - 13 - Self.titleHeight) : centered(Self.titleHeight)
        let titleCenterY = titleY + Self.titleHeight / 2

        let showStudium = (studiumBadge?.isHidden == false)
        let showVersion = (versionBadge?.isHidden == false)
        let studiumW = showStudium ? (studiumBadge?.measuredWidth ?? 0) : 0
        let versionW = showVersion ? (versionBadge?.measuredWidth ?? 0) : 0
        let badgeH = StudiumBadgeView.badgeHeight

        let badgesTotalW = (studiumW > 0 ? 6 + studiumW : 0) + (versionW > 0 ? 5 + versionW : 0)
        let maxTitleW = max(60, cols.title.width - badgesTotalW)
        let measuredTitleW = Self.cachedTitleTextWidth(shown?.card.title ?? "")
        let actualTitleW = min(measuredTitleW, maxTitleW)
        titleLabel.place(NSRect(x: cols.title.x, y: titleY, width: actualTitleW, height: Self.titleHeight))

        var badgeX = cols.title.x + actualTitleW
        if showStudium, let badge = studiumBadge {
            badgeX += 6
            let w = min(studiumW, max(0, cols.title.maxX - badgeX))
            badge.frame = roundedToPixels(NSRect(x: badgeX, y: titleCenterY - badgeH / 2, width: w, height: badgeH))
            badgeX += w
        }
        if showVersion, let vBadge = versionBadge {
            badgeX += 5
            let w = min(versionW, max(0, cols.title.maxX - badgeX))
            vBadge.frame = roundedToPixels(NSRect(x: badgeX, y: titleCenterY - badgeH / 2, width: w, height: badgeH))
        }

        correspondentLabel.isHidden = !hasCorrespondent
        if hasCorrespondent {
            correspondentLabel.place(NSRect(
                x: cols.title.x,
                y: titleY - 2 - Self.correspondentHeight,
                width: cols.title.width,
                height: Self.correspondentHeight
            ))
        }

        // L4 + L6: Left-aligned Tags column with automatic "+N" truncation.
        let tags = shown?.card.tags ?? []
        if let tagsCol = cols.tags, !tags.isEmpty {
            let widths = tags.indices.map { tagPills[$0].width }
            let fit = ListRowLayout.fitTags(
                widths: widths,
                availableWidth: tagsCol.width,
                gap: 5,
                overflowPillWidth: { OverflowTagPillView.width(forCount: $0) }
            )
            var tx = tagsCol.x
            for idx in 0..<tagPills.count {
                if idx < fit.visibleCount {
                    tagPills[idx].isHidden = false
                    tagPills[idx].place(x: tx, centerY: card.height / 2)
                    tx += tagPills[idx].width + 5
                } else {
                    tagPills[idx].isHidden = true
                }
            }
            if fit.overflowCount > 0 {
                let pill = ensureOverflowTagPill()
                let hiddenNames = tags.dropFirst(fit.visibleCount).map { $0.name }
                pill.configure(count: fit.overflowCount, hiddenTagNames: hiddenNames)
                pill.isHidden = false
                pill.place(x: tx, centerY: card.height / 2)
            } else {
                overflowTagPill?.isHidden = true
            }
        } else {
            for pill in tagPills { pill.isHidden = true }
            overflowTagPill?.isHidden = true
        }

        // L4 + L6: Document Type column (hidden in narrow windows).
        if let typeCol = cols.type, let typeName = shown?.card.typeName {
            typeBadge.isHidden = false
            let textWidth = Self.cachedTypeTextWidth(typeName)
            let typeWidth = min(typeCol.width, textWidth + 18)
            typeBadge.frame = roundedToPixels(NSRect(x: typeCol.x, y: centered(21), width: typeWidth, height: 21))
            typeLabel.place(NSRect(
                x: typeCol.x + 9 - typeBadge.frame.minX,
                y: roundedToPixel(centered(Self.typeHeight)) - typeBadge.frame.minY,
                width: typeWidth - 18,
                height: Self.typeHeight
            ))
        } else {
            typeBadge.isHidden = true
        }

        // L4 + L6: Page count column (hidden in narrow windows).
        if let pagesCol = cols.pages, shown?.card.pages != nil {
            pagesLabel.isHidden = false
            pagesLabel.place(NSRect(x: pagesCol.x, y: centered(Self.pagesHeight), width: pagesCol.width, height: Self.pagesHeight))
        } else {
            pagesLabel.isHidden = true
        }

        // Date column (right-aligned).
        dateLabel.place(NSRect(x: cols.date.x, y: centered(Self.dateHeight), width: cols.date.width, height: Self.dateHeight))

        // X3: Eye button (rightmost column).
        eyeButton.frame = NSRect(x: cols.eye.x - 2, y: centered(40), width: cols.eye.width + 4, height: 40)
    }

    private func ensureOverflowTagPill() -> OverflowTagPillView {
        if let existing = overflowTagPill { return existing }
        let pill = OverflowTagPillView()
        cardView.addSubview(pill)
        overflowTagPill = pill
        return pill
    }

    private func updateCardShapeAndBorder() {
        let position = shown?.position ?? .single
        let closed = (position == .single) || isHighlighted
        let key = BorderKey(size: cardView.bounds.size, position: position, closed: closed)
        guard key != lastBorderKey else { return }
        lastBorderKey = key

        let topCorners: CACornerMask = cardView.isFlipped
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        let bottomCorners: CACornerMask = cardView.isFlipped
            ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        let mask: CACornerMask
        switch position {
        case .single: mask = topCorners.union(bottomCorners)
        case .first: mask = topCorners
        case .middle: mask = []
        case .last: mask = bottomCorners
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardView.layer?.maskedCorners = mask
        borderLayer.frame = cardView.bounds
        borderLayer.path = Self.makeBorderPath(
            bounds: cardView.bounds,
            position: position,
            closed: closed,
            radius: RedesignTheme.radiusMD
        )
        CATransaction.commit()
    }

    /// Builds a crisp 1 pt border path per group position without doubled seams between rows (L1).
    private static func makeBorderPath(
        bounds: CGRect,
        position: RowGroupPosition,
        closed: Bool,
        radius: CGFloat
    ) -> CGPath {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let r = min(radius - 0.5, rect.width / 2, rect.height / 2)
        let minX = rect.minX, maxX = rect.maxX
        let minY = rect.minY, maxY = rect.maxY
        let path = CGMutablePath()

        if closed {
            let roundTop = (position == .single || position == .first)
            let roundBottom = (position == .single || position == .last)
            let topR = roundTop ? r : 0
            let botR = roundBottom ? r : 0

            path.move(to: CGPoint(x: minX, y: minY + botR))
            if topR > 0 {
                path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: maxX, y: maxY), radius: topR)
                path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX, y: minY), radius: topR)
            } else {
                path.addLine(to: CGPoint(x: minX, y: maxY))
                path.addLine(to: CGPoint(x: maxX, y: maxY))
            }
            if botR > 0 {
                path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: minX, y: minY), radius: botR)
                path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX, y: maxY), radius: botR)
            } else {
                path.addLine(to: CGPoint(x: maxX, y: minY))
                path.addLine(to: CGPoint(x: minX, y: minY))
            }
            path.closeSubpath()
            return path
        }

        switch position {
        case .single:
            return path
        case .first:
            // Left + rounded top + right edge, plus 1 pt bottom divider separating from next row.
            path.move(to: CGPoint(x: minX, y: bounds.minY))
            path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: maxX, y: maxY), radius: r)
            path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX, y: bounds.minY), radius: r)
            path.addLine(to: CGPoint(x: maxX, y: bounds.minY))
            path.move(to: CGPoint(x: minX, y: minY))
            path.addLine(to: CGPoint(x: maxX, y: minY))
        case .middle:
            // Left + right edges, plus 1 pt bottom divider.
            path.move(to: CGPoint(x: minX, y: bounds.minY))
            path.addLine(to: CGPoint(x: minX, y: bounds.maxY))
            path.move(to: CGPoint(x: maxX, y: bounds.minY))
            path.addLine(to: CGPoint(x: maxX, y: bounds.maxY))
            path.move(to: CGPoint(x: minX, y: minY))
            path.addLine(to: CGPoint(x: maxX, y: minY))
        case .last:
            // Left + rounded bottom + right edge (row above already draws the 1 pt divider).
            path.move(to: CGPoint(x: minX, y: bounds.maxY))
            path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: maxX, y: minY), radius: r)
            path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: bounds.maxY), radius: r)
            path.addLine(to: CGPoint(x: maxX, y: bounds.maxY))
        }
        return path
    }

    @objc private func checkboxClicked() {
        onToggleCheck?()
    }

    @objc private func eyeClicked() {
        onPreview?()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail.cancel()
        isSimulatedHover = false
        setRowHovered(false)
        checkbox.resetHover()
        eyeButton.resetHover()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// Cheap if the row already shows the document like this.
    func configure(
        document: PaperlessDocument,
        position: RowGroupPosition,
        state: AppState,
        isRowSelected: Bool,
        onToggleCheck: @escaping () -> Void,
        onPreview: @escaping () -> Void
    ) {
        self.onToggleCheck = onToggleCheck
        self.onPreview = onPreview
        let card = DocumentCardModel(document: document, state: state, tagLimit: 8, thumbnailSize: Self.thumbnailSize)
        let model = RowModel(card: card, position: position)
        let old = shown
        if model != old {
            shown = model
            show(model, insteadOf: old)
        }
        checkbox.isChecked = card.isChecked
        updateCheckboxOpacity()

        let highlighted = card.isSelectionMode ? card.isChecked : isRowSelected
        if highlighted != isHighlighted {
            isHighlighted = highlighted
            applyCardColors()
            updateCardShapeAndBorder()
        }
        thumbnail.load(
            document,
            key: card.thumbnailKey,
            isSameDocument: old?.card.documentID == card.documentID,
            state: state
        )
    }

    private func show(_ model: RowModel, insteadOf old: RowModel?) {
        let card = model.card
        let oldCard = old?.card
        if model.position != old?.position {
            lastBorderKey = nil
        }
        if card.badge != oldCard?.badge { showBadge(card.badge) }
        if card.versionBadge != oldCard?.versionBadge { showVersionBadge(card.versionBadge) }
        if card.title != oldCard?.title { titleLabel.stringValue = card.title }
        if card.correspondent != oldCard?.correspondent { correspondentLabel.stringValue = card.correspondent }
        if card.pages != oldCard?.pages { pagesLabel.stringValue = card.pages ?? "" }
        if card.date != oldCard?.date { dateLabel.stringValue = card.date }
        if card.typeName != oldCard?.typeName {
            typeLabel.stringValue = card.typeName ?? ""
        }
        if card.tags != oldCard?.tags { showTags(card.tags) }
        needsLayout = true
    }

    private func showBadge(_ badge: StudiumAssignmentBadge?) {
        guard badge != nil || studiumBadge != nil else { return }
        let badgeView = studiumBadge ?? StudiumBadgeView()
        if studiumBadge == nil {
            studiumBadge = badgeView
            cardView.addSubview(badgeView)
        }
        badgeView.configure(badge: badge)
    }

    private func showVersionBadge(_ badge: DocumentVersionBadge?) {
        guard badge != nil || versionBadge != nil else { return }
        let badgeView = versionBadge ?? VersionBadgeView()
        if versionBadge == nil {
            versionBadge = badgeView
            cardView.addSubview(badgeView)
        }
        badgeView.configure(badge)
    }

    private func showTags(_ tags: [DocumentCardModel.TagDot]) {
        while tagPills.count < tags.count {
            let pill = TagPillView()
            tagPills.append(pill)
            cardView.addSubview(pill)
        }
        for (index, pill) in tagPills.enumerated() {
            pill.isHidden = index >= tags.count
            if index < tags.count { pill.configure(tags[index]) }
        }
    }

    private func updateCheckboxOpacity() {
        let full = (shown?.card.isChecked == true) || (shown?.card.isSelectionMode == true) || isRowHovered
        let target: CGFloat = full ? 1.0 : 0.45
        if abs(checkbox.alphaValue - target) > 0.01 {
            checkbox.alphaValue = target
        }
    }

    private func applyColors() {
        typeBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            RedesignTheme.bgSurfaceSubtle, for: effectiveAppearance
        )
        thumbWrap.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
        applyCardColors()
        applyThumbnailColor()
    }

    private func applyCardColors() {
        let appearance = effectiveAppearance
        let fill: NSColor
        if isHighlighted {
            fill = RedesignTheme.accentSoft
        } else if isRowHovered {
            fill = RedesignTheme.bgSurfaceHover
        } else {
            fill = RedesignTheme.bgSurface
        }
        let border = isHighlighted ? RedesignTheme.accent : RedesignTheme.borderSubtle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardView.layer?.backgroundColor = RedesignTheme.resolveCGColor(fill, for: appearance)
        borderLayer.strokeColor = RedesignTheme.resolveCGColor(border, for: appearance)
        CATransaction.commit()
    }

    private func applyThumbnailColor() {
        thumbWrap.layer?.backgroundColor = thumbView.image != nil
            ? Self.white
            : RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: effectiveAppearance)
    }
}

/// Tag name with its coloured dot. Kept and filled anew instead of being rebuilt for each row.
private final class TagPillView: NSView {
    private static let labelFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private static let sizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "Ag")
        lbl.font = labelFont
        return lbl
    }()
    private static let labelHeight: CGFloat = sizingLabel.intrinsicContentSize.height
    private static var textWidths: [String: CGFloat] = [:]

    private static func textWidth(for text: String) -> CGFloat {
        if let known = textWidths[text] { return known }
        sizingLabel.stringValue = text
        let w = sizingLabel.intrinsicContentSize.width
        if textWidths.count > 1000 { textWidths.removeAll() }
        textWidths[text] = w
        return w
    }

    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private var shown: DocumentCardModel.TagDot?
    private var textWidthValue: CGFloat = 0
    private(set) var width: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.25
        addSubview(dot)
        label.font = Self.labelFont
        label.textColor = RedesignTheme.textPrimary
        addSubview(label)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ tag: DocumentCardModel.TagDot) {
        guard tag != shown else { return }
        shown = tag
        label.stringValue = tag.name
        textWidthValue = Self.textWidth(for: tag.name)
        width = 18.5 + textWidthValue + 8
        applyColors()
    }

    /// Everything is rounded from its place in the row, so that dot and text stay centred.
    func place(x: CGFloat, centerY: CGFloat) {
        func rounded(_ rect: NSRect) -> NSRect { superview?.roundedToPixels(rect) ?? rect }
        frame = rounded(NSRect(x: x, y: centerY - 10.5, width: width, height: 21))
        dot.frame = rounded(NSRect(x: x + 7, y: centerY - 3.25, width: 6.5, height: 6.5))
            .offsetBy(dx: -frame.minX, dy: -frame.minY)
        let size = NSSize(width: textWidthValue, height: Self.labelHeight)
        let text = rounded(NSRect(x: x + 18.5, y: centerY - size.height / 2, width: size.width, height: size.height))
        label.place(NSRect(origin: text.offsetBy(dx: -frame.minX, dy: -frame.minY).origin, size: size))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: effectiveAppearance)
        let color = NSColor.fromHex(shown?.color) ?? RedesignTheme.textSecondary
        dot.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: effectiveAppearance)
    }
}

/// Compact "+N" pill shown in the Tags column when tags overflow the available column width (L6).
private final class OverflowTagPillView: NSView {
    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let sizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "+9")
        lbl.font = labelFont
        return lbl
    }()
    private static let labelHeight: CGFloat = sizingLabel.intrinsicContentSize.height
    private static var widthCache: [Int: CGFloat] = [:]

    static func width(forCount count: Int) -> CGFloat {
        if let known = widthCache[count] { return known }
        sizingLabel.stringValue = "+\(count)"
        let w = ceil(sizingLabel.intrinsicContentSize.width) + 14
        widthCache[count] = w
        return w
    }

    private let label = NSTextField(labelWithString: "")
    private var shownCount: Int = 0
    private var pillWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        label.font = Self.labelFont
        label.textColor = RedesignTheme.textSecondary
        label.alignment = .center
        addSubview(label)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(count: Int, hiddenTagNames: [String]) {
        if count != shownCount {
            shownCount = count
            label.stringValue = "+\(count)"
            pillWidth = Self.width(forCount: count)
        }
        toolTip = hiddenTagNames.joined(separator: ", ")
    }

    func place(x: CGFloat, centerY: CGFloat) {
        func rounded(_ rect: NSRect) -> NSRect { superview?.roundedToPixels(rect) ?? rect }
        frame = rounded(NSRect(x: x, y: centerY - 10.5, width: pillWidth, height: 21))
        let textW = max(0, pillWidth - 10)
        label.place(NSRect(x: 5, y: (21 - Self.labelHeight) / 2, width: textW, height: Self.labelHeight))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: effectiveAppearance)
    }
}
