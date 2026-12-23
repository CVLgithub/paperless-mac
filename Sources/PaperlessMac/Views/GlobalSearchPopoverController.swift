import AppKit
import PaperlessCore

/// Live global search popover displayed beneath the TopBar search field.
/// Shows debounced autocomplete chips and a grouped result list across documents,
/// saved views, tags, correspondents, document types, storage paths, and custom fields.
final class GlobalSearchPopoverController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let sectionCellID = NSUserInterfaceItemIdentifier("GlobalSearchSectionCell")
    private static let itemCellID = NSUserInterfaceItemIdentifier("GlobalSearchItemCell")

    private enum ResultRow {
        case section(title: String, count: Int)
        case document(PaperlessDocument)
        case savedView(SavedView)
        case tag(Tag)
        case correspondent(Correspondent)
        case documentType(DocumentType)
        case storagePath(StoragePath)
        case customField(CustomField)

        var isSelectable: Bool {
            if case .section = self { return false }
            return true
        }
    }

    private let state: AppState
    private let onSelectDocument: (PaperlessDocument) -> Void
    private let onSelectDestination: (SidebarDestination) -> Void
    private let onApplyQuery: (String) -> Void

    private let rootView = GlobalSearchAppearanceView()
    private let suggestionsSection = NSView()
    private let suggestionsTitleLabel = NSTextField(labelWithString: "Vorschläge")
    private let suggestionsScroll = OverlayScrollView()
    private let suggestionsStack = NSStackView()
    private let suggestionsHairline = NSView()

    private let tableScroll = OverlayScrollView()
    private let tableView = GlobalSearchTableView()

    private let statusContainer = NSView()
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    private let footerHairline = NSView()
    private let footerView = NSView()
    private let applyAllButton = PillTextButton(title: "Alle Ergebnisse in Dokumentliste filtern", primary: true)

    private var currentQuery: String = ""
    private var debounceWorkItem: DispatchWorkItem?
    private var requestSequence: Int = 0
    private var runningRequests: [URLSessionTask] = []
    private var isLoadingResults: Bool = false
    private var errorMessage: String?

    private var autocompleteTerms: [String] = []
    private var shownTerms: [String]?
    private var searchResult: GlobalSearchResult = GlobalSearchResult()
    private var rows: [ResultRow] = []

    init(
        state: AppState,
        onSelectDocument: @escaping (PaperlessDocument) -> Void,
        onSelectDestination: @escaping (SidebarDestination) -> Void,
        onApplyQuery: @escaping (String) -> Void
    ) {
        self.state = state
        self.onSelectDocument = onSelectDocument
        self.onSelectDestination = onSelectDestination
        self.onApplyQuery = onApplyQuery
        super.init(nibName: nil, bundle: nil)
        self.preferredContentSize = NSSize(width: 400, height: 420)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        debounceWorkItem?.cancel()
        runningRequests.forEach { $0.cancel() }
    }

    /// Stops what the previous query still waits for; its answers are of no use any more.
    func cancelSearch() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        requestSequence += 1
        runningRequests.forEach { $0.cancel() }
        runningRequests = []
        isLoadingResults = false
        currentQuery = ""
        if isViewLoaded { tableView.deselectAll(nil) }
    }

    // MARK: - Keyboard

    /// For the arrow keys of the search field, which keeps the focus.
    func moveSelection(by step: Int) {
        let selected = tableView.selectedRow
        var row = selected < 0 && step < 0 ? rows.count - 1 : selected + step
        while rows.indices.contains(row), !rows[row].isSelectable { row += step }
        guard rows.indices.contains(row) else {
            // Above the first result Return searches the documents again.
            if step < 0 { tableView.deselectAll(nil) }
            return
        }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    /// `false` if no result is marked.
    func openSelection() -> Bool {
        guard rows.indices.contains(tableView.selectedRow) else { return false }
        activateSelectedRow()
        return true
    }

    override func loadView() {
        rootView.wantsLayer = true
        rootView.frame = NSRect(origin: .zero, size: preferredContentSize)
        rootView.onAppearanceChanged = { [weak self] in
            self?.applyColors()
        }
        self.view = rootView

        setupLayout()
        applyColors()
        updateUIState()
    }

    /// Updates the search query with a ~220ms debounce, querying autocomplete and global search in parallel.
    func updateQuery(_ rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty || trimmed != currentQuery else { return }
        cancelSearch()
        currentQuery = trimmed

        guard !trimmed.isEmpty else {
            errorMessage = nil
            autocompleteTerms = []
            searchResult = GlobalSearchResult()
            rows = []
            if isViewLoaded {
                rebuildSuggestionChips()
                tableView.reloadData()
                updateUIState()
            }
            return
        }

        let seq = requestSequence
        isLoadingResults = canSearch(trimmed)
        errorMessage = nil
        if !isLoadingResults {
            // Results of a longer text would no longer match.
            searchResult = GlobalSearchResult()
            rows = []
            if isViewLoaded { tableView.reloadData() }
        }
        if isViewLoaded {
            updateUIState()
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.requestSequence == seq else { return }
            self.executeSearch(query: trimmed, sequence: seq)
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    // MARK: - Search Execution

    /// Suggestions come from two characters on, the server searches from three on.
    private func canSearch(_ query: String) -> Bool {
        state.isDemoMode || PaperlessAPIClient.canSearchEverything(for: query)
    }

    private func executeSearch(query: String, sequence: Int) {
        let suggestions = state.searchAutocomplete(term: query, limit: 8) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.requestSequence == sequence else { return }
                switch result {
                case .success(let terms):
                    var seen = Set<String>()
                    var unique: [String] = []
                    for term in terms {
                        let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { continue }
                        let key = cleaned.lowercased()
                        if seen.insert(key).inserted {
                            unique.append(cleaned)
                        }
                    }
                    self.autocompleteTerms = unique
                case .failure(.cancelled):
                    return
                case .failure:
                    self.autocompleteTerms = []
                }
                if self.isViewLoaded {
                    self.rebuildSuggestionChips()
                    self.updateUIState()
                }
            }
        }

        guard canSearch(query) else {
            runningRequests = [suggestions].compactMap { $0 }
            return
        }
        let results = state.globalSearch(query: query) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.requestSequence == sequence else { return }
                self.isLoadingResults = false
                // The marked row belongs to the results that go away now.
                if self.isViewLoaded { self.tableView.deselectAll(nil) }
                switch result {
                case .success(let searchRes):
                    self.searchResult = searchRes
                    self.errorMessage = nil
                    self.rebuildRows()
                case .failure(let err):
                    if err == .cancelled { return }
                    self.searchResult = GlobalSearchResult()
                    self.rows = []
                    self.errorMessage = err.userMessage
                }
                if self.isViewLoaded {
                    self.tableView.reloadData()
                    self.updateUIState()
                }
            }
        }
        runningRequests = [suggestions, results].compactMap { $0 }
    }

    private func rebuildRows() {
        var flat: [ResultRow] = []

        if !searchResult.documents.isEmpty {
            flat.append(.section(title: "Dokumente", count: searchResult.documents.count))
            for doc in searchResult.documents {
                flat.append(.document(doc))
            }
        }
        if !searchResult.savedViews.isEmpty {
            flat.append(.section(title: "Gespeicherte Ansichten", count: searchResult.savedViews.count))
            for sv in searchResult.savedViews {
                flat.append(.savedView(sv))
            }
        }
        if !searchResult.tags.isEmpty {
            flat.append(.section(title: "Tags", count: searchResult.tags.count))
            for tag in searchResult.tags {
                flat.append(.tag(tag))
            }
        }
        if !searchResult.correspondents.isEmpty {
            flat.append(.section(title: "Korrespondenten", count: searchResult.correspondents.count))
            for corr in searchResult.correspondents {
                flat.append(.correspondent(corr))
            }
        }
        if !searchResult.documentTypes.isEmpty {
            flat.append(.section(title: "Dokumenttypen", count: searchResult.documentTypes.count))
            for dt in searchResult.documentTypes {
                flat.append(.documentType(dt))
            }
        }
        if !searchResult.storagePaths.isEmpty {
            flat.append(.section(title: "Speicherpfade", count: searchResult.storagePaths.count))
            for sp in searchResult.storagePaths {
                flat.append(.storagePath(sp))
            }
        }
        if !searchResult.customFields.isEmpty {
            flat.append(.section(title: "Benutzerdefinierte Felder", count: searchResult.customFields.count))
            for cf in searchResult.customFields {
                flat.append(.customField(cf))
            }
        }

        rows = flat
    }

    // MARK: - Layout

    private func setupLayout() {
        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 0
        mainStack.detachesHiddenViews = true
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: rootView.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            mainStack.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])

        // Suggestions header section
        suggestionsSection.wantsLayer = true
        suggestionsSection.translatesAutoresizingMaskIntoConstraints = false
        suggestionsSection.isHidden = true

        suggestionsTitleLabel.font = RedesignTheme.fontMicro
        suggestionsTitleLabel.textColor = RedesignTheme.secondaryOnGlass
        suggestionsTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        suggestionsSection.addSubview(suggestionsTitleLabel)

        suggestionsStack.orientation = .horizontal
        suggestionsStack.alignment = .centerY
        suggestionsStack.spacing = 6
        suggestionsStack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        suggestionsStack.translatesAutoresizingMaskIntoConstraints = false

        let chipDoc = GlobalSearchFlippedView()
        chipDoc.translatesAutoresizingMaskIntoConstraints = false
        chipDoc.addSubview(suggestionsStack)
        NSLayoutConstraint.activate([
            suggestionsStack.leadingAnchor.constraint(equalTo: chipDoc.leadingAnchor),
            suggestionsStack.trailingAnchor.constraint(equalTo: chipDoc.trailingAnchor),
            suggestionsStack.topAnchor.constraint(equalTo: chipDoc.topAnchor),
            suggestionsStack.bottomAnchor.constraint(equalTo: chipDoc.bottomAnchor),
            suggestionsStack.heightAnchor.constraint(equalToConstant: 26)
        ])

        suggestionsScroll.documentView = chipDoc
        suggestionsScroll.drawsBackground = false
        suggestionsScroll.hasHorizontalScroller = false
        suggestionsScroll.hasVerticalScroller = false
        suggestionsScroll.borderType = .noBorder
        suggestionsScroll.translatesAutoresizingMaskIntoConstraints = false
        suggestionsSection.addSubview(suggestionsScroll)

        NSLayoutConstraint.activate([
            chipDoc.leadingAnchor.constraint(equalTo: suggestionsScroll.contentView.leadingAnchor),
            chipDoc.topAnchor.constraint(equalTo: suggestionsScroll.contentView.topAnchor),
            chipDoc.heightAnchor.constraint(equalToConstant: 26)
        ])

        suggestionsHairline.wantsLayer = true
        suggestionsHairline.translatesAutoresizingMaskIntoConstraints = false
        suggestionsSection.addSubview(suggestionsHairline)

        NSLayoutConstraint.activate([
            suggestionsTitleLabel.topAnchor.constraint(equalTo: suggestionsSection.topAnchor, constant: 10),
            suggestionsTitleLabel.leadingAnchor.constraint(equalTo: suggestionsSection.leadingAnchor, constant: 12),
            suggestionsTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: suggestionsSection.trailingAnchor, constant: -12),

            suggestionsScroll.topAnchor.constraint(equalTo: suggestionsTitleLabel.bottomAnchor, constant: 6),
            suggestionsScroll.leadingAnchor.constraint(equalTo: suggestionsSection.leadingAnchor, constant: 12),
            suggestionsScroll.trailingAnchor.constraint(equalTo: suggestionsSection.trailingAnchor, constant: -12),
            suggestionsScroll.heightAnchor.constraint(equalToConstant: 28),

            suggestionsHairline.topAnchor.constraint(equalTo: suggestionsScroll.bottomAnchor, constant: 8),
            suggestionsHairline.leadingAnchor.constraint(equalTo: suggestionsSection.leadingAnchor),
            suggestionsHairline.trailingAnchor.constraint(equalTo: suggestionsSection.trailingAnchor),
            suggestionsHairline.bottomAnchor.constraint(equalTo: suggestionsSection.bottomAnchor),
            suggestionsHairline.heightAnchor.constraint(equalToConstant: 1)
        ])

        mainStack.addArrangedSubview(suggestionsSection)
        suggestionsSection.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // Table + empty/loading overlay container
        let listContainer = NSView()
        listContainer.translatesAutoresizingMaskIntoConstraints = false
        listContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        listContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GlobalSearchCol"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableRowClicked)
        tableView.onConfirmSelection = { [weak self] in
            self?.activateSelectedRow()
        }

        tableScroll.documentView = tableView
        tableScroll.drawsBackground = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        listContainer.addSubview(tableScroll)

        // Status / Empty overlay
        statusContainer.translatesAutoresizingMaskIntoConstraints = false
        listContainer.addSubview(statusContainer)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.addSubview(spinner)

        statusLabel.font = RedesignTheme.fontMeta
        statusLabel.textColor = RedesignTheme.secondaryOnGlass
        statusLabel.alignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: listContainer.topAnchor, constant: 4),
            tableScroll.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor, constant: 6),
            tableScroll.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: -6),
            tableScroll.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor, constant: -4),

            statusContainer.centerXAnchor.constraint(equalTo: listContainer.centerXAnchor),
            statusContainer.centerYAnchor.constraint(equalTo: listContainer.centerYAnchor),
            statusContainer.leadingAnchor.constraint(greaterThanOrEqualTo: listContainer.leadingAnchor, constant: 24),
            statusContainer.trailingAnchor.constraint(lessThanOrEqualTo: listContainer.trailingAnchor, constant: -24),

            spinner.topAnchor.constraint(equalTo: statusContainer.topAnchor),
            spinner.centerXAnchor.constraint(equalTo: statusContainer.centerXAnchor),

            statusLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: statusContainer.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: statusContainer.trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: statusContainer.bottomAnchor)
        ])

        mainStack.addArrangedSubview(listContainer)
        listContainer.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // Footer bar
        footerHairline.wantsLayer = true
        footerHairline.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(footerHairline)
        footerHairline.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
        footerHairline.heightAnchor.constraint(equalToConstant: 1).isActive = true

        footerView.wantsLayer = true
        footerView.translatesAutoresizingMaskIntoConstraints = false

        applyAllButton.target = self
        applyAllButton.action = #selector(applyAllClicked)
        applyAllButton.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(applyAllButton)

        NSLayoutConstraint.activate([
            footerView.heightAnchor.constraint(equalToConstant: 48),
            applyAllButton.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 12),
            applyAllButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -12),
            applyAllButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            applyAllButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        mainStack.addArrangedSubview(footerView)
        footerView.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
    }

    private func rebuildSuggestionChips() {
        guard autocompleteTerms != shownTerms else { return }
        shownTerms = autocompleteTerms
        for sub in suggestionsStack.arrangedSubviews {
            suggestionsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        suggestionsSection.isHidden = autocompleteTerms.isEmpty
        guard !autocompleteTerms.isEmpty else { return }

        for term in autocompleteTerms {
            let chip = SuggestionChipButton(term: term) { [weak self] selectedTerm in
                self?.onApplyQuery(selectedTerm)
            }
            suggestionsStack.addArrangedSubview(chip)
        }
    }

    private func updateUIState() {
        let hasQuery = !currentQuery.isEmpty
        applyAllButton.isEnabled = hasQuery
        applyAllButton.alphaValue = hasQuery ? 1.0 : 0.45

        if !hasQuery {
            spinner.stopAnimation(nil)
            statusContainer.isHidden = false
            tableScroll.isHidden = true
            statusLabel.textColor = RedesignTheme.secondaryOnGlass
            statusLabel.stringValue = "Suchbegriff eingeben, um Dokumente, Tags, Korrespondenten und Ansichten zu finden."
            return
        }

        if let err = errorMessage, !err.isEmpty {
            spinner.stopAnimation(nil)
            statusContainer.isHidden = false
            tableScroll.isHidden = true
            statusLabel.textColor = RedesignTheme.dangerOnGlass
            statusLabel.stringValue = err
            return
        }

        if isLoadingResults && rows.isEmpty {
            spinner.startAnimation(nil)
            statusContainer.isHidden = false
            tableScroll.isHidden = true
            statusLabel.textColor = RedesignTheme.secondaryOnGlass
            statusLabel.stringValue = "Suche nach „\(currentQuery)“ …"
            return
        }

        spinner.stopAnimation(nil)
        if rows.isEmpty {
            statusContainer.isHidden = false
            tableScroll.isHidden = true
            statusLabel.textColor = RedesignTheme.secondaryOnGlass
            statusLabel.stringValue = canSearch(currentQuery)
                ? "Keine direkten Treffer für „\(currentQuery)“."
                : "Gib mindestens drei Zeichen ein, um Dokumente, Tags, Korrespondenten und Ansichten zu finden."
        } else {
            statusContainer.isHidden = true
            tableScroll.isHidden = false
        }
    }

    private func applyColors() {
        let appearance = rootView.effectiveAppearance
        rootView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        suggestionsHairline.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        footerHairline.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        footerView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceHover, for: appearance)
    }

    // MARK: - Actions

    @objc private func applyAllClicked() {
        guard !currentQuery.isEmpty else { return }
        onApplyQuery(currentQuery)
    }

    @objc private func tableRowClicked() {
        let clicked = tableView.clickedRow
        activateRow(at: clicked)
    }

    private func activateSelectedRow() {
        activateRow(at: tableView.selectedRow)
    }

    private func activateRow(at index: Int) {
        guard index >= 0, index < rows.count else { return }
        switch rows[index] {
        case .section:
            break
        case .document(let doc):
            onSelectDocument(doc)
        case .savedView(let sv):
            onSelectDestination(.savedView(sv.id))
        case .tag(let tag):
            onSelectDestination(.tag(tag.id))
        case .correspondent(let corr):
            onSelectDestination(.correspondent(corr.id))
        case .documentType(let dt):
            onSelectDestination(.documentType(dt.id))
        case .storagePath:
            onSelectDestination(.manage(.storagePaths))
        case .customField:
            onSelectDestination(.manage(.customFields))
        }
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .section:
            return 26
        case .document, .savedView, .storagePath, .customField:
            return 44
        case .tag, .correspondent, .documentType:
            return 36
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows[row].isSelectable
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let selected = tableView.selectedRow
        for idx in 0..<rows.count {
            if let cell = tableView.view(atColumn: 0, row: idx, makeIfNecessary: false) as? GlobalSearchRowCell {
                cell.setRowSelected(idx == selected)
            }
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .section(let title, let count):
            let cell = (tableView.makeView(withIdentifier: Self.sectionCellID, owner: self) as? GlobalSearchSectionCell)
                ?? GlobalSearchSectionCell()
            cell.identifier = Self.sectionCellID
            cell.configure(title: title, count: count)
            return cell

        case .document(let doc):
            let cell = reusableItemCell(in: tableView)
            let dateStr = DateFormatting.formatMediumGermanDate(doc.effectiveCreatedDateString)
            let corrStr = state.correspondentName(for: doc.correspondent)
            let subtitle: String
            if let corr = corrStr, !corr.isEmpty {
                subtitle = "\(dateStr) · \(corr)"
            } else {
                subtitle = dateStr
            }
            cell.configure(
                title: doc.displayTitle,
                subtitle: subtitle,
                leading: .icon(.document),
                trailingBadge: doc.pageCount.map { "\($0) S." },
                isSelected: row == tableView.selectedRow
            )
            return cell

        case .savedView(let sv):
            let cell = reusableItemCell(in: tableView)
            let ruleCount = sv.filterRules.count
            let ruleText = ruleCount == 1 ? "1 Filterregel" : "\(ruleCount) Filterregeln"
            cell.configure(
                title: sv.name,
                subtitle: ruleText,
                leading: .icon(.bookmark),
                trailingBadge: state.isShownInSidebar(sv) ? "Favorit" : nil,
                isSelected: row == tableView.selectedRow
            )
            return cell

        case .tag(let tag):
            let cell = reusableItemCell(in: tableView)
            let color = NSColor.fromHex(tag.color) ?? RedesignTheme.accent
            let badge = tag.documentCount.map { "\($0)" }
            cell.configure(
                title: tag.name,
                subtitle: nil,
                leading: .dot(color),
                trailingBadge: badge,
                isSelected: row == tableView.selectedRow
            )
            return cell

        case .correspondent(let corr):
            let cell = reusableItemCell(in: tableView)
            let color = RedesignTheme.correspondentColor(for: corr.id)
            let badge = corr.documentCount.map { "\($0)" }
            cell.configure(
                title: corr.name,
                subtitle: nil,
                leading: .dot(color),
                trailingBadge: badge,
                isSelected: row == tableView.selectedRow
            )
            return cell

        case .documentType(let dt):
            let cell = reusableItemCell(in: tableView)
            let badge = dt.documentCount.map { "\($0)" }
            cell.configure(
                title: dt.name,
                subtitle: nil,
                leading: .icon(.files),
                trailingBadge: badge,
                isSelected: row == tableView.selectedRow
            )
            return cell

        case .storagePath(let sp):
            let cell = reusableItemCell(in: tableView)
            let badge = sp.documentCount.map { "\($0)" }
            cell.configure(
                title: sp.name,
                subtitle: sp.path,
                leading: .icon(.folder),
                trailingBadge: badge,
                isSelected: row == tableView.selectedRow
            )
            return cell

        case .customField(let cf):
            let cell = reusableItemCell(in: tableView)
            let badge = cf.documentCount.map { "\($0)" }
            cell.configure(
                title: cf.name,
                subtitle: cf.dataType.displayName,
                leading: .icon(.sliders),
                trailingBadge: badge,
                isSelected: row == tableView.selectedRow
            )
            return cell
        }
    }

    private func reusableItemCell(in tableView: NSTableView) -> GlobalSearchRowCell {
        let cell = (tableView.makeView(withIdentifier: Self.itemCellID, owner: self) as? GlobalSearchRowCell)
            ?? GlobalSearchRowCell()
        cell.identifier = Self.itemCellID
        return cell
    }
}

// MARK: - Supporting Views

private final class GlobalSearchAppearanceView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class GlobalSearchFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class GlobalSearchTableView: NSTableView {
    var onConfirmSelection: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onConfirmSelection?()
            return
        }
        super.keyDown(with: event)
    }
}

private final class SuggestionChipButton: RingButton {
    private let term: String
    private let onSelect: (String) -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(term: String, onSelect: @escaping (String) -> Void) {
        self.term = term
        self.onSelect = onSelect
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        title = term
        font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        target = self
        action = #selector(clicked)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 18, height: 24)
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
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isHovered ? RedesignTheme.lensHover : RedesignTheme.lens,
            for: appearance
        )
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.24), for: appearance)
        attributedTitle = NSAttributedString(
            string: term,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: RedesignTheme.accentOnGlass
            ]
        )
    }

    @objc private func clicked() {
        onSelect(term)
    }
}

private final class GlobalSearchSectionCell: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = RedesignTheme.fontSidebarSection
        titleLabel.textColor = RedesignTheme.secondaryOnGlass
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = RedesignTheme.secondaryOnGlass
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, count: Int) {
        titleLabel.stringValue = title.uppercased()
        countLabel.stringValue = String(count)
    }
}

private final class GlobalSearchRowCell: NSTableCellView {
    enum LeadingVisual {
        case icon(VectorIcons.Name)
        case dot(NSColor)
    }

    private let bgView = NSView()
    private let iconView = NSImageView()
    private let dotView = NSView()
    private let textStack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeView = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")

    private var isHovered = false
    private var isRowSelected = false
    private var dotColor: NSColor?
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        bgView.wantsLayer = true
        bgView.layer?.cornerRadius = RedesignTheme.radiusSM
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = RedesignTheme.secondaryOnGlass
        iconView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(iconView)

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 4.5
        dotView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(dotView)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.detachesHiddenViews = true
        textStack.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(textStack)

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(titleLabel)

        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = RedesignTheme.secondaryOnGlass
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.addArrangedSubview(subtitleLabel)

        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 9
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(badgeView)

        badgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        badgeLabel.textColor = RedesignTheme.secondaryOnGlass
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            bgView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),

            iconView.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            dotView.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
            dotView.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 9),
            dotView.heightAnchor.constraint(equalToConstant: 9),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            textStack.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: badgeView.leadingAnchor, constant: -8),

            badgeView.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -10),
            badgeView.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            badgeView.heightAnchor.constraint(equalToConstant: 18),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -7),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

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

    func setRowSelected(_ selected: Bool) {
        isRowSelected = selected
        applyColors()
    }

    func configure(
        title: String,
        subtitle: String?,
        leading: LeadingVisual,
        trailingBadge: String?,
        isSelected: Bool
    ) {
        titleLabel.stringValue = title
        if let sub = subtitle, !sub.isEmpty {
            subtitleLabel.stringValue = sub
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.stringValue = ""
            subtitleLabel.isHidden = true
        }

        switch leading {
        case .icon(let name):
            iconView.image = VectorIcons.icon(name, size: 14, template: true)
            iconView.isHidden = false
            dotView.isHidden = true
            dotColor = nil
        case .dot(let color):
            iconView.isHidden = true
            dotView.isHidden = false
            dotColor = color
        }

        if let badge = trailingBadge, !badge.isEmpty {
            badgeLabel.stringValue = badge
            badgeView.isHidden = false
        } else {
            badgeLabel.stringValue = ""
            badgeView.isHidden = true
        }

        isRowSelected = isSelected
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isRowSelected {
            bgView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.lens, for: appearance)
        } else if isHovered {
            bgView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceHover, for: appearance)
        } else {
            bgView.layer?.backgroundColor = NSColor.clear.cgColor
        }
        badgeView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        if let color = dotColor {
            dotView.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: appearance)
        }
    }
}
