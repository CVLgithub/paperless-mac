import AppKit
import PaperlessCore
import QuartzCore

final class DocumentGridViewController: NSViewController,
    NSCollectionViewDataSource,
    NSCollectionViewDelegate,
    NSCollectionViewDelegateFlowLayout {

    private static let itemID = NSUserInterfaceItemIdentifier("DocumentCardItem")
    private static let headerID = NSUserInterfaceItemIdentifier("GroupSectionHeader")

    private let state: AppState
    private let onOpenDocument: (PaperlessDocument) -> Void
    private let onPreviewDocument: (PaperlessDocument) -> Void
    private let onExportDocument: (PaperlessDocument) -> Void

    private let scrollView = OverlayScrollView()
    private let collectionView = KeyHandlingCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()

    private lazy var emptyState = DocumentEmptyStateView(onRetry: { [weak self] in self?.state.reloadDocuments() })

    private let placeholders = LoadingPlaceholderView(margin: 20, lineSpacing: 14)
    /// For the pictures of the demo, which has nothing to wait for.
    private var isDemoLoading = false

    private var groups: [DocumentTimeGroup] = []
    private var shownListIdentity: Int?
    /// Single rows can only change once the collection view has laid out what it was given last.
    private var hasLaidOutGroups = false
    private var lastCalculatedWidth: CGFloat = 0
    private var topContentInset: CGFloat = 0
    private var hasScrolledToInitialTop = false
    private var emptyStateCenterYConstraint: NSLayoutConstraint?
    private var simulatedHoverDocID: Int?
    /// An arrow key moves the mark, which picks nothing in selection mode.
    private var isMovingMark = false
    /// The checked documents when the mouse was pressed last, in selection mode only.
    private var checkedBeforePress: Set<Int>?

    weak var quickLook: QuickLookController?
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

        flowLayout.minimumInteritemSpacing = CardGridLayout.spacing
        flowLayout.minimumLineSpacing = 14
        flowLayout.sectionInset = NSEdgeInsets(top: 10, left: 20, bottom: 84, right: 20)

        collectionView.collectionViewLayout = flowLayout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.setDraggingSourceOperationMask(.copy, forLocal: false)
        collectionView.register(DocumentCardItem.self, forItemWithIdentifier: Self.itemID)
        collectionView.register(
            GroupSectionHeaderView.self,
            forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: Self.headerID
        )
        collectionView.onReturn = { [weak self] in self?.openSelectedDocument() }
        collectionView.onSpace = { [weak self] in self?.quickLook?.toggle() }
        // A click on a card that is marked already would not count as a new choice.
        collectionView.onMouseDown = { [weak self] in
            guard let self = self else { return }
            self.checkedBeforePress = self.state.isSelectionMode ? self.state.selectedDocumentIDs : nil
            guard self.state.isSelectionMode else { return }
            self.collectionView.deselectItems(at: self.collectionView.selectionIndexPaths)
        }

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        placeholders.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(placeholders)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        setupEmptyState(in: root)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            placeholders.topAnchor.constraint(equalTo: root.topAnchor),
            placeholders.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            placeholders.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            placeholders.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupEmptyState(in root: NSView) {
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyState)
        let centerY = emptyState.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -24)
        emptyStateCenterYConstraint = centerY
        NSLayoutConstraint.activate([
            emptyState.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            centerY
        ])
    }

    /// Reserves room at the top for the translucent top bar and scrolling filter header (X5).
    func setTopInset(_ inset: CGFloat) {
        let clamped = max(0, inset)
        guard abs(clamped - topContentInset) > 0.5 || abs(scrollView.contentInsets.top - clamped) > 0.5 else { return }
        let hadInset = scrollView.contentInsets.top > 0
        let oldOffset = hadInset ? (scrollView.contentView.bounds.origin.y + topContentInset) : 0
        topContentInset = clamped
        placeholders.topInset = clamped + flowLayout.sectionInset.top
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: clamped, left: 0, bottom: 0, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: RedesignTheme.topbarHeight, left: 0, bottom: 0, right: 0)
        let targetY = max(-clamped, oldOffset - clamped)
        if abs(scrollView.contentView.bounds.origin.y - targetY) > 0.5 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        emptyStateCenterYConstraint?.constant = max(0, clamped - RedesignTheme.topbarHeight) * 0.35
    }

    func scrollToOffset(_ offset: CGFloat) {
        let docHeight = collectionView.bounds.height
        let visibleHeight = scrollView.contentView.bounds.height
        let maxOffset = max(0, docHeight + topContentInset - visibleHeight)
        let targetY = min(max(0, offset), maxOffset) - topContentInset
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        onScrollOffsetChanged?(currentScrollOffset)
    }

    /// Changes only what differs from what is shown.
    func refresh() {
        emptyState.update(state: state)
        placeholders.setVisible(isDemoLoading || (state.isLoading && state.documents.isEmpty))
        let newGroups = state.groupedDocuments
        let isNewList = shownListIdentity != state.listIdentity
        var update = DocumentListUpdate.between(old: groups, new: newGroups)
        if case .partial = update, isNewList || !hasLaidOutGroups { update = .reload }

        switch update {
        case .unchanged:
            groups = newGroups
            updateVisibleItems()
        case .partial(let changes):
            apply(changes, newGroups: newGroups)
            updateVisibleItems()
            updateVisibleHeaders()
        case .reload:
            reload(with: newGroups)
        }
        if isNewList && (shownListIdentity == nil || update != .unchanged) { scrollToTop() }
        shownListIdentity = state.listIdentity
    }

    private func reload(with newGroups: [DocumentTimeGroup]) {
        let selectedIDs = Set(collectionView.selectionIndexPaths.compactMap { document(at: $0)?.id })
        groups = newGroups
        hasLaidOutGroups = false
        updateItemSize(force: false)
        collectionView.reloadData()
        guard !selectedIDs.isEmpty else { return }
        var selection: Set<IndexPath> = []
        for (section, group) in newGroups.enumerated() {
            for (item, document) in group.documents.enumerated() where selectedIDs.contains(document.id) {
                selection.insert(IndexPath(item: item, section: section))
            }
        }
        collectionView.selectionIndexPaths = selection
    }

    private func apply(_ changes: DocumentListUpdate.Changes, newGroups: [DocumentTimeGroup]) {
        func paths(_ positions: [DocumentPosition]) -> Set<IndexPath> {
            Set(positions.map { IndexPath(item: $0.item, section: $0.section) })
        }
        let collectionView = self.collectionView
        collectionView.performBatchUpdates({
            self.groups = newGroups
            if !changes.deletedItems.isEmpty { collectionView.deleteItems(at: paths(changes.deletedItems)) }
            if !changes.deletedSections.isEmpty { collectionView.deleteSections(changes.deletedSections) }
            if !changes.insertedSections.isEmpty { collectionView.insertSections(changes.insertedSections) }
            if !changes.insertedItems.isEmpty { collectionView.insertItems(at: paths(changes.insertedItems)) }
        }, completionHandler: nil)
    }

    /// Where the card of a document is seen in the window, if it is.
    func cardFrame(ofDocument id: Int) -> NSRect? {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            if let card = collectionView.item(at: indexPath) as? DocumentCardItem, card.shownDocumentID == id {
                return card.sheetFrameInWindow
            }
        }
        return nil
    }

    /// For the check in CI: does the grid show exactly what the state holds?
    var showsCurrentDocuments: Bool {
        collectionView.layoutSubtreeIfNeeded()
        let expected = state.groupedDocuments
        guard groups == expected,
              collectionView.numberOfSections == expected.count,
              expected.indices.allSatisfy({
                  collectionView.numberOfItems(inSection: $0) == expected[$0].documents.count
              }) else { return false }
        let visible = collectionView.indexPathsForVisibleItems()
        return visible.isEmpty == expected.isEmpty && visible.allSatisfy { indexPath in
            let card = collectionView.item(at: indexPath) as? DocumentCardItem
            return card?.shownDocumentID == expected[indexPath.section].documents[indexPath.item].id
        }
    }

    private func updateVisibleItems() {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            guard let card = collectionView.item(at: indexPath) as? DocumentCardItem,
                  let doc = document(at: indexPath) else { continue }
            configure(card, with: doc)
        }
    }

    private func updateVisibleHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(
            ofKind: NSCollectionView.elementKindSectionHeader
        ) where indexPath.section < groups.count {
            let header = collectionView.supplementaryView(
                forElementKind: NSCollectionView.elementKindSectionHeader,
                at: indexPath
            ) as? GroupSectionHeaderView
            let group = groups[indexPath.section]
            header?.configure(title: group.label, count: group.documents.count)
        }
    }

    /// Headless CI helper: shows the grid as it is while the first documents are loading.
    func setDemoLoading(_ isLoading: Bool) {
        isDemoLoading = isLoading
        collectionView.isHidden = isLoading
        refresh()
    }

    /// For the check in CI: number of grey cards and how often the light passes over them.
    var placeholderState: (cards: Int, passes: Float?) { (placeholders.shownCardCount, placeholders.shimmerRepeats) }

    /// For the check in CI: the cards in sight, from the first one on.
    var demoCards: [DocumentCardItem] {
        collectionView.indexPathsForVisibleItems().sorted()
            .compactMap { collectionView.item(at: $0) as? DocumentCardItem }.filter { !$0.view.visibleBounds.isEmpty }
    }

    /// Headless CI helper to render hover state on a specific card without moving the OS cursor.
    func setDemoHover(documentID: Int?) {
        simulatedHoverDocID = documentID
        for indexPath in collectionView.indexPathsForVisibleItems() {
            guard let card = collectionView.item(at: indexPath) as? DocumentCardItem else { continue }
            let hovered = (documentID != nil && card.shownDocumentID == documentID)
            card.setSimulatedHover(hovered)
        }
    }

    private func configure(_ card: DocumentCardItem, with doc: PaperlessDocument) {
        card.configure(
            document: doc,
            state: state,
            onOpen: { [weak self] in self?.onOpenDocument(doc) },
            onPreview: { [weak self] in self?.onPreviewDocument(doc) },
            onExport: { [weak self] in self?.onExportDocument(doc) },
            onToggleSelect: { [weak self] in self?.state.toggleDocumentSelection(doc.id) }
        )
        card.onQuickLook = { [weak self] in self?.quickLook?.show(doc) }
        if let hoverID = simulatedHoverDocID {
            card.setSimulatedHover(doc.id == hoverID)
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

    override func viewDidLayout() {
        super.viewDidLayout()
        updateItemSize(force: false)
        if !hasScrolledToInitialTop, topContentInset > 0, scrollView.contentView.bounds.height > 0 {
            hasScrolledToInitialTop = true
            scrollToTop()
        }
    }

    private func updateItemSize(force: Bool) {
        let width = scrollView.contentView.bounds.width
        guard width > 100 else { return }
        if !force && abs(width - lastCalculatedWidth) < 2 { return }
        lastCalculatedWidth = width

        let horizontalInsets = flowLayout.sectionInset.left + flowLayout.sectionInset.right
        let newSize = CardGridLayout(available: max(200, width - horizontalInsets)).cardSize
        if flowLayout.itemSize != newSize {
            flowLayout.itemSize = newSize
            flowLayout.invalidateLayout()
        }
    }

    private func document(at indexPath: IndexPath) -> PaperlessDocument? {
        guard indexPath.section < groups.count,
              indexPath.item < groups[indexPath.section].documents.count else {
            return nil
        }
        return groups[indexPath.section].documents[indexPath.item]
    }

    private func openSelectedDocument() {
        guard let indexPath = collectionView.selectionIndexPaths.first,
              let doc = document(at: indexPath) else { return }
        if state.isSelectionMode {
            state.toggleDocumentSelection(doc.id)
        } else {
            onOpenDocument(doc)
        }
    }

    @objc private func scrollBoundsDidChange(_ notification: Notification) {
        onScrollOffsetChanged?(currentScrollOffset)
        if simulatedHoverDocID == nil {
            for indexPath in collectionView.indexPathsForVisibleItems() {
                (collectionView.item(at: indexPath) as? DocumentCardItem)?.syncHoverWithMouse()
            }
        }
        let clip = scrollView.contentView
        let docHeight = collectionView.bounds.height
        let visibleBottom = clip.bounds.origin.y + clip.bounds.height
        if docHeight > 0 && visibleBottom >= docHeight - 420 {
            state.loadNextPageIfNeeded()
        }
    }

    // MARK: - NSCollectionViewDataSource

    func numberOfSections(in collectionView: NSCollectionView) -> Int {
        groups.count
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        groups[section].documents.count
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.itemID, for: indexPath)
        guard let card = item as? DocumentCardItem, let doc = document(at: indexPath) else {
            return item
        }
        configure(card, with: doc)
        return card
    }

    /// Items prepared ahead of scrolling may have missed changes made in the meantime.
    func collectionView(
        _ collectionView: NSCollectionView,
        willDisplay item: NSCollectionViewItem,
        forRepresentedObjectAt indexPath: IndexPath
    ) {
        hasLaidOutGroups = true
        if let card = item as? DocumentCardItem, let doc = document(at: indexPath) {
            configure(card, with: doc)
        }
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        didEndDisplaying item: NSCollectionViewItem,
        forRepresentedObjectAt indexPath: IndexPath
    ) {
        (item as? DocumentCardItem)?.releaseThumbnail()
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
        at indexPath: IndexPath
    ) -> NSView {
        guard kind == NSCollectionView.elementKindSectionHeader,
              let header = collectionView.makeSupplementaryView(
                ofKind: kind,
                withIdentifier: Self.headerID,
                for: indexPath
              ) as? GroupSectionHeaderView else {
            return NSView()
        }
        let group = groups[indexPath.section]
        header.configure(title: group.label, count: group.documents.count)
        return header
    }

    // MARK: - NSCollectionViewDelegateFlowLayout

    func collectionView(
        _ collectionView: NSCollectionView,
        layout collectionViewLayout: NSCollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> NSSize {
        let label = groups[section].label
        return label.isEmpty ? .zero : NSSize(width: collectionView.bounds.width, height: 30)
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        layout collectionViewLayout: NSCollectionViewLayout,
        insetForSectionAt section: Int
    ) -> NSEdgeInsets {
        // Only the last section leaves room for the floating bulk bar.
        var insets = flowLayout.sectionInset
        insets.bottom = (section == groups.count - 1) ? 84 : 8
        return insets
    }

    // MARK: - Selection & Drag-Out

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let first = indexPaths.first, let doc = document(at: first) {
            if state.isSelectionMode {
                // The arrow keys only move on; Return picks the document.
                if isMovingMark || NSApp.currentEvent?.type == .keyDown {
                    quickLook?.markDidMove(to: doc.id)
                    return
                }
                collectionView.deselectItems(at: indexPaths)
                state.toggleDocumentSelection(doc.id)
                return
            }
            DragFileManager.shared.prefetchInBackground(document: doc, state: state)
            quickLook?.markDidMove(to: doc.id)
        }
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        pasteboardWriterForItemAt indexPath: IndexPath
    ) -> NSPasteboardWriting? {
        guard let doc = document(at: indexPath) else { return nil }
        return DragFileManager.shared.makePasteboardWriter(for: doc, state: state)
    }

    func collectionView(
        _ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
        forItemsAt indexPaths: Set<IndexPath>
    ) {
        guard let doc = indexPaths.first.flatMap({ document(at: $0) }) else { return }
        // The press that began to drag has already checked or unchecked the card.
        if let checked = checkedBeforePress, checked.contains(doc.id) != state.selectedDocumentIDs.contains(doc.id) {
            state.toggleDocumentSelection(doc.id)
        }
        state.documentActions.beginDragging(doc)
    }

    func collectionView(
        _ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
        dragOperation operation: NSDragOperation
    ) {
        state.documentActions.endDragging()
    }
}

extension DocumentGridViewController: QuickLookSource {
    var markedDocumentID: Int? { collectionView.selectionIndexPaths.first.flatMap { document(at: $0)?.id } }

    func mark(documentID: Int) {
        for (section, group) in groups.enumerated() {
            guard let item = group.documents.firstIndex(where: { $0.id == documentID }) else { continue }
            let indexPath = IndexPath(item: item, section: section)
            collectionView.selectionIndexPaths = [indexPath]
            if let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame {
                scrollView.reveal(
                    frame, topCover: RedesignTheme.topbarHeight + 12, bottomCover: state.isSelectionMode ? 84 : 12
                )
            }
            return
        }
    }

    func moveMark(with event: NSEvent) -> Bool {
        isMovingMark = true
        collectionView.keyDown(with: event)
        isMovingMark = false
        return true
    }

    func pressReturn() { openSelectedDocument() }

    func focus() { view.window?.makeFirstResponder(collectionView) }

    func pageView(ofDocument id: Int) -> NSView? {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            if let card = collectionView.item(at: indexPath) as? DocumentCardItem, card.shownDocumentID == id {
                return card.pageView
            }
        }
        return nil
    }
}

private final class KeyHandlingCollectionView: NSCollectionView {
    var onReturn: (() -> Void)?
    var onSpace: (() -> Void)?
    var onMouseDown: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36: onReturn?()
        case 49: if !event.isARepeat { onSpace?() }
        default: super.keyDown(with: event)
        }
    }
}

// MARK: - Section Header

final class GroupSectionHeaderView: NSView, NSCollectionViewElement {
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
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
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

// MARK: - Document Card Item (Zero NSVisualEffectView per card for Catalina smoothness!)

final class DocumentCardItem: NSCollectionViewItem {
    private static let white = NSColor.white.cgColor
    private static let dateFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    private static let microSizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "Ag")
        lbl.font = RedesignTheme.fontMicro
        return lbl
    }()
    private static let dateSizingLabel: NSTextField = {
        let lbl = NSTextField(labelWithString: "22.12.2026")
        lbl.font = dateFont
        return lbl
    }()
    private static let microTextHeight: CGFloat = microSizingLabel.intrinsicContentSize.height
    private static let dateTextHeight: CGFloat = dateSizingLabel.intrinsicContentSize.height
    private static var microWidths: [String: CGFloat] = [:]
    private static var dateWidths: [String: CGFloat] = [:]

    private static func cachedMicroWidth(_ text: String) -> CGFloat {
        if let known = microWidths[text] { return known }
        microSizingLabel.stringValue = text
        let w = microSizingLabel.intrinsicContentSize.width
        if microWidths.count > 500 { microWidths.removeAll() }
        microWidths[text] = w
        return w
    }

    private static func cachedDateWidth(_ text: String) -> CGFloat {
        if let known = dateWidths[text] { return known }
        dateSizingLabel.stringValue = text
        let w = dateSizingLabel.intrinsicContentSize.width
        if dateWidths.count > 1000 { dateWidths.removeAll() }
        dateWidths[text] = w
        return w
    }

    /// 5 pt soft-blue outer ring behind the sheet when selected (R5); created lazily.
    private var selectionRingView: NSView?
    private let sheetShadowWrapper = CardShadowView(cornerRadius: RedesignTheme.radiusMD)
    private let sheetView = NSView()
    private let thumbImageView = AspectFillTopImageView(cornerRadius: RedesignTheme.radiusMD)

    /// Created lazily on first hover or selection so idle/scrolling cards pay zero extra view cost.
    private var previewButton: CircularEyeButton?
    private var checkButton: CircularCheckboxButton?
    /// Placed in the meta row below the title (R2, R7); created lazily when present.
    private var studiumBadge: StudiumBadgeView?
    private var versionBadge: VersionBadgeView?

    private let typeBadge = NSView()
    private let typeBadgeLabel = NSTextField(labelWithString: "")
    private let pageBadge = NSView()
    private let pageBadgeLabel = NSTextField(labelWithString: "")

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private var tagDots: [NSView] = []

    private var document: PaperlessDocument?
    private weak var state: AppState?
    private var shown: DocumentCardModel?
    private lazy var thumbnail = DocumentThumbnailLoader(size: ThumbnailSize.card) { [weak self] image in
        self?.thumbImageView.image = image
        self?.applySheetColor()
    }
    private var onOpen: (() -> Void)?
    private var onPreview: (() -> Void)?
    private var onExport: (() -> Void)?
    private var onToggleSelect: (() -> Void)?
    /// Where it is missing, as on the start page, the context menu has no „Vorschau“.
    var onQuickLook: (() -> Void)?
    private var cachedTitleMeasure: (title: String, maxWidth: CGFloat, size: NSSize)?
    private(set) var isHovered = false
    private var isSimulatedHover = false
    private lazy var focusRing = FocusRing()
    private var hasKeyboardFocus = false
    private var isBulkChecked: Bool { shown?.isChecked == true && !isOnDashboard }
    private var isSelecting: Bool { shown?.isSelectionMode == true && !isOnDashboard }
    var shownDocumentID: Int? { shown?.documentID }

    /// The first page with what lies on it.
    var pageView: NSView { sheetView }

    /// The first page as it is seen, or nothing if the card is out of sight.
    var sheetFrameInWindow: NSRect? {
        guard isViewLoaded, view.window != nil, !view.isHiddenOrHasHiddenAncestor, !view.visibleBounds.isEmpty else { return nil }
        return sheetShadowWrapper.convert(sheetShadowWrapper.bounds, to: nil)
    }

    /// On the dashboard a card belongs to no list (H3): one click opens the document, and it cannot
    /// be picked for bulk actions. Set it before the view is loaded.
    var isOnDashboard = false

    /// Placed by hand: with hundreds of cards the layout engine is what makes scrolling stutter.
    override func loadView() {
        let root = CardRootView()
        root.onDoubleClick = { [weak self] in
            // In selection mode the first of the two clicks has already switched the document.
            if self?.state?.isSelectionMode != true { self?.onOpen?() }
        }
        if isOnDashboard {
            root.onClick = { [weak self] in self?.onOpen?() }
            root.onFocusChanged = { [weak self] in self?.showKeyboardFocus($0) }
        }
        root.onHoverChanged = { [weak self] hovered in
            guard let self = self, !self.isSimulatedHover else { return }
            self.setHovered(hovered, animated: true)
        }
        root.onContextMenu = { [weak self] in self?.buildContextMenu() }
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        root.onLayout = { [weak self] in self?.placeSubviews() }
        root.onScaleChanged = { [weak self] in self?.thumbnail.scaleDidChange(to: $0) }
        self.view = root

        root.addSubview(sheetShadowWrapper)

        sheetView.wantsLayer = true
        sheetView.layer?.cornerRadius = RedesignTheme.radiusMD
        sheetView.layer?.borderWidth = 1
        sheetShadowWrapper.addSubview(sheetView)
        sheetView.addSubview(thumbImageView)

        // Type badge (bottom-left) and page count badge (bottom-right)
        for (badge, label) in [(typeBadge, typeBadgeLabel), (pageBadge, pageBadgeLabel)] {
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 9
            badge.isHidden = true
            sheetView.addSubview(badge)
            label.font = RedesignTheme.fontMicro
            label.textColor = .white
            badge.addSubview(label)
        }
        typeBadgeLabel.lineBreakMode = .byTruncatingTail

        // Info area below sheet (R1, R2, R7)
        titleLabel.font = RedesignTheme.fontCardTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.maximumNumberOfLines = 2
        // Any truncating mode would keep the text on one line; the cell shortens the second one.
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.cell?.truncatesLastVisibleLine = true
        root.addSubview(titleLabel)

        dateLabel.font = Self.dateFont
        dateLabel.textColor = RedesignTheme.textSecondary
        root.addSubview(dateLabel)

        applyColors()
    }

    private func ensureSelectionRing() -> NSView {
        if let existing = selectionRingView { return existing }
        let ring = NSView()
        ring.wantsLayer = true
        ring.layer?.cornerRadius = RedesignTheme.radiusMD + 5
        ring.isHidden = true
        view.addSubview(ring, positioned: .below, relativeTo: sheetShadowWrapper)
        selectionRingView = ring
        return ring
    }

    private func ensurePreviewButton() -> CircularEyeButton {
        if let existing = previewButton { return existing }
        let btn = CircularEyeButton(style: .cardOverlay)
        btn.target = self
        btn.action = #selector(previewButtonClicked)
        btn.isHidden = true
        sheetView.addSubview(btn)
        previewButton = btn
        placeOverlayButtons(sheetSize: sheetView.bounds.size)
        return btn
    }

    private func ensureCheckButton() -> CircularCheckboxButton {
        if let existing = checkButton { return existing }
        let btn = CircularCheckboxButton(surfaceStyle: .onDocumentSheet)
        btn.target = self
        btn.action = #selector(checkButtonClicked)
        btn.isHidden = true
        sheetView.addSubview(btn)
        checkButton = btn
        placeOverlayButtons(sheetSize: sheetView.bounds.size)
        return btn
    }

    private func placeOverlayButtons(sheetSize: NSSize) {
        guard sheetSize.width > 0, sheetSize.height > 0 else { return }
        if let eye = previewButton {
            // 26 pt visual disc centered in 36×36 hitbox -> disc sits 8 pt from top-left edges.
            eye.frame = NSRect(x: 3, y: sheetSize.height - 39, width: 36, height: 36)
        }
        if let check = checkButton {
            // 20 pt visual circle centered in 36×36 hitbox -> circle sits 8 pt from top-right edges.
            check.frame = NSRect(x: sheetSize.width - 36, y: sheetSize.height - 36, width: 36, height: 36)
        }
    }

    private func placeSubviews() {
        let bounds = view.bounds
        let sheetHeight = (bounds.width * 1.32).rounded()
        let sheetFrame = NSRect(x: 0, y: bounds.height - sheetHeight, width: bounds.width, height: sheetHeight)
        if let ring = selectionRingView {
            ring.frame = sheetFrame.insetBy(dx: -5, dy: -5)
        }
        sheetShadowWrapper.frame = sheetFrame
        sheetView.frame = sheetShadowWrapper.bounds
        thumbImageView.frame = sheetView.bounds
        placeOverlayButtons(sheetSize: sheetView.bounds.size)
        if hasKeyboardFocus { updateFocusRing() }

        var typeLimit = bounds.width - 16
        if !pageBadge.isHidden, let pages = shown?.pages {
            let textW = Self.cachedMicroWidth(pages)
            let width = textW + 14
            pageBadge.frame = NSRect(x: bounds.width - 8 - width, y: 8, width: width, height: 19)
            pageBadgeLabel.place(NSRect(x: 7, y: (19 - Self.microTextHeight) / 2, width: textW, height: Self.microTextHeight))
            typeLimit -= width + 6
        }
        if !typeBadge.isHidden, let typeName = shown?.typeName {
            let textW = Self.cachedMicroWidth(typeName)
            let width = max(14, min(textW + 14, typeLimit))
            typeBadge.frame = NSRect(x: 8, y: 8, width: width, height: 19)
            typeBadgeLabel.place(NSRect(x: 7, y: (19 - Self.microTextHeight) / 2, width: width - 14, height: Self.microTextHeight))
        }

        // Only as wide as its text: with the same line breaks, a new card width needs no redrawing.
        let titleWidth = max(0, bounds.width - 4)
        let titleText = shown?.title ?? ""
        let titleSize: NSSize
        if let cached = cachedTitleMeasure, cached.title == titleText, abs(cached.maxWidth - titleWidth) < 0.5 {
            titleSize = cached.size
        } else {
            if titleLabel.preferredMaxLayoutWidth != titleWidth { titleLabel.preferredMaxLayoutWidth = titleWidth }
            let measured = titleLabel.intrinsicContentSize
            cachedTitleMeasure = (titleText, titleWidth, measured)
            titleSize = measured
        }
        let titleY = sheetFrame.minY - 8 - titleSize.height
        titleLabel.place(NSRect(x: 2, y: titleY, width: min(titleSize.width, titleWidth), height: titleSize.height))

        // R2 + R7: Meta row below title: Date · Studium Badge · Version Badge · Tag Dots (wrapping cleanly).
        let showStudium = (studiumBadge?.isHidden == false)
        let showVersion = (versionBadge?.isHidden == false)
        let badgeH = StudiumBadgeView.badgeHeight
        let row1Height: CGFloat = (showStudium || showVersion) ? badgeH : Self.dateTextHeight
        var rowBottom = titleY - 4 - row1Height
        var currentRowHeight = row1Height
        let maxRight = bounds.width - 2

        let dateText = shown?.date ?? ""
        let dateWidth = Self.cachedDateWidth(dateText)
        let dateY = rowBottom + (currentRowHeight - Self.dateTextHeight) / 2
        dateLabel.place(NSRect(x: 2, y: dateY, width: dateWidth, height: Self.dateTextHeight))
        var x = 2 + dateWidth + 6

        if showStudium, let badge = studiumBadge {
            let w = min(badge.measuredWidth, max(0, maxRight - 2))
            if x + w > maxRight && x > 2 {
                rowBottom -= badgeH + 3
                currentRowHeight = badgeH
                x = 2
            }
            badge.frame = view.roundedToPixels(NSRect(x: x, y: rowBottom + (currentRowHeight - badgeH) / 2, width: w, height: badgeH))
            x += w + 5
        }

        if showVersion, let vBadge = versionBadge {
            let w = min(vBadge.measuredWidth, max(0, maxRight - 2))
            if x + w > maxRight && x > 2 {
                rowBottom -= badgeH + 3
                currentRowHeight = badgeH
                x = 2
            }
            vBadge.frame = view.roundedToPixels(NSRect(x: x, y: rowBottom + (currentRowHeight - badgeH) / 2, width: w, height: badgeH))
            x += w + 5
        }

        let visibleDots = tagDots.filter { !$0.isHidden }
        if !visibleDots.isEmpty {
            let dotsWidth = CGFloat(visibleDots.count) * 6.5 + CGFloat(max(0, visibleDots.count - 1)) * 4
            let dotY: CGFloat
            if x + dotsWidth > maxRight && x > 2 {
                x = 2
                dotY = rowBottom - 3.5 - 6.5
            } else {
                dotY = rowBottom + (currentRowHeight - 6.5) / 2
            }
            for dot in visibleDots {
                dot.frame = view.roundedToPixels(NSRect(x: x, y: dotY, width: 6.5, height: 6.5))
                x += 6.5 + 4
            }
        }
    }

    override var isSelected: Bool {
        didSet {
            if isSelected != oldValue { applySelectionColors() }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail.cancel()
        isSimulatedHover = false
        setHovered(false, animated: false)
        previewButton?.resetHover()
        checkButton?.resetHover()
    }

    /// Resets hover if the card scrolled away from under the cursor (R4).
    func syncHoverWithMouse() {
        guard isHovered, !isSimulatedHover, !view.isUnderMouse else { return }
        setHovered(false, animated: false)
    }

    func setSimulatedHover(_ hovered: Bool) {
        isSimulatedHover = hovered
        setHovered(hovered, animated: false)
    }

    private func setHovered(_ hovered: Bool, animated: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        applyHoverTransform(animated: animated)
        sheetShadowWrapper.setShadowStyle(hovered ? RedesignTheme.Shadow.cardHover : RedesignTheme.Shadow.card, animated: animated)
        updateOverlayVisibility(animated: animated)
    }

    private func applyHoverTransform(animated: Bool) {
        let targetY: CGFloat = isHovered ? 2 : 0
        let target = CATransform3DMakeTranslation(0, targetY, 0)
        for targetView in [sheetShadowWrapper, selectionRingView].compactMap({ $0 }) {
            guard let layer = targetView.layer else { continue }
            if animated, targetView.window != nil {
                Motion.spring(
                    layer, from: SpringPose(y: isHovered ? 0 : 2), to: SpringPose(y: Double(targetY)), with: .appear
                )
            } else {
                Motion.stop(layer)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = target
            CATransaction.commit()
        }
    }

    private func updateOverlayVisibility(animated: Bool) {
        let showEye = isHovered && !isSelecting
        let showCheck = !isOnDashboard && (isHovered || isSelecting || isBulkChecked)

        if showEye {
            let eye = ensurePreviewButton()
            setOverlayButton(eye, visible: true, animated: animated)
        } else if let eye = previewButton {
            setOverlayButton(eye, visible: false, animated: animated)
        }

        if showCheck {
            let check = ensureCheckButton()
            check.isChecked = isBulkChecked
            setOverlayButton(check, visible: true, animated: animated)
        } else if let check = checkButton {
            check.isChecked = false
            setOverlayButton(check, visible: false, animated: animated)
        }
    }

    private func setOverlayButton(_ button: NSView, visible: Bool, animated: Bool) {
        if visible {
            let wasHidden = button.isHidden
            button.isHidden = false
            button.alphaValue = 1
            if wasHidden, animated, !Motion.isReduced, button.window != nil {
                Motion.fadeIn(button)
            }
            return
        }
        guard !button.isHidden else { return }
        guard animated, !Motion.isReduced, button.window != nil else {
            button.isHidden = true
            button.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.duration
            button.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak button] in
            guard let self = self, let button = button else { return }
            let stillHidden: Bool
            if button === self.previewButton {
                stillHidden = !(self.isHovered && !self.isSelecting)
            } else {
                stillHidden = !(self.isHovered || self.isSelecting || self.isBulkChecked)
            }
            if stillHidden { button.isHidden = true }
            button.alphaValue = 1
        })
    }

    @objc private func previewButtonClicked() {
        onPreview?()
    }

    @objc private func checkButtonClicked() {
        onToggleSelect?()
    }

    /// Out of sight: cards wait in a pool and would keep their pictures in graphics memory.
    func releaseThumbnail() {
        thumbnail.release()
    }

    /// Cheap if the card already shows the document like this.
    /// - Parameter progress: How far the document was read, in place of its number of pages.
    func configure(
        document: PaperlessDocument,
        state: AppState,
        progress: String? = nil,
        onOpen: @escaping () -> Void,
        onPreview: @escaping () -> Void,
        onExport: @escaping () -> Void,
        onToggleSelect: @escaping () -> Void
    ) {
        self.document = document
        self.state = state
        self.onOpen = onOpen
        self.onPreview = onPreview
        self.onExport = onExport
        self.onToggleSelect = onToggleSelect

        let model = DocumentCardModel(document: document, state: state, tagLimit: 5, progress: progress)
        let old = shown
        if model != old {
            shown = model
            show(model, insteadOf: old)
            if isOnDashboard {
                view.setAccessibilityLabel([model.title, model.date, progress].compactMap { $0 }.joined(separator: ", "))
            }
        }
        thumbnail.load(document, scale: view.pixelsPerPoint, state: state)
    }

    private func show(_ model: DocumentCardModel, insteadOf old: DocumentCardModel?) {
        if model.isSelectionMode != old?.isSelectionMode || model.isChecked != old?.isChecked {
            updateOverlayVisibility(animated: false)
            applySelectionColors()
        }

        var needsLayout = false
        if model.badge != old?.badge {
            showBadge(model.badge)
            needsLayout = true
        }
        if model.versionBadge != old?.versionBadge {
            showVersionBadge(model.versionBadge)
            needsLayout = true
        }
        if model.title != old?.title {
            titleLabel.stringValue = model.title
            if isOnDashboard { view.setAccessibilityLabel("\(model.title), \(model.date)") }
            needsLayout = true
        }
        if model.date != old?.date {
            dateLabel.stringValue = model.date
            needsLayout = true
        }
        if model.typeName != old?.typeName {
            typeBadge.isHidden = model.typeName == nil
            typeBadgeLabel.stringValue = model.typeName ?? ""
            needsLayout = true
        }
        if model.pages != old?.pages {
            pageBadge.isHidden = model.pages == nil
            pageBadgeLabel.stringValue = model.pages ?? ""
            needsLayout = true
        }
        if model.tags != old?.tags {
            showTagDots(model.tags)
            needsLayout = true
        }
        if needsLayout { view.needsLayout = true }
    }

    private func showBadge(_ badge: StudiumAssignmentBadge?) {
        guard badge != nil || studiumBadge != nil else { return }
        let badgeView = studiumBadge ?? StudiumBadgeView()
        if studiumBadge == nil {
            studiumBadge = badgeView
            view.addSubview(badgeView)
        }
        badgeView.configure(badge: badge)
    }

    private func showVersionBadge(_ badge: DocumentVersionBadge?) {
        guard badge != nil || versionBadge != nil else { return }
        let badgeView = versionBadge ?? VersionBadgeView()
        if versionBadge == nil {
            versionBadge = badgeView
            view.addSubview(badgeView)
        }
        badgeView.configure(badge)
    }

    private func showTagDots(_ tags: [DocumentCardModel.TagDot]) {
        while tagDots.count < tags.count {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.25
            tagDots.append(dot)
            view.addSubview(dot)
        }
        for (index, dot) in tagDots.enumerated() {
            dot.isHidden = index >= tags.count
            guard index < tags.count else { continue }
            let color = NSColor.fromHex(tags[index].color) ?? RedesignTheme.textSecondary
            dot.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: view.effectiveAppearance)
            dot.toolTip = tags[index].name
        }
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        sheetShadowWrapper.applyShadow(for: appearance)
        let badgeBg = RedesignTheme.resolveCGColor(RedesignTheme.pageBadgeBg, for: appearance)
        typeBadge.layer?.backgroundColor = badgeBg
        pageBadge.layer?.backgroundColor = badgeBg
        showTagDots(shown?.tags ?? [])
        applySheetColor()
        applySelectionColors()
        if hasKeyboardFocus { updateFocusRing() }
    }

    private func applySheetColor() {
        sheetView.layer?.backgroundColor = thumbImageView.image != nil
            ? Self.white
            : RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: view.effectiveAppearance)
    }

    /// G5: the same ring as around every other control, here around the page.
    private func showKeyboardFocus(_ hasFocus: Bool) {
        hasKeyboardFocus = hasFocus && FocusRing.isKeyboardInUse
        updateFocusRing()
    }

    private func updateFocusRing() {
        if hasKeyboardFocus {
            focusRing.show(
                on: sheetShadowWrapper.layer, around: sheetShadowWrapper.bounds, cornerRadius: RedesignTheme.radiusMD,
                appearance: view.effectiveAppearance
            )
        } else {
            focusRing.hide()
        }
    }

    private func applySelectionColors() {
        let appearance = view.effectiveAppearance
        let accent = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        let isMarked = isSelected || isBulkChecked
        sheetView.layer?.borderWidth = isMarked ? 2 : 1
        sheetView.layer?.borderColor = isMarked
            ? accent
            : RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        if isMarked {
            let ring = ensureSelectionRing()
            ring.frame = sheetShadowWrapper.frame.insetBy(dx: -5, dy: -5)
            ring.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentRing, for: appearance)
            ring.isHidden = false
            applyHoverTransform(animated: false)
        } else {
            selectionRingView?.isHidden = true
        }
        checkButton?.isChecked = isBulkChecked
    }

    private func buildContextMenu() -> NSMenu? {
        guard let doc = document else { return nil }
        var items: [NSMenuItem] = []

        let openItem = NSMenuItem(title: "PDF öffnen", action: #selector(ctxOpen), keyEquivalent: "")
        openItem.target = self
        items.append(openItem)
        if onQuickLook != nil { items.append(.quickLook(target: self, action: #selector(ctxQuickLook))) }

        let previewItem = NSMenuItem(title: "In eigenem Fenster öffnen", action: #selector(ctxPreview), keyEquivalent: "")
        previewItem.target = self
        items.append(previewItem)

        let selectItem = NSMenuItem(
            title: isBulkChecked ? "Auswahl aufheben" : "Für Massenaktion auswählen",
            action: #selector(ctxToggleSelect),
            keyEquivalent: ""
        )
        selectItem.target = self
        if !isOnDashboard { items.append(selectItem) }

        let exportItem = NSMenuItem(title: "Datei exportieren…", action: #selector(ctxExport), keyEquivalent: "")
        exportItem.target = self
        items.append(exportItem)

        let prefetchTitle = DragFileManager.shared.isCached(doc)
            ? "Im Finder zeigen"
            : "Für Browser-Drag lokal laden"
        let finderItem = NSMenuItem(title: prefetchTitle, action: #selector(ctxRevealOrPrefetch), keyEquivalent: "")
        finderItem.target = self
        items.append(finderItem)

        let menu = NSMenu()
        guard let state = state else { return nil }
        DocumentMenu.fill(menu, for: doc, own: items, canBeSelection: !isOnDashboard, state: state, anchor: view)
        return menu
    }

    @objc private func ctxOpen() { onOpen?() }
    @objc private func ctxQuickLook() { onQuickLook?() }
    @objc private func ctxPreview() { onPreview?() }
    @objc private func ctxToggleSelect() { onToggleSelect?() }
    @objc private func ctxExport() { onExport?() }

    @objc private func ctxRevealOrPrefetch() {
        guard let doc = document, let state = state else { return }
        if let url = DragFileManager.shared.localFileURLIfCached(for: doc) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            DragFileManager.shared.ensureLocalFile(for: doc, state: state) { result in
                switch result {
                case .success: state.showToast("„\(doc.displayTitle)“ ist geladen und kann in den Browser gezogen werden.")
                case .failure(let error): state.showToast(error.userMessage, isError: true)
                }
            }
        }
    }
}

private final class CardRootView: NSView, MovesAsOne {
    var onDoubleClick: (() -> Void)?
    /// Makes the card a button: for mouse, keyboard and VoiceOver.
    var onClick: (() -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onContextMenu: (() -> NSMenu?)?
    var onAppearanceChanged: (() -> Void)?
    var onLayout: (() -> Void)?
    var onScaleChanged: ((CGFloat) -> Void)?

    private var laidOutScale: CGFloat = 0
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        tracking = followMouse(insteadOf: tracking)
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if laidOutScale != pixelsPerPoint { needsLayout = true }
        if window != nil { onScaleChanged?(pixelsPerPoint) }
    }

    override func layout() {
        super.layout()
        laidOutScale = pixelsPerPoint
        onLayout?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isResized = newSize != frame.size
        super.setFrameSize(newSize)
        if isResized { needsLayout = true }
    }

    override var acceptsFirstResponder: Bool {
        onClick != nil && (NSApp.isFullKeyboardAccessEnabled || FocusRing.isAlwaysShown)
    }

    override func becomeFirstResponder() -> Bool {
        onFocusChanged?(true)
        if onClick != nil { scrollToVisible(bounds.insetBy(dx: 0, dy: -12)) }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        onFocusChanged?(false)
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if let onClick = onClick, event.keyCode == 36 || event.keyCode == 49 { onClick() } else { super.keyDown(with: event) }
    }

    override func isAccessibilityElement() -> Bool { onClick != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { onClick == nil ? super.accessibilityRole() : .button }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return onClick != nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }

    /// Like every other button, also while another app is in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onClick != nil }

    /// As a button the card takes the mouse itself; its picture would refuse such a first click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return onClick == nil || hit == nil || hit is NSButton ? hit : self
    }

    override func mouseUp(with event: NSEvent) {
        guard let onClick = onClick else { return super.mouseUp(with: event) }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }

    override func mouseDown(with event: NSEvent) {
        if onClick != nil { return }
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return onContextMenu?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}
