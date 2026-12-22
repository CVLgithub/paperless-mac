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

        var documentID: Int? {
            if case .document(let doc) = self { return doc.id }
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
    private lazy var emptyState = DocumentEmptyStateView(onRetry: { [weak self] in self?.state.reloadDocuments() })

    var contentScrollView: NSScrollView { scrollView }
    var onScrollOffsetChanged: ((CGFloat) -> Void)?
    var currentScrollOffset: CGFloat { scrollView.contentView.bounds.origin.y + topContentInset }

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
        rows = newGroups.flatMap { group -> [TableRow] in
            let documents = group.documents.map { TableRow.document($0) }
            guard !group.label.isEmpty else { return documents }
            return [.section(title: group.label, count: documents.count)] + documents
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
            case .document(let document):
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
        case .section(let title, let count):
            (cell as? DocumentListSectionCellView)?.configure(title: title, count: count)
        case .document(let doc):
            (cell as? DocumentListRowCellView)?.configure(
                document: doc,
                state: state,
                isRowSelected: row == tableView.selectedRow,
                onToggleCheck: { [weak self] in self?.state.toggleDocumentSelection(doc.id) }
            )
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
        // In selection mode the first of the two clicks has already switched the document.
        if !state.isSelectionMode { onOpenDocument(doc) }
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
        guard !isRestoringSelection else { return }
        let selected = tableView.selectedRow
        updateAvailableRows()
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

        case .document:
            let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? DocumentListRowCellView)
                ?? DocumentListRowCellView()
            cell.identifier = Self.rowCellID
            configure(cell, row: row)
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
        titleLabel.setSectionTitle(title)
        countLabel.setText(String(count))
    }
}

private final class DocumentListRowCellView: NSTableCellView {
    private static let thumbnailSize: CGFloat = 96
    /// Room the title leaves for a badge even where there is none.
    private static let emptyBadgeWidth = StudiumBadgeView().fittingSize.width
    private static let white = NSColor.white.cgColor
    private static let typeFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private static let checkboxSize: NSSize = NSButton(checkboxWithTitle: "", target: nil, action: nil).intrinsicContentSize
    private static let titleHeight: CGFloat = measureLineHeight(font: RedesignTheme.fontRowTitle)
    private static let correspondentHeight: CGFloat = measureLineHeight(font: RedesignTheme.fontMeta)
    private static let dateHeight: CGFloat = measureLineHeight(font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular))
    private static let pagesHeight: CGFloat = measureLineHeight(font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    private static let typeHeight: CGFloat = measureLineHeight(font: typeFont)
    private static let typeSizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "")
        lbl.font = typeFont
        return lbl
    }()
    private static var typeWidthCache: [String: CGFloat] = [:]

    private static func measureLineHeight(font: NSFont) -> CGFloat {
        let lbl = NSTextField(labelWithString: "Ag")
        lbl.font = font
        return lbl.intrinsicContentSize.height
    }

    private static func cachedTypeTextWidth(_ text: String) -> CGFloat {
        if let known = typeWidthCache[text] { return known }
        typeSizingLabel.stringValue = text
        let w = typeSizingLabel.intrinsicContentSize.width
        if typeWidthCache.count > 500 { typeWidthCache.removeAll() }
        typeWidthCache[text] = w
        return w
    }

    private let cardView = NSView()
    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let thumbWrap = NSView()
    private let thumbView = AspectFillTopImageView(cornerRadius: RedesignTheme.radiusXS)
    private let titleLabel = NSTextField(labelWithString: "")
    private let correspondentLabel = NSTextField(labelWithString: "")
    /// Most documents have none, so it is made when first needed.
    private var studiumBadge: StudiumBadgeView?
    private var tagPills: [TagPillView] = []
    private let typeBadge = NSView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let pagesLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")

    private var shown: DocumentCardModel?
    fileprivate var shownDocumentID: Int? { shown?.documentID }
    private var isHighlighted = false
    private var onToggleCheck: (() -> Void)?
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
        cardView.layer?.borderWidth = 1
        addSubview(cardView)

        checkbox.target = self
        checkbox.action = #selector(checkboxClicked)
        checkbox.isHidden = true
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

        typeLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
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

    override func layout() {
        super.layout()
        laidOutScale = pixelsPerPoint
        cardView.frame = NSRect(x: 0, y: 1, width: bounds.width, height: max(0, bounds.height - 2))
        let card = cardView.bounds

        func centered(_ height: CGFloat) -> CGFloat { (card.height - height) / 2 }

        checkbox.place(NSRect(
            x: 12, y: centered(Self.checkboxSize.height), width: Self.checkboxSize.width, height: Self.checkboxSize.height
        ))
        let thumbX: CGFloat = shown?.isSelectionMode == true ? 36 : 12
        thumbWrap.frame = NSRect(x: thumbX, y: centered(44), width: 34, height: 44)
        thumbView.frame = thumbWrap.bounds

        // From the right edge towards the title.
        var right = card.width - 14
        dateLabel.place(NSRect(x: right - 82, y: centered(Self.dateHeight), width: 82, height: Self.dateHeight))
        right -= 82 + 10
        pagesLabel.place(NSRect(x: right - 42, y: centered(Self.pagesHeight), width: 42, height: Self.pagesHeight))
        right -= 42 + 12

        if !typeBadge.isHidden, let typeName = shown?.typeName {
            let textWidth = Self.cachedTypeTextWidth(typeName)
            let typeWidth = min(112, textWidth + 18)
            let typeX = right - typeWidth
            typeBadge.frame = roundedToPixels(NSRect(x: typeX, y: centered(21), width: typeWidth, height: 21))
            typeLabel.place(NSRect(
                x: typeX + 9 - typeBadge.frame.minX,
                y: roundedToPixel(centered(Self.typeHeight)) - typeBadge.frame.minY,
                width: typeWidth - 18,
                height: Self.typeHeight
            ))
            right -= typeWidth + 10
        }

        let pills = tagPills.filter { !$0.isHidden }
        for pill in pills.reversed() {
            pill.place(x: right - pill.width, centerY: card.height / 2)
            right -= pill.width + 5
        }
        if !pills.isEmpty { right += 5 }
        right -= 8

        if let badge = studiumBadge, !badge.isHidden {
            let size = badge.fittingSize
            badge.frame = roundedToPixels(
                NSRect(x: right - size.width, y: centered(size.height), width: size.width, height: size.height)
            )
            right -= size.width
        } else {
            right -= Self.emptyBadgeWidth
        }
        right -= 10

        let textX = thumbX + 34 + 12
        let titleY = card.height - 12 - Self.titleHeight
        let limit = max(0, right - textX)
        titleLabel.place(NSRect(x: textX, y: titleY, width: limit, height: Self.titleHeight))
        correspondentLabel.place(NSRect(
            x: textX, y: titleY - 2 - Self.correspondentHeight, width: limit, height: Self.correspondentHeight
        ))
    }

    @objc private func checkboxClicked() {
        onToggleCheck?()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail.cancel()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// Cheap if the row already shows the document like this.
    func configure(
        document: PaperlessDocument,
        state: AppState,
        isRowSelected: Bool,
        onToggleCheck: @escaping () -> Void
    ) {
        self.onToggleCheck = onToggleCheck
        let model = DocumentCardModel(document: document, state: state, tagLimit: 3, thumbnailSize: Self.thumbnailSize)
        let old = shown
        if model != old {
            shown = model
            show(model, insteadOf: old)
        }
        // Clicking the box switches it right away; the state decides what it shows.
        let boxState: NSControl.StateValue = model.isChecked ? .on : .off
        if checkbox.state != boxState { checkbox.state = boxState }
        let highlighted = model.isSelectionMode ? model.isChecked : isRowSelected
        if highlighted != isHighlighted {
            isHighlighted = highlighted
            applyCardColors()
        }
        thumbnail.load(
            document,
            key: model.thumbnailKey,
            isSameDocument: old?.documentID == model.documentID,
            state: state
        )
    }

    private func show(_ model: DocumentCardModel, insteadOf old: DocumentCardModel?) {
        if model.isSelectionMode != old?.isSelectionMode { checkbox.isHidden = !model.isSelectionMode }
        if model.badge != old?.badge { showBadge(model.badge) }
        if model.title != old?.title { titleLabel.stringValue = model.title }
        if model.correspondent != old?.correspondent { correspondentLabel.stringValue = model.correspondent }
        if model.pages != old?.pages { pagesLabel.stringValue = model.pages ?? "" }
        if model.date != old?.date { dateLabel.stringValue = model.date }
        if model.typeName != old?.typeName {
            typeBadge.isHidden = model.typeName == nil
            typeLabel.stringValue = model.typeName ?? ""
        }
        if model.tags != old?.tags { showTags(model.tags) }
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

    private func applyColors() {
        typeBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            RedesignTheme.bgSurfaceSubtle, for: effectiveAppearance
        )
        thumbWrap.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
        applyCardColors()
        applyThumbnailColor()
    }

    private func applyCardColors() {
        let fill = isHighlighted ? RedesignTheme.accentSoft : RedesignTheme.bgSurface
        let border = isHighlighted ? RedesignTheme.accent : RedesignTheme.borderSubtle
        cardView.layer?.backgroundColor = RedesignTheme.resolveCGColor(fill, for: effectiveAppearance)
        cardView.layer?.borderColor = RedesignTheme.resolveCGColor(border, for: effectiveAppearance)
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
