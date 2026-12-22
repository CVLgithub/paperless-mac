import AppKit
import PaperlessCore

/// Sticky top header bar backed by a single large `GlassSurfaceView`.
/// Hosts global live search popover, upload button, upload/task progress pill,
/// version inbox bell popover, view mode toggle, and detail toolbar controls.
final class TopBarView: NSView, NSSearchFieldDelegate, NSPopoverDelegate {
    private let state: AppState
    private let onConnectRequest: () -> Void
    private let onExportDocument: () -> Void
    private let onUploadRequest: () -> Void
    private let onPrintDocument: () -> Void

    private let glassBackground = GlassSurfaceView(
        material: .headerView,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgCanvas.faded(0.75),
        solidFallback: RedesignTheme.bgCanvas,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: 0,
        showsBorder: false
    )
    private let bottomHairline = NSView()

    // Left controls
    private let backButton = PillIconButton(icon: .chevronLeft, title: "Zurück")
    private let breadcrumbParentLabel = NSTextField(labelWithString: "")
    private let breadcrumbSepLabel = NSTextField(labelWithString: "›")
    private let breadcrumbTitleLabel = NSTextField(labelWithString: "")
    private let modeBadge = NSView()
    private let modeBadgeLabel = NSTextField(labelWithString: "")

    // Right controls (list / general mode)
    private let listRightStack = NSStackView()
    private let uploadProgressPill = PillIconButton(icon: .tasks, title: nil)
    private let searchField = NSSearchField()
    private let uploadButton = PillIconButton(icon: .upload, title: "Hochladen")
    private let versionInboxButton = PillIconButton(icon: .bell, title: nil)
    private let viewToggleContainer = NSView()
    private let gridButton = NSButton()
    private let listButton = NSButton()
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)
    private let connectButton = PillTextButton(title: "Verbinden…", primary: true)

    // Right controls (detail mode)
    private let detailRightStack = NSStackView()
    private let prevDocButton = PillIconButton(icon: .chevronLeft, title: nil)
    private let nextDocButton = PillIconButton(icon: .chevronRight, title: nil)
    private let printButton = PillIconButton(icon: .print, title: nil)
    private let exportButton = PillIconButton(icon: .exportFile, title: "Export")
    private let inspectorButton = PillIconButton(icon: .inspector, title: nil)

    // Popovers
    private var searchPopover: NSPopover?
    private var searchPopoverVC: GlobalSearchPopoverController?
    private var uploadPopover: NSPopover?
    private var uploadPopoverVC: UploadProgressPopoverController?
    private var versionInboxPopover: NSPopover?
    private var versionInboxPopoverVC: VersionInboxPopoverController?

    private var shownSearch: (text: String, page: SidebarDestination)?
    private var shownDisplayMode: DisplayMode?

    init(
        state: AppState,
        onConnectRequest: @escaping () -> Void,
        onExportDocument: @escaping () -> Void,
        onUploadRequest: @escaping () -> Void,
        onPrintDocument: @escaping () -> Void
    ) {
        self.state = state
        self.onConnectRequest = onConnectRequest
        self.onExportDocument = onExportDocument
        self.onUploadRequest = onUploadRequest
        self.onPrintDocument = onPrintDocument
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    var gridToggle: NSView { return gridButton }

    /// The top bar replaces the title bar, so its empty areas move the window.
    override func mouseDown(with event: NSEvent) {
        window?.handleTitleBarMouseDown(event)
    }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    func updateGlass(_ enabled: Bool) {
        glassBackground.isGlassEnabled = enabled
    }

    /// Changes only what differs from what is shown.
    func refresh() {
        glassBackground.isGlassEnabled = state.isGlassEnabled
        let inDetail = (state.openDocument != nil)

        for view in [backButton, breadcrumbParentLabel, breadcrumbSepLabel, breadcrumbTitleLabel, detailRightStack] as [NSView] {
            view.setIsHidden(!inDetail)
        }
        modeBadge.setIsHidden(inDetail)
        listRightStack.setIsHidden(inDetail)
        connectButton.setIsHidden(!state.isDemoMode && state.session != nil)
        viewToggleContainer.setIsHidden(!state.destination.isDocumentListDestination)

        refreshUploadPill()

        // Version Inbox Bell
        let unreadVersions = state.unreadVersionInboxCount
        versionInboxButton.setTitle(unreadVersions > 0 ? " \(unreadVersions) " : "")
        versionInboxButton.isActiveState = unreadVersions > 0

        if let doc = state.openDocument {
            breadcrumbParentLabel.setText(state.pageTitle)
            breadcrumbTitleLabel.setText(doc.displayTitle)
            prevDocButton.isEnabled = state.canNavigatePreviousDocument
            nextDocButton.isEnabled = state.canNavigateNextDocument
            inspectorButton.isActiveState = state.isInspectorOpen
        } else if state.isDemoMode {
            modeBadgeLabel.setText(isCompact ? "Demo" : "Demo-Ansicht · Erfundene Beispieldaten")
        } else if let session = state.session {
            modeBadgeLabel.setText(URL(string: session.serverURL)?.host ?? session.serverURL)
        } else {
            modeBadgeLabel.setText("Nicht verbunden")
        }
        updateSearchField()

        uploadPopoverVC?.refresh()
        versionInboxPopoverVC?.refresh()
        updateViewToggleAppearance()
    }

    private func refreshUploadPill() {
        let activeUploads = state.activeUploadCount
        let activeServerTasks = state.taskCounts.inProgress
        let attentionTasks = state.taskCounts.needsAttention
        let title: String
        if activeUploads > 0 {
            let avg = state.activeUploads.reduce(0.0) { $0 + $1.progress } / Double(max(1, state.activeUploads.count))
            title = " Upload \(Int((avg * 100).rounded())) % "
        } else if activeServerTasks > 0 {
            title = " \(activeServerTasks) aktiv "
        } else if attentionTasks > 0 {
            title = " \(attentionTasks) Hinweis "
        } else {
            title = " Uploads "
        }
        let isActive = activeUploads > 0 || activeServerTasks > 0 || attentionTasks > 0
        uploadProgressPill.setTitle(title)
        uploadProgressPill.isActiveState = isActive
        uploadProgressPill.setIsHidden(!isActive && state.activeUploads.isEmpty)
    }

    /// The field follows the search of the current list, but never replaces what is being typed:
    /// on pages without a list only the field knows that text.
    private func updateSearchField() {
        let isNewPage = shownSearch?.page != state.destination
        let isNewText = shownSearch?.text != state.searchText
        shownSearch = (state.searchText, state.destination)
        guard isNewPage || isNewText, searchField.stringValue != state.searchText else { return }
        searchField.stringValue = state.searchText
    }

    private var isCompact = false

    /// Narrow windows: icon-only upload button and a short mode badge, so nothing overlaps.
    func updateCompactMode(availableWidth: CGFloat) {
        let compact = availableWidth < 900
        guard compact != isCompact else { return }
        isCompact = compact
        uploadButton.setTitle(compact ? "" : " Hochladen ")
        refresh()
    }

    private func setup() {
        wantsLayer = true

        glassBackground.translatesAutoresizingMaskIntoConstraints = false
        glassBackground.isGlassEnabled = state.isGlassEnabled
        addSubview(glassBackground)

        bottomHairline.wantsLayer = true
        bottomHairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomHairline)

        // Left stack
        backButton.toolTip = "Zurück (Esc)"
        backButton.target = self
        backButton.action = #selector(backClicked)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backButton)

        breadcrumbParentLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        breadcrumbParentLabel.textColor = RedesignTheme.textSecondary
        breadcrumbParentLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbParentLabel)

        breadcrumbSepLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        breadcrumbSepLabel.textColor = RedesignTheme.textTertiary
        breadcrumbSepLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbSepLabel)

        breadcrumbTitleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        breadcrumbTitleLabel.textColor = RedesignTheme.textPrimary
        breadcrumbTitleLabel.lineBreakMode = .byTruncatingTail
        breadcrumbTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        breadcrumbTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbTitleLabel)

        modeBadge.wantsLayer = true
        modeBadge.layer?.cornerRadius = 12
        modeBadge.layer?.borderWidth = 1
        modeBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(modeBadge)

        modeBadgeLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        modeBadgeLabel.textColor = RedesignTheme.textSecondary
        modeBadgeLabel.lineBreakMode = .byTruncatingTail
        // Above the search field's preferred width (260), below anything that would resize the window.
        modeBadgeLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(rawValue: 270), for: .horizontal)
        modeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        modeBadge.addSubview(modeBadgeLabel)

        // List right stack
        listRightStack.orientation = .horizontal
        listRightStack.alignment = .centerY
        listRightStack.spacing = 8
        listRightStack.detachesHiddenViews = true
        listRightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(listRightStack)

        uploadProgressPill.toolTip = "Upload-Fortschritt & aktive Aufgaben"
        uploadProgressPill.target = self
        uploadProgressPill.action = #selector(uploadProgressPillClicked)
        uploadProgressPill.isHidden = true
        uploadProgressPill.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(uploadProgressPill)

        searchField.placeholderString = "Suchen … (⌘F)"
        searchField.font = NSFont.systemFont(ofSize: 13)
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        // Also called by the "x" in the field, which the delegate is not told about.
        searchField.target = self
        searchField.action = #selector(searchFieldChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(searchField)

        uploadButton.toolTip = "Dokumente hochladen (⌘U)"
        uploadButton.target = self
        uploadButton.action = #selector(uploadClicked)
        uploadButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(uploadButton)

        versionInboxButton.toolTip = "Versions-Inbox"
        versionInboxButton.target = self
        versionInboxButton.action = #selector(versionInboxClicked)
        versionInboxButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(versionInboxButton)

        // View toggle pill
        viewToggleContainer.wantsLayer = true
        viewToggleContainer.layer?.cornerRadius = 16
        viewToggleContainer.layer?.borderWidth = 1
        viewToggleContainer.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(viewToggleContainer)

        gridButton.isBordered = false
        gridButton.wantsLayer = true
        gridButton.layer?.cornerRadius = 13
        gridButton.image = VectorIcons.icon(.grid, size: 14, template: true)
        gridButton.toolTip = "Rasteransicht (⌘1)"
        gridButton.target = self
        gridButton.action = #selector(gridClicked)
        gridButton.translatesAutoresizingMaskIntoConstraints = false
        viewToggleContainer.addSubview(gridButton)

        listButton.isBordered = false
        listButton.wantsLayer = true
        listButton.layer?.cornerRadius = 13
        listButton.image = VectorIcons.icon(.list, size: 14, template: true)
        listButton.toolTip = "Listenansicht (⌘2)"
        listButton.target = self
        listButton.action = #selector(listClicked)
        listButton.translatesAutoresizingMaskIntoConstraints = false
        viewToggleContainer.addSubview(listButton)

        refreshButton.toolTip = "Aktualisieren (⌘R)"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(refreshButton)

        connectButton.toolTip = "Mit Paperless-Server verbinden"
        connectButton.target = self
        connectButton.action = #selector(connectClicked)
        connectButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(connectButton)

        // Detail right stack
        detailRightStack.orientation = .horizontal
        detailRightStack.alignment = .centerY
        detailRightStack.spacing = 8
        detailRightStack.detachesHiddenViews = true
        detailRightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailRightStack)

        prevDocButton.toolTip = "Vorheriges Dokument"
        prevDocButton.target = self
        prevDocButton.action = #selector(prevDocClicked)
        prevDocButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(prevDocButton)

        nextDocButton.toolTip = "Nächstes Dokument"
        nextDocButton.target = self
        nextDocButton.action = #selector(nextDocClicked)
        nextDocButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(nextDocButton)

        printButton.toolTip = "Drucken (⌘P)"
        printButton.target = self
        printButton.action = #selector(printClicked)
        printButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(printButton)

        exportButton.toolTip = "PDF exportieren (⌘E)"
        exportButton.target = self
        exportButton.action = #selector(exportClicked)
        exportButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(exportButton)

        inspectorButton.toolTip = "Inspektor ein-/ausblenden (⌥⌘I)"
        inspectorButton.target = self
        inspectorButton.action = #selector(inspectorClicked)
        inspectorButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(inspectorButton)

        let preferredSearchWidth = searchField.widthAnchor.constraint(equalToConstant: 230)
        preferredSearchWidth.priority = NSLayoutConstraint.Priority(rawValue: 260)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            preferredSearchWidth,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 110),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 230),
            modeBadge.trailingAnchor.constraint(lessThanOrEqualTo: listRightStack.leadingAnchor, constant: -12),
            glassBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassBackground.topAnchor.constraint(equalTo: topAnchor),
            glassBackground.bottomAnchor.constraint(equalTo: bottomAnchor),

            bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomHairline.heightAnchor.constraint(equalToConstant: 1),

            // Left: Mode badge (List mode)
            modeBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            modeBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeBadge.heightAnchor.constraint(equalToConstant: 24),

            modeBadgeLabel.leadingAnchor.constraint(equalTo: modeBadge.leadingAnchor, constant: 10),
            modeBadgeLabel.trailingAnchor.constraint(equalTo: modeBadge.trailingAnchor, constant: -10),
            modeBadgeLabel.centerYAnchor.constraint(equalTo: modeBadge.centerYAnchor),

            // Left: Detail breadcrumb
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            backButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            backButton.heightAnchor.constraint(equalToConstant: 30),

            breadcrumbParentLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 10),
            breadcrumbParentLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            breadcrumbSepLabel.leadingAnchor.constraint(equalTo: breadcrumbParentLabel.trailingAnchor, constant: 6),
            breadcrumbSepLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            breadcrumbTitleLabel.leadingAnchor.constraint(equalTo: breadcrumbSepLabel.trailingAnchor, constant: 6),
            breadcrumbTitleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            breadcrumbTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailRightStack.leadingAnchor, constant: -12),

            // Right: List mode stack
            listRightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            listRightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            uploadProgressPill.heightAnchor.constraint(equalToConstant: 32),
            uploadButton.heightAnchor.constraint(equalToConstant: 32),
            versionInboxButton.heightAnchor.constraint(equalToConstant: 32),
            viewToggleContainer.widthAnchor.constraint(equalToConstant: 64),
            viewToggleContainer.heightAnchor.constraint(equalToConstant: 32),

            gridButton.leadingAnchor.constraint(equalTo: viewToggleContainer.leadingAnchor, constant: 3),
            gridButton.centerYAnchor.constraint(equalTo: viewToggleContainer.centerYAnchor),
            gridButton.widthAnchor.constraint(equalToConstant: 28),
            gridButton.heightAnchor.constraint(equalToConstant: 26),

            listButton.trailingAnchor.constraint(equalTo: viewToggleContainer.trailingAnchor, constant: -3),
            listButton.centerYAnchor.constraint(equalTo: viewToggleContainer.centerYAnchor),
            listButton.widthAnchor.constraint(equalToConstant: 28),
            listButton.heightAnchor.constraint(equalToConstant: 26),

            refreshButton.widthAnchor.constraint(equalToConstant: 32),
            refreshButton.heightAnchor.constraint(equalToConstant: 32),
            connectButton.heightAnchor.constraint(equalToConstant: 32),

            // Right: Detail mode stack
            detailRightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            detailRightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            prevDocButton.widthAnchor.constraint(equalToConstant: 30),
            prevDocButton.heightAnchor.constraint(equalToConstant: 30),
            nextDocButton.widthAnchor.constraint(equalToConstant: 30),
            nextDocButton.heightAnchor.constraint(equalToConstant: 30),
            printButton.widthAnchor.constraint(equalToConstant: 32),
            printButton.heightAnchor.constraint(equalToConstant: 32),
            exportButton.heightAnchor.constraint(equalToConstant: 32),
            inspectorButton.widthAnchor.constraint(equalToConstant: 32),
            inspectorButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        shownDisplayMode = nil
        updateViewToggleAppearance()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        bottomHairline.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        viewToggleContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        viewToggleContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        modeBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        modeBadge.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }

    private func updateViewToggleAppearance() {
        guard shownDisplayMode != state.displayMode else { return }
        shownDisplayMode = state.displayMode
        let appearance = effectiveAppearance
        let isGrid = (state.displayMode == .grid)

        gridButton.layer?.backgroundColor = isGrid
            ? RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            : NSColor.clear.cgColor
        gridButton.contentTintColor = isGrid ? RedesignTheme.accent : RedesignTheme.textSecondary

        listButton.layer?.backgroundColor = !isGrid
            ? RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            : NSColor.clear.cgColor
        listButton.contentTintColor = !isGrid ? RedesignTheme.accent : RedesignTheme.textSecondary
    }

    // MARK: - Actions & Popovers

    @objc private func backClicked() { state.closeDocumentDetail() }
    @objc private func gridClicked() { state.displayMode = .grid }
    @objc private func listClicked() { state.displayMode = .list }
    @objc private func refreshClicked() { state.refreshAll() }
    @objc private func connectClicked() { onConnectRequest() }
    @objc private func uploadClicked() { onUploadRequest() }
    @objc private func prevDocClicked() { state.openPreviousDocument() }
    @objc private func nextDocClicked() { state.openNextDocument() }
    @objc private func printClicked() { onPrintDocument() }
    @objc private func exportClicked() { onExportDocument() }
    @objc private func inspectorClicked() { state.isInspectorOpen.toggle() }

    @objc private func uploadProgressPillClicked() {
        if let pop = uploadPopover, pop.isShown {
            pop.performClose(nil)
            return
        }
        let vc = UploadProgressPopoverController(state: state) { [weak self] in
            self?.uploadPopover?.performClose(nil)
            self?.state.selectDestination(.tasks)
        }
        let pop = NSPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.delegate = self
        uploadPopoverVC = vc
        uploadPopover = pop
        pop.show(relativeTo: uploadProgressPill.bounds, of: uploadProgressPill, preferredEdge: .maxY)
        vc.refresh()
    }

    @objc private func versionInboxClicked() {
        if let pop = versionInboxPopover, pop.isShown {
            pop.performClose(nil)
            return
        }
        let vc = VersionInboxPopoverController(state: state) { [weak self] docID in
            self?.versionInboxPopover?.performClose(nil)
            self?.state.openDocumentDetail(byID: docID)
        }
        let pop = NSPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.delegate = self
        versionInboxPopoverVC = vc
        versionInboxPopover = pop
        pop.show(relativeTo: versionInboxButton.bounds, of: versionInboxButton, preferredEdge: .maxY)
        state.refreshVersionInbox()
        vc.refresh()
    }

    private func showOrUpdateGlobalSearchPopover(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            searchPopover?.performClose(nil)
            return
        }
        if searchPopoverVC == nil {
            let vc = GlobalSearchPopoverController(
                state: state,
                onSelectDocument: { [weak self] doc in
                    self?.searchPopover?.performClose(nil)
                    self?.state.openDocumentDetail(doc)
                },
                onSelectDestination: { [weak self] dest in
                    self?.searchPopover?.performClose(nil)
                    self?.state.selectDestination(dest)
                },
                onApplyQuery: { [weak self] term in
                    self?.searchField.stringValue = term
                    self?.searchInDocuments(term)
                }
            )
            let pop = NSPopover()
            pop.contentViewController = vc
            pop.behavior = .semitransient
            pop.delegate = self
            searchPopoverVC = vc
            searchPopover = pop
        }
        if let pop = searchPopover, !pop.isShown {
            pop.show(relativeTo: searchField.bounds, of: searchField, preferredEdge: .maxY)
        }
        searchPopoverVC?.updateQuery(trimmed)
    }

    // MARK: - NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField else { return }
        let text = field.stringValue
        if state.destination.isDocumentListDestination, text != state.searchText {
            state.setSearchText(text, immediate: false)
        }
        showOrUpdateGlobalSearchPopover(query: text)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            searchInDocuments(searchField.stringValue)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if searchField.stringValue.isEmpty {
                searchPopover?.performClose(nil)
                window?.makeFirstResponder(nil)
            } else {
                searchField.stringValue = ""
                searchFieldChanged()
            }
            return true
        }
        return false
    }

    private func searchInDocuments(_ text: String) {
        searchPopover?.performClose(nil)
        if !state.destination.isDocumentListDestination {
            state.selectDestination(.allDocuments)
            guard state.destination == .allDocuments else { return }
        }
        state.setSearchText(text, immediate: true)
    }

    /// Emptying the field ends the search.
    @objc private func searchFieldChanged() {
        guard searchField.stringValue.isEmpty else { return }
        searchPopover?.performClose(nil)
        if !state.searchText.isEmpty {
            state.setSearchText("", immediate: true)
        }
    }

    // MARK: - NSPopoverDelegate

    /// A closed popover has nothing to update and nothing to load.
    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover else { return }
        if popover === searchPopover {
            searchPopoverVC?.cancelSearch()
        } else if popover === uploadPopover {
            uploadPopover = nil
            uploadPopoverVC = nil
        } else if popover === versionInboxPopover {
            versionInboxPopover = nil
            versionInboxPopoverVC = nil
        }
    }
}

// MARK: - Shared Pill Buttons

final class PillIconButton: NSButton {
    var isActiveState: Bool = false {
        didSet {
            if isActiveState != oldValue { applyColors() }
        }
    }

    /// Shows the text next to the icon, or the icon alone if there is none.
    func setTitle(_ newTitle: String) {
        guard newTitle != title else { return }
        title = newTitle
        imagePosition = newTitle.isEmpty ? .imageOnly : .imageLeading
        invalidateIntrinsicContentSize()
    }

    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(icon: VectorIcons.Name, title: String?) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        imageHugsTitle = true
        layer?.cornerRadius = 15
        layer?.borderWidth = 1
        image = VectorIcons.icon(icon, size: 14, template: true)
        if let title = title, !title.isEmpty {
            self.title = " \(title) "
            imagePosition = .imageLeading
            font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        } else {
            self.title = ""
            imagePosition = .imageOnly
        }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        if title.isEmpty {
            return NSSize(width: 32, height: 32)
        }
        return NSSize(width: base.width + 16, height: 32)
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
        if isActiveState {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.28), for: appearance)
            contentTintColor = RedesignTheme.accent
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            contentTintColor = RedesignTheme.textPrimary
        }
    }
}

final class PillTextButton: NSButton {
    private let isPrimary: Bool
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, primary: Bool) {
        self.isPrimary = primary
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.borderWidth = primary ? 0 : 1
        font = NSFont.systemFont(ofSize: 12.5, weight: primary ? .semibold : .medium)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ newTitle: String) {
        guard title != newTitle else { return }
        title = newTitle
        applyColors()
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 26, height: 32)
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
        if isPrimary {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentHover : RedesignTheme.accent,
                for: appearance
            )
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
            )
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: RedesignTheme.textPrimary
                ]
            )
        }
    }
}
