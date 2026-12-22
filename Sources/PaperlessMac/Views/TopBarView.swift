import AppKit
import PaperlessCore

/// Sticky top header bar backed by a single large `GlassSurfaceView` (82 % canvas tint, no bottom hairline: T6).
/// Hosts Back/Forward history pill (T1), pill search field (B1/T2), upload progress ring (T7),
/// version inbox bell with badge (B6/T4), white view toggle (T4), selection toggle (T5),
/// primary Upload / Connect CTA (T3), and detail toolbar controls (G7: 34 pt height).
final class TopBarView: NSView, NSPopoverDelegate {
    private let state: AppState
    private let onConnectRequest: () -> Void
    private let onExportDocument: () -> Void
    private let onUploadRequest: () -> Void
    private let onPrintDocument: () -> Void
    private let onPreviewDocument: () -> Void

    private let glassBackground = GlassSurfaceView(
        material: .headerView,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgTopbarGlassTint,
        solidFallback: RedesignTheme.bgCanvas,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: 0,
        showsBorder: false
    )

    // Left controls: Back / Forward history pill (T1) + Detail breadcrumb
    private let historyPill = SurfacePillGroupView(height: RedesignTheme.topbarControlHeight)
    private let historyBackButton = PillGroupItemButton(icon: .chevronLeft, iconSize: 13)
    private let historyForwardButton = PillGroupItemButton(icon: .chevronRight, iconSize: 13)

    private let breadcrumbParentButton = NSButton()
    private let breadcrumbSepLabel = NSTextField(labelWithString: "›")
    private let breadcrumbTitleLabel = NSTextField(labelWithString: "")

    // Right controls (list / general mode):
    // Upload Ring (only while active) · Search · Bell · View Toggle · Auswählen · Hochladen / Verbinden…
    private let listRightStack = NSStackView()
    private let uploadProgressPill = UploadRingPillButton()
    private let searchField = PillSearchField(
        placeholder: "Suchen",
        shortcutHint: "⌘F",
        height: RedesignTheme.topbarControlHeight
    )
    private let versionInboxButton = BadgeIconButton(
        icon: .bell,
        size: RedesignTheme.topbarControlHeight,
        iconSize: 15,
        accessibilityLabel: "Versions-Inbox"
    )
    private let viewTogglePill = SurfacePillGroupView(height: RedesignTheme.topbarControlHeight)
    private let gridButton = PillGroupItemButton(icon: .grid, iconSize: 14)
    private let listButton = PillGroupItemButton(icon: .list, iconSize: 14)
    private let selectModeButton = PillTextButton(
        title: "Auswählen",
        style: .neutral,
        height: RedesignTheme.topbarControlHeight
    )
    private let uploadButton = PillIconButton(
        icon: .upload,
        title: "Hochladen",
        style: .primary,
        height: RedesignTheme.topbarControlHeight,
        iconSize: 14
    )
    private let connectButton = PillTextButton(
        title: "Verbinden…",
        style: .primary,
        height: RedesignTheme.topbarControlHeight
    )

    // Right controls (detail mode)
    private let detailRightStack = NSStackView()
    private let prevDocButton = PillIconButton(
        icon: .chevronLeft,
        title: nil,
        style: .surface,
        height: RedesignTheme.topbarControlHeight
    )
    private let nextDocButton = PillIconButton(
        icon: .chevronRight,
        title: nil,
        style: .surface,
        height: RedesignTheme.topbarControlHeight
    )
    private let previewWindowButton = PillIconButton(
        icon: .eye,
        title: nil,
        style: .surface,
        height: RedesignTheme.topbarControlHeight
    )
    private let printButton = PillIconButton(
        icon: .print,
        title: nil,
        style: .surface,
        height: RedesignTheme.topbarControlHeight
    )
    private let exportButton = PillIconButton(
        icon: .exportFile,
        title: "Export",
        style: .surface,
        height: RedesignTheme.topbarControlHeight
    )
    private let inspectorButton = PillIconButton(
        icon: .inspector,
        title: nil,
        style: .surface,
        height: RedesignTheme.topbarControlHeight
    )

    // Popovers
    private var searchPopover: NSPopover?
    private var searchPopoverVC: GlobalSearchPopoverController?
    private var uploadPopover: NSPopover?
    private var uploadPopoverVC: UploadProgressPopoverController?
    private var versionInboxPopover: NSPopover?
    private var versionInboxPopoverVC: VersionInboxPopoverController?

    private var shownSearch: (text: String, page: SidebarDestination)?
    private var shownDisplayMode: DisplayMode?
    private var lastAvailableWidth: CGFloat = 0
    private var isCompactUpload = false

    init(
        state: AppState,
        onConnectRequest: @escaping () -> Void,
        onExportDocument: @escaping () -> Void,
        onUploadRequest: @escaping () -> Void,
        onPrintDocument: @escaping () -> Void,
        onPreviewDocument: @escaping () -> Void
    ) {
        self.state = state
        self.onConnectRequest = onConnectRequest
        self.onExportDocument = onExportDocument
        self.onUploadRequest = onUploadRequest
        self.onPrintDocument = onPrintDocument
        self.onPreviewDocument = onPreviewDocument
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
        searchField.focus()
    }

    func updateGlass(_ enabled: Bool) {
        glassBackground.isGlassEnabled = enabled
    }

    /// Changes only what differs from what is shown.
    func refresh() {
        glassBackground.isGlassEnabled = state.isGlassEnabled
        let inDetail = (state.openDocument != nil)
        let isUnconnected = (!state.isDemoMode && state.session == nil)
        let isDocList = state.destination.isDocumentListDestination

        // History buttons (T1)
        if historyBackButton.isEnabled != state.canGoBack {
            historyBackButton.isEnabled = state.canGoBack
        }
        if historyForwardButton.isEnabled != state.canGoForward {
            historyForwardButton.isEnabled = state.canGoForward
        }

        // Detail vs List controls
        for view in [breadcrumbParentButton, breadcrumbSepLabel, breadcrumbTitleLabel, detailRightStack] as [NSView] {
            view.setIsHidden(!inDetail)
        }
        // Keep the entire list right stack (including PillSearchField's inner NSTextField)
        // hidden in detail view so inspector focus checks target the inspector fields.
        listRightStack.setIsHidden(inDetail)

        if !inDetail {
            refreshUploadPill()
            versionInboxButton.setBadgeCount(state.unreadVersionInboxCount)
            versionInboxButton.isActiveState = (versionInboxPopover?.isShown == true)

            viewTogglePill.setIsHidden(!isDocList)
            selectModeButton.setIsHidden(!isDocList)
            if isDocList {
                let selecting = state.isSelectionMode
                selectModeButton.setTitle(selecting ? "Fertig" : "Auswählen")
                selectModeButton.style = selecting ? .accentSoft : .neutral
                selectModeButton.setAccessibilityLabel(selecting ? "Auswahl beenden" : "Dokumente auswählen")
            }

            // T3: Connect replaces Upload ONLY when neither live session nor demo mode is active.
            uploadButton.setIsHidden(isUnconnected)
            connectButton.setIsHidden(!isUnconnected)
            applyCompactUploadTitle()
            updateSearchField()
            updateViewToggleAppearance()
        } else if let doc = state.openDocument {
            setBreadcrumbParentTitle(state.pageTitle)
            breadcrumbTitleLabel.setText(doc.displayTitle)
            if prevDocButton.isEnabled != state.canNavigatePreviousDocument {
                prevDocButton.isEnabled = state.canNavigatePreviousDocument
            }
            if nextDocButton.isEnabled != state.canNavigateNextDocument {
                nextDocButton.isEnabled = state.canNavigateNextDocument
            }
            inspectorButton.isActiveState = state.isInspectorOpen
        }

        uploadPopoverVC?.refresh()
        versionInboxPopoverVC?.refresh()
    }

    /// T7: Visible ONLY while files are actively uploading/processing (not for background server tasks).
    private func refreshUploadPill() {
        let running = state.activeUploads.filter {
            switch $0.status {
            case .uploading, .processing: return true
            case .succeeded, .failed: return false
            }
        }
        let hasRunning = !running.isEmpty
        uploadProgressPill.setIsHidden(!hasRunning)
        if hasRunning {
            let avg = running.reduce(0.0) { $0 + $1.progress } / Double(running.count)
            uploadProgressPill.update(fileCount: running.count, progress: avg)
        }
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

    private func setBreadcrumbParentTitle(_ title: String) {
        guard breadcrumbParentButton.title != title else { return }
        breadcrumbParentButton.title = title
        breadcrumbParentButton.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: RedesignTheme.textSecondary
            ]
        )
        breadcrumbParentButton.setAccessibilityLabel("Zurück zu \(title)")
    }

    /// Narrow windows collapse Upload to icon-only only when space is genuinely tight
    /// (e.g. 960 pt window while an upload progress pill is also shown).
    func updateCompactMode(availableWidth: CGFloat) {
        lastAvailableWidth = availableWidth
        applyCompactUploadTitle()
    }

    private func applyCompactUploadTitle() {
        let hasUploadPill = state.activeUploadCount > 0
        let compact = lastAvailableWidth > 0 && (hasUploadPill ? lastAvailableWidth < 760 : lastAvailableWidth < 640)
        guard compact != isCompactUpload else { return }
        isCompactUpload = compact
        uploadButton.setTitle(compact ? "" : "Hochladen")
    }

    private func setup() {
        wantsLayer = true

        glassBackground.translatesAutoresizingMaskIntoConstraints = false
        glassBackground.isGlassEnabled = state.isGlassEnabled
        addSubview(glassBackground)

        // Left: Back / Forward history pill (T1)
        historyPill.translatesAutoresizingMaskIntoConstraints = false
        historyPill.setAccessibilityLabel("Verlauf")
        addSubview(historyPill)

        historyBackButton.toolTip = "Zurück (⌘[)"
        historyBackButton.setAccessibilityLabel("Zurück")
        historyBackButton.target = self
        historyBackButton.action = #selector(historyBackClicked)
        historyPill.addItem(historyBackButton)

        historyForwardButton.toolTip = "Vorwärts (⌘])"
        historyForwardButton.setAccessibilityLabel("Vorwärts")
        historyForwardButton.target = self
        historyForwardButton.action = #selector(historyForwardClicked)
        historyPill.addItem(historyForwardButton)

        // Detail breadcrumb (clickable parent + separator + document title)
        breadcrumbParentButton.isBordered = false
        breadcrumbParentButton.toolTip = "Zurück zur Liste (Esc)"
        breadcrumbParentButton.target = self
        breadcrumbParentButton.action = #selector(backToListClicked)
        breadcrumbParentButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbParentButton)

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

        // Right stack (list / general mode)
        listRightStack.orientation = .horizontal
        listRightStack.alignment = .centerY
        listRightStack.spacing = 8
        listRightStack.detachesHiddenViews = true
        listRightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(listRightStack)

        uploadProgressPill.target = self
        uploadProgressPill.action = #selector(uploadProgressPillClicked)
        uploadProgressPill.isHidden = true
        uploadProgressPill.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(uploadProgressPill)

        searchField.onTextChange = { [weak self] text in
            self?.handleSearchTextChanged(text)
        }
        searchField.onSubmit = { [weak self] text in
            self?.searchInDocuments(text)
        }
        searchField.onClear = { [weak self] in
            self?.handleSearchCleared()
        }
        searchField.onCancel = { [weak self] in
            self?.searchPopover?.performClose(nil)
        }
        searchField.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(searchField)

        versionInboxButton.toolTip = "Versions-Inbox"
        versionInboxButton.target = self
        versionInboxButton.action = #selector(versionInboxClicked)
        versionInboxButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(versionInboxButton)

        // Grid / List white toggle pill (T4)
        viewTogglePill.translatesAutoresizingMaskIntoConstraints = false
        viewTogglePill.setAccessibilityLabel("Darstellung wechseln")
        listRightStack.addArrangedSubview(viewTogglePill)

        gridButton.toolTip = "Rasteransicht (⌘1)"
        gridButton.setAccessibilityLabel("Rasteransicht")
        gridButton.target = self
        gridButton.action = #selector(gridClicked)
        viewTogglePill.addItem(gridButton)

        listButton.toolTip = "Listenansicht (⌘2)"
        listButton.setAccessibilityLabel("Listenansicht")
        listButton.target = self
        listButton.action = #selector(listClicked)
        viewTogglePill.addItem(listButton)

        // Auswählen / Fertig (T5)
        selectModeButton.toolTip = "Mehrfachauswahl ein-/ausschalten"
        selectModeButton.setAccessibilityLabel("Dokumente auswählen")
        selectModeButton.target = self
        selectModeButton.action = #selector(selectModeClicked)
        selectModeButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(selectModeButton)

        // Primary Hochladen / Verbinden… (T3)
        uploadButton.toolTip = "Dokumente hochladen (⌘U)"
        uploadButton.setAccessibilityLabel("Hochladen")
        uploadButton.target = self
        uploadButton.action = #selector(uploadClicked)
        uploadButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(uploadButton)

        connectButton.toolTip = "Mit Paperless-Server verbinden"
        connectButton.setAccessibilityLabel("Mit Server verbinden")
        connectButton.target = self
        connectButton.action = #selector(connectClicked)
        connectButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(connectButton)

        // Detail right stack (G7: all 34 pt high)
        detailRightStack.orientation = .horizontal
        detailRightStack.alignment = .centerY
        detailRightStack.spacing = 8
        detailRightStack.detachesHiddenViews = true
        detailRightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailRightStack)

        prevDocButton.toolTip = "Vorheriges Dokument"
        prevDocButton.setAccessibilityLabel("Vorheriges Dokument")
        prevDocButton.target = self
        prevDocButton.action = #selector(prevDocClicked)
        prevDocButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(prevDocButton)

        nextDocButton.toolTip = "Nächstes Dokument"
        nextDocButton.setAccessibilityLabel("Nächstes Dokument")
        nextDocButton.target = self
        nextDocButton.action = #selector(nextDocClicked)
        nextDocButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(nextDocButton)

        previewWindowButton.toolTip = "In eigenem Fenster öffnen"
        previewWindowButton.setAccessibilityLabel("PDF in eigenem Fenster öffnen")
        previewWindowButton.target = self
        previewWindowButton.action = #selector(previewWindowClicked)
        previewWindowButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(previewWindowButton)

        printButton.toolTip = "Drucken (⌘P)"
        printButton.setAccessibilityLabel("Drucken")
        printButton.target = self
        printButton.action = #selector(printClicked)
        printButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(printButton)

        exportButton.toolTip = "PDF exportieren (⌘E)"
        exportButton.setAccessibilityLabel("PDF exportieren")
        exportButton.target = self
        exportButton.action = #selector(exportClicked)
        exportButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(exportButton)

        inspectorButton.toolTip = "Inspektor ein-/ausblenden (⌥⌘I)"
        inspectorButton.setAccessibilityLabel("Inspektor ein-/ausblenden")
        inspectorButton.target = self
        inspectorButton.action = #selector(inspectorClicked)
        inspectorButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(inspectorButton)

        let preferredSearchWidth = searchField.widthAnchor.constraint(equalToConstant: 260)
        preferredSearchWidth.priority = NSLayoutConstraint.Priority(rawValue: 260)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let h = RedesignTheme.topbarControlHeight

        NSLayoutConstraint.activate([
            glassBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassBackground.topAnchor.constraint(equalTo: topAnchor),
            glassBackground.bottomAnchor.constraint(equalTo: bottomAnchor),

            // Left: History pill
            historyPill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            historyPill.centerYAnchor.constraint(equalTo: centerYAnchor),

            // Left: Detail breadcrumb next to history pill
            breadcrumbParentButton.leadingAnchor.constraint(equalTo: historyPill.trailingAnchor, constant: 12),
            breadcrumbParentButton.centerYAnchor.constraint(equalTo: centerYAnchor),

            breadcrumbSepLabel.leadingAnchor.constraint(equalTo: breadcrumbParentButton.trailingAnchor, constant: 6),
            breadcrumbSepLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            breadcrumbTitleLabel.leadingAnchor.constraint(equalTo: breadcrumbSepLabel.trailingAnchor, constant: 6),
            breadcrumbTitleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            breadcrumbTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailRightStack.leadingAnchor, constant: -12),

            // Right: List mode stack (never overlaps history pill)
            listRightStack.leadingAnchor.constraint(greaterThanOrEqualTo: historyPill.trailingAnchor, constant: 12),
            listRightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            listRightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            preferredSearchWidth,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 260),

            versionInboxButton.widthAnchor.constraint(equalToConstant: h),
            versionInboxButton.heightAnchor.constraint(equalToConstant: h),
            selectModeButton.heightAnchor.constraint(equalToConstant: h),
            uploadButton.heightAnchor.constraint(equalToConstant: h),
            connectButton.heightAnchor.constraint(equalToConstant: h),

            // Right: Detail mode stack
            detailRightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            detailRightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            prevDocButton.widthAnchor.constraint(equalToConstant: h),
            prevDocButton.heightAnchor.constraint(equalToConstant: h),
            nextDocButton.widthAnchor.constraint(equalToConstant: h),
            nextDocButton.heightAnchor.constraint(equalToConstant: h),
            previewWindowButton.widthAnchor.constraint(equalToConstant: h),
            previewWindowButton.heightAnchor.constraint(equalToConstant: h),
            printButton.widthAnchor.constraint(equalToConstant: h),
            printButton.heightAnchor.constraint(equalToConstant: h),
            exportButton.heightAnchor.constraint(equalToConstant: h),
            inspectorButton.widthAnchor.constraint(equalToConstant: h),
            inspectorButton.heightAnchor.constraint(equalToConstant: h)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shownDisplayMode = nil
        updateViewToggleAppearance()
    }

    private func updateViewToggleAppearance() {
        guard shownDisplayMode != state.displayMode else { return }
        shownDisplayMode = state.displayMode
        let isGrid = (state.displayMode == .grid)
        gridButton.isActiveState = isGrid
        listButton.isActiveState = !isGrid
    }

    // MARK: - Actions & Popovers

    @objc private func historyBackClicked() { state.goBack() }
    @objc private func historyForwardClicked() { state.goForward() }
    @objc private func backToListClicked() { state.closeDocumentDetail() }
    @objc private func gridClicked() { state.displayMode = .grid }
    @objc private func listClicked() { state.displayMode = .list }
    @objc private func selectModeClicked() { state.toggleSelectionMode() }
    @objc private func connectClicked() { onConnectRequest() }
    @objc private func uploadClicked() { onUploadRequest() }
    @objc private func prevDocClicked() { state.openPreviousDocument() }
    @objc private func nextDocClicked() { state.openNextDocument() }
    @objc private func previewWindowClicked() { onPreviewDocument() }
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
        versionInboxButton.isActiveState = true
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

    private func handleSearchTextChanged(_ text: String) {
        if state.destination.isDocumentListDestination, text != state.searchText {
            state.setSearchText(text, immediate: false)
        }
        showOrUpdateGlobalSearchPopover(query: text)
    }

    private func handleSearchCleared() {
        searchPopover?.performClose(nil)
        if !state.searchText.isEmpty {
            state.setSearchText("", immediate: true)
        }
    }

    private func searchInDocuments(_ text: String) {
        searchPopover?.performClose(nil)
        if !state.destination.isDocumentListDestination {
            state.selectDestination(.allDocuments)
            guard state.destination == .allDocuments else { return }
        }
        state.setSearchText(text, immediate: true)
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
            versionInboxButton.isActiveState = false
        }
    }
}
