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

    private let scrollView = NSScrollView()
    private let collectionView = KeyHandlingCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()

    private let emptyContainer = NSView()
    private let emptyTitleLabel = NSTextField(labelWithString: "Keine Dokumente gefunden")
    private let emptySubtitleLabel = NSTextField(labelWithString: "Passe deine Suche oder Filter an.")

    private var groups: [DocumentTimeGroup] = []
    private var lastCalculatedWidth: CGFloat = 0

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

    @objc private func studiumBadgesDidChange() {
        if !view.isHidden {
            collectionView.reloadData()
        }
    }

    private func setupEmptyState(in root: NSView) {
        emptyContainer.isHidden = true
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyContainer)

        emptyTitleLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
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
            emptyContainer.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyContainer.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -24),
            emptyTitleLabel.topAnchor.constraint(equalTo: emptyContainer.topAnchor),
            emptyTitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptySubtitleLabel.topAnchor.constraint(equalTo: emptyTitleLabel.bottomAnchor, constant: 6),
            emptySubtitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptySubtitleLabel.bottomAnchor.constraint(equalTo: emptyContainer.bottomAnchor)
        ])
    }

    func refresh() {
        groups = state.groupedDocuments
        let isEmpty = groups.isEmpty && !state.isLoading
        emptyContainer.isHidden = !isEmpty
        if isEmpty {
            emptyTitleLabel.stringValue = state.session == nil && !state.isDemoMode
                ? "Nicht verbunden"
                : "Keine Dokumente gefunden"
            emptySubtitleLabel.stringValue = state.session == nil && !state.isDemoMode
                ? "Verbinde dich mit deinem Paperless-Server oder öffne die Demo-Ansicht."
                : "Passe Suche oder Filter an, um Dokumente anzuzeigen."
        }
        updateItemSize(force: false)
        collectionView.reloadData()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateItemSize(force: false)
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
        card.configure(
            document: doc,
            state: state,
            onOpen: { [weak self] in self?.onOpenDocument(doc) },
            onExport: { [weak self] in self?.onExportDocument(doc) },
            onToggleSelect: { [weak self] in self?.state.toggleDocumentSelection(doc.id) }
        )
        return card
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
        titleLabel.stringValue = title
        countLabel.stringValue = String(count)
    }
}

// MARK: - Document Card Item (Zero NSVisualEffectView per card for Catalina smoothness!)

final class DocumentCardItem: NSCollectionViewItem {
    private let sheetShadowWrapper = NSView()
    private let sheetView = NSView()
    private let thumbImageView = AspectFillTopImageView()

    private let checkCircle = NSView()
    private let checkIcon = NSImageView()
    private let studiumBadge = StudiumBadgeView()

    private let typeBadge = NSView()
    private let typeBadgeLabel = NSTextField(labelWithString: "")
    private let pageBadge = NSView()
    private let pageBadgeLabel = NSTextField(labelWithString: "")

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let tagDotsStack = NSStackView()

    private var document: PaperlessDocument?
    private weak var state: AppState?
    private var thumbnailToken: ThumbnailToken?
    private var onOpen: (() -> Void)?
    private var onExport: (() -> Void)?
    private var onToggleSelect: (() -> Void)?
    private var isBulkChecked = false

    override func loadView() {
        let root = CardRootView()
        root.onDoubleClick = { [weak self] in
            if self?.state?.isSelectionMode == true {
                self?.onToggleSelect?()
            } else {
                self?.onOpen?()
            }
        }
        root.onContextMenu = { [weak self] in self?.buildContextMenu() }
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        self.view = root

        sheetShadowWrapper.wantsLayer = true
        sheetShadowWrapper.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sheetShadowWrapper)

        sheetView.wantsLayer = true
        sheetView.layer?.cornerRadius = RedesignTheme.radiusMD
        sheetView.layer?.masksToBounds = true
        sheetView.layer?.borderWidth = 1
        sheetView.translatesAutoresizingMaskIntoConstraints = false
        sheetShadowWrapper.addSubview(sheetView)

        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(thumbImageView)

        // Bulk selection circle (top-left)
        checkCircle.wantsLayer = true
        checkCircle.layer?.cornerRadius = 11
        checkCircle.layer?.borderWidth = 1.5
        checkCircle.isHidden = true
        checkCircle.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(checkCircle)

        checkIcon.image = VectorIcons.icon(.check, size: 12, template: true)
        checkIcon.contentTintColor = .white
        checkIcon.isHidden = true
        checkIcon.translatesAutoresizingMaskIntoConstraints = false
        checkCircle.addSubview(checkIcon)

        // Studium badge (top-right)
        studiumBadge.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(studiumBadge)

        // Type badge (bottom-left)
        typeBadge.wantsLayer = true
        typeBadge.layer?.cornerRadius = 9
        typeBadge.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(typeBadge)

        typeBadgeLabel.font = RedesignTheme.fontMicro
        typeBadgeLabel.textColor = .white
        typeBadgeLabel.lineBreakMode = .byTruncatingTail
        typeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        typeBadge.addSubview(typeBadgeLabel)

        // Page count badge (bottom-right)
        pageBadge.wantsLayer = true
        pageBadge.layer?.cornerRadius = 9
        pageBadge.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(pageBadge)

        pageBadgeLabel.font = RedesignTheme.fontMicro
        pageBadgeLabel.textColor = .white
        pageBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        pageBadge.addSubview(pageBadgeLabel)

        // Info area below sheet
        titleLabel.font = RedesignTheme.fontCardTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titleLabel)

        dateLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        dateLabel.textColor = RedesignTheme.textSecondary
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(dateLabel)

        tagDotsStack.orientation = .horizontal
        tagDotsStack.spacing = 4
        tagDotsStack.alignment = .centerY
        tagDotsStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tagDotsStack)

        NSLayoutConstraint.activate([
            sheetShadowWrapper.topAnchor.constraint(equalTo: root.topAnchor),
            sheetShadowWrapper.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sheetShadowWrapper.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sheetShadowWrapper.heightAnchor.constraint(equalTo: sheetShadowWrapper.widthAnchor, multiplier: 1.32),

            sheetView.topAnchor.constraint(equalTo: sheetShadowWrapper.topAnchor),
            sheetView.leadingAnchor.constraint(equalTo: sheetShadowWrapper.leadingAnchor),
            sheetView.trailingAnchor.constraint(equalTo: sheetShadowWrapper.trailingAnchor),
            sheetView.bottomAnchor.constraint(equalTo: sheetShadowWrapper.bottomAnchor),

            thumbImageView.topAnchor.constraint(equalTo: sheetView.topAnchor),
            thumbImageView.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor),
            thumbImageView.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor),
            thumbImageView.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor),

            checkCircle.topAnchor.constraint(equalTo: sheetView.topAnchor, constant: 8),
            checkCircle.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor, constant: 8),
            checkCircle.widthAnchor.constraint(equalToConstant: 22),
            checkCircle.heightAnchor.constraint(equalToConstant: 22),

            checkIcon.centerXAnchor.constraint(equalTo: checkCircle.centerXAnchor),
            checkIcon.centerYAnchor.constraint(equalTo: checkCircle.centerYAnchor),

            studiumBadge.topAnchor.constraint(equalTo: sheetView.topAnchor, constant: 8),
            studiumBadge.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -8),
            studiumBadge.leadingAnchor.constraint(greaterThanOrEqualTo: checkCircle.trailingAnchor, constant: 6),

            typeBadge.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor, constant: 8),
            typeBadge.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -8),
            typeBadge.heightAnchor.constraint(equalToConstant: 19),
            typeBadge.trailingAnchor.constraint(lessThanOrEqualTo: pageBadge.leadingAnchor, constant: -6),

            typeBadgeLabel.leadingAnchor.constraint(equalTo: typeBadge.leadingAnchor, constant: 7),
            typeBadgeLabel.trailingAnchor.constraint(equalTo: typeBadge.trailingAnchor, constant: -7),
            typeBadgeLabel.centerYAnchor.constraint(equalTo: typeBadge.centerYAnchor),

            pageBadge.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -8),
            pageBadge.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -8),
            pageBadge.heightAnchor.constraint(equalToConstant: 19),

            pageBadgeLabel.leadingAnchor.constraint(equalTo: pageBadge.leadingAnchor, constant: 7),
            pageBadgeLabel.trailingAnchor.constraint(equalTo: pageBadge.trailingAnchor, constant: -7),
            pageBadgeLabel.centerYAnchor.constraint(equalTo: pageBadge.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: sheetShadowWrapper.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2),

            dateLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            dateLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),

            tagDotsStack.leadingAnchor.constraint(equalTo: dateLabel.trailingAnchor, constant: 7),
            tagDotsStack.centerYAnchor.constraint(equalTo: dateLabel.centerYAnchor)
        ])
    }

    override var isSelected: Bool {
        didSet { applyColors() }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailToken?.cancel()
        thumbnailToken = nil
        document = nil
        thumbImageView.image = nil
        studiumBadge.configure(badge: nil)
    }

    func configure(
        document: PaperlessDocument,
        state: AppState,
        onOpen: @escaping () -> Void,
        onExport: @escaping () -> Void,
        onToggleSelect: @escaping () -> Void
    ) {
        thumbnailToken?.cancel()
        self.document = document
        self.state = state
        self.onOpen = onOpen
        self.onExport = onExport
        self.onToggleSelect = onToggleSelect
        self.isBulkChecked = state.selectedDocumentIDs.contains(document.id)

        checkCircle.isHidden = !state.isSelectionMode
        checkIcon.isHidden = !isBulkChecked
        studiumBadge.configure(badge: state.studiumBadge(for: document.id))

        titleLabel.stringValue = document.displayTitle
        dateLabel.stringValue = DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString)

        if let typeName = state.documentTypeName(for: document.documentType), !typeName.isEmpty {
            typeBadge.isHidden = false
            typeBadgeLabel.stringValue = typeName
        } else {
            typeBadge.isHidden = true
        }

        if let pages = document.pageCount, pages > 0 {
            pageBadge.isHidden = false
            pageBadgeLabel.stringValue = "\(pages) S."
        } else {
            pageBadge.isHidden = true
        }

        for sub in tagDotsStack.arrangedSubviews {
            tagDotsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for tag in state.resolvedNonInboxTags(for: document, limit: 5) {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.25
            dot.layer?.backgroundColor = (NSColor.fromHex(tag.color) ?? RedesignTheme.textSecondary).cgColor
            dot.toolTip = tag.name
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 6.5),
                dot.heightAnchor.constraint(equalToConstant: 6.5)
            ])
            tagDotsStack.addArrangedSubview(dot)
        }

        thumbImageView.image = nil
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
            maxPixelSize: 360,
            apiClient: state.apiClient,
            demoContext: demoCtx
        ) { [weak self] image in
            guard let self = self, self.document?.id == expectedID else { return }
            self.thumbImageView.image = image
            self.applyColors()
        }
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        let hasThumb = (thumbImageView.image != nil)

        sheetView.layer?.backgroundColor = hasThumb
            ? NSColor.white.cgColor
            : RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)

        if isSelected || isBulkChecked {
            sheetView.layer?.borderWidth = 2.5
            sheetView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            sheetView.layer?.borderWidth = 1
            sheetView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        }

        if isBulkChecked {
            checkCircle.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
            checkCircle.layer?.borderColor = NSColor.white.cgColor
        } else {
            checkCircle.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.45).cgColor
            checkCircle.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        }

        sheetShadowWrapper.shadow = NSShadow()
        sheetShadowWrapper.layer?.shadowColor = NSColor.black.cgColor
        sheetShadowWrapper.layer?.shadowOpacity = RedesignTheme.isDark(appearance) ? 0.34 : 0.08
        sheetShadowWrapper.layer?.shadowOffset = CGSize(width: 0, height: -2)
        sheetShadowWrapper.layer?.shadowRadius = 6

        let badgeBg = RedesignTheme.resolveCGColor(RedesignTheme.pageBadgeBg, for: appearance)
        typeBadge.layer?.backgroundColor = badgeBg
        pageBadge.layer?.backgroundColor = badgeBg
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

        let prefetchTitle = DragFileManager.shared.localFileURLIfCached(for: doc) != nil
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

/// Top-aligned aspect-fill image view matching CSS `object-fit: cover; object-position: top center;`.
final class AspectFillTopImageView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let image = image, image.size.width > 0, image.size.height > 0 else { return }
        let target = bounds
        let scale = max(target.width / image.size.width, target.height / image.size.height)
        let drawW = image.size.width * scale
        let drawH = image.size.height * scale
        let drawX = (target.width - drawW) * 0.5
        let drawY = target.height - drawH
        image.draw(
            in: NSRect(x: drawX, y: drawY, width: drawW, height: drawH),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
    }
}
