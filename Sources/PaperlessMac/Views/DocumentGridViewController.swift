import AppKit
import PaperlessCore

final class DocumentGridViewController: NSViewController,
    NSCollectionViewDataSource,
    NSCollectionViewDelegate,
    NSCollectionViewDelegateFlowLayout {

    private static let itemID = NSUserInterfaceItemIdentifier("DocumentCardItem")
    private static let headerID = NSUserInterfaceItemIdentifier("GroupSectionHeader")

    private let state: AppState
    private let onOpenDocument: (PaperlessDocument) -> Void
    private let onExportDocument: (PaperlessDocument) -> Void

    private let scrollView = OverlayScrollView()
    private let collectionView = KeyHandlingCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()

    private lazy var emptyState = DocumentEmptyStateView(onRetry: { [weak self] in self?.state.reloadDocuments() })

    private var groups: [DocumentTimeGroup] = []
    private var shownListIdentity: Int?
    /// Single rows can only change once the collection view has laid out what it was given last.
    private var hasLaidOutGroups = false
    private var lastCalculatedWidth: CGFloat = 0
    private var topContentInset: CGFloat = 0
    private var hasScrolledToInitialTop = false
    private var emptyStateCenterYConstraint: NSLayoutConstraint?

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

        flowLayout.minimumInteritemSpacing = 18
        flowLayout.minimumLineSpacing = 22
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
        collectionView.onEnterOrSpace = { [weak self] in
            self?.openSelectedDocument()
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
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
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

    private func configure(_ card: DocumentCardItem, with doc: PaperlessDocument) {
        card.configure(
            document: doc,
            state: state,
            onOpen: { [weak self] in self?.onOpenDocument(doc) },
            onExport: { [weak self] in self?.onExportDocument(doc) },
            onToggleSelect: { [weak self] in self?.state.toggleDocumentSelection(doc.id) }
        )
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
        let spacing = flowLayout.minimumInteritemSpacing
        let available = max(200, width - horizontalInsets)

        let columns: Int
        if available >= 1120 {
            columns = 6
        } else if available >= 880 {
            columns = 5
        } else if available >= 680 {
            columns = 4
        } else if available >= 480 {
            columns = 3
        } else {
            columns = 2
        }

        let cardWidth = floor((available - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let sheetHeight = floor(cardWidth * 1.32)
        let cardHeight = sheetHeight + 66
        let newSize = NSSize(width: cardWidth, height: cardHeight)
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
        return label.isEmpty ? .zero : NSSize(width: collectionView.bounds.width, height: 32)
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        layout collectionViewLayout: NSCollectionViewLayout,
        insetForSectionAt section: Int
    ) -> NSEdgeInsets {
        // Only the last section leaves room for the floating bulk bar.
        var insets = flowLayout.sectionInset
        insets.bottom = (section == groups.count - 1) ? 84 : 14
        return insets
    }

    // MARK: - Selection & Drag-Out

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let first = indexPaths.first, let doc = document(at: first) {
            if state.isSelectionMode {
                collectionView.deselectItems(at: indexPaths)
                state.toggleDocumentSelection(doc.id)
                return
            }
            DragFileManager.shared.prefetchInBackground(document: doc, state: state)
        }
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        pasteboardWriterForItemAt indexPath: IndexPath
    ) -> NSPasteboardWriting? {
        guard let doc = document(at: indexPath) else { return nil }
        return DragFileManager.shared.makePasteboardWriter(for: doc, state: state)
    }
}

private final class KeyHandlingCollectionView: NSCollectionView {
    var onEnterOrSpace: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 {
            onEnterOrSpace?()
            return
        }
        super.keyDown(with: event)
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
    private static let thumbnailSize: CGFloat = 360
    private static let uncheckedFill = NSColor(white: 0.1, alpha: 0.45).cgColor
    private static let uncheckedBorder = NSColor.white.withAlphaComponent(0.9).cgColor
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

    private let sheetShadowWrapper = CardShadowView(cornerRadius: RedesignTheme.radiusMD)
    private let sheetView = NSView()
    private let thumbImageView = AspectFillTopImageView(cornerRadius: RedesignTheme.radiusMD)

    private let checkCircle = NSView()
    private let checkIcon = NSImageView()
    /// Most documents have none, so it is made when first needed.
    private var studiumBadge: StudiumBadgeView?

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
    private lazy var thumbnail = DocumentThumbnailLoader(maxPixelSize: DocumentCardItem.thumbnailSize) { [weak self] image in
        self?.thumbImageView.image = image
        self?.applySheetColor()
    }
    private var onOpen: (() -> Void)?
    private var onExport: (() -> Void)?
    private var onToggleSelect: (() -> Void)?
    private var cachedTitleMeasure: (title: String, maxWidth: CGFloat, size: NSSize)?
    private var isBulkChecked: Bool { shown?.isChecked == true }
    fileprivate var shownDocumentID: Int? { shown?.documentID }

    /// Placed by hand: with hundreds of cards the layout engine is what makes scrolling stutter.
    override func loadView() {
        let root = CardRootView()
        root.onDoubleClick = { [weak self] in
            // In selection mode the first of the two clicks has already switched the document.
            if self?.state?.isSelectionMode != true { self?.onOpen?() }
        }
        root.onContextMenu = { [weak self] in self?.buildContextMenu() }
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        root.onLayout = { [weak self] in self?.placeSubviews() }
        self.view = root

        root.addSubview(sheetShadowWrapper)

        sheetView.wantsLayer = true
        sheetView.layer?.cornerRadius = RedesignTheme.radiusMD
        sheetView.layer?.borderWidth = 1
        sheetShadowWrapper.addSubview(sheetView)
        sheetView.addSubview(thumbImageView)

        // Bulk selection circle (top-left)
        checkCircle.wantsLayer = true
        checkCircle.layer?.cornerRadius = 11
        checkCircle.layer?.borderWidth = 1.5
        checkCircle.isHidden = true
        sheetView.addSubview(checkCircle)

        checkIcon.image = VectorIcons.icon(.check, size: 12, template: true)
        checkIcon.contentTintColor = .white
        checkIcon.isHidden = true
        checkCircle.addSubview(checkIcon)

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

        // Info area below sheet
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

    private func placeSubviews() {
        let bounds = view.bounds
        let sheetHeight = (bounds.width * 1.32).rounded()
        let sheetFrame = NSRect(x: 0, y: bounds.height - sheetHeight, width: bounds.width, height: sheetHeight)
        sheetShadowWrapper.frame = sheetFrame
        sheetView.frame = sheetShadowWrapper.bounds
        thumbImageView.frame = sheetView.bounds

        checkCircle.frame = NSRect(x: 8, y: sheetHeight - 30, width: 22, height: 22)
        checkIcon.frame = NSRect(x: 5, y: 5, width: 12, height: 12)
        if let badge = studiumBadge, !badge.isHidden {
            let size = badge.fittingSize
            let width = min(size.width, bounds.width - 16 - 28)
            badge.frame = NSRect(
                x: bounds.width - 8 - width,
                y: sheetHeight - 8 - size.height,
                width: width,
                height: size.height
            )
        }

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

        let dateText = shown?.date ?? ""
        let dateWidth = Self.cachedDateWidth(dateText)
        let dateY = titleY - 3 - Self.dateTextHeight
        dateLabel.place(NSRect(x: 2, y: dateY, width: dateWidth, height: Self.dateTextHeight))

        var x = 2 + dateWidth + 7
        for dot in tagDots where !dot.isHidden {
            dot.frame = view.roundedToPixels(
                NSRect(x: x, y: dateY + (Self.dateTextHeight - 6.5) / 2, width: 6.5, height: 6.5)
            )
            x += 6.5 + 4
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
    }

    /// Out of sight: cards wait in a pool and would keep their pictures in graphics memory.
    func releaseThumbnail() {
        thumbnail.release()
    }

    /// Cheap if the card already shows the document like this.
    func configure(
        document: PaperlessDocument,
        state: AppState,
        onOpen: @escaping () -> Void,
        onExport: @escaping () -> Void,
        onToggleSelect: @escaping () -> Void
    ) {
        self.document = document
        self.state = state
        self.onOpen = onOpen
        self.onExport = onExport
        self.onToggleSelect = onToggleSelect

        let model = DocumentCardModel(document: document, state: state, tagLimit: 5, thumbnailSize: Self.thumbnailSize)
        let old = shown
        if model != old {
            shown = model
            show(model, insteadOf: old)
        }
        thumbnail.load(
            document,
            key: model.thumbnailKey,
            isSameDocument: old?.documentID == model.documentID,
            state: state
        )
    }

    private func show(_ model: DocumentCardModel, insteadOf old: DocumentCardModel?) {
        if model.isSelectionMode != old?.isSelectionMode { checkCircle.isHidden = !model.isSelectionMode }
        if model.isChecked != old?.isChecked {
            checkIcon.isHidden = !model.isChecked
            applySelectionColors()
        }

        var needsLayout = false
        if model.badge != old?.badge {
            showBadge(model.badge)
            needsLayout = true
        }
        if model.title != old?.title {
            titleLabel.stringValue = model.title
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
            sheetView.addSubview(badgeView)
        }
        badgeView.configure(badge: badge)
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
    }

    private func applySheetColor() {
        sheetView.layer?.backgroundColor = thumbImageView.image != nil
            ? Self.white
            : RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: view.effectiveAppearance)
    }

    private func applySelectionColors() {
        let appearance = view.effectiveAppearance
        let accent = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        let isMarked = isSelected || isBulkChecked
        sheetView.layer?.borderWidth = isMarked ? 2.5 : 1
        sheetView.layer?.borderColor = isMarked
            ? accent
            : RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        checkCircle.layer?.backgroundColor = isBulkChecked ? accent : Self.uncheckedFill
        checkCircle.layer?.borderColor = isBulkChecked ? Self.white : Self.uncheckedBorder
    }

    private func buildContextMenu() -> NSMenu? {
        guard let doc = document else { return nil }
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "PDF öffnen", action: #selector(ctxOpen), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let selectItem = NSMenuItem(
            title: isBulkChecked ? "Auswahl aufheben" : "Für Massenaktion auswählen",
            action: #selector(ctxToggleSelect),
            keyEquivalent: ""
        )
        selectItem.target = self
        menu.addItem(selectItem)

        let exportItem = NSMenuItem(title: "Datei exportieren…", action: #selector(ctxExport), keyEquivalent: "")
        exportItem.target = self
        menu.addItem(exportItem)

        menu.addItem(.separator())

        let prefetchTitle = DragFileManager.shared.isCached(doc)
            ? "Im Finder zeigen"
            : "Für Browser-Drag lokal laden"
        let finderItem = NSMenuItem(title: prefetchTitle, action: #selector(ctxRevealOrPrefetch), keyEquivalent: "")
        finderItem.target = self
        menu.addItem(finderItem)

        menu.addItem(.separator())

        let trashItem = NSMenuItem(title: "In Papierkorb verschieben", action: #selector(ctxMoveToTrash), keyEquivalent: "")
        trashItem.target = self
        menu.addItem(trashItem)

        return menu
    }

    @objc private func ctxOpen() { onOpen?() }
    @objc private func ctxToggleSelect() { onToggleSelect?() }
    @objc private func ctxExport() { onExport?() }

    @objc private func ctxMoveToTrash() {
        guard let doc = document, let state = state else { return }
        state.deleteDocument(id: doc.id) { result in
            if case .success = result {
                state.showToast("„\(doc.displayTitle)“ in den Papierkorb verschoben.")
            } else if case .failure(let err) = result {
                state.showToast(err.userMessage, isError: true)
            }
        }
    }

    @objc private func ctxRevealOrPrefetch() {
        guard let doc = document, let state = state else { return }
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

private final class CardRootView: NSView {
    var onDoubleClick: (() -> Void)?
    var onContextMenu: (() -> NSMenu?)?
    var onAppearanceChanged: (() -> Void)?
    var onLayout: (() -> Void)?

    private var laidOutScale: CGFloat = 0

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if laidOutScale != pixelsPerPoint { needsLayout = true }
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

    override func mouseDown(with event: NSEvent) {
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
