import AppKit
import PaperlessCore

/// Start page: the numbers of the archive, one row of documents for each view the user has put here,
/// and the documents added last.
///
/// The whole page is placed by hand. Nothing in it can ask the window for a minimum width.
final class DashboardViewController: NSViewController {
    private let state: AppState
    private let cardActions: DashboardSectionView.Actions
    private let onNavigate: (SidebarDestination) -> Void

    private let scrollView = OverlayScrollView()
    private let page = DashboardPageView()

    // Header
    private let titleLabel = NSTextField(labelWithString: "Startseite")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let refreshButton = PillIconButton(icon: .refresh, title: nil, style: .surface)
    private let allDocsButton = PillIconButton(icon: .files, title: "Alle Dokumente", style: .surface)
    private let viewsButton = PillIconButton(icon: .sliders, title: "Ansichten", style: .surface)
    /// Only if there is something to do.
    let inboxButton = PillIconButton(icon: .inbox, title: "Posteingang abarbeiten", style: .primary)

    let figures = DashboardFigureStrip()

    // Views on the dashboard
    private var viewSections: [(id: Int, view: DashboardSectionView)] = []
    private var previewCache: [Int: [PaperlessDocument]] = [:]
    private var previewErrors: [Int: String] = [:]
    private var loadedPreviewContextKey: String = ""
    private var loadedViewsKey: String = ""
    /// The previews were asked for together with the document list, so its arrival is no news.
    private var previewsBelongToRunningLoad = false
    private var previewLoadGeneration: Int = 0
    /// Asked for and not here yet.
    private var awaitedPreviews: Set<Int> = []
    private var emptyViewsCard: DashboardEmptyViewsCard?
    private var emptyViewsCardPlace: (top: NSLayoutConstraint, width: NSLayoutConstraint)?

    private lazy var recentSection = DashboardSectionView(
        state: state, icon: .clock, isAccented: false, linkTitle: "Alle Dokumente",
        actions: cardActions, onShowAll: { [weak self] in self?.onNavigate(.allDocuments) },
        onRetry: { [weak self] in self?.state.reloadDocuments() }
    )

    // Documents opened last
    private var openedDocuments: [Int: PaperlessDocument] = [:]
    private var openedError: String?
    /// The documents and their state that were asked for last.
    private var requestedOpened: (ids: Set<Int>, generation: Int)?
    private var openedGeneration = 0
    private lazy var openedSection: DashboardSectionView = {
        let section = DashboardSectionView(
            state: state, icon: .bookmark, isAccented: false, linkTitle: "Liste leeren",
            linkHint: "Liste leeren. Die Seiten, auf denen du aufgehört hast, bleiben gemerkt.",
            mostColumns: ReadingHistory.recentLimit,
            actions: cardActions, onShowAll: { [weak self] in self?.state.reading.clearList() },
            onRetry: { [weak self] in
                self?.requestedOpened = nil
                self?.refresh()
            }
        )
        section.progress = { [weak self] in self?.state.reading.history.mark(for: $0.id)?.progressText }
        return section
    }()

    private enum Metrics {
        static let side: CGFloat = 24
        /// The page runs below the top bar.
        static let top: CGFloat = RedesignTheme.topbarHeight + 18
        /// The bar for the selected documents floats there, as below every list.
        static let bottom: CGFloat = 84
        static let headerGap: CGFloat = 20
        static let figuresGap: CGFloat = 24
        /// Cards with many badges use some of it.
        static let sectionGap: CGFloat = 30
        /// Narrower pages have no room for all buttons with their whole titles.
        static let fullTitleWidth: CGFloat = 780
        /// Rows this close to the visible part get their cards before they are scrolled into view.
        static let nearby: CGFloat = 300
    }

    init(
        state: AppState,
        onOpenDocument: @escaping (PaperlessDocument) -> Void,
        onPreviewDocument: @escaping (PaperlessDocument) -> Void,
        onExportDocument: @escaping (PaperlessDocument) -> Void,
        onNavigate: @escaping (SidebarDestination) -> Void
    ) {
        self.state = state
        cardActions = DashboardSectionView.Actions(
            open: onOpenDocument, preview: onPreviewDocument, export: onExportDocument
        )
        self.onNavigate = onNavigate
        super.init(nibName: nil, bundle: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionDidChange), name: .paperlessSessionDidChange, object: state
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(readingDidChange), name: .paperlessReadingDidChange, object: state.readingMemory
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Views of another account can have the same numbers.
    @objc private func sessionDidChange() {
        previewCache = [:]
        previewErrors = [:]
        awaitedPreviews = []
        previewLoadGeneration += 1
        loadedPreviewContextKey = ""
        loadedViewsKey = ""
        forgetOpened()
        if isViewLoaded { openedSection.setIsHidden(true) }
    }

    /// Something is read in a PDF window while this page is in sight.
    @objc private func readingDidChange() {
        guard isViewLoaded, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
        updateOpened()
        view.needsLayout = true
    }

    override func loadView() {
        let root = DashboardRootView()
        root.wantsLayer = true
        root.onLayout = { [weak self] in self?.placeContents() }
        view = root

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.scrollerInsets = NSEdgeInsets(top: RedesignTheme.topbarHeight, left: 0, bottom: 0, right: 0)
        scrollView.documentView = page
        scrollView.contentView.postsBoundsChangedNotifications = true
        root.addSubview(scrollView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )

        titleLabel.setPageTitle("Startseite")
        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail
        refreshButton.action = #selector(refreshClicked)
        refreshButton.toolTip = "Aktualisieren"
        allDocsButton.action = #selector(allDocumentsClicked)
        allDocsButton.toolTip = "Alle Dokumente öffnen"
        viewsButton.action = #selector(manageViewsClicked)
        viewsButton.toolTip = "Gespeicherte Ansichten verwalten"
        inboxButton.action = #selector(inboxClicked)
        inboxButton.toolTip = "Das erste Dokument im Posteingang öffnen"
        for button in headerButtons {
            button.target = self
            button.setAccessibilityLabel(button.toolTip)
        }
        figures.onSelect = { [weak self] in self?.open($0) }
        page.addSubview(titleLabel)
        page.addSubview(subtitleLabel)
        headerButtons.forEach { page.addSubview($0) }
        page.addSubview(figures)
        openedSection.isHidden = true
        page.addSubview(openedSection)
        page.addSubview(recentSection)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refresh()
    }

    private var headerButtons: [PillIconButton] { [inboxButton, refreshButton, allDocsButton, viewsButton] }

    // MARK: - Layout

    /// Views on the page in their order from top to bottom.
    var sections: [DashboardSectionView] {
        (openedSection.isHidden ? [] : [openedSection]) + viewSections.map { $0.view } + [recentSection]
    }

    /// For the check in the demo.
    var demoOpenedSection: DashboardSectionView? { openedSection.isHidden ? nil : openedSection }
    /// The title, the buttons next to it and the sections below do not touch each other.
    var demoIsTidy: Bool {
        let header = [titleLabel.frame.union(subtitleLabel.frame)] + headerButtons.filter { !$0.isHidden }.map { $0.frame }
        return zip(header, header.dropFirst()).allSatisfy { $0.maxX <= $1.minX }
            && (header + sections.map { $0.frame }).allSatisfy { $0.maxX <= page.bounds.width }
            && zip(sections, sections.dropFirst()).allSatisfy { $0.frame.maxY <= $1.frame.minY }
    }

    private func placeContents() {
        scrollView.frame = view.bounds
        let pageWidth = view.bounds.width
        guard pageWidth > 100 else { return }
        let left = Metrics.side, width = pageWidth - 2 * Metrics.side
        var y = Metrics.top

        var right = left + width
        inboxButton.setTitle(width < Metrics.fullTitleWidth ? "Abarbeiten" : "Posteingang abarbeiten")
        for button in headerButtons.reversed() where !button.isHidden {
            let size = button.intrinsicContentSize
            button.frame = page.roundedToPixels(NSRect(
                x: right - size.width, y: y + 4, width: size.width, height: size.height
            ))
            right = button.frame.minX - 8
        }
        let textWidth = max(0, right - 8 - left)
        for (label, gap) in [(titleLabel, CGFloat(4)), (subtitleLabel, Metrics.headerGap)] {
            let size = label.intrinsicContentSize
            label.place(NSRect(x: left, y: y, width: min(size.width, textWidth), height: size.height))
            y += ceil(size.height) + gap
        }

        let figuresHeight = figures.height(width: width)
        figures.frame = NSRect(x: left, y: y, width: width, height: figuresHeight)
        if figuresHeight > 0 { y += figuresHeight + Metrics.figuresGap }

        func place(_ section: DashboardSectionView) {
            let frame = NSRect(x: left, y: y, width: width, height: section.height(width: width))
            if section.frame != frame { section.frame = frame }
            y = frame.maxY + Metrics.sectionGap
        }
        if !openedSection.isHidden { place(openedSection) }
        if let card = emptyViewsCard, let place = emptyViewsCardPlace {
            place.top.constant = y
            place.width.constant = width
            y += ceil(card.fittingSize.height) + Metrics.sectionGap
        }
        for section in sections where section !== openedSection { place(section) }
        let size = NSSize(width: pageWidth, height: y - Metrics.sectionGap + Metrics.bottom)
        if page.frame.size != size { page.setFrameSize(size) }
        wakeNearbySections()
        // The same document can be in several rows.
        state.setDashboardDocuments(sections.reduce([]) { DocumentSelection.appending($1.documents, to: $0) })
    }

    private func wakeNearbySections() {
        let area = scrollView.contentView.bounds.insetBy(dx: 0, dy: -Metrics.nearby)
        for section in sections where !section.isNearby && section.frame.intersects(area) { section.isNearby = true }
    }

    @objc private func didScroll() {
        wakeNearbySections()
        // Views that move away below the resting mouse get no event for it.
        for section in sections { section.syncHoverWithMouse() }
        figures.shownButtons.forEach { $0.syncHoverWithMouse() }
    }

    /// Where the card of a document is seen in the window. The same one may be in several rows; the clicked one counts.
    func cardFrame(ofDocument id: Int) -> NSRect? {
        let frames = sections.compactMap { $0.cardFrame(ofDocument: id) }
        guard let mouse = view.window?.mouseLocationOutsideOfEventStream else { return frames.first }
        return frames.first { $0.contains(mouse) } ?? frames.first
    }

    /// For pictures and checks of the demo.
    func scroll(toEnd isEnd: Bool) {
        view.layoutSubtreeIfNeeded()
        page.scroll(NSPoint(x: 0, y: isEnd ? page.frame.height : 0))
    }

    // MARK: - Refresh

    func refresh() {
        guard isViewLoaded else { return }
        let views = state.dashboardSavedViews
        let total = state.statistics?.documentsTotal ?? state.totalCount
        let documentsText = total == 1 ? "1 Dokument" : "\(DashboardFigure.format(total)) Dokumente"
        let viewsText = views.count == 1
            ? "1 Ansicht auf der Startseite"
            : "\(DashboardFigure.format(views.count)) Ansichten auf der Startseite"
        let areViewsUnknown = views.isEmpty && (state.isLoadingSavedViews || state.savedViewsError != nil)
        subtitleLabel.setText(areViewsUnknown ? documentsText : "\(documentsText) · \(viewsText)")

        figures.show(DashboardFigure.all(statistics: state.statistics, known: [
            .inbox: state.inboxCount,
            .documents: state.totalCount,
            .tags: state.tags.count,
            .correspondents: state.correspondents.count,
            .documentTypes: state.documentTypes.count,
            .storagePaths: state.storagePaths.count
        ]))

        updateOpened()
        inboxButton.setIsHidden(state.inboxCount < 1 || state.inboxTags.ids.isEmpty)
        updateViewSections(views)

        let recent = Array(state.documents.prefix(DashboardSectionView.documentLimit))
        let recentContent: DashboardSectionView.Content = recent.isEmpty
            ? (state.isLoading ? .loading : state.errorMessage.map { DashboardSectionView.Content.failure($0) } ?? .message("Noch keine Dokumente vorhanden."))
            : .documents(recent)
        recentSection.show(title: "Zuletzt hinzugefügt", count: nil, content: recentContent)
        view.needsLayout = true
    }

    // MARK: - Opened Last

    private func forgetOpened() {
        openedDocuments = [:]
        openedError = nil
        requestedOpened = nil
        openedGeneration += 1
    }

    /// Only there if a document was opened. One request brings all of them.
    private func updateOpened() {
        let ids = state.reading.history.recentIDs
        guard !ids.isEmpty else {
            forgetOpened()
            openedSection.setIsHidden(true)
            return
        }
        let wanted = Set(ids.prefix(ReadingHistory.recentLimit))
        let isCurrent = requestedOpened.map { $0.generation == state.documentGeneration && wanted.isSubset(of: $0.ids) } ?? false
        if !isCurrent { loadOpened(ids) }

        let documents = Array(ids.compactMap { openedDocuments[$0] }.prefix(ReadingHistory.recentLimit))
        let content: DashboardSectionView.Content
        if !documents.isEmpty {
            content = .documents(documents)
        } else if let error = openedError {
            content = .failure(error)
        } else {
            content = .loading
        }
        openedSection.show(title: "Zuletzt geöffnet", count: nil, content: content)
        openedSection.setIsHidden(false)
    }

    private func loadOpened(_ ids: [Int]) {
        requestedOpened = (Set(ids.prefix(AppState.recentRequestLimit)), state.documentGeneration)
        openedError = nil
        openedGeneration += 1
        let generation = openedGeneration
        state.fetchRecentDocuments { [weak self] result in
            guard let self = self, self.openedGeneration == generation else { return }
            switch result {
            case .success(let documents):
                self.openedDocuments = Dictionary(documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            // Cards that are there already stay.
            case .failure(let error): self.openedError = error.userMessage
            }
            self.updateOpened()
            self.view.needsLayout = true
        }
    }

    private func updateViewSections(_ views: [SavedView]) {
        if views.isEmpty {
            viewSections.forEach { $0.view.removeFromSuperview() }
            viewSections = []
            previewCache = [:]
            previewErrors = [:]
            showEmptyViewsCard()
            return
        }
        emptyViewsCard?.removeFromSuperview()
        emptyViewsCard = nil
        emptyViewsCardPlace = nil

        if viewSections.map({ $0.id }) != views.map({ $0.id }) {
            let known = Dictionary(uniqueKeysWithValues: viewSections.map { ($0.id, $0.view) })
            viewSections.filter { old in !views.contains { $0.id == old.id } }.forEach { $0.view.removeFromSuperview() }
            viewSections = views.map { view in
                if let section = known[view.id] { return (view.id, section) }
                let id = view.id
                let section = DashboardSectionView(
                    state: state, icon: .filter, isAccented: true, linkTitle: "Alle anzeigen",
                    actions: cardActions, onShowAll: { [weak self] in self?.onNavigate(.savedView(id)) },
                    onRetry: { [weak self] in self?.retryPreview(of: id) }
                )
                page.addSubview(section)
                return (id, section)
            }
        }
        loadPreviews(of: views)
    }

    private func showEmptyViewsCard() {
        if emptyViewsCard == nil {
            let card = DashboardEmptyViewsCard(
                onManageViews: { [weak self] in self?.onNavigate(.manage(.savedViews)) },
                onRetry: { [weak self] in self?.state.retrySavedViews() },
                onAllDocuments: { [weak self] in self?.onNavigate(.allDocuments) }
            )
            card.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(card)
            let top = card.topAnchor.constraint(equalTo: page.topAnchor)
            let width = card.widthAnchor.constraint(equalToConstant: 600)
            NSLayoutConstraint.activate([
                top, width, card.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: Metrics.side)
            ])
            emptyViewsCard = card
            emptyViewsCardPlace = (top, width)
        }
        emptyViewsCard?.show(error: state.savedViewsError, isLoading: state.isLoadingSavedViews)
    }

    private func loadPreviews(of views: [SavedView]) {
        let limit = DashboardSectionView.documentLimit
        let docSignature = state.documents.prefix(limit).map { "\($0.id):\($0.modified ?? "")" }.joined(separator: ",")
        let viewsSignature = views.map { "\($0.id):\($0.name):\($0.filterRules.count):\($0.sortField ?? ""):\($0.sortReverse)" }.joined(separator: "|")
        let viewsKey = "\(state.isDemoMode)|\(state.session?.serverURL ?? "")|\(viewsSignature)"
        let contextKey = "\(viewsKey)|\(state.totalCount)|\(state.inboxCount)|\(state.documentGeneration)|\(docSignature)"
        let isCovered = previewsBelongToRunningLoad && viewsKey == loadedViewsKey
        let needsFetch = contextKey != loadedPreviewContextKey && !isCovered
        if needsFetch {
            previewLoadGeneration += 1
            awaitedPreviews = []
        }
        if needsFetch || !state.isLoading { previewsBelongToRunningLoad = state.isLoading }
        loadedPreviewContextKey = contextKey
        loadedViewsKey = viewsKey
        let generation = previewLoadGeneration

        for view in views {
            // After a failure only news or the user ask again, not every change of the page.
            let isMissing = previewCache[view.id] == nil && previewErrors[view.id] == nil
            let isAsking = (needsFetch || isMissing) && awaitedPreviews.insert(view.id).inserted
            if isAsking { previewErrors[view.id] = nil }
            show(view, isLoading: true)
            guard isAsking else { continue }
            state.fetchPreviewDocuments(for: view, limit: limit) { [weak self] result in
                guard let self = self, self.previewLoadGeneration == generation else { return }
                self.awaitedPreviews.remove(view.id)
                switch result {
                case .success(let documents): self.previewCache[view.id] = documents
                // Cards that are there already stay.
                case .failure(let error): self.previewErrors[view.id] = error.userMessage
                }
                self.show(view, isLoading: false)
                self.view.needsLayout = true
            }
        }
    }

    private func retryPreview(of id: Int) {
        previewErrors[id] = nil
        refresh()
    }

    private func show(_ view: SavedView, isLoading: Bool) {
        guard let section = viewSections.first(where: { $0.id == view.id })?.view else { return }
        let content: DashboardSectionView.Content
        var count = state.documentCount(for: view)
        if let documents = previewCache[view.id] {
            content = documents.isEmpty ? .message("Keine Dokumente in dieser Ansicht.") : .documents(documents)
            count = max(count ?? 0, documents.count)
        } else if let error = previewErrors[view.id] {
            content = .failure(error)
        } else {
            content = isLoading ? .loading : .message("Keine Dokumente in dieser Ansicht.")
        }
        section.show(title: view.name, count: count, content: content)
    }

    // MARK: - Actions

    private func open(_ kind: DashboardFigure.Kind) {
        switch kind {
        case .inbox: onNavigate(.inbox)
        case .documents: onNavigate(.allDocuments)
        case .tags: onNavigate(.manage(.tags))
        case .correspondents: onNavigate(.manage(.correspondents))
        case .documentTypes: onNavigate(.manage(.documentTypes))
        case .storagePaths: onNavigate(.manage(.storagePaths))
        case .characters, .archiveNumber: break
        }
    }

    @objc private func refreshClicked() {
        // Even if a load is running already. The old documents stay until the new ones are here.
        loadedPreviewContextKey = ""
        loadedViewsKey = ""
        requestedOpened = nil
        state.refreshAll()
        refresh()
    }

    @objc private func allDocumentsClicked() {
        onNavigate(.allDocuments)
    }

    @objc private func manageViewsClicked() {
        onNavigate(.manage(.savedViews))
    }

    @objc private func inboxClicked() {
        state.inbox.start()
    }
}

private final class DashboardRootView: NSView {
    var onLayout: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        onLayout?()
    }
}

private final class DashboardPageView: NSView {
    override var isFlipped: Bool { true }
}
