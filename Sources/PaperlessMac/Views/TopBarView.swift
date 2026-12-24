import AppKit
import PaperlessCore

/// Top bar without a ground of its own: its controls are pieces of glass that float above the content (T6).
/// They share one material (`GlassBackdropView`); a soft fade keeps the content behind them quiet.
/// Hosts Back/Forward history pill (T1), pill search field (B1/T2), upload progress ring (T7),
/// inbox bell with badge (B6/T4), white view toggle (T4), selection toggle (T5),
/// primary Upload / Connect CTA (T3). An open document has its own controls there (D9): path, save
/// buttons while there are changes, neighbours, actions and the inspector, all 34 pt high (G7).
final class TopBarView: NSView, NSPopoverDelegate {
    private let state: AppState
    private let onConnectRequest: () -> Void
    private let onUploadRequest: () -> Void
    private let onDetailAction: (DetailAction, NSView) -> Void

    private let backdrop = GlassBackdropView()
    private lazy var glassControls: [GlassControl] = [
        historyPill, uploadProgressPill, searchField, versionInboxButton, viewTogglePill, selectModeButton, uploadButton,
        connectButton, discardButton, saveButton, saveAndNextButton, neighboursPill, actionsPill, inspectorButton
    ]

    /// Whether the page runs on below the bar. If not, there is nothing the glass could show.
    var hasContentBelow = true {
        didSet {
            guard hasContentBelow != oldValue else { return }
            backdrop.isHidden = !hasContentBelow
            for control in glassControls { control.capsule?.isAboveContent = hasContentBelow }
            placeBackdrop()
        }
    }

    // Left controls: Back / Forward history pill (T1) + Detail breadcrumb
    private let historyPill = SurfacePillGroupView(height: RedesignTheme.topbarControlHeight)
    private let historyBackButton = PillGroupItemButton(icon: .chevronLeft, iconSize: 13)
    private let historyForwardButton = PillGroupItemButton(icon: .chevronRight, iconSize: 13)

    private let breadcrumb = BreadcrumbView()

    // Right controls (list / general mode):
    // Upload Ring (only while active) · Search · Bell · View Toggle · Auswählen · Hochladen / Verbinden…
    private let listRightStack = ReportingStackView()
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
        accessibilityLabel: "Inbox"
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
    private let discardButton = PillTextButton(title: "Verwerfen", style: .neutral, height: RedesignTheme.topbarControlHeight)
    private let saveButton = PillTextButton(title: "Speichern", style: .primary, height: RedesignTheme.topbarControlHeight)
    private let saveAndNextButton = PillTextButton(
        title: TopBarView.saveAndNextTitle, style: .neutral, height: RedesignTheme.topbarControlHeight
    )
    private let neighboursPill = SurfacePillGroupView(height: RedesignTheme.topbarControlHeight)
    private let prevDocButton = PillGroupItemButton(icon: .chevronUp, iconSize: 13)
    private let nextDocButton = PillGroupItemButton(icon: .chevronDown, iconSize: 13)
    private let actionsPill = SurfacePillGroupView(height: RedesignTheme.topbarControlHeight)
    private let previewWindowButton = PillGroupItemButton(icon: .eye)
    private let exportButton = PillGroupItemButton(icon: .exportFile)
    private let shareButton = PillGroupItemButton(icon: .upload)
    private let trashButton = PillGroupItemButton(icon: .trash, tint: RedesignTheme.dangerOnGlass)
    private let moreButton = PillGroupItemButton(icon: .more)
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
    private var editingState = DetailEditingState()
    private static let saveAndNextTitle = "Speichern & Weiter"
    /// Narrower headers have no room for the long title of the button.
    private static let compactDetailWidth: CGFloat = 900

    init(
        state: AppState,
        onConnectRequest: @escaping () -> Void,
        onUploadRequest: @escaping () -> Void,
        onDetailAction: @escaping (DetailAction, NSView) -> Void
    ) {
        self.state = state
        self.onConnectRequest = onConnectRequest
        self.onUploadRequest = onUploadRequest
        self.onDetailAction = onDetailAction
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    var gridToggle: NSView { return gridButton }

    /// The top bar replaces the title bar, so its empty areas move the window.
    override func mouseDown(with event: NSEvent) {
        window?.handleTitleBarMouseDown(event)
    }

    /// Where the sharing list opens if it was asked for in the main menu.
    var shareAnchor: NSView { shareButton.isHiddenOrHasHiddenAncestor ? self : shareButton }

    func focusSearch() {
        searchField.focus()
    }

    /// Cuts the shared material to the controls that are there. It costs nothing if they have not moved.
    private func placeBackdrop() {
        guard hasContentBelow else { return }
        let opaque: [NSView] = [uploadButton, connectButton, saveButton]
        let shown = glassControls.filter { control in
            !control.isHiddenOrHasHiddenAncestor && !opaque.contains { $0 === control }
        }
        func places(_ controls: [NSView]) -> [NSRect] { controls.map { backdrop.convert($0.bounds, from: $0) } }
        let leading: [NSView] = [historyPill, breadcrumb]
        backdrop.setCapsules(
            leading: places(shown.filter { control in leading.contains { $0 === control } }),
            trailing: places(shown.filter { control in !leading.contains { $0 === control } })
        )
    }

    override func layout() {
        super.layout()
        placeBackdrop()
    }

    /// Changes only what differs from what is shown.
    func refresh() {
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
        breadcrumb.setIsHidden(!inDetail)
        detailRightStack.setIsHidden(!inDetail)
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
            breadcrumb.show(parent: state.pageTitle, title: doc.displayTitle)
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

    /// Save buttons are there only while there is something to save (D5).
    func showEditing(_ next: DetailEditingState) {
        guard next != editingState else { return }
        editingState = next
        discardButton.setIsHidden(!next.hasChanges)
        saveButton.setIsHidden(!next.hasChanges)
        saveAndNextButton.setIsHidden(!next.hasChanges || !next.hasNext)
        for button in [discardButton, saveButton, saveAndNextButton] {
            button.isEnabled = !next.isSaving
            button.alphaValue = next.isSaving ? 0.5 : 1
        }
        for button in [saveButton, saveAndNextButton] where next.isReadOnly {
            button.isEnabled = false
            button.alphaValue = 0.5
        }
        saveButton.setTitle(next.isSaving ? "Speichert …" : "Speichern")
    }

    /// Narrow windows collapse Upload to icon-only only when space is genuinely tight
    /// (e.g. 960 pt window while an upload progress pill is also shown).
    func updateCompactMode(availableWidth: CGFloat) {
        lastAvailableWidth = availableWidth
        saveAndNextButton.setTitle(availableWidth < Self.compactDetailWidth ? "& Weiter" : Self.saveAndNextTitle)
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

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)
        listRightStack.onLayout = { [weak self] in self?.placeBackdrop() }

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

        breadcrumb.onOpenParent = { [weak self] in self?.state.closeDocumentDetail() }
        breadcrumb.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumb)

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
            if self?.searchPopover?.isShown == true, self?.searchPopoverVC?.openSelection() == true { return }
            self?.searchInDocuments(text)
        }
        searchField.onMove = { [weak self] step in
            guard self?.searchPopover?.isShown == true else { return }
            self?.searchPopoverVC?.moveSelection(by: step)
        }
        searchField.onClear = { [weak self] in
            self?.handleSearchCleared()
        }
        searchField.onCancel = { [weak self] in
            self?.searchPopover?.performClose(nil)
        }
        searchField.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(searchField)

        versionInboxButton.toolTip = "Inbox"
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

        for (button, action, tooltip) in [
            (discardButton, #selector(discardClicked), "Alle Änderungen an diesem Dokument zurücknehmen"),
            (saveButton, #selector(saveClicked), "Änderungen speichern (⌘S)"),
            (saveAndNextButton, #selector(saveAndNextClicked), "Speichern und das nächste Dokument öffnen")
        ] {
            button.toolTip = tooltip
            button.target = self
            button.action = action
            button.isHidden = true
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: RedesignTheme.topbarControlHeight).isActive = true
            detailRightStack.addArrangedSubview(button)
        }
        saveAndNextButton.setAccessibilityLabel(Self.saveAndNextTitle)

        for (pill, name, items) in [
            (neighboursPill, "Dokumente der Liste", [
                (prevDocButton, #selector(prevDocClicked), "Vorheriges Dokument"),
                (nextDocButton, #selector(nextDocClicked), "Nächstes Dokument")
            ]),
            (actionsPill, "Aktionen", [
                (previewWindowButton, #selector(previewWindowClicked), "Im PDF-Fenster öffnen"),
                (exportButton, #selector(exportClicked), "Laden und sichern (⌘E)"),
                (shareButton, #selector(shareClicked), "Teilen"),
                (trashButton, #selector(trashClicked), "In den Papierkorb verschieben"),
                (moreButton, #selector(moreClicked), "Weitere Aktionen")
            ])
        ] as [(SurfacePillGroupView, String, [(PillGroupItemButton, Selector, String)])] {
            pill.setAccessibilityLabel(name)
            pill.translatesAutoresizingMaskIntoConstraints = false
            for (button, action, tooltip) in items {
                button.toolTip = tooltip
                button.setAccessibilityLabel(tooltip)
                button.target = self
                button.action = action
                pill.addItem(button)
            }
            detailRightStack.addArrangedSubview(pill)
        }

        inspectorButton.toolTip = "Inspektor ein-/ausblenden (⌥⌘I)"
        inspectorButton.setAccessibilityLabel("Inspektor ein-/ausblenden")
        inspectorButton.target = self
        inspectorButton.action = #selector(inspectorClicked)
        inspectorButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(inspectorButton)

        for control in glassControls { control.becomeGlass() }

        let preferredSearchWidth = searchField.widthAnchor.constraint(equalToConstant: 260)
        preferredSearchWidth.priority = NSLayoutConstraint.Priority(rawValue: 260)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let h = RedesignTheme.topbarControlHeight
        let breadcrumbEnd = breadcrumb.trailingAnchor.constraint(equalTo: detailRightStack.leadingAnchor, constant: -12)
        breadcrumbEnd.priority = .defaultLow

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            // The fade ends a little below the bar.
            backdrop.heightAnchor.constraint(equalToConstant: GlassScrollEdge.height),

            // Left: History pill
            historyPill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            historyPill.centerYAnchor.constraint(equalTo: centerYAnchor),

            // Left: path of the document. It gets what the buttons leave and never widens the window.
            breadcrumb.leadingAnchor.constraint(equalTo: historyPill.trailingAnchor, constant: 12),
            breadcrumb.topAnchor.constraint(equalTo: topAnchor),
            breadcrumb.bottomAnchor.constraint(equalTo: bottomAnchor),
            breadcrumb.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            breadcrumbEnd,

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

            // As wide as its counterpart in the sidebar. It keeps to the right edge, below the mouse.
            inspectorButton.widthAnchor.constraint(equalToConstant: RedesignTheme.sidebarToggleWidth),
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
        viewTogglePill.selectedItem = state.displayMode == .grid ? gridButton : listButton
    }

    // MARK: - Actions & Popovers

    @objc private func historyBackClicked() { state.goBack() }
    @objc private func historyForwardClicked() { state.goForward() }
    @objc private func gridClicked() { state.displayMode = .grid }
    @objc private func listClicked() { state.displayMode = .list }
    @objc private func selectModeClicked() { state.toggleSelectionMode() }
    @objc private func connectClicked() { onConnectRequest() }
    @objc private func uploadClicked() { onUploadRequest() }
    @objc private func prevDocClicked() { state.openPreviousDocument() }
    @objc private func nextDocClicked() { state.openNextDocument() }
    @objc private func previewWindowClicked() { onDetailAction(.preview, previewWindowButton) }
    @objc private func exportClicked() { onDetailAction(.export, exportButton) }
    @objc private func shareClicked() { onDetailAction(.share, shareButton) }
    @objc private func trashClicked() { onDetailAction(.trash, trashButton) }
    @objc private func discardClicked() { onDetailAction(.discard, discardButton) }
    @objc private func saveClicked() { onDetailAction(.save, saveButton) }
    @objc private func saveAndNextClicked() { onDetailAction(.saveAndNext, saveAndNextButton) }
    /// The button stays highlighted while its menu is open.
    @objc private func moreClicked() {
        moreButton.isActiveState = true
        onDetailAction(.more, moreButton)
        moreButton.isActiveState = false
    }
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
        let pop = GlassPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.delegate = self
        uploadPopoverVC = vc
        uploadPopover = pop
        pop.show(relativeTo: uploadProgressPill.bounds, of: uploadProgressPill, preferredEdge: .maxY)
        vc.refresh()
    }

    /// The window of the open inbox and what its rows say.
    var demoInbox: (window: NSWindow?, rows: [String])? {
        versionInboxPopoverVC.map { ($0.view.window, $0.demoRows) }
    }

    func toggleInboxForDemo() { versionInboxClicked() }

    @objc private func versionInboxClicked() {
        if let pop = versionInboxPopover, pop.isShown {
            pop.performClose(nil)
            return
        }
        let vc = VersionInboxPopoverController(state: state) { [weak self] docID in
            self?.versionInboxPopover?.performClose(nil)
            self?.state.openDocumentDetail(byID: docID)
        }
        let pop = GlassPopover()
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
            let pop = GlassPopover()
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

    // MARK: - Checks in the Demo

    var demoSaveTitles: [String] {
        [discardButton, saveButton, saveAndNextButton].filter { !$0.isHiddenOrHasHiddenAncestor }.map { $0.title }
    }

    func openMoreMenuForDemo() { moreClicked() }

    /// Visible controls of an open document, from left to right.
    var demoInspectorButton: NSButton { inspectorButton }

    var demoDetailControls: [NSView] {
        [historyPill, breadcrumb, discardButton, saveButton, saveAndNextButton, neighboursPill, actionsPill, inspectorButton]
            .filter { !$0.isHiddenOrHasHiddenAncestor }
    }
}
