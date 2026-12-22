import AppKit
import PaperlessCore

/// Scrollable Redesign Startseite (Dashboard) with KPI cards, Inbox quick card,
/// pinned Saved View preview shelves, and recently added documents.
final class DashboardViewController: NSViewController {
    private let state: AppState
    private let onOpenDocument: (PaperlessDocument) -> Void
    private let onNavigate: (SidebarDestination) -> Void

    private let scrollView = NSScrollView()
    private let documentContainer = DashboardFlippedView()
    private let contentStack = NSStackView()

    // Header
    private let titleLabel = NSTextField(labelWithString: "Startseite")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)
    private let allDocsButton = PillIconButton(icon: .files, title: "Alle Dokumente")
    private let manageViewsButton = PillIconButton(icon: .sliders, title: "Ansichten verwalten")

    // KPI Row
    private let kpiStack = NSStackView()
    private let totalDocsCard = DashboardKPICardView(icon: .files, label: "Dokumente gesamt")
    private let inboxCard = DashboardKPICardView(icon: .inbox, label: "Posteingang")
    private let tagsCard = DashboardKPICardView(icon: .tag, label: "Tags")
    private let correspondentsCard = DashboardKPICardView(icon: .building, label: "Korrespondenten")

    // Inbox Quick Card
    private let inboxBannerCard = DashboardInboxBannerCard()

    // Pinned Saved Views
    private let savedViewsContainer = NSStackView()
    private var savedViewSections: [Int: DashboardSavedViewSectionView] = [:]
    private var previewCache: [Int: [PaperlessDocument]] = [:]
    private var loadedPreviewContextKey: String = ""
    private var previewLoadGeneration: Int = 0
    private var emptySavedViewsCard: DashboardEmptyViewsCard?

    // Recently Added Section
    private let recentSection = DashboardRecentSectionView()

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .decimal
        return f
    }()

    init(
        state: AppState,
        onOpenDocument: @escaping (PaperlessDocument) -> Void,
        onNavigate: @escaping (SidebarDestination) -> Void
    ) {
        self.state = state
        self.onOpenDocument = onOpenDocument
        self.onNavigate = onNavigate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = DashboardRootView()
        root.wantsLayer = true
        self.view = root

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        documentContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentContainer

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 24
        contentStack.detachesHiddenViews = true
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentContainer.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            documentContainer.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentContainer.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentContainer.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentContainer.topAnchor, constant: 18),
            contentStack.leadingAnchor.constraint(equalTo: documentContainer.leadingAnchor, constant: 24),
            contentStack.trailingAnchor.constraint(equalTo: documentContainer.trailingAnchor, constant: -24),
            contentStack.bottomAnchor.constraint(equalTo: documentContainer.bottomAnchor, constant: -36)
        ])

        setupHeader()
        setupKPIRow()
        setupInboxBanner()
        setupSavedViewsContainer()
        setupRecentSection()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refresh()
    }

    // MARK: - Setup Sections

    private func setupHeader() {
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        titleLabel.font = RedesignTheme.fontPageTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(subtitleLabel)

        let controlsStack = NSStackView()
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = 8
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(controlsStack)

        refreshButton.toolTip = "Aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(refreshButton)

        allDocsButton.toolTip = "Alle Dokumente öffnen"
        allDocsButton.target = self
        allDocsButton.action = #selector(allDocumentsClicked)
        allDocsButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(allDocsButton)

        manageViewsButton.toolTip = "Gespeicherte Ansichten verwalten"
        manageViewsButton.target = self
        manageViewsButton.action = #selector(manageViewsClicked)
        manageViewsButton.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.addArrangedSubview(manageViewsButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -16),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -16),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            controlsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            controlsStack.topAnchor.constraint(equalTo: headerRow.topAnchor, constant: 4),

            refreshButton.widthAnchor.constraint(equalToConstant: 32),
            refreshButton.heightAnchor.constraint(equalToConstant: 32),
            allDocsButton.heightAnchor.constraint(equalToConstant: 32),
            manageViewsButton.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    private func setupKPIRow() {
        kpiStack.orientation = .horizontal
        kpiStack.distribution = .fillEqually
        kpiStack.alignment = .top
        kpiStack.spacing = 12
        kpiStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(kpiStack)
        kpiStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        totalDocsCard.onClick = { [weak self] in self?.onNavigate(.allDocuments) }
        inboxCard.onClick = { [weak self] in self?.onNavigate(.inbox) }
        tagsCard.onClick = { [weak self] in self?.onNavigate(.manage(.tags)) }
        correspondentsCard.onClick = { [weak self] in self?.onNavigate(.manage(.correspondents)) }

        for card in [totalDocsCard, inboxCard, tagsCard, correspondentsCard] {
            card.translatesAutoresizingMaskIntoConstraints = false
            kpiStack.addArrangedSubview(card)
            card.heightAnchor.constraint(equalToConstant: 96).isActive = true
        }
    }

    private func setupInboxBanner() {
        inboxBannerCard.translatesAutoresizingMaskIntoConstraints = false
        inboxBannerCard.onOpenInbox = { [weak self] in self?.onNavigate(.inbox) }
        contentStack.addArrangedSubview(inboxBannerCard)
        inboxBannerCard.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func setupSavedViewsContainer() {
        savedViewsContainer.orientation = .vertical
        savedViewsContainer.alignment = .leading
        savedViewsContainer.spacing = 26
        savedViewsContainer.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(savedViewsContainer)
        savedViewsContainer.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func setupRecentSection() {
        recentSection.translatesAutoresizingMaskIntoConstraints = false
        recentSection.onShowAll = { [weak self] in self?.onNavigate(.allDocuments) }
        recentSection.onOpenDocument = { [weak self] doc in self?.onOpenDocument(doc) }
        contentStack.addArrangedSubview(recentSection)
        recentSection.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    // MARK: - Refresh

    func refresh() {
        guard isViewLoaded else { return }

        let totalDocs = state.statistics?.documentsTotal ?? state.totalCount
        let inboxTotal = state.inboxCount
        let tagCount = state.statistics?.tagCount ?? state.tags.count
        let correspondentCount = state.statistics?.correspondentCount ?? state.correspondents.count
        let dashboardViews = state.dashboardSavedViews

        let docText = totalDocs == 1 ? "1 Dokument" : "\(formatNumber(totalDocs)) Dokumente"
        let viewsText = dashboardViews.count == 1
            ? "1 Ansicht auf der Startseite"
            : "\(formatNumber(dashboardViews.count)) Ansichten auf der Startseite"
        subtitleLabel.stringValue = "\(docText) · \(viewsText)"

        totalDocsCard.configure(value: formatNumber(totalDocs), highlighted: false)
        inboxCard.configure(value: formatNumber(inboxTotal), highlighted: inboxTotal > 0)
        tagsCard.configure(value: formatNumber(tagCount), highlighted: false)
        correspondentsCard.configure(value: formatNumber(correspondentCount), highlighted: false)

        if inboxTotal > 0 {
            inboxBannerCard.isHidden = false
            inboxBannerCard.configure(count: inboxTotal)
        } else {
            inboxBannerCard.isHidden = true
        }

        rebuildSavedViews(dashboardViews)

        let recentDocs = Array(state.documents.prefix(6))
        recentSection.configure(documents: recentDocs, state: state, isLoading: state.isLoading && recentDocs.isEmpty)
    }

    private func rebuildSavedViews(_ views: [SavedView]) {
        if views.isEmpty {
            for (_, section) in savedViewSections {
                savedViewsContainer.removeArrangedSubview(section)
                section.removeFromSuperview()
            }
            savedViewSections.removeAll()
            previewCache.removeAll()

            if emptySavedViewsCard == nil {
                let empty = DashboardEmptyViewsCard(
                    onManageViews: { [weak self] in self?.onNavigate(.manage(.savedViews)) },
                    onAllDocuments: { [weak self] in self?.onNavigate(.allDocuments) }
                )
                empty.translatesAutoresizingMaskIntoConstraints = false
                savedViewsContainer.addArrangedSubview(empty)
                empty.widthAnchor.constraint(equalTo: savedViewsContainer.widthAnchor).isActive = true
                emptySavedViewsCard = empty
            }
            return
        }

        if let empty = emptySavedViewsCard {
            savedViewsContainer.removeArrangedSubview(empty)
            empty.removeFromSuperview()
            emptySavedViewsCard = nil
        }

        let currentIDs = views.map { $0.id }
        let existingOrder = savedViewsContainer.arrangedSubviews.compactMap { ($0 as? DashboardSavedViewSectionView)?.savedViewID }

        if existingOrder != currentIDs {
            for sub in savedViewsContainer.arrangedSubviews {
                savedViewsContainer.removeArrangedSubview(sub)
                sub.removeFromSuperview()
            }
            var nextMap: [Int: DashboardSavedViewSectionView] = [:]
            for view in views {
                let section = savedViewSections[view.id] ?? DashboardSavedViewSectionView(
                    savedViewID: view.id,
                    onShowAll: { [weak self] in self?.onNavigate(.savedView(view.id)) },
                    onOpenDocument: { [weak self] doc in self?.onOpenDocument(doc) }
                )
                section.translatesAutoresizingMaskIntoConstraints = false
                savedViewsContainer.addArrangedSubview(section)
                section.widthAnchor.constraint(equalTo: savedViewsContainer.widthAnchor).isActive = true
                nextMap[view.id] = section
            }
            savedViewSections = nextMap
        }

        let docSignature = state.documents.prefix(6).map { "\($0.id):\($0.modified ?? "")" }.joined(separator: ",")
        let viewsSignature = views.map { "\($0.id):\($0.name):\($0.filterRules.count):\($0.sortField ?? ""):\($0.sortReverse)" }.joined(separator: "|")
        let contextKey = "\(state.isDemoMode)|\(state.session?.serverURL ?? "")|\(state.totalCount)|\(state.inboxCount)|\(docSignature)|\(viewsSignature)"
        let needsFetch = (contextKey != loadedPreviewContextKey)
        if needsFetch {
            loadedPreviewContextKey = contextKey
            previewLoadGeneration += 1
        }
        let generation = previewLoadGeneration

        for view in views {
            guard let section = savedViewSections[view.id] else { continue }
            if let cached = previewCache[view.id], !needsFetch {
                section.configure(savedView: view, documents: cached, state: state, isLoading: false)
            } else {
                let existing = previewCache[view.id] ?? []
                section.configure(savedView: view, documents: existing, state: state, isLoading: existing.isEmpty)
                let viewID = view.id
                state.fetchPreviewDocuments(for: view, limit: 6) { [weak self] docs in
                    guard let self = self, self.previewLoadGeneration == generation else { return }
                    self.previewCache[viewID] = docs
                    if let targetSection = self.savedViewSections[viewID] {
                        targetSection.configure(savedView: view, documents: docs, state: self.state, isLoading: false)
                    }
                }
            }
        }
    }

    private func formatNumber(_ value: Int) -> String {
        return Self.numberFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: - Actions

    @objc private func refreshClicked() {
        loadedPreviewContextKey = ""
        previewCache.removeAll()
        state.refreshAll()
        refresh()
    }

    @objc private func allDocumentsClicked() {
        onNavigate(.allDocuments)
    }

    @objc private func manageViewsClicked() {
        onNavigate(.manage(.savedViews))
    }
}

// MARK: - Helper Views

private final class DashboardRootView: NSView {}

private final class DashboardFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class DashboardKPICardView: NSView {
    var onClick: (() -> Void)?

    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let valueLabel = NSTextField(labelWithString: "0")
    private let titleLabel = NSTextField(labelWithString: "")

    private var isHighlighted = false
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(icon: VectorIcons.Name, label: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusLG
        layer?.borderWidth = 1

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = RedesignTheme.radiusSM
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconBadge)

        iconView.image = VectorIcons.icon(icon, size: 16, template: true)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .bold)
        valueLabel.textColor = RedesignTheme.textPrimary
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(valueLabel)

        titleLabel.stringValue = label
        titleLabel.font = RedesignTheme.fontMetaMedium
        titleLabel.textColor = RedesignTheme.textSecondary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconBadge.widthAnchor.constraint(equalToConstant: 32),
            iconBadge.heightAnchor.constraint(equalToConstant: 32),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            valueLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            valueLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            valueLabel.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(value: String, highlighted: Bool) {
        valueLabel.stringValue = value
        isHighlighted = highlighted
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
        if isHighlighted {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(
                RedesignTheme.accent.withAlphaComponent(0.32),
                for: appearance
            )
            iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
            iconView.contentTintColor = .white
            valueLabel.textColor = RedesignTheme.accent
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.borderMedium : RedesignTheme.borderSubtle,
                for: appearance
            )
            iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
            iconView.contentTintColor = RedesignTheme.textSecondary
            valueLabel.textColor = RedesignTheme.textPrimary
        }
    }
}

private final class DashboardInboxBannerCard: NSView {
    var onOpenInbox: (() -> Void)?

    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Posteingang")
    private let detailLabel = NSTextField(labelWithString: "")
    private let openButton = PillTextButton(title: "Posteingang öffnen", primary: true)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusLG
        layer?.borderWidth = 1

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = RedesignTheme.radiusSM
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconBadge)

        iconView.image = VectorIcons.icon(.inbox, size: 17, template: true)
        iconView.contentTintColor = .white
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        titleLabel.font = RedesignTheme.fontSectionTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        detailLabel.font = RedesignTheme.fontMeta
        detailLabel.textColor = RedesignTheme.textSecondary
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailLabel)

        openButton.target = self
        openButton.action = #selector(openClicked)
        openButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(openButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 68),

            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            iconBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 38),
            iconBadge.heightAnchor.constraint(equalToConstant: 38),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 14),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: openButton.leadingAnchor, constant: -16),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: openButton.leadingAnchor, constant: -16),

            openButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            openButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            openButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(count: Int) {
        if count == 1 {
            detailLabel.stringValue = "1 Dokument wartet im Posteingang auf Prüfung."
        } else {
            detailLabel.stringValue = "\(count) Dokumente warten im Posteingang auf Prüfung."
        }
    }

    @objc private func openClicked() {
        onOpenInbox?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.withAlphaComponent(0.28), for: appearance)
        iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
    }
}

private final class DashboardEmptyViewsCard: NSView {
    private let onManageViews: () -> Void
    private let onAllDocuments: () -> Void

    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Noch keine Ansichten auf der Startseite")
    private let descLabel = NSTextField(wrappingLabelWithString: "Aktiviere für deine gespeicherten Ansichten die Option „Auf der Startseite anzeigen“, um sie hier übersichtlich untereinander anzuheften.")
    private let manageButton = PillTextButton(title: "Gespeicherte Ansichten verwalten", primary: true)
    private let docsButton = PillTextButton(title: "Alle Dokumente", primary: false)

    init(onManageViews: @escaping () -> Void, onAllDocuments: @escaping () -> Void) {
        self.onManageViews = onManageViews
        self.onAllDocuments = onAllDocuments
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusLG
        layer?.borderWidth = 1

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = RedesignTheme.radiusMD
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconBadge)

        iconView.image = VectorIcons.icon(.layers, size: 22, template: true)
        iconView.contentTintColor = RedesignTheme.accent
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        descLabel.font = RedesignTheme.fontBody
        descLabel.textColor = RedesignTheme.textSecondary
        descLabel.alignment = .center
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(descLabel)

        let actionsStack = NSStackView()
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 10
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionsStack)

        manageButton.target = self
        manageButton.action = #selector(manageClicked)
        manageButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(manageButton)

        docsButton.target = self
        docsButton.action = #selector(allDocsClicked)
        docsButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(docsButton)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: topAnchor, constant: 32),
            iconBadge.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 52),
            iconBadge.heightAnchor.constraint(equalToConstant: 52),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: iconBadge.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),

            descLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            descLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            descLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            descLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            descLabel.centerXAnchor.constraint(equalTo: centerXAnchor),

            actionsStack.topAnchor.constraint(equalTo: descLabel.bottomAnchor, constant: 20),
            actionsStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            actionsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),

            manageButton.heightAnchor.constraint(equalToConstant: 32),
            docsButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func manageClicked() { onManageViews() }
    @objc private func allDocsClicked() { onAllDocuments() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
    }
}

private final class DashboardSavedViewSectionView: NSView {
    let savedViewID: Int
    private let onShowAll: () -> Void
    private let onOpenDocument: (PaperlessDocument) -> Void

    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countPill = NSView()
    private let countLabel = NSTextField(labelWithString: "")
    private let showAllButton = PillIconButton(icon: .chevronRight, title: "Alle anzeigen")

    private let stripScroll = NSScrollView()
    private let stripDocView = DashboardFlippedView()
    private let cardsStack = NSStackView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var stripHeightConstraint: NSLayoutConstraint?

    init(
        savedViewID: Int,
        onShowAll: @escaping () -> Void,
        onOpenDocument: @escaping (PaperlessDocument) -> Void
    ) {
        self.savedViewID = savedViewID
        self.onShowAll = onShowAll
        self.onOpenDocument = onOpenDocument
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerRow)

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = RedesignTheme.radiusXS
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(iconBadge)

        iconView.image = VectorIcons.icon(.bookmark, size: 13, template: true)
        iconView.contentTintColor = RedesignTheme.accent
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        titleLabel.font = RedesignTheme.fontSectionTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        countPill.wantsLayer = true
        countPill.layer?.cornerRadius = 9
        countPill.isHidden = true
        countPill.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(countPill)

        countLabel.font = RedesignTheme.fontMicro
        countLabel.textColor = RedesignTheme.textSecondary
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countPill.addSubview(countLabel)

        showAllButton.target = self
        showAllButton.action = #selector(showAllClicked)
        showAllButton.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(showAllButton)

        stripScroll.drawsBackground = false
        stripScroll.hasHorizontalScroller = true
        stripScroll.hasVerticalScroller = false
        stripScroll.autohidesScrollers = true
        stripScroll.scrollerStyle = .overlay
        stripScroll.borderType = .noBorder
        stripScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stripScroll)

        stripDocView.translatesAutoresizingMaskIntoConstraints = false
        stripScroll.documentView = stripDocView

        cardsStack.orientation = .horizontal
        cardsStack.alignment = .top
        cardsStack.spacing = 14
        cardsStack.translatesAutoresizingMaskIntoConstraints = false
        stripDocView.addSubview(cardsStack)

        statusLabel.font = RedesignTheme.fontMeta
        statusLabel.textColor = RedesignTheme.textSecondary
        statusLabel.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: topAnchor),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRow.heightAnchor.constraint(equalToConstant: 32),

            iconBadge.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            iconBadge.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 26),
            iconBadge.heightAnchor.constraint(equalToConstant: 26),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            countPill.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            countPill.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            countPill.heightAnchor.constraint(equalToConstant: 19),
            countPill.trailingAnchor.constraint(lessThanOrEqualTo: showAllButton.leadingAnchor, constant: -12),

            countLabel.leadingAnchor.constraint(equalTo: countPill.leadingAnchor, constant: 7),
            countLabel.trailingAnchor.constraint(equalTo: countPill.trailingAnchor, constant: -7),
            countLabel.centerYAnchor.constraint(equalTo: countPill.centerYAnchor),

            showAllButton.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            showAllButton.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            showAllButton.heightAnchor.constraint(equalToConstant: 30),

            stripScroll.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 12),
            stripScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            stripScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            stripScroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            stripDocView.topAnchor.constraint(equalTo: stripScroll.contentView.topAnchor),
            stripDocView.leadingAnchor.constraint(equalTo: stripScroll.contentView.leadingAnchor),
            stripDocView.heightAnchor.constraint(equalTo: stripScroll.contentView.heightAnchor),

            cardsStack.topAnchor.constraint(equalTo: stripDocView.topAnchor, constant: 2),
            cardsStack.leadingAnchor.constraint(equalTo: stripDocView.leadingAnchor, constant: 2),
            cardsStack.trailingAnchor.constraint(equalTo: stripDocView.trailingAnchor, constant: -6),
            cardsStack.bottomAnchor.constraint(equalTo: stripDocView.bottomAnchor, constant: -2),

            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            statusLabel.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 18)
        ])

        let hConstraint = stripScroll.heightAnchor.constraint(equalToConstant: 256)
        hConstraint.isActive = true
        stripHeightConstraint = hConstraint

        applyColors()
    }

    func configure(savedView: SavedView, documents: [PaperlessDocument], state: AppState, isLoading: Bool) {
        titleLabel.stringValue = savedView.name

        for sub in cardsStack.arrangedSubviews {
            cardsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if isLoading {
            countPill.isHidden = true
            statusLabel.stringValue = "Vorschau wird geladen …"
            statusLabel.isHidden = false
            stripScroll.isHidden = true
            stripHeightConstraint?.constant = 36
            return
        }

        if documents.isEmpty {
            countPill.isHidden = true
            statusLabel.stringValue = "Keine Dokumente in dieser Ansicht."
            statusLabel.isHidden = false
            stripScroll.isHidden = true
            stripHeightConstraint?.constant = 36
            return
        }

        countLabel.stringValue = "\(documents.count)"
        countPill.isHidden = false
        statusLabel.isHidden = true
        stripScroll.isHidden = false
        stripHeightConstraint?.constant = 256

        for doc in documents.prefix(6) {
            let card = DashboardDocumentPreviewCard()
            card.configure(document: doc, state: state) { [weak self] in
                self?.onOpenDocument(doc)
            }
            card.translatesAutoresizingMaskIntoConstraints = false
            cardsStack.addArrangedSubview(card)
            NSLayoutConstraint.activate([
                card.widthAnchor.constraint(equalToConstant: 156),
                card.heightAnchor.constraint(equalToConstant: 248)
            ])
        }
    }

    @objc private func showAllClicked() {
        onShowAll()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
        countPill.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
    }
}

private final class DashboardRecentSectionView: NSView {
    var onShowAll: (() -> Void)?
    var onOpenDocument: ((PaperlessDocument) -> Void)?

    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Zuletzt hinzugefügt")
    private let showAllButton = PillIconButton(icon: .chevronRight, title: "Alle Dokumente")

    private let stripScroll = NSScrollView()
    private let stripDocView = DashboardFlippedView()
    private let cardsStack = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "Noch keine Dokumente geladen.")
    private var stripHeightConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerRow)

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = RedesignTheme.radiusXS
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(iconBadge)

        iconView.image = VectorIcons.icon(.clock, size: 13, template: true)
        iconView.contentTintColor = RedesignTheme.textSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        titleLabel.font = RedesignTheme.fontSectionTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        showAllButton.target = self
        showAllButton.action = #selector(showAllClicked)
        showAllButton.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(showAllButton)

        stripScroll.drawsBackground = false
        stripScroll.hasHorizontalScroller = true
        stripScroll.hasVerticalScroller = false
        stripScroll.autohidesScrollers = true
        stripScroll.scrollerStyle = .overlay
        stripScroll.borderType = .noBorder
        stripScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stripScroll)

        stripDocView.translatesAutoresizingMaskIntoConstraints = false
        stripScroll.documentView = stripDocView

        cardsStack.orientation = .horizontal
        cardsStack.alignment = .top
        cardsStack.spacing = 14
        cardsStack.translatesAutoresizingMaskIntoConstraints = false
        stripDocView.addSubview(cardsStack)

        emptyLabel.font = RedesignTheme.fontMeta
        emptyLabel.textColor = RedesignTheme.textSecondary
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: topAnchor),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRow.heightAnchor.constraint(equalToConstant: 32),

            iconBadge.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            iconBadge.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 26),
            iconBadge.heightAnchor.constraint(equalToConstant: 26),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            showAllButton.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            showAllButton.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            showAllButton.heightAnchor.constraint(equalToConstant: 30),

            stripScroll.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 12),
            stripScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            stripScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            stripScroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            stripDocView.topAnchor.constraint(equalTo: stripScroll.contentView.topAnchor),
            stripDocView.leadingAnchor.constraint(equalTo: stripScroll.contentView.leadingAnchor),
            stripDocView.heightAnchor.constraint(equalTo: stripScroll.contentView.heightAnchor),

            cardsStack.topAnchor.constraint(equalTo: stripDocView.topAnchor, constant: 2),
            cardsStack.leadingAnchor.constraint(equalTo: stripDocView.leadingAnchor, constant: 2),
            cardsStack.trailingAnchor.constraint(equalTo: stripDocView.trailingAnchor, constant: -6),
            cardsStack.bottomAnchor.constraint(equalTo: stripDocView.bottomAnchor, constant: -2),

            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            emptyLabel.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 18)
        ])

        let hConstraint = stripScroll.heightAnchor.constraint(equalToConstant: 256)
        hConstraint.isActive = true
        stripHeightConstraint = hConstraint

        applyColors()
    }

    func configure(documents: [PaperlessDocument], state: AppState, isLoading: Bool) {
        for sub in cardsStack.arrangedSubviews {
            cardsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if isLoading {
            emptyLabel.stringValue = "Dokumente werden geladen …"
            emptyLabel.isHidden = false
            stripScroll.isHidden = true
            stripHeightConstraint?.constant = 36
            return
        }

        if documents.isEmpty {
            emptyLabel.stringValue = "Noch keine Dokumente vorhanden."
            emptyLabel.isHidden = false
            stripScroll.isHidden = true
            stripHeightConstraint?.constant = 36
            return
        }

        emptyLabel.isHidden = true
        stripScroll.isHidden = false
        stripHeightConstraint?.constant = 256

        for doc in documents.prefix(6) {
            let card = DashboardDocumentPreviewCard()
            card.configure(document: doc, state: state) { [weak self] in
                self?.onOpenDocument?(doc)
            }
            card.translatesAutoresizingMaskIntoConstraints = false
            cardsStack.addArrangedSubview(card)
            NSLayoutConstraint.activate([
                card.widthAnchor.constraint(equalToConstant: 156),
                card.heightAnchor.constraint(equalToConstant: 248)
            ])
        }
    }

    @objc private func showAllClicked() {
        onShowAll?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
    }
}

/// Compact document preview card for Dashboard shelves (zero NSVisualEffectView).
private final class DashboardDocumentPreviewCard: NSView {
    private let sheetView = NSView()
    private let thumbView = AspectFillTopImageView()
    private let pageBadge = NSView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")

    private var documentID: Int?
    private var thumbnailToken: ThumbnailToken?
    private var onOpen: (() -> Void)?
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        sheetView.wantsLayer = true
        sheetView.layer?.cornerRadius = RedesignTheme.radiusMD
        sheetView.layer?.masksToBounds = true
        sheetView.layer?.borderWidth = 1
        sheetView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sheetView)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(thumbView)

        pageBadge.wantsLayer = true
        pageBadge.layer?.cornerRadius = 8
        pageBadge.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(pageBadge)

        pageLabel.font = RedesignTheme.fontMicro
        pageLabel.textColor = RedesignTheme.pageBadgeText
        pageLabel.translatesAutoresizingMaskIntoConstraints = false
        pageBadge.addSubview(pageLabel)

        titleLabel.font = RedesignTheme.fontCardTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        metaLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        metaLabel.textColor = RedesignTheme.textSecondary
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(metaLabel)

        NSLayoutConstraint.activate([
            sheetView.topAnchor.constraint(equalTo: topAnchor),
            sheetView.leadingAnchor.constraint(equalTo: leadingAnchor),
            sheetView.trailingAnchor.constraint(equalTo: trailingAnchor),
            sheetView.heightAnchor.constraint(equalToConstant: 186),

            thumbView.topAnchor.constraint(equalTo: sheetView.topAnchor),
            thumbView.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor),
            thumbView.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor),
            thumbView.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor),

            pageBadge.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -7),
            pageBadge.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -7),
            pageBadge.heightAnchor.constraint(equalToConstant: 18),

            pageLabel.leadingAnchor.constraint(equalTo: pageBadge.leadingAnchor, constant: 6),
            pageLabel.trailingAnchor.constraint(equalTo: pageBadge.trailingAnchor, constant: -6),
            pageLabel.centerYAnchor.constraint(equalTo: pageBadge.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        thumbnailToken?.cancel()
    }

    func configure(document: PaperlessDocument, state: AppState, onOpen: @escaping () -> Void) {
        thumbnailToken?.cancel()
        self.documentID = document.id
        self.onOpen = onOpen

        titleLabel.stringValue = document.displayTitle
        let dateStr = DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString)
        if let corr = state.correspondentName(for: document.correspondent), !corr.isEmpty {
            metaLabel.stringValue = "\(corr) · \(dateStr)"
        } else {
            metaLabel.stringValue = dateStr
        }

        if let pages = document.pageCount, pages > 0 {
            pageBadge.isHidden = false
            pageLabel.stringValue = "\(pages) S."
        } else {
            pageBadge.isHidden = true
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
            maxPixelSize: 320,
            apiClient: state.apiClient,
            demoContext: demoCtx
        ) { [weak self] image in
            guard let self = self, self.documentID == expectedID else { return }
            self.thumbView.image = image
            self.applyColors()
        }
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
            onOpen?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let hasThumb = (thumbView.image != nil)
        sheetView.layer?.backgroundColor = hasThumb
            ? NSColor.white.cgColor
            : RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
        sheetView.layer?.borderColor = RedesignTheme.resolveCGColor(
            isHovered ? RedesignTheme.accent : RedesignTheme.borderSubtle,
            for: appearance
        )
        sheetView.layer?.borderWidth = isHovered ? 1.5 : 1
        pageBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.pageBadgeBg, for: appearance)
    }
}
