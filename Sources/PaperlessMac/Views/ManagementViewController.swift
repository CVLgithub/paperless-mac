import AppKit
import PaperlessCore

/// Unified Redesign management view for all `ManageSection` areas:
/// Tags, Correspondents, Document Types, Storage Paths, Custom Fields, Saved Views, and Share Links.
final class ManagementViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowCellID = NSUserInterfaceItemIdentifier("ManagementRowCell")

    private enum ManageRow: Equatable {
        case tag(Tag)
        case correspondent(Correspondent)
        case documentType(DocumentType)
        case storagePath(StoragePath)
        case customField(CustomField)
        case savedView(SavedView)
        case shareLink(ShareLink)
    }

    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void

    private let rootView = ManagementAppearanceView()
    private let titleLabel = NSTextField(labelWithString: "Verwaltung")
    private let subtitleLabel = NSTextField(labelWithString: "")

    private let sectionScroll = OverlayScrollView()
    private let sectionStack = NSStackView()
    private var sectionPills: [(section: ManageSection, pill: ManagementSectionPill)] = []

    private let searchField = PillSearchField(placeholder: "Durchsuchen")
    private let shareLinkHintLabel = NSTextField(labelWithString: "Freigabelinks werden direkt am jeweiligen Dokument erstellt.")
    private let createButton = PillTextButton(title: "Neu erstellen", primary: true)
    private let reloadShareLinksButton = PillIconButton(icon: .refresh, title: "Aktualisieren")

    private let tableScroll = OverlayScrollView()
    private let tableView = FullWidthTableView()

    private let emptyStateView = NSView()
    private let emptySpinner = NSProgressIndicator()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var rows: [ManageRow] = []
    private var filterQuery: String = ""
    private var shownPlaceholder = ""
    private var lastSection: ManageSection?

    // Share Links state
    private var shareLinks: [ShareLink] = []
    private var isLoadingShareLinks: Bool = false
    private var shareLinksLoadedForKey: String?
    private var shareLinksError: String?

    init(state: AppState, onOpenDocumentID: @escaping (Int) -> Void) {
        self.state = state
        self.onOpenDocumentID = onOpenDocumentID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var currentSection: ManageSection {
        if case .manage(let section) = state.destination {
            return section
        }
        return .tags
    }

    private var shareLinksCacheKey: String {
        if state.isDemoMode {
            return "demo"
        }
        return state.session?.serverURL ?? "none"
    }

    override func loadView() {
        rootView.wantsLayer = true
        rootView.onAppearanceChanged = { [weak self] in
            self?.applyColors()
        }
        self.view = rootView

        setupLayout()
        applyColors()
        refresh()
    }

    func refresh() {
        guard isViewLoaded else { return }

        let section = currentSection
        if lastSection != section {
            lastSection = section
            filterQuery = ""
            searchField.stringValue = ""
            if section == .shareLinks {
                loadShareLinks(force: true)
            }
        } else if section == .shareLinks && shareLinksLoadedForKey != shareLinksCacheKey && !isLoadingShareLinks {
            loadShareLinks(force: false)
        }

        titleLabel.setPageTitle(section.title)
        for (pillSection, pill) in sectionPills { pill.isActivePill = pillSection == section }

        let isShareLinks = (section == .shareLinks)
        createButton.setIsHidden(isShareLinks)
        shareLinkHintLabel.setIsHidden(!isShareLinks)
        reloadShareLinksButton.setIsHidden(!isShareLinks)

        let placeholder = "\(section.title) durchsuchen …"
        if shownPlaceholder != placeholder {
            shownPlaceholder = placeholder
            searchField.setPlaceholder(placeholder)
        }

        showContent(of: section)
    }

    private func showContent(of section: ManageSection) {
        let old = rows
        rebuildRows(for: section)
        updateHeaderSubtitle(for: section)
        updateEmptyState(for: section)
        tableView.showRows(rows, replacing: old) { [weak self] view, row in
            if let self = self, let cell = view as? ManagementRowCellView { self.configure(cell, with: self.rows[row]) }
        }
    }

    // MARK: - Layout

    private func setupLayout() {
        // Header: Title + Subtitle
        titleLabel.setPageTitle("Verwaltung")
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(titleLabel)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(subtitleLabel)

        // Section switcher pills
        sectionStack.orientation = .horizontal
        sectionStack.alignment = .centerY
        sectionStack.spacing = 7
        sectionStack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        sectionStack.translatesAutoresizingMaskIntoConstraints = false
        setupSectionPills()

        let pillDoc = ManagementFlippedView()
        pillDoc.translatesAutoresizingMaskIntoConstraints = false
        pillDoc.addSubview(sectionStack)
        NSLayoutConstraint.activate([
            sectionStack.leadingAnchor.constraint(equalTo: pillDoc.leadingAnchor),
            sectionStack.trailingAnchor.constraint(equalTo: pillDoc.trailingAnchor),
            sectionStack.topAnchor.constraint(equalTo: pillDoc.topAnchor),
            sectionStack.bottomAnchor.constraint(equalTo: pillDoc.bottomAnchor),
            sectionStack.heightAnchor.constraint(equalToConstant: 30)
        ])

        sectionScroll.documentView = pillDoc
        sectionScroll.drawsBackground = false
        sectionScroll.hasHorizontalScroller = false
        sectionScroll.hasVerticalScroller = false
        sectionScroll.borderType = .noBorder
        sectionScroll.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(sectionScroll)

        NSLayoutConstraint.activate([
            pillDoc.leadingAnchor.constraint(equalTo: sectionScroll.contentView.leadingAnchor),
            pillDoc.topAnchor.constraint(equalTo: sectionScroll.contentView.topAnchor),
            pillDoc.heightAnchor.constraint(equalToConstant: 30)
        ])

        // Toolbar row (Search + Create / ShareLinks Refresh)
        let toolbarStack = NSStackView()
        toolbarStack.orientation = .horizontal
        toolbarStack.alignment = .centerY
        toolbarStack.spacing = 10
        toolbarStack.detachesHiddenViews = true
        toolbarStack.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(toolbarStack)

        searchField.onTextChange = { [weak self] in self?.search($0) }
        searchField.onClear = { [weak self] in self?.search("") }
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        toolbarStack.addArrangedSubview(searchField)

        shareLinkHintLabel.font = RedesignTheme.fontMeta
        shareLinkHintLabel.textColor = RedesignTheme.textSecondary
        shareLinkHintLabel.lineBreakMode = .byTruncatingTail
        shareLinkHintLabel.isHidden = true
        toolbarStack.addArrangedSubview(shareLinkHintLabel)

        let toolbarSpacer = NSView()
        toolbarSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        toolbarStack.addArrangedSubview(toolbarSpacer)

        reloadShareLinksButton.target = self
        reloadShareLinksButton.action = #selector(reloadShareLinksClicked)
        reloadShareLinksButton.isHidden = true
        toolbarStack.addArrangedSubview(reloadShareLinksButton)

        createButton.target = self
        createButton.action = #selector(createClicked)
        toolbarStack.addArrangedSubview(createButton)

        // TableView
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ManagementMainCol"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = .zero
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(rowDoubleClicked)

        tableScroll.documentView = tableView
        tableScroll.drawsBackground = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(tableScroll)

        // Empty / loading overlay
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        rootView.addSubview(emptyStateView)

        emptySpinner.style = .spinning
        emptySpinner.controlSize = .regular
        emptySpinner.isDisplayedWhenStopped = false
        emptySpinner.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptySpinner)

        emptyLabel.font = RedesignTheme.fontBody
        emptyLabel.textColor = RedesignTheme.textSecondary
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),

            sectionScroll.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            sectionScroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            sectionScroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            sectionScroll.heightAnchor.constraint(equalToConstant: 32),

            toolbarStack.topAnchor.constraint(equalTo: sectionScroll.bottomAnchor, constant: 12),
            toolbarStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            toolbarStack.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),

            tableScroll.topAnchor.constraint(equalTo: toolbarStack.bottomAnchor, constant: 12),
            tableScroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            tableScroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            tableScroll.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -14),

            emptyStateView.centerXAnchor.constraint(equalTo: tableScroll.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: tableScroll.centerYAnchor),
            emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: tableScroll.leadingAnchor, constant: 32),
            emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: tableScroll.trailingAnchor, constant: -32),

            emptySpinner.topAnchor.constraint(equalTo: emptyStateView.topAnchor),
            emptySpinner.centerXAnchor.constraint(equalTo: emptyStateView.centerXAnchor),

            emptyLabel.topAnchor.constraint(equalTo: emptySpinner.bottomAnchor, constant: 10),
            emptyLabel.leadingAnchor.constraint(equalTo: emptyStateView.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: emptyStateView.trailingAnchor),
            emptyLabel.bottomAnchor.constraint(equalTo: emptyStateView.bottomAnchor)
        ])
    }

    private func setupSectionPills() {
        for section in ManageSection.allCases {
            let pill = ManagementSectionPill(title: section.title) { [weak self] in
                self?.state.selectDestination(.manage(section))
            }
            sectionStack.addArrangedSubview(pill)
            sectionPills.append((section, pill))
        }
    }

    // MARK: - Data Preparation

    private func rebuildRows(for section: ManageSection) {
        let query = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        switch section {
        case .tags:
            let sorted = state.tags.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                $0.name.lowercased().contains(query) || ($0.match?.lowercased().contains(query) ?? false)
            }
            rows = filtered.map { .tag($0) }

        case .correspondents:
            let sorted = state.correspondents.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                $0.name.lowercased().contains(query) || ($0.match?.lowercased().contains(query) ?? false)
            }
            rows = filtered.map { .correspondent($0) }

        case .documentTypes:
            let sorted = state.documentTypes.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                $0.name.lowercased().contains(query) || ($0.match?.lowercased().contains(query) ?? false)
            }
            rows = filtered.map { .documentType($0) }

        case .storagePaths:
            let sorted = state.storagePaths.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                $0.name.lowercased().contains(query)
                    || $0.path.lowercased().contains(query)
                    || ($0.match?.lowercased().contains(query) ?? false)
            }
            rows = filtered.map { .storagePath($0) }

        case .customFields:
            let sorted = state.customFields.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                $0.name.lowercased().contains(query) || $0.dataType.displayName.lowercased().contains(query)
            }
            rows = filtered.map { .customField($0) }

        case .savedViews:
            let sorted = state.savedViews.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                $0.name.lowercased().contains(query)
            }
            rows = filtered.map { .savedView($0) }

        case .shareLinks:
            let sorted = shareLinks.sorted { $0.created > $1.created }
            let filtered = query.isEmpty ? sorted : sorted.filter {
                ($0.documentTitle?.lowercased().contains(query) ?? false)
                    || $0.slug.lowercased().contains(query)
                    || String($0.document).contains(query)
            }
            rows = filtered.map { .shareLink($0) }
        }
    }

    private func updateHeaderSubtitle(for section: ManageSection) {
        if section == .shareLinks && isLoadingShareLinks {
            subtitleLabel.setText("Freigabelinks werden geladen …")
            return
        }
        let count = rows.count
        subtitleLabel.setText(count == 1 ? "1 Eintrag" : "\(count) Einträge")
    }

    private func updateEmptyState(for section: ManageSection) {
        if section == .shareLinks && isLoadingShareLinks && rows.isEmpty {
            emptySpinner.startAnimation(nil)
            emptyLabel.textColor = RedesignTheme.textSecondary
            emptyLabel.setText("Freigabelinks werden geladen …")
            emptyStateView.setIsHidden(false)
            return
        }

        emptySpinner.stopAnimation(nil)

        if section == .shareLinks, let err = shareLinksError, rows.isEmpty {
            emptyLabel.textColor = RedesignTheme.danger
            emptyLabel.setText(err)
            emptyStateView.setIsHidden(false)
            return
        }

        if section == .savedViews, let err = state.savedViewsError, state.savedViews.isEmpty {
            emptyLabel.textColor = RedesignTheme.danger
            emptyLabel.setText("Die Ansichten konnten nicht geladen werden. \(err)")
            emptyStateView.setIsHidden(false)
            return
        }

        if rows.isEmpty {
            emptyLabel.textColor = RedesignTheme.textSecondary
            let trimmed = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                emptyLabel.setText("Keine Einträge gefunden für „\(trimmed)“.")
            } else if section == .shareLinks {
                emptyLabel.setText("Noch keine Freigabelinks vorhanden.")
            } else {
                emptyLabel.setText("Noch keine Einträge in „\(section.title)“ vorhanden.")
            }
            emptyStateView.setIsHidden(false)
        } else {
            emptyStateView.setIsHidden(true)
        }
    }

    private func loadShareLinks(force: Bool) {
        if isLoadingShareLinks && !force { return }
        isLoadingShareLinks = true
        shareLinksError = nil
        if isViewLoaded && currentSection == .shareLinks {
            updateHeaderSubtitle(for: .shareLinks)
            updateEmptyState(for: .shareLinks)
        }

        let cacheKey = shareLinksCacheKey
        state.fetchAllShareLinks { [weak self] result in
            guard let self = self else { return }
            self.isLoadingShareLinks = false
            self.shareLinksLoadedForKey = cacheKey
            switch result {
            case .success(let links):
                self.shareLinks = links
                self.shareLinksError = nil
            case .failure(let err):
                self.shareLinksError = err.userMessage
                self.state.showToast(err.userMessage, isError: true)
            }
            if self.isViewLoaded && self.currentSection == .shareLinks {
                self.showContent(of: .shareLinks)
            }
        }
    }

    private func applyColors() {
        let appearance = rootView.effectiveAppearance
        rootView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgCanvas, for: appearance)
    }

    // MARK: - Actions

    @objc private func createClicked() {
        switch currentSection {
        case .savedViews:
            presentSavedViewDialog(editing: nil)
        case .shareLinks:
            loadShareLinks(force: true)
        default:
            if let kind = currentSection.taxonomyKind {
                presentTaxonomyEditor(kind: kind, existing: nil)
            }
        }
    }

    @objc private func reloadShareLinksClicked() {
        loadShareLinks(force: true)
    }

    @objc private func rowDoubleClicked() {
        let idx = tableView.clickedRow
        guard idx >= 0, idx < rows.count else { return }
        switch rows[idx] {
        case .tag(let tag):
            presentTaxonomyEditor(kind: .tags, existing: .tag(tag))
        case .correspondent(let corr):
            presentTaxonomyEditor(kind: .correspondents, existing: .correspondent(corr))
        case .documentType(let dt):
            presentTaxonomyEditor(kind: .documentTypes, existing: .documentType(dt))
        case .storagePath(let sp):
            presentTaxonomyEditor(kind: .storagePaths, existing: .storagePath(sp))
        case .customField(let cf):
            presentTaxonomyEditor(kind: .customFields, existing: .customField(cf))
        case .savedView(let sv):
            state.selectDestination(.savedView(sv.id))
        case .shareLink(let link):
            onOpenDocumentID(link.document)
        }
    }

    // MARK: - Modal Sheet Presentation

    private func presentSavedViewDialog(editing view: SavedView?) {
        let controller = SaveViewDialogController(
            state: state,
            editingView: view,
            initialFilterRules: view?.filterRules ?? []
        ) { [weak self] _ in
            self?.refresh()
        }
        controller.present(from: self.view.window)
    }

    private func presentTaxonomyEditor(kind: TaxonomyKind, existing: TaxonomyEditTarget?) {
        let controller = TaxonomyEditorSheetController(
            state: state,
            kind: kind,
            existing: existing
        ) { [weak self] in
            self?.refresh()
        }
        controller.present(from: view.window)
    }

    // MARK: - Delete Confirmation & Share Link Copy

    private func confirmDelete(title: String, message: String, onConfirm: @escaping () -> Void) {
        ConfirmDialog.askToDelete(title, message: message, in: view.window, onConfirm: onConfirm)
    }

    private func deleteTaxonomy(kind: TaxonomyKind, id: Int, name: String, documentCount: Int?) {
        let count = documentCount ?? 0
        let detail: String
        if kind == .customFields {
            detail = count > 0
                ? "Das Feld und seine Werte in \(count == 1 ? "1 Dokument" : "\(count) Dokumenten") werden unwiderruflich gelöscht."
                : "Das benutzerdefinierte Feld wird unwiderruflich gelöscht."
        } else if count > 0 {
            detail = "Die Zuordnung wird von \(count == 1 ? "1 Dokument" : "\(count) Dokumenten") entfernt. Die Dokumente selbst bleiben erhalten."
        } else {
            detail = "Dieser Eintrag wird dauerhaft gelöscht."
        }

        confirmDelete(title: "„\(name)“ löschen?", message: detail) { [weak self] in
            guard let self = self else { return }
            self.state.deleteTaxonomy(kind: kind, id: id) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.state.showToast("„\(name)“ gelöscht.")
                    self.refresh()
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        }
    }

    private func deleteSavedView(_ view: SavedView) {
        confirmDelete(
            title: "Ansicht „\(view.name)“ löschen?",
            message: "Nur die gespeicherte Ansicht wird gelöscht. Deine Dokumente bleiben unverändert."
        ) { [weak self] in
            guard let self = self else { return }
            self.state.deleteSavedView(id: view.id) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.state.showToast("Ansicht „\(view.name)“ gelöscht.")
                    self.refresh()
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        }
    }

    private func copyShareLink(_ link: ShareLink) {
        let urlString = state.publicShareURL(for: link.slug)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
        state.showToast("Freigabelink kopiert.")
    }

    private func deleteShareLink(_ link: ShareLink) {
        let docName = (link.documentTitle?.isEmpty == false) ? link.documentTitle! : "Dokument #\(link.document)"
        confirmDelete(
            title: "Freigabelink löschen?",
            message: "Der öffentliche Freigabelink für „\(docName)“ wird sofort ungültig."
        ) { [weak self] in
            guard let self = self else { return }
            self.state.deleteShareLink(id: link.id) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    self.shareLinks.removeAll { $0.id == link.id }
                    self.state.showToast("Freigabelink gelöscht.")
                    self.refresh()
                case .failure(let err):
                    self.state.showToast(err.userMessage, isError: true)
                }
            }
        }
    }

    private func search(_ query: String) {
        guard filterQuery != query else { return }
        filterQuery = query
        showContent(of: currentSection)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        62
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: Self.rowCellID, owner: self) as? ManagementRowCellView)
            ?? ManagementRowCellView()
        cell.identifier = Self.rowCellID
        cell.position = RowGroupPosition.forIndex(row, count: rows.count)
        configure(cell, with: rows[row])
        return cell
    }

    private func configure(_ cell: ManagementRowCellView, with row: ManageRow) {
        switch row {
        case .tag(let tag):
            let color = NSColor.fromHex(tag.color) ?? RedesignTheme.accent
            var badges: [ManagementBadgeSpec] = []
            if tag.isInboxTag == true {
                badges.append(ManagementBadgeSpec(text: "Posteingang", tone: .accent))
            }
            if let count = tag.documentCount {
                badges.append(ManagementBadgeSpec(text: formatDocumentCount(count), tone: .neutral))
            }
            let matching = formatMatchingInfo(algorithm: tag.matchingAlgorithm, match: tag.match)
            cell.configure(
                leading: .dot(color),
                title: tag.name,
                titleAction: nil,
                subtitle: matching,
                subtitleMonospace: false,
                badges: badges,
                primaryAction: nil,
                onEdit: { [weak self] in self?.presentTaxonomyEditor(kind: .tags, existing: .tag(tag)) },
                onDelete: { [weak self] in self?.deleteTaxonomy(kind: .tags, id: tag.id, name: tag.name, documentCount: tag.documentCount) }
            )

        case .correspondent(let corr):
            let color = RedesignTheme.correspondentColor(for: corr.id)
            var badges: [ManagementBadgeSpec] = []
            if let count = corr.documentCount {
                badges.append(ManagementBadgeSpec(text: formatDocumentCount(count), tone: .neutral))
            }
            let matching = formatMatchingInfo(algorithm: corr.matchingAlgorithm, match: corr.match)
            cell.configure(
                leading: .dot(color),
                title: corr.name,
                titleAction: nil,
                subtitle: matching,
                subtitleMonospace: false,
                badges: badges,
                primaryAction: nil,
                onEdit: { [weak self] in self?.presentTaxonomyEditor(kind: .correspondents, existing: .correspondent(corr)) },
                onDelete: { [weak self] in self?.deleteTaxonomy(kind: .correspondents, id: corr.id, name: corr.name, documentCount: corr.documentCount) }
            )

        case .documentType(let dt):
            var badges: [ManagementBadgeSpec] = []
            if let count = dt.documentCount {
                badges.append(ManagementBadgeSpec(text: formatDocumentCount(count), tone: .neutral))
            }
            let matching = formatMatchingInfo(algorithm: dt.matchingAlgorithm, match: dt.match)
            cell.configure(
                leading: .icon(.files),
                title: dt.name,
                titleAction: nil,
                subtitle: matching,
                subtitleMonospace: false,
                badges: badges,
                primaryAction: nil,
                onEdit: { [weak self] in self?.presentTaxonomyEditor(kind: .documentTypes, existing: .documentType(dt)) },
                onDelete: { [weak self] in self?.deleteTaxonomy(kind: .documentTypes, id: dt.id, name: dt.name, documentCount: dt.documentCount) }
            )

        case .storagePath(let sp):
            var badges: [ManagementBadgeSpec] = []
            if let count = sp.documentCount {
                badges.append(ManagementBadgeSpec(text: formatDocumentCount(count), tone: .neutral))
            }
            if let matchSummary = formatMatchingInfo(algorithm: sp.matchingAlgorithm, match: sp.match) {
                badges.append(ManagementBadgeSpec(text: matchSummary, tone: .subtle))
            }
            cell.configure(
                leading: .icon(.folder),
                title: sp.name,
                titleAction: nil,
                subtitle: sp.path,
                subtitleMonospace: true,
                badges: badges,
                primaryAction: nil,
                onEdit: { [weak self] in self?.presentTaxonomyEditor(kind: .storagePaths, existing: .storagePath(sp)) },
                onDelete: { [weak self] in self?.deleteTaxonomy(kind: .storagePaths, id: sp.id, name: sp.name, documentCount: sp.documentCount) }
            )

        case .customField(let cf):
            var badges: [ManagementBadgeSpec] = [
                ManagementBadgeSpec(text: cf.dataType.displayName, tone: .accent)
            ]
            if let count = cf.documentCount {
                badges.append(ManagementBadgeSpec(text: formatDocumentCount(count), tone: .neutral))
            }
            var detail: String? = nil
            if cf.dataType == .select, let opts = cf.extraData?.selectOptions, !opts.isEmpty {
                let labels = opts.map { $0.label }.joined(separator: ", ")
                detail = "Optionen: \(labels)"
            } else if cf.dataType == .monetary, let curr = cf.extraData?.defaultCurrency, !curr.isEmpty {
                detail = "Standardwährung: \(curr)"
            }
            cell.configure(
                leading: .icon(.sliders),
                title: cf.name,
                titleAction: nil,
                subtitle: detail,
                subtitleMonospace: false,
                badges: badges,
                primaryAction: nil,
                onEdit: { [weak self] in self?.presentTaxonomyEditor(kind: .customFields, existing: .customField(cf)) },
                onDelete: { [weak self] in self?.deleteTaxonomy(kind: .customFields, id: cf.id, name: cf.name, documentCount: cf.documentCount) }
            )

        case .savedView(let sv):
            var badges: [ManagementBadgeSpec] = []
            if state.isShownInSidebar(sv) {
                badges.append(ManagementBadgeSpec(text: "Favorit", tone: .accent))
            }
            if state.isShownOnDashboard(sv) {
                badges.append(ManagementBadgeSpec(text: "Startseite", tone: .success))
            }
            let ruleCount = sv.filterRules.count
            let rulesText = ruleCount == 1 ? "1 Filterregel" : "\(ruleCount) Filterregeln"
            let sortName = sv.sortField.flatMap { SortField(rawValue: $0) }?.title ?? sv.sortField ?? "Datum"
            let dir = sv.sortReverse ? "absteigend" : "aufsteigend"
            cell.configure(
                leading: .icon(.bookmark),
                title: sv.name,
                titleAction: nil,
                subtitle: "\(rulesText) · Sortierung: \(sortName) (\(dir))",
                subtitleMonospace: false,
                badges: badges,
                primaryAction: (icon: .eye, title: "Öffnen", handler: { [weak self] in
                    self?.state.selectDestination(.savedView(sv.id))
                }),
                onEdit: { [weak self] in self?.presentSavedViewDialog(editing: sv) },
                onDelete: { [weak self] in self?.deleteSavedView(sv) }
            )

        case .shareLink(let link):
            let titleText = (link.documentTitle?.isEmpty == false) ? link.documentTitle! : "Dokument #\(link.document)"
            let expiryText: String
            if let exp = link.expiration, !exp.isEmpty {
                expiryText = "Läuft ab: \(DateFormatting.formatMediumGermanDate(exp))"
            } else {
                expiryText = "Kein Ablaufdatum"
            }
            let createdText = "Erstellt: \(DateFormatting.formatMediumGermanDate(link.created))"
            let badges: [ManagementBadgeSpec] = [
                ManagementBadgeSpec(
                    text: link.fileVersion.displayLabel,
                    tone: link.fileVersion == .archive ? .accent : .warning
                )
            ]
            cell.configure(
                leading: .icon(.link),
                title: titleText,
                titleAction: { [weak self] in self?.onOpenDocumentID(link.document) },
                subtitle: "\(expiryText) · \(createdText)",
                subtitleMonospace: false,
                badges: badges,
                primaryAction: (icon: .copy, title: "Link kopieren", handler: { [weak self] in
                    self?.copyShareLink(link)
                }),
                onEdit: nil,
                onDelete: { [weak self] in self?.deleteShareLink(link) }
            )
        }
    }

    // MARK: - Formatters

    private func formatDocumentCount(_ count: Int) -> String {
        count == 1 ? "1 Dokument" : "\(count) Dokumente"
    }

    private func formatMatchingInfo(algorithm: Int?, match: String?) -> String? {
        let alg = algorithm ?? 6
        let label = MatchingAlgorithmOption.label(for: alg)
        let trimmedMatch = match?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if MatchingAlgorithmOption.usesMatchText(alg), !trimmedMatch.isEmpty {
            return "Zuweisung: \(label) („\(trimmedMatch)“)"
        }
        return "Zuweisung: \(label)"
    }
}

// MARK: - Matching Algorithm Helpers

private enum MatchingAlgorithmOption {
    static let all: [(id: Int, label: String)] = [
        (0, "Keine"),
        (1, "Ein beliebiges Wort"),
        (2, "Alle Wörter"),
        (3, "Exakte Zeichenfolge"),
        (4, "Regulärer Ausdruck"),
        (5, "Ungenaue Suche"),
        (6, "Automatisch")
    ]

    static func label(for id: Int) -> String {
        all.first(where: { $0.id == id })?.label ?? "Automatisch"
    }

    static func usesMatchText(_ id: Int) -> Bool {
        id != 0 && id != 6
    }
}

private enum TaxonomyEditTarget {
    case tag(Tag)
    case correspondent(Correspondent)
    case documentType(DocumentType)
    case storagePath(StoragePath)
    case customField(CustomField)

    var itemID: Int {
        switch self {
        case .tag(let v): return v.id
        case .correspondent(let v): return v.id
        case .documentType(let v): return v.id
        case .storagePath(let v): return v.id
        case .customField(let v): return v.id
        }
    }
}

// MARK: - Taxonomy Editor Modal Sheet

private final class TaxonomyEditorSheetController: DialogController {
    private static let tagColorPresets: [String] = [
        "#0671e3", "#1b7f4b", "#d9480f", "#c92a2a", "#7048e8",
        "#0b7285", "#7c5a3c", "#5c6670", "#e64980", "#f59f00"
    ]

    private let state: AppState
    private let kind: TaxonomyKind
    private let existing: TaxonomyEditTarget?
    private let onSaved: () -> Void

    private let nameField: TextValueView

    // Tag controls
    private let colorField = TextValueView(placeholder: "#0671e3", accessibilityLabel: "Farbe als Hex-Wert", style: .pill)
    private let colorPreview = ColorSwatchView()
    private let inboxCheckbox = RoundCheckbox(title: "Posteingangs-Tag (neuen Dokumenten automatisch zuweisen)")

    // Storage path controls
    private let pathField = TextValueView(
        placeholder: "{correspondent}/{created_year}/{title}", accessibilityLabel: "Pfad-Vorlage", style: .pill
    )

    // Matching controls (Tags, Correspondents, DocumentTypes, StoragePaths)
    private let matchingButton = ChoiceButton(
        style: .pill, placeholder: "Automatisch", allowsEmpty: false, accessibilityLabel: "Automatische Zuweisung"
    )
    private let matchTextField = TextValueView(placeholder: "Begriff oder Muster …", accessibilityLabel: "Suchbegriff", style: .pill)
    private let matchTextRow = NSStackView()
    private let insensitiveCheckbox = RoundCheckbox(title: "Groß- und Kleinschreibung ignorieren")

    // CustomField controls
    private let dataTypeButton = ChoiceButton(style: .pill, placeholder: "Text", allowsEmpty: false, accessibilityLabel: "Datentyp")
    private let selectOptionsField = TextValueView(
        placeholder: "z. B. Offen, Bezahlt, Geprüft", accessibilityLabel: "Auswahloptionen", style: .pill
    )
    private lazy var selectOptionsSection = DialogView.labeled("Auswahloptionen, mit Komma getrennt", selectOptionsField)
    private let currencyField = TextValueView(placeholder: "EUR", accessibilityLabel: "Standardwährung", style: .pill)
    private lazy var currencySection = DialogView.labeled("Standardwährung (ISO-Code, optional)", currencyField)

    private var isSaving = false

    init(
        state: AppState,
        kind: TaxonomyKind,
        existing: TaxonomyEditTarget?,
        onSaved: @escaping () -> Void
    ) {
        self.state = state
        self.kind = kind
        self.existing = existing
        self.onSaved = onSaved
        nameField = TextValueView(placeholder: kind.singularTitle, accessibilityLabel: "Name", style: .pill)
        super.init(
            title: existing == nil ? "Neu: \(kind.singularTitle)" : "\(kind.singularTitle) bearbeiten",
            confirmTitle: "Speichern", width: 460
        )
        setupContents()
        populateValues()
        window?.initialFirstResponder = nameField.field
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupContents() {
        dialog.add(DialogView.labeled("Name", nameField))
        switch kind {
        case .tags:
            setupTagFields()
            setupMatchingFields()
        case .correspondents, .documentTypes:
            setupMatchingFields()
        case .storagePaths:
            setupStoragePathFields()
            setupMatchingFields()
        case .customFields:
            setupCustomFieldControls()
        }
    }

    private func setupTagFields() {
        colorField.field.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium)
        colorField.onChange = { [weak self] _ in self?.updateColorPreview() }
        colorField.widthAnchor.constraint(equalToConstant: 120).isActive = true
        let presets = Self.tagColorPresets.map { hex in
            ColorPresetButton(hex: hex) { [weak self] in
                self?.colorField.show($0)
                self?.updateColorPreview()
            }
        }
        let row = NSStackView(views: [colorPreview, colorField] + presets)
        row.orientation = .horizontal
        row.spacing = 6
        row.setCustomSpacing(8, after: colorPreview)
        row.setCustomSpacing(10, after: colorField)
        dialog.add(DialogView.labeled("Farbe", row))
        dialog.add(inboxCheckbox, gap: DialogMetrics.wide)
    }

    private func setupStoragePathFields() {
        pathField.field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        dialog.add(DialogView.labeled("Pfad-Vorlage", pathField), gap: 5)
        dialog.add(DialogView.hint(
            "Platzhalter sind zum Beispiel {correspondent}, {document_type}, {created_year} und {title}.",
            width: dialog.contentWidth
        ))
    }

    private func setupMatchingFields() {
        matchingButton.onSelect = { [weak self] _ in self?.updateMatchingVisibility() }
        dialog.add(DialogView.labeled("Automatische Zuweisung", matchingButton))

        let field = DialogView.labeled("Suchbegriff", matchTextField)
        matchTextRow.orientation = .vertical
        matchTextRow.alignment = .leading
        matchTextRow.spacing = 8
        matchTextRow.addArrangedSubview(field)
        matchTextRow.addArrangedSubview(insensitiveCheckbox)
        field.widthAnchor.constraint(equalTo: matchTextRow.widthAnchor).isActive = true
        insensitiveCheckbox.isOn = true
        dialog.add(matchTextRow)
    }

    private func setupCustomFieldControls() {
        dataTypeButton.onSelect = { [weak self] _ in self?.updateCustomFieldExtraVisibility() }
        dataTypeButton.isEnabled = existing == nil
        dialog.add(DialogView.labeled("Datentyp", dataTypeButton), gap: existing == nil ? nil : 5)
        if existing != nil {
            dialog.add(DialogView.hint(
                "Der Datentyp eines bestehenden Felds lässt sich nicht mehr ändern.", width: dialog.contentWidth
            ))
        }
        dialog.add(selectOptionsSection)
        dialog.add(currencySection)
    }

    // MARK: - Populate & Visibility

    private func populateValues() {
        if let existing = existing {
            switch existing {
            case .tag(let tag):
                nameField.show(tag.name)
                colorField.show(tag.color ?? "#0671e3")
                inboxCheckbox.isOn = tag.isInboxTag == true
                selectMatchingAlgorithm(tag.matchingAlgorithm ?? 6)
                matchTextField.show(tag.match ?? "")
                insensitiveCheckbox.isOn = tag.isInsensitive ?? true

            case .correspondent(let corr):
                nameField.show(corr.name)
                selectMatchingAlgorithm(corr.matchingAlgorithm ?? 6)
                matchTextField.show(corr.match ?? "")
                insensitiveCheckbox.isOn = corr.isInsensitive ?? true

            case .documentType(let dt):
                nameField.show(dt.name)
                selectMatchingAlgorithm(dt.matchingAlgorithm ?? 6)
                matchTextField.show(dt.match ?? "")
                insensitiveCheckbox.isOn = dt.isInsensitive ?? true

            case .storagePath(let sp):
                nameField.show(sp.name)
                pathField.show(sp.path)
                selectMatchingAlgorithm(sp.matchingAlgorithm ?? 6)
                matchTextField.show(sp.match ?? "")
                insensitiveCheckbox.isOn = sp.isInsensitive ?? true

            case .customField(let cf):
                nameField.show(cf.name)
                showDataTypes(selected: cf.dataType)
                if let opts = cf.extraData?.selectOptions {
                    selectOptionsField.show(opts.map { $0.label }.joined(separator: ", "))
                }
                currencyField.show(cf.extraData?.defaultCurrency ?? "")
            }
        } else {
            colorField.show(Self.tagColorPresets[state.tags.count % Self.tagColorPresets.count])
            selectMatchingAlgorithm(6)
            insensitiveCheckbox.isOn = true
            if kind == .customFields {
                showDataTypes(selected: CustomFieldDataType.allCases[0])
            }
        }

        updateColorPreview()
        updateMatchingVisibility()
        updateCustomFieldExtraVisibility()
    }

    private func selectMatchingAlgorithm(_ algorithmID: Int) {
        let all = MatchingAlgorithmOption.all
        matchingButton.show(
            all.map { ChoiceEntry(id: $0.id, title: $0.label) },
            selectedID: all.contains { $0.id == algorithmID } ? algorithmID : 6
        )
    }

    private func showDataTypes(selected: CustomFieldDataType) {
        let all = CustomFieldDataType.allCases
        dataTypeButton.show(
            all.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.displayName) },
            selectedID: all.firstIndex(of: selected)
        )
    }

    private func updateColorPreview() {
        colorPreview.color = NSColor.fromHex(colorField.text) ?? RedesignTheme.accent
    }

    private func updateMatchingVisibility() {
        guard kind != .customFields else { return }
        matchTextRow.setIsHidden(!MatchingAlgorithmOption.usesMatchText(matchingButton.selectedID ?? 6))
        fitHeight()
    }

    private func updateCustomFieldExtraVisibility() {
        guard kind == .customFields else { return }
        let type = selectedCustomFieldDataType()
        selectOptionsSection.setIsHidden(type != .select)
        currencySection.setIsHidden(type != .monetary)
        fitHeight()
    }

    private func selectedCustomFieldDataType() -> CustomFieldDataType {
        dataTypeButton.selectedID.map { CustomFieldDataType.allCases[$0] } ?? .string
    }

    // MARK: - Saving

    override func cancel() {
        if !isSaving { closeDialog() }
    }

    override func confirm() {
        guard !isSaving else { return }

        let trimmedName = nameField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            showError("Bitte gib einen Namen ein.")
            nameField.focus()
            return
        }

        var payload = TaxonomyPayload(name: trimmedName)

        switch kind {
        case .tags:
            let rawColor = colorField.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawColor.isEmpty {
                guard NSColor.fromHex(rawColor) != nil else {
                    showError("Bitte gib eine gültige Hex-Farbe ein (z. B. #0671e3).")
                    colorField.focus()
                    return
                }
                payload.color = rawColor.hasPrefix("#") ? rawColor : "#\(rawColor)"
            }
            payload.isInboxTag = inboxCheckbox.isOn
            applyMatchingFields(to: &payload)

        case .correspondents, .documentTypes:
            applyMatchingFields(to: &payload)

        case .storagePaths:
            let trimmedPath = pathField.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty else {
                showError("Bitte gib eine Pfad-Vorlage ein (z. B. {correspondent}/{created_year}/{title}).")
                pathField.focus()
                return
            }
            payload.path = trimmedPath
            applyMatchingFields(to: &payload)

        case .customFields:
            let dataType: CustomFieldDataType
            if case .customField(let existingCF)? = existing {
                dataType = existingCF.dataType
            } else {
                dataType = selectedCustomFieldDataType()
            }
            payload.dataType = dataType

            if dataType == .select {
                let rawParts = selectOptionsField.text
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !rawParts.isEmpty else {
                    showError("Bitte gib mindestens eine Auswahloption ein (kommasepariert).")
                    selectOptionsField.focus()
                    return
                }
                let existingOptions: [CustomFieldSelectOption]
                if case .customField(let cf)? = existing {
                    existingOptions = cf.extraData?.selectOptions ?? []
                } else {
                    existingOptions = []
                }

                var usedIDs = Set<String>()
                var options: [CustomFieldSelectOption] = []
                for label in rawParts {
                    if let matched = existingOptions.first(where: { $0.label.caseInsensitiveCompare(label) == .orderedSame }),
                       !usedIDs.contains(matched.id) {
                        usedIDs.insert(matched.id)
                        options.append(CustomFieldSelectOption(id: matched.id, label: label))
                    } else {
                        let baseID = slugifyOptionID(label)
                        var candidate = baseID.isEmpty ? String(UUID().uuidString.prefix(8)).lowercased() : baseID
                        var suffix = 2
                        while usedIDs.contains(candidate) {
                            candidate = "\(baseID)-\(suffix)"
                            suffix += 1
                        }
                        usedIDs.insert(candidate)
                        options.append(CustomFieldSelectOption(id: candidate, label: label))
                    }
                }
                payload.extraData = CustomFieldExtraData(selectOptions: options, defaultCurrency: nil)
            } else if dataType == .monetary {
                let curr = currencyField.text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if !curr.isEmpty && (curr.count != 3 || !curr.allSatisfy { $0.isASCII && $0.isLetter }) {
                    showError("Die Währung muss ein 3-stelliger Code sein (z. B. EUR, USD, CHF).")
                    currencyField.focus()
                    return
                }
                payload.extraData = CustomFieldExtraData(selectOptions: nil, defaultCurrency: curr.isEmpty ? nil : curr)
            }
        }

        showError(nil)
        setBusy(true)

        let completion: (Result<Void, PaperlessAPIError>) -> Void = { [weak self] result in
            guard let self = self else { return }
            self.setBusy(false)
            switch result {
            case .success:
                let actionWord = self.existing == nil ? "erstellt" : "aktualisiert"
                self.state.showToast("\(self.kind.singularTitle) „\(trimmedName)“ \(actionWord).")
                self.closeDialog()
                self.onSaved()
            case .failure(let err):
                self.showError(err.userMessage)
                self.state.showToast(err.userMessage, isError: true)
            }
        }

        if let target = existing {
            state.updateTaxonomy(kind: kind, id: target.itemID, payload: payload, completion: completion)
        } else {
            state.createTaxonomy(kind: kind, payload: payload, completion: completion)
        }
    }

    private func applyMatchingFields(to payload: inout TaxonomyPayload) {
        let alg = matchingButton.selectedID ?? 6
        payload.matchingAlgorithm = alg
        payload.match = MatchingAlgorithmOption.usesMatchText(alg)
            ? matchTextField.text.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        payload.isInsensitive = insensitiveCheckbox.isOn
    }

    private func slugifyOptionID(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let allowed = CharacterSet.alphanumerics
        var result = ""
        var prevDash = false
        for scalar in lowered.unicodeScalars {
            if allowed.contains(scalar) {
                result.append(Character(scalar))
                prevDash = false
            } else if !prevDash && !result.isEmpty {
                result.append("-")
                prevDash = true
            }
        }
        while result.hasSuffix("-") {
            result.removeLast()
        }
        return result
    }

    private func setBusy(_ busy: Bool) {
        isSaving = busy
        nameField.isEnabled = !busy
        colorField.isEnabled = !busy
        inboxCheckbox.isEnabled = !busy
        pathField.isEnabled = !busy
        matchingButton.isEnabled = !busy
        matchTextField.isEnabled = !busy
        insensitiveCheckbox.isEnabled = !busy
        if existing == nil {
            dataTypeButton.isEnabled = !busy
        }
        selectOptionsField.isEnabled = !busy
        currencyField.isEnabled = !busy
        dialog.cancelButton.isEnabled = !busy
        dialog.confirmButton.isEnabled = !busy
    }
}

/// Shows the picked colour.
private final class ColorSwatchView: NSView {
    var color: NSColor = RedesignTheme.accent {
        didSet { applyColors() }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: effectiveAppearance)
    }
}

// MARK: - Supporting Views

private final class ManagementAppearanceView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class ManagementFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ManagementSectionPill: RingButton {
    private let labelText: String
    var isActivePill = false {
        didSet {
            guard isActivePill != oldValue else { return }
            applyColors()
            invalidateIntrinsicContentSize()
        }
    }
    private let onTap: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, onTap: @escaping () -> Void) {
        self.labelText = title
        self.onTap = onTap
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.borderWidth = 1
        self.title = title
        target = self
        action = #selector(clicked)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 22, height: 30)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isActivePill {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPillActive, for: appearance)
            layer?.borderColor = NSColor.clear.cgColor
            attributedTitle = NSAttributedString(
                string: labelText,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: RedesignTheme.textPillActive
                ]
            )
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            attributedTitle = NSAttributedString(
                string: labelText,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: RedesignTheme.textPrimary
                ]
            )
        }
    }

    @objc private func clicked() {
        onTap()
    }
}

private final class ColorPresetButton: RingButton {
    private let hexValue: String
    private let swatchColor: NSColor
    private let onSelect: (String) -> Void

    init(hex: String, onSelect: @escaping (String) -> Void) {
        self.hexValue = hex
        self.swatchColor = NSColor.fromHex(hex) ?? RedesignTheme.accent
        self.onSelect = onSelect
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        title = ""
        toolTip = hex
        layer?.cornerRadius = 11
        layer?.borderWidth = 1
        target = self
        action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(swatchColor, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)
    }

    @objc private func clicked() {
        onSelect(hexValue)
    }
}

private struct ManagementBadgeSpec {
    enum Tone {
        case neutral
        case subtle
        case accent
        case success
        case warning
    }

    let text: String
    let tone: Tone
}

private final class ManagementBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let tone: ManagementBadgeSpec.Tone

    init(spec: ManagementBadgeSpec) {
        self.tone = spec.tone
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9.5
        layer?.borderWidth = 1

        label.stringValue = spec.text
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        switch tone {
        case .neutral:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            label.textColor = RedesignTheme.textSecondary
        case .subtle:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
            layer?.borderColor = NSColor.clear.cgColor
            label.textColor = RedesignTheme.textTertiary
        case .accent:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.24), for: appearance)
            label.textColor = RedesignTheme.accentText
        case .success:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.successSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.successBorder, for: appearance)
            label.textColor = RedesignTheme.success
        case .warning:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warningSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.warningBorder, for: appearance)
            label.textColor = RedesignTheme.warning
        }
    }
}

private final class ManagementRowCellView: NSTableCellView {
    enum LeadingVisual {
        case icon(VectorIcons.Name)
        case dot(NSColor)
    }

    private let cardView = GroupRowView()
    var position: RowGroupPosition {
        get { cardView.position }
        set { cardView.position = newValue }
    }
    private let leadingBadge = NSView()
    private let iconView = NSImageView()
    private let dotView = NSView()

    private let textStack = NSStackView()
    private let titleRow = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let titleLinkButton = NSButton()
    private let subtitleLabel = NSTextField(labelWithString: "")

    private let badgesStack = NSStackView()
    private let actionsStack = NSStackView()
    private let primaryActionButton = PillIconButton(icon: .eye, title: "Öffnen")
    private let editButton = PillIconButton(icon: .edit, title: nil)
    private let deleteButton = PillIconButton(icon: .trash, title: nil)

    private var dotColor: NSColor?
    private lazy var hover = HoverTracker(self) { [weak self] in self?.cardView.isHovered = $0 }

    private var titleActionHandler: (() -> Void)?
    private var primaryActionHandler: (() -> Void)?
    private var editHandler: (() -> Void)?
    private var deleteHandler: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        leadingBadge.wantsLayer = true
        leadingBadge.layer?.cornerRadius = 9
        leadingBadge.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(leadingBadge)

        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = RedesignTheme.textSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        leadingBadge.addSubview(iconView)

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 5.5
        dotView.translatesAutoresizingMaskIntoConstraints = false
        leadingBadge.addSubview(dotView)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.detachesHiddenViews = true
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(textStack)

        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6
        titleRow.detachesHiddenViews = true

        titleLabel.font = RedesignTheme.fontRowTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleRow.addArrangedSubview(titleLabel)

        titleLinkButton.isBordered = false
        titleLinkButton.alignment = .left
        titleLinkButton.lineBreakMode = .byTruncatingTail
        titleLinkButton.target = self
        titleLinkButton.action = #selector(titleLinkClicked)
        titleLinkButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLinkButton.isHidden = true
        titleRow.addArrangedSubview(titleLinkButton)

        textStack.addArrangedSubview(titleRow)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(subtitleLabel)

        badgesStack.orientation = .horizontal
        badgesStack.alignment = .centerY
        badgesStack.spacing = 6
        badgesStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgesStack.setContentHuggingPriority(.required, for: .horizontal)
        badgesStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(badgesStack)

        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 6
        actionsStack.detachesHiddenViews = true
        actionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionsStack.setContentHuggingPriority(.required, for: .horizontal)
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(actionsStack)

        primaryActionButton.target = self
        primaryActionButton.action = #selector(primaryActionClicked)
        actionsStack.addArrangedSubview(primaryActionButton)

        editButton.toolTip = "Bearbeiten"
        editButton.target = self
        editButton.action = #selector(editClicked)
        actionsStack.addArrangedSubview(editButton)

        deleteButton.toolTip = "Löschen"
        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)
        actionsStack.addArrangedSubview(deleteButton)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),

            leadingBadge.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            leadingBadge.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            leadingBadge.widthAnchor.constraint(equalToConstant: 32),
            leadingBadge.heightAnchor.constraint(equalToConstant: 32),

            iconView.centerXAnchor.constraint(equalTo: leadingBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: leadingBadge.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            dotView.centerXAnchor.constraint(equalTo: leadingBadge.centerXAnchor),
            dotView.centerYAnchor.constraint(equalTo: leadingBadge.centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 11),
            dotView.heightAnchor.constraint(equalToConstant: 11),

            textStack.leadingAnchor.constraint(equalTo: leadingBadge.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: badgesStack.leadingAnchor, constant: -12),

            badgesStack.trailingAnchor.constraint(equalTo: actionsStack.leadingAnchor, constant: -12),
            badgesStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),

            actionsStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            actionsStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor)
        ])
        _ = hover
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A row that is used again starts without the mouse over it.
    override func prepareForReuse() {
        super.prepareForReuse()
        cardView.isHovered = false
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    func configure(
        leading: LeadingVisual,
        title: String,
        titleAction: (() -> Void)?,
        subtitle: String?,
        subtitleMonospace: Bool,
        badges: [ManagementBadgeSpec],
        primaryAction: (icon: VectorIcons.Name, title: String, handler: () -> Void)?,
        onEdit: (() -> Void)?,
        onDelete: (() -> Void)?
    ) {
        switch leading {
        case .icon(let name):
            iconView.image = VectorIcons.icon(name, size: 15, template: true)
            iconView.isHidden = false
            dotView.isHidden = true
            dotColor = nil
        case .dot(let color):
            iconView.isHidden = true
            dotView.isHidden = false
            dotColor = color
        }

        titleActionHandler = titleAction
        if titleAction != nil {
            titleLabel.isHidden = true
            titleLinkButton.isHidden = false
            titleLinkButton.attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: RedesignTheme.fontRowTitle,
                    .foregroundColor: RedesignTheme.accentText,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ]
            )
            titleLinkButton.toolTip = "Dokument öffnen"
        } else {
            titleLabel.isHidden = false
            titleLinkButton.isHidden = true
            titleLabel.stringValue = title
        }

        if let sub = subtitle, !sub.isEmpty {
            subtitleLabel.stringValue = sub
            subtitleLabel.font = subtitleMonospace
                ? NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
                : RedesignTheme.fontMeta
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.stringValue = ""
            subtitleLabel.isHidden = true
        }

        for sub in badgesStack.arrangedSubviews {
            badgesStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for spec in badges {
            badgesStack.addArrangedSubview(ManagementBadgeView(spec: spec))
        }

        primaryActionHandler = primaryAction?.handler
        if let primary = primaryAction {
            primaryActionButton.isHidden = false
            primaryActionButton.image = VectorIcons.icon(primary.icon, size: 13, template: true)
            primaryActionButton.title = " \(primary.title) "
            primaryActionButton.imagePosition = .imageLeading
            primaryActionButton.toolTip = primary.title
            primaryActionButton.invalidateIntrinsicContentSize()
        } else {
            primaryActionButton.isHidden = true
        }

        editHandler = onEdit
        editButton.isHidden = (onEdit == nil)

        deleteHandler = onDelete
        deleteButton.isHidden = (onDelete == nil)

        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        leadingBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        if let color = dotColor {
            dotView.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: appearance)
        }
    }

    @objc private func titleLinkClicked() { titleActionHandler?() }
    @objc private func primaryActionClicked() { primaryActionHandler?() }
    @objc private func editClicked() { editHandler?() }
    @objc private func deleteClicked() { deleteHandler?() }
}
