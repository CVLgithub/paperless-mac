import AppKit
import PaperlessCore
import Quartz

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let state: AppState

    private let rootView = CanvasRootView()
    private let sidebarVC: SidebarViewController
    private var sidebarWidthConstraint: NSLayoutConstraint?

    private let workspaceContainer = NSView()
    private let topBar: TopBarView

    // Pages are built when they are opened for the first time.
    private lazy var dashboardVC = DashboardViewController(
        state: state,
        onOpenDocument: { [weak self] doc in self?.state.openDocumentDetail(doc) },
        onPreviewDocument: { [weak self] doc in self?.openPreviewWindow(for: doc) },
        onExportDocument: { [weak self] doc in self?.exportDocument(doc) },
        onNavigate: { [weak self] dest in self?.state.selectDestination(dest) }
    )
    private lazy var filterBar = FilterBarView(
        state: state,
        onRequestSaveView: { [weak self] in self?.presentSaveViewDialog() }
    )
    private lazy var gridVC = DocumentGridViewController(
        state: state,
        onOpenDocument: { [weak self] doc in self?.state.openDocumentDetail(doc) },
        onPreviewDocument: { [weak self] doc in self?.openPreviewWindow(for: doc) },
        onExportDocument: { [weak self] doc in self?.exportDocument(doc) }
    )
    private lazy var listVC = DocumentListViewController(
        state: state,
        onOpenDocument: { [weak self] doc in self?.state.openDocumentDetail(doc) },
        onPreviewDocument: { [weak self] doc in self?.openPreviewWindow(for: doc) },
        onExportDocument: { [weak self] doc in self?.exportDocument(doc) }
    )
    private lazy var quickLook = QuickLookController(
        state: state, window: window, source: { [weak self] in self?.quickLookSource }
    )
    private lazy var bulkActionBar = BulkActionBarView(
        state: state,
        hostWindowProvider: { [weak self] in self?.window }
    )
    private lazy var detailVC: DocumentDetailViewController = {
        let controller = DocumentDetailViewController(
            state: state,
            studiumSectionBuilder: { [state = self.state, weak self] doc in
                StudiumDocumentEventView(
                    state: state,
                    document: doc,
                    hostWindowProvider: { self?.window }
                )
            }
        )
        controller.onEditingStateChange = { [weak self] in self?.topBar.showEditing($0) }
        return controller
    }()
    private lazy var tasksVC = TasksViewController(
        state: state,
        onOpenDocumentID: { [weak self] docID in self?.state.openDocumentDetail(byID: docID) }
    )
    private lazy var trashVC = TrashViewController(state: state)
    private lazy var managementVC = ManagementViewController(
        state: state,
        onOpenDocumentID: { [weak self] docID in self?.state.openDocumentDetail(byID: docID) }
    )
    private lazy var studiumCalendarVC = StudiumCalendarViewController(
        state: state,
        onOpenDocumentID: { [weak self] docID in self?.state.openDocumentDetail(byID: docID) },
        onOpenSettings: { [weak self] in self?.state.selectDestination(.studiumSettings) }
    )
    private lazy var studiumEventsVC = StudiumEventsViewController(
        state: state,
        onOpenDocumentID: { [weak self] docID in self?.state.openDocumentDetail(byID: docID) },
        onOpenSettings: { [weak self] in self?.state.selectDestination(.studiumSettings) }
    )
    private lazy var studiumProblemsVC = StudiumProblemsViewController(
        state: state,
        onOpenDocumentID: { [weak self] docID in self?.state.openDocumentDetail(byID: docID) },
        onOpenSettings: { [weak self] in self?.state.selectDestination(.studiumSettings) }
    )
    private lazy var studiumSettingsVC = StudiumSettingsViewController(state: state)
    private lazy var settingsVC = SettingsViewController(
        state: state,
        onConnectRequest: { [weak self] in self?.presentLoginSheet(showsCancel: true) },
        onLogoutRequest: { [weak self] in self?.handleLogout() },
        onDemoRequest: { [weak self] in self?.openDemo() },
        automaticUploads: automaticUploads
    )
    /// Set before the settings are opened. The app delegate keeps it.
    weak var automaticUploads: AutomaticUploads?

    private enum Page {
        case dashboard, documents, detail, tasks, trash, management
        case studiumCalendar, studiumEvents, studiumProblems, studiumSettings, settings

        /// Its contents scroll below the top bar. The others start where the bar ends.
        var runsBelowTopBar: Bool { self == .documents || self == .dashboard }
    }

    /// Pages stretch with the window only while they are shown. Hidden ones keep their size: they cost
    /// nothing when the window is resized, and their contents cannot keep it from getting narrower.
    private struct PageConstraints {
        let stretching: [NSLayoutConstraint]
        let width: NSLayoutConstraint
        let height: NSLayoutConstraint
    }

    private var pageViews: [Page: NSView] = [:]
    private var pageConstraints: [Page: PageConstraints] = [:]
    private var shownPage: Page?
    private let listWorkspace = ListWorkspaceView()
    private var documentViews: [DisplayMode: NSView] = [:]
    private var filterBarHeight: CGFloat = 0
    private var filterBarWidth: CGFloat = 0
    private var isUpdatingFilterBarMetrics = false
    private var bulkBarPresenter: FadingPresenter?

    // Overlays & Banners
    private let fileDropOverlay = FileDropOverlayView()
    private let toastBanner = ToastBannerView()
    private lazy var toastPresenter = FadingPresenter(toastBanner, travel: CGPoint(x: 0, y: -14))

    // Active Modal Sheet Controllers
    private var activeLoginController: LoginWindowController?

    var isSigningIn: Bool { activeLoginController != nil }

    private(set) lazy var importer = FileImporter(state: state, host: self)
    private var openDecisions = 0
    /// The account may change or the app may end in a moment.
    var isLeaving: Bool { openDecisions > 0 }

    private var isShowingUnauthorizedAlert = false
    /// The login expired while there was no window to say so.
    private var isUnauthorizedAlertDue = false
    /// The user wants to sign in again later, to go on with unsaved changes first.
    private var postponedLogin: PaperlessSession?
    /// Studium page + data version currently on screen; avoids refetching on unrelated state changes.
    private var shownStudiumKey: String?
    private var frameKeeper: WindowFrameKeeper?

    init(state: AppState) {
        self.state = state

        let window = EscHandlingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Paperless" // still used by the Window menu, Dock and Mission Control
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 960, height: 620)
        // It comes back when the app went on in the menu bar.
        window.isReleasedWhenClosed = false
        window.center()

        var openLoginClosure: (() -> Void)?
        var uploadRequestClosure: (([URL]) -> Void)?
        var detailActionClosure: ((DetailAction, NSView) -> Void)?

        self.sidebarVC = SidebarViewController(state: state)

        self.topBar = TopBarView(
            state: state,
            onConnectRequest: { openLoginClosure?() },
            onUploadRequest: { uploadRequestClosure?([]) },
            onDetailAction: { detailActionClosure?($0, $1) }
        )

        super.init(window: window)
        window.delegate = self

        window.onEscapeKey = { [weak self] in
            if self?.quickLook.close() == true { return true }
            if let state = self?.state, state.openDocument != nil {
                // What floats above the document goes first.
                if state.isInspectorFloating && state.isInspectorOpen {
                    state.isInspectorOpen = false
                } else {
                    state.closeDocumentDetail()
                }
                return true
            }
            if self?.state.isSelectionMode == true {
                self?.state.setSelectionMode(false)
                return true
            }
            return false
        }
        window.requestor = { [weak self] in self?.importer.requestor(forSendType: $0, returnType: $1) }
        window.onNavigateBack = { [weak self] in self?.state.goBack() }
        window.onNavigateForward = { [weak self] in self?.state.goForward() }
        window.onSkipInboxDocument = { [weak self] in
            guard let page = self?.pageForKeys, page.canGoOnInInbox else { return false }
            page.skipInboxDocument()
            return true
        }
        window.undoName = { [weak self] in self?.state.undo.nextName }
        window.onUndo = { [weak self] in
            // A key held down would take back everything there is.
            guard let state = self?.state, !state.inbox.isKeyRepeating else { return }
            state.undo.undoLast()
        }

        openLoginClosure = { [weak self] in self?.presentLoginSheet(showsCancel: true) }
        uploadRequestClosure = { [weak self] urls in
            self?.presentUploadDialog(initialURLs: urls)
        }
        detailActionClosure = { [weak self] in self?.perform($0, from: $1) }

        setupLayout()
        window.hidesSystemButtons = true
        setupGlobalDragIn()
        observeState()
        // The first page follows with the first state change: login, saved session and demo all cause one.
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The first showing, with the size and place of the last time. Not for pictures and measurements.
    func openWhereItWas() {
        WindowFrameMemory.shared.isEnabled = true
        // Otherwise the controller moves the window a little when it shows it.
        shouldCascadeWindows = false
        if let window = window { WindowFrameMemory.shared.restore(window, as: .main) }
        showWindow(nil)
        frameKeeper = window.map { WindowFrameKeeper($0, kind: .main) }
    }

    private func setupLayout() {
        guard let window = window else { return }
        window.contentView = rootView

        let sidebarView = sidebarVC.view
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(sidebarView)

        workspaceContainer.wantsLayer = true
        workspaceContainer.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(workspaceContainer)

        topBar.translatesAutoresizingMaskIntoConstraints = false
        workspaceContainer.addSubview(topBar)

        // Global Drag-In Overlay (covers entire window above everything)
        fileDropOverlay.isHidden = true
        fileDropOverlay.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(fileDropOverlay)

        // Toast banner, above the bulk bar and the bar of the viewer, where it covers no control.
        toastBanner.isHidden = true
        toastBanner.onDismiss = { [weak self] in self?.state.dismissToast() }
        toastBanner.onUndo = { [weak self] in self?.state.undoToastStep() }
        toastBanner.translatesAutoresizingMaskIntoConstraints = false
        workspaceContainer.addSubview(toastBanner)

        let sWidth = sidebarView.widthAnchor.constraint(equalToConstant: RedesignTheme.sidebarWidth)
        sidebarWidthConstraint = sWidth

        NSLayoutConstraint.activate([
            sidebarView.topAnchor.constraint(equalTo: rootView.topAnchor, constant: RedesignTheme.shellGap),
            sidebarView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: RedesignTheme.shellGap),
            sidebarView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -RedesignTheme.shellGap),
            sWidth,

            workspaceContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            workspaceContainer.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: RedesignTheme.shellGap),
            workspaceContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            workspaceContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            topBar.topAnchor.constraint(equalTo: workspaceContainer.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: RedesignTheme.topbarHeight),

            fileDropOverlay.topAnchor.constraint(equalTo: rootView.topAnchor),
            fileDropOverlay.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            fileDropOverlay.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            fileDropOverlay.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            toastBanner.centerXAnchor.constraint(equalTo: workspaceContainer.centerXAnchor),
            toastBanner.leadingAnchor.constraint(greaterThanOrEqualTo: workspaceContainer.leadingAnchor, constant: 16),
            toastBanner.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor, constant: -84)
        ])
    }

    // MARK: - Pages

    private var currentPage: Page {
        if state.openDocument != nil { return .detail }
        switch state.destination {
        case .dashboard: return .dashboard
        case .allDocuments, .inbox, .savedView, .tag, .correspondent, .documentType: return .documents
        case .tasks: return .tasks
        case .trash: return .trash
        case .manage: return .management
        case .studiumCalendar: return .studiumCalendar
        case .studiumEvents: return .studiumEvents
        case .studiumProblems: return .studiumProblems
        case .studiumSettings: return .studiumSettings
        case .settings: return .settings
        }
    }

    private func makeView(for page: Page) -> NSView {
        switch page {
        case .dashboard: return dashboardVC.view
        case .documents: return makeListWorkspace()
        case .detail: return detailVC.view
        case .tasks: return tasksVC.view
        case .trash: return trashVC.view
        case .management: return managementVC.view
        case .studiumCalendar: return studiumCalendarVC.view
        case .studiumEvents: return studiumEventsVC.view
        case .studiumProblems: return studiumProblemsVC.view
        case .studiumSettings: return studiumSettingsVC.view
        case .settings: return settingsVC.view
        }
    }

    /// Only a real page change touches visibility: hiding a view takes the focus from its fields.
    private func show(_ page: Page) {
        guard page != shownPage else { return }
        if let old = shownPage, let view = pageViews[old] {
            view.isHidden = true
            setStretching(false, old, view)
        }
        shownPage = page
        topBar.hasContentBelow = page.runsBelowTopBar
        if let view = pageViews[page] {
            setStretching(true, page, view)
            view.isHidden = false
            if page == .documents, listWorkspace.bounds.width > 100,
               abs(listWorkspace.bounds.width - filterBarWidth) > 0.5 {
                updateFilterBarMetrics()
            }
            return
        }
        let view = makeView(for: page)
        pageViews[page] = view
        view.isHidden = false
        view.translatesAutoresizingMaskIntoConstraints = false
        // Place pages below topBar so that documents and home page can glide under its glass (X5).
        workspaceContainer.addSubview(view, positioned: .below, relativeTo: topBar)
        let topAnchorTarget = page.runsBelowTopBar ? workspaceContainer.topAnchor : topBar.bottomAnchor
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchorTarget),
            view.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor)
        ])
        let constraints = PageConstraints(
            stretching: [
                view.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor)
            ],
            width: view.widthAnchor.constraint(equalToConstant: 0),
            height: view.heightAnchor.constraint(equalToConstant: 0)
        )
        pageConstraints[page] = constraints
        NSLayoutConstraint.activate(constraints.stretching)
    }

    private func setStretching(_ isStretching: Bool, _ page: Page, _ view: NSView) {
        guard let constraints = pageConstraints[page] else { return }
        if isStretching {
            NSLayoutConstraint.deactivate([constraints.width, constraints.height])
            NSLayoutConstraint.activate(constraints.stretching)
            // The window may have another size now than when the page was last seen.
            if abs(view.frame.width - workspaceContainer.bounds.width) > 0.5 { workspaceContainer.layoutSubtreeIfNeeded() }
        } else if view.frame.width > 100 { // otherwise it has never been laid out
            constraints.width.constant = view.frame.width
            constraints.height.constant = view.frame.height
            NSLayoutConstraint.deactivate(constraints.stretching)
            NSLayoutConstraint.activate([constraints.width, constraints.height])
        }
    }

    /// X5: Full-height grid/list scroll view glides underneath `topBar`; `filterBar` tracks
    /// scroll position via manual frame updates (no second scroll view, no Auto Layout during scroll).
    private func makeListWorkspace() -> NSView {
        listWorkspace.wantsLayer = true
        listWorkspace.onWidthChanged = { [weak self] _ in
            self?.updateFilterBarMetrics()
        }

        filterBar.translatesAutoresizingMaskIntoConstraints = true
        filterBar.onHeightMayHaveChanged = { [weak self] in
            self?.updateFilterBarMetrics()
        }
        filterBar.scrollForwardTarget = { [weak self] in
            self?.activeDocumentScrollView
        }
        listWorkspace.addSubview(filterBar)
        return listWorkspace
    }

    private var activeDocumentScrollView: NSScrollView? {
        if state.displayMode == .grid {
            return documentViews[.grid] != nil ? gridVC.contentScrollView : nil
        }
        return documentViews[.list] != nil ? listVC.contentScrollView : nil
    }

    private var activeDocumentScrollOffset: CGFloat {
        if state.displayMode == .grid {
            return documentViews[.grid] != nil ? gridVC.currentScrollOffset : 0
        }
        return documentViews[.list] != nil ? listVC.currentScrollOffset : 0
    }

    /// - Returns: Whether another view was shown until now.
    @discardableResult
    private func showDocumentView(_ mode: DisplayMode) -> Bool {
        let isSwitch = documentViews.contains { $0.key != mode && !$0.value.isHidden }
        for (other, view) in documentViews where other != mode { view.setIsHidden(true) }
        if let view = documentViews[mode] {
            view.setIsHidden(false)
            if filterBarHeight > 0 {
                let inset = RedesignTheme.topbarHeight + filterBarHeight
                if mode == .grid { gridVC.setTopInset(inset) } else { listVC.setTopInset(inset) }
            }
            positionFilterBar(forScrollOffset: activeDocumentScrollOffset)
            return isSwitch
        }
        let view: NSView
        if mode == .grid {
            view = gridVC.view
            gridVC.quickLook = quickLook
            gridVC.onScrollOffsetChanged = { [weak self] offset in
                guard self?.state.displayMode == .grid else { return }
                self?.positionFilterBar(forScrollOffset: offset)
            }
        } else {
            view = listVC.view
            listVC.quickLook = quickLook
            listVC.onScrollOffsetChanged = { [weak self] offset in
                guard self?.state.displayMode == .list else { return }
                self?.positionFilterBar(forScrollOffset: offset)
            }
        }
        documentViews[mode] = view
        view.translatesAutoresizingMaskIntoConstraints = false
        listWorkspace.addSubview(view, positioned: .below, relativeTo: filterBar)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: listWorkspace.topAnchor),
            view.leadingAnchor.constraint(equalTo: listWorkspace.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: listWorkspace.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: listWorkspace.bottomAnchor)
        ])
        if filterBarHeight > 0 {
            let inset = RedesignTheme.topbarHeight + filterBarHeight
            if mode == .grid { gridVC.setTopInset(inset) } else { listVC.setTopInset(inset) }
        }
        return isSwitch
    }

    private func updateFilterBarMetrics() {
        guard !isUpdatingFilterBarMetrics, pageViews[.documents] != nil else { return }
        let sidebar = state.isSidebarCollapsed ? RedesignTheme.sidebarCollapsedWidth : RedesignTheme.sidebarWidth
        let fallbackWidth = max(320, (window?.contentView?.bounds.width ?? 1320) - sidebar - 2 * RedesignTheme.shellGap)
        let width = listWorkspace.bounds.width > 100 ? listWorkspace.bounds.width : fallbackWidth
        isUpdatingFilterBarMetrics = true
        let height = filterBar.fittingHeight(forWidth: width)
        isUpdatingFilterBarMetrics = false

        let changed = abs(height - filterBarHeight) > 0.5 || abs(width - filterBarWidth) > 0.5
        filterBarHeight = height
        filterBarWidth = width
        if changed {
            let inset = RedesignTheme.topbarHeight + height
            if documentViews[.grid] != nil { gridVC.setTopInset(inset) }
            if documentViews[.list] != nil { listVC.setTopInset(inset) }
        }
        positionFilterBar(forScrollOffset: activeDocumentScrollOffset)
    }

    private func positionFilterBar(forScrollOffset scrollOffset: CGFloat) {
        let height = filterBarHeight
        guard height > 0 else { return }
        let y = RedesignTheme.topbarHeight - scrollOffset
        if y + height <= 0 {
            if !filterBar.isHidden { filterBar.isHidden = true }
            return
        }
        if filterBar.isHidden { filterBar.isHidden = false }
        let target = NSRect(
            x: 0,
            y: listWorkspace.roundedToPixel(y),
            width: filterBarWidth,
            height: height
        )
        if filterBar.frame != target {
            filterBar.frame = target
        }
    }

    /// Pages with documents that can be picked for the bar.
    private var hasPickableDocuments: Bool { currentPage == .documents || currentPage == .dashboard }

    private func refreshBulkBar() {
        guard hasPickableDocuments, state.isSelectionMode, !state.selectedDocumentIDs.isEmpty else {
            bulkBarPresenter?.setVisible(false)
            return
        }
        if bulkBarPresenter == nil {
            bulkActionBar.isHidden = true
            bulkActionBar.translatesAutoresizingMaskIntoConstraints = false
            workspaceContainer.addSubview(bulkActionBar, positioned: .below, relativeTo: toastBanner)
            NSLayoutConstraint.activate([
                bulkActionBar.centerXAnchor.constraint(equalTo: workspaceContainer.centerXAnchor),
                bulkActionBar.leadingAnchor.constraint(greaterThanOrEqualTo: workspaceContainer.leadingAnchor, constant: 12),
                bulkActionBar.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor, constant: -16)
            ])
            bulkBarPresenter = FadingPresenter(bulkActionBar, travel: CGPoint(x: 0, y: -18))
            updateCompactModes()
        }
        bulkActionBar.refresh()
        bulkBarPresenter?.setVisible(true)
    }

    private func setupGlobalDragIn() {
        // Documents of the app itself that are not loaded yet are promised, not named by a path.
        rootView.registerForDraggedTypes(
            [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        )
        let documentDrop = DocumentDrop(state: state, sidebar: sidebarVC) { [weak self] in self?.window }
        rootView.documentDrop = documentDrop
        state.documentActions.onDragEnd = { [weak documentDrop] in documentDrop?.leave() }
        rootView.mayDropFiles = { [weak self] in
            guard let self = self else { return false }
            return (self.state.isDemoMode || self.state.session != nil) && self.window?.attachedSheet == nil
        }
        rootView.onDragEnteredFiles = { [weak self] urls in
            self?.fileDropOverlay.showDropHighlight(fileCount: urls.count)
        }
        rootView.onDragExitedFiles = { [weak self] in
            self?.fileDropOverlay.hideDropHighlight()
        }
        rootView.onDroppedFiles = { [weak self] urls in
            self?.fileDropOverlay.hideDropHighlight()
            guard !urls.isEmpty else { return }
            self?.presentUploadDialog(initialURLs: urls)
        }
    }

    private func observeState() {
        state.inbox.onEnding = { [weak self] in self?.tellInboxEnding($0) }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(stateDidChange),
            name: .paperlessStateDidChange,
            object: state
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionUnauthorized),
            name: .paperlessUnauthorized,
            object: state
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(toastDidChange),
            name: .paperlessToastDidChange,
            object: state
        )
    }

    @objc private func stateDidChange(_ notification: Notification) {
        refresh(notification.stateChange)
    }

    @objc private func toastDidChange() {
        if let msg = state.toastMessage, !msg.isEmpty {
            let offersUndo = state.toastStep != nil
            toastBanner.show(message: msg, isError: state.toastIsError, offersUndo: offersUndo)
            toastPresenter.setVisible(true)
            let speaker: NSResponder = NSApp.keyWindow ?? toastBanner
            NSAccessibility.post(element: speaker, notification: .announcementRequested, userInfo: [
                .announcement: offersUndo ? "\(msg) Rückgängig mit Befehl Z." : msg, .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        } else {
            toastPresenter.setVisible(false)
        }
    }

    func windowDidResize(_ notification: Notification) {
        updateCompactModes()
    }

    private func setFullScreenChrome(_ fullScreen: Bool) {
        sidebarVC.showsWindowButtons = !fullScreen
        (window as? EscHandlingWindow)?.hidesSystemButtons = !fullScreen
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        setFullScreenChrome(true)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        setFullScreenChrome(false)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        setFullScreenChrome(false)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return confirmDiscardingChanges()
    }

    /// The app may go on in the menu bar, but the preview belongs to the list in the window.
    func windowWillClose(_ notification: Notification) { quickLook.close() }

    func windowDidBecomeKey(_ notification: Notification) {
        guard isUnauthorizedAlertDue else { return }
        isUnauthorizedAlertDue = false
        if state.isSessionExpired { sessionUnauthorized() }
    }

    func confirmDiscardingChanges() -> Bool {
        return state.openDocument == nil || pageViews[.detail] == nil || detailVC.confirmDiscardingChanges()
    }

    /// Typed or drawn in any window but not on the server yet, an original still to be deleted, or a scan the
    /// server has not made a document of yet.
    private var hasOpenWork: Bool {
        hasOpenInput || state.pendingOriginalDeletions > 0 || importer.hasOpenUploads
    }

    private var hasOpenInput: Bool {
        PreviewWindowManager.shared.hasUnsavedChanges
            || (state.openDocument != nil && pageViews[.detail] != nil && detailVC.hasOpenInput)
    }

    /// Nothing may change by itself now: there is open input, or a dialog waits for an answer.
    var isBusyWithInput: Bool {
        hasOpenInput || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
    }

    /// The one question before everything closes: quitting, signing out, the demo, another server or a
    /// new login. `completion` gets `true` if nothing is left to lose; it runs later if something has to
    /// be saved first.
    func confirmLeaving(completion: @escaping (Bool) -> Void) {
        openDecisions += 1
        let completion: (Bool) -> Void = { [weak self] mayLeave in
            completion(mayLeave)
            guard let self = self else { return }
            self.openDecisions -= 1
            self.importer.offerSoon()
        }
        // The PDF windows come first: saving there takes a moment, and only the form of the main
        // window forgets its changes as soon as they are discarded.
        PreviewWindowManager.shared.confirmDiscardingChanges { [weak self] isResolved in
            guard isResolved, let self = self else {
                completion(isResolved)
                return
            }
            let mayLeave = self.confirmAbortingUploads() && self.confirmKeepingOriginals() && self.confirmDiscardingChanges()
            // Closing the last window ends the app: whoever stays after all wants to see it again.
            if !mayLeave, self.window?.isVisible == false { self.window?.makeKeyAndOrderFront(nil) }
            completion(mayLeave)
        }
    }

    /// Uploads end with the app, and the files then are missing on the server.
    private func confirmAbortingUploads() -> Bool {
        guard !state.isDemoMode, let text = RunningUploads.question(count: state.unfinishedUploadCount) else { return true }
        let question = ConfirmDialog.Question(
            title: text.title, message: text.message,
            confirmTitle: "Warten", cancelTitle: nil, sideTitle: "Trotzdem gehen", icon: .warning
        )
        return ConfirmDialog.askAndWait(question, in: window) == .side
    }

    /// Split or merged documents whose originals wait for the server before they go to the trash.
    private func confirmKeepingOriginals() -> Bool {
        let count = state.pendingOriginalDeletions
        guard count > 0 else { return true }
        let question = ConfirmDialog.Question(
            title: count == 1 ? "Das Original wird noch nicht gelöscht" : "\(count) Originale werden noch nicht gelöscht",
            message: "Der Server verarbeitet noch, was daraus geworden ist. Erst danach "
                + (count == 1
                    ? "kommt das Original in den Papierkorb. Wenn du jetzt gehst, bleibt es erhalten und du musst es selbst löschen."
                    : "kommen sie in den Papierkorb. Wenn du jetzt gehst, bleiben sie erhalten und du musst sie selbst löschen."),
            confirmTitle: "Warten", cancelTitle: nil, sideTitle: "Trotzdem gehen", icon: .warning
        )
        return ConfirmDialog.askAndWait(question, in: window) == .side
    }

    var canSaveCurrentDocument: Bool {
        state.openDocument != nil && pageViews[.detail] != nil && detailVC.canSaveCurrentDocument
    }

    func saveCurrentDocument() {
        guard state.openDocument != nil, pageViews[.detail] != nil else { return }
        detailVC.saveCurrentDocument()
    }

    // MARK: - Commands of the Menus

    /// The window may be closed while the item in the menu bar keeps the app running.
    var isShown: Bool { window?.isVisible == true }

    /// A dialog has to be answered first.
    var isBlocked: Bool { window?.attachedSheet != nil }

    /// Also if the window is in the Dock or was closed.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The page of the open document, as long as it can be seen.
    var shownDetail: DocumentDetailViewController? {
        isShown && state.openDocument != nil && pageViews[.detail] != nil ? detailVC : nil
    }

    var shownCalendar: StudiumCalendarViewController? {
        isShown && currentPage == .studiumCalendar && pageViews[.studiumCalendar] != nil ? studiumCalendarVC : nil
    }

    /// What can be done with the selected documents, as long as some are selected.
    var selectionActions: BulkActionBarView? {
        isShown && hasPickableDocuments && !state.selectedDocumentIDs.isEmpty ? bulkActionBar : nil
    }

    func go(to destination: SidebarDestination) {
        bringToFront()
        state.selectDestination(destination)
    }

    func openDocument(id: Int) {
        bringToFront()
        state.openDocumentDetail(byID: id)
    }

    func showCalendar(on day: Date, selecting eventID: Int? = nil) {
        bringToFront()
        let isOpen = shownCalendar != nil
        if !isOpen {
            state.selectDestination(.studiumCalendar)
            // The user may want to stay with unsaved changes.
            guard currentPage == .studiumCalendar else { return }
        }
        studiumCalendarVC.show(day: day, selecting: eventID)
        // A page that is just being opened loads by itself.
        if isOpen { studiumCalendarVC.refresh() }
    }

    func perform(_ action: DetailAction) { perform(action, from: topBar.shareAnchor) }
    /// The page of the open document, as long as no other window has the keyboard.
    var pageForKeys: DocumentDetailViewController? {
        state.openDocument != nil && pageViews[.detail] != nil && window?.isKeyWindow == true ? detailVC : nil
    }

    private func tellInboxEnding(_ ending: InboxEnding) {
        let question = ConfirmDialog.Question(
            title: ending.title, message: ending.message, confirmTitle: ending.offer?.title ?? "Fertig",
            cancelTitle: ending.offer == nil ? nil : "Fertig", icon: .checkCircle
        )
        ConfirmDialog.ask(question, in: window) { [weak self] answer in
            if answer == .confirm, let offer = ending.offer { self?.state.inbox.accept(offer) }
        }
    }

    /// Buttons in the header that belong to the open document (D9).
    private func perform(_ action: DetailAction, from button: NSView) {
        guard let document = state.openDocument, pageViews[.detail] != nil else { return }
        switch action {
        case .preview: openPreviewWindow(for: document)
        case .export: exportDocument(document)
        default: detailVC.perform(action, from: button)
        }
    }

    func openPreviewWindow(for document: PaperlessDocument) {
        PreviewWindowManager.shared.open(document: document, state: state)
    }

    // MARK: - Quick Look

    var canPreview: Bool { isShown && quickLook.canToggle }
    func togglePreview() { quickLook.toggle() }

    private var quickLookSource: QuickLookSource? {
        guard currentPage == .documents, documentViews[state.displayMode] != nil else { return nil }
        return state.displayMode == .grid ? gridVC : listVC
    }

    // The one place in the app that controls the window: it is behind everything that can have the focus.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { quickLook.canTakeControl(of: panel) }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { quickLook.beginControl(of: panel) }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { quickLook.endControl(of: panel) }

    private func updateCompactModes() {
        let sidebar = state.isSidebarCollapsed ? RedesignTheme.sidebarCollapsedWidth : RedesignTheme.sidebarWidth
        let width = (window?.contentView?.bounds.width ?? 0) - sidebar - 2 * RedesignTheme.shellGap
        guard width > 0 else { return }
        if let windowWidth = window?.contentView?.bounds.width { state.setWindowWidth(windowWidth) }
        topBar.updateCompactMode(availableWidth: width)
        if bulkBarPresenter != nil { bulkActionBar.updateCompactMode(availableWidth: width) }
    }

    @objc private func sessionUnauthorized() {
        // Several parallel requests usually fail at once; ask only a single time.
        guard !isShowingUnauthorizedAlert, activeLoginController == nil, let expired = state.session else { return }
        guard let win = window else { return }
        // Without a window the item in the menu bar tells it.
        guard win.isVisible else {
            isUnauthorizedAlertDue = true
            return
        }
        // Signing out would throw them away. They stay until there is a new login or the user gives them up.
        let keepsWork = hasOpenWork
        if keepsWork, postponedLogin == expired { return }
        isShowingUnauthorizedAlert = true
        var question = ConfirmDialog.Question(
            title: "Anmeldung abgelaufen",
            message: "Das gespeicherte Token wurde vom Server abgelehnt. Bitte melde dich erneut an.",
            confirmTitle: "Neu anmelden", cancelTitle: "Demo-Ansicht", icon: .lock
        )
        if keepsWork {
            question.message = "Das gespeicherte Token wurde vom Server abgelehnt. Was du noch nicht gespeichert hast, bleibt "
                + "erhalten, wenn du dich mit demselben Konto wieder anmeldest. Bearbeitete PDFs kannst du auch als Datei "
                + "sichern, wenn du ihr Fenster schließt."
            question.cancelTitle = "Später"
        }
        ConfirmDialog.ask(question, in: win) { [weak self] answer in
            guard let self = self else { return }
            self.isShowingUnauthorizedAlert = false
            guard self.state.session == expired else { return }
            if keepsWork, answer != .confirm {
                self.postponedLogin = expired
                self.state.showToast("Zum Speichern musst du dich neu anmelden (⌘L).", isError: true)
            } else if self.hasOpenWork, answer == .confirm {
                self.presentLoginSheet(showsCancel: true)
            } else {
                // Without changes this goes through at once. They may have come up during the question.
                self.confirmLeaving { [weak self] isResolved in
                    guard let self = self else { return }
                    guard isResolved else {
                        self.postponedLogin = expired
                        return
                    }
                    self.state.logout()
                    if answer == .confirm {
                        self.presentLoginSheet(showsCancel: false)
                    } else {
                        self.state.activateDemoMode()
                    }
                }
            }
        }
    }

    /// Shows the current state right now, without waiting for the next pass of the run loop.
    func refreshAllUI() {
        state.flushPendingChanges()
        refresh(.all)
    }

    // Changes a part of the window does not show. Everything else reaches it.
    private static let sidebarIgnores: StateChange = [
        .documents, .selection, .listStatus, .filters, .badges, .uploads, .versionInbox
    ]
    private static let topBarIgnores: StateChange = [.badges, .trash, .counters, .studium]
    private static let documentsIgnore: StateChange = [.tasks, .uploads, .trash, .counters, .studium]
    private static let detailIgnores: StateChange = [
        .selection, .listStatus, .badges, .tasks, .uploads, .trash, .versionInbox
    ]
    private static let otherPagesIgnore: StateChange = [.selection, .badges, .uploads, .versionInbox]
    /// Its cards show badges, and which of them are picked.
    private static let dashboardIgnores: StateChange = [.uploads]

    private func refresh(_ change: StateChange) {
        let trace = isSidebarWidthOutdated ? LayoutTrace(of: workspaceContainer) : nil
        let formerSidebarWidth = updateSidebarWidth()
        updateCompactModes()

        let page = currentPage
        let formerPage = shownPage
        let isNewPage = page != formerPage
        let openedCard = isNewPage && page == .detail ? cardFrameOfOpenDocument() : nil
        if page != .detail, pageViews[.detail] != nil { detailVC.resetIfClosed() }
        show(page)

        if isNewPage || !Self.sidebarIgnores.isSuperset(of: change) { sidebarVC.refresh() }
        if isNewPage || !Self.topBarIgnores.isSuperset(of: change) { topBar.refresh() }

        // A page that was hidden has missed changes.
        func concerns(_ ignored: StateChange) -> Bool { isNewPage || !ignored.isSuperset(of: change) }

        switch page {
        case .detail:
            if concerns(Self.detailIgnores) { detailVC.refresh() }
        case .documents:
            if concerns(Self.documentsIgnore) { refreshDocumentsPage(isNewPage: isNewPage) }
        case .dashboard:
            if concerns(Self.dashboardIgnores) { dashboardVC.refresh() }
        case .tasks:
            if concerns(Self.otherPagesIgnore) { tasksVC.refresh() }
        case .trash:
            if concerns(Self.otherPagesIgnore) { trashVC.refresh() }
        case .management:
            if concerns(Self.otherPagesIgnore) { managementVC.refresh() }
        case .settings:
            if concerns(Self.otherPagesIgnore) { settingsVC.refresh() }
            if isNewPage { settingsVC.updateStorage() }
        case .studiumCalendar, .studiumEvents, .studiumProblems, .studiumSettings:
            break
        }
        refreshBulkBar()
        refreshStudiumPage(page)
        quickLook.listDidChange()

        let title = (state.openDocument?.displayTitle ?? state.pageTitle) + " — Paperless"
        if window?.title != title { window?.title = title }

        if let formerWidth = formerSidebarWidth { animateSidebar(from: formerWidth, trace) }
        if page == .detail, isNewPage {
            detailVC.arrive(from: openedCard)
        } else if isNewPage, formerPage != nil, let view = pageViews[page] {
            Motion.arrive(view)
        }
    }

    /// Where a document is about to be opened from, as long as its card is still in sight.
    private func cardFrameOfOpenDocument() -> NSRect? {
        guard let id = state.openDocument?.id, !Motion.isReduced else { return nil }
        switch shownPage {
        case .documents? where state.displayMode == .grid && documentViews[.grid] != nil: return gridVC.cardFrame(ofDocument: id)
        case .dashboard?: return dashboardVC.cardFrame(ofDocument: id)
        default: return nil
        }
    }

    private func refreshDocumentsPage(isNewPage: Bool) {
        let isSwitch = showDocumentView(state.displayMode)
        filterBar.refresh()
        if filterBarHeight == 0 {
            updateFilterBarMetrics()
        }
        if state.displayMode == .grid {
            gridVC.refresh()
        } else {
            listVC.refresh()
        }
        positionFilterBar(forScrollOffset: activeDocumentScrollOffset)
        if isSwitch, !isNewPage, let view = documentViews[state.displayMode] { Motion.arrive(view) }
    }

    /// Study pages fetch their data themselves, when they are opened and when it has changed.
    private func refreshStudiumPage(_ page: Page) {
        let key = page == .detail ? nil : "\(state.destination)|\(state.studiumDataVersion)"
        guard key != shownStudiumKey else { return }
        shownStudiumKey = key
        switch page {
        case .studiumCalendar: studiumCalendarVC.refresh()
        case .studiumEvents: studiumEventsVC.refresh()
        case .studiumProblems: studiumProblemsVC.refresh()
        case .studiumSettings: studiumSettingsVC.refresh()
        default: break
        }
    }

    private var sidebarWidth: CGFloat {
        state.isSidebarCollapsed ? RedesignTheme.sidebarCollapsedWidth : RedesignTheme.sidebarWidth
    }

    private var isSidebarWidthOutdated: Bool { sidebarWidthConstraint.map { $0.constant != sidebarWidth } ?? false }

    /// Returns the former width if it was changed.
    private func updateSidebarWidth() -> CGFloat? {
        let width = sidebarWidth
        guard let constraint = sidebarWidthConstraint, constraint.constant != width else { return nil }
        let formerWidth = constraint.constant
        constraint.constant = width
        return formerWidth
    }

    /// The new layout is in place already; sidebar and page glide there from the old one.
    private func animateSidebar(from formerWidth: CGFloat, _ trace: LayoutTrace?) {
        guard let window = window, window.isVisible, !Motion.isReduced else { return }
        window.layoutIfNeeded()
        sidebarVC.animateWidth(from: formerWidth)
        trace?.glide(with: .shell)
    }

    func focusSearchField() {
        if state.openDocument != nil {
            state.closeDocumentDetail()
            // It stays open if the user wants to go on with unsaved changes.
            guard state.openDocument == nil else { return }
        }
        topBar.focusSearch()
    }

    func printCurrentDocument() {
        if state.openDocument != nil, pageViews[.detail] != nil {
            detailVC.printCurrentDocument()
        }
    }

    func presentUploadDialog(initialURLs: [URL] = []) {
        importer.show(ImportDelivery(files: initialURLs.map { ImportFile(url: $0) }))
    }

    func presentSaveViewDialog() {
        guard let window = window else { return }
        SaveViewDialogController(
            state: state, editingView: nil, initialFilterRules: state.currentFilterRules()
        ) { _ in }.present(from: window)
    }

    func presentLoginSheet(showsCancel: Bool) {
        guard let parent = window else { return }
        let loginWC = LoginWindowController(
            state: state,
            showsCancel: showsCancel,
            onAuthenticated: { [weak self] session, formerToken in
                self?.activeLoginController = nil
                self?.activate(session, formerToken: formerToken)
            },
            onOpenDemo: { [weak self] in
                self?.activeLoginController = nil
                self?.openDemo()
            }
        )
        activeLoginController = loginWC
        if let sheetWindow = loginWC.window {
            parent.beginSheet(sheetWindow) { [weak self] _ in
                self?.activeLoginController = nil
            }
        }
    }

    /// Shows the account that has just signed in. The same one as before finds its unsaved changes again;
    /// for another one they have to be given up first, they must never be saved there.
    private func activate(_ session: PaperlessSession, formerToken: String?) {
        if hasOpenWork, state.renewSession(session) {
            state.showToast("Wieder angemeldet. Alles Angefangene ist noch da.")
            return
        }
        confirmLeaving { [weak self] isResolved in
            guard let self = self else { return }
            if isResolved {
                self.state.activateLiveSession(session)
                return
            }
            // The former account stays, also for the next start of the app.
            if let token = formerToken {
                try? self.state.tokenStore.saveToken(token, forServer: session.serverURL)
            } else {
                self.state.tokenStore.deleteToken(forServer: session.serverURL)
            }
            self.state.showToast("Das Konto wurde nicht gewechselt.")
        }
    }

    func openDemo() {
        confirmLeaving { [weak self] isResolved in
            if isResolved { self?.state.activateDemoMode() }
        }
    }

    func handleLogout() {
        confirmLeaving { [weak self] isResolved in
            guard isResolved, let self = self else { return }
            self.state.logout()
            self.presentLoginSheet(showsCancel: false)
        }
    }

    /// - Parameter host: The window that asks for the place; without one this window.
    func exportDocument(
        _ document: PaperlessDocument, from host: NSWindow? = nil, message: String = "Dokument exportiert."
    ) {
        guard let win = host ?? window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FilenameBuilder.suggestedFilename(for: document)
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: win) { [weak self] response in
            guard response == .OK, let destURL = panel.url, let self = self else { return }
            DragFileManager.shared.export(document, state: self.state, to: destURL) { result in
                switch result {
                case .success:
                    self.state.showToast(message)
                case .failure(.copy(let error)):
                    self.presentErrorAlert(title: "Export fehlgeschlagen", message: error.localizedDescription, in: win)
                case .failure(.download(let error)):
                    self.presentErrorAlert(title: "Download fehlgeschlagen", message: error.userMessage, in: win)
                }
            }
        }
    }

    private func presentErrorAlert(title: String, message: String, in host: NSWindow? = nil) {
        guard let win = host?.isVisible == true ? host : window else { return }
        ConfirmDialog.tell(title, message: message, icon: .warning, in: win)
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )
    }

    /// The top bar reaches into the area of the invisible title bar, which must not swallow clicks.
    private func checkClicksAtTopEdge() -> Bool {
        guard let window = window else { return false }
        state.displayMode = .list
        refreshAllUI()
        window.layoutIfNeeded()
        let button = topBar.gridToggle
        // 2 pt below the button's upper edge, well inside the title bar
        let local = NSPoint(x: button.bounds.midX, y: button.isFlipped ? 2 : button.bounds.maxY - 2)
        let point = button.convert(local, to: nil)
        guard let down = mouseEvent(.leftMouseDown, at: point), let up = mouseEvent(.leftMouseUp, at: point) else {
            return false
        }
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        print("Point \(point), content layout \(window.contentLayoutRect)")
        return state.displayMode == .grid
    }

    /// ⌘← and ⌘→ the way the keyboard sends them: arrow keys carry two more flags.
    private func checkHistoryKeys() -> Bool {
        guard let window = window else { return false }
        func press(_ keyCode: UInt16, _ characters: String) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ) else { return }
            _ = window.performKeyEquivalent(with: event)
        }
        let start = state.destination
        let other: SidebarDestination = start == .tasks ? .trash : .tasks
        state.selectDestination(other)
        window.makeFirstResponder(nil)
        press(123, "\u{F702}")
        let isBack = state.destination == start
        press(124, "\u{F703}")
        return isBack && state.destination == other
    }

    /// Removes and brings back invented documents, so that rows, cards and whole groups come and go.
    private func checkPartialUpdates(in modes: [DisplayMode], completion: @escaping (Bool) -> Void) {
        guard let mode = modes.first else {
            completion(true)
            return
        }
        let state = self.state
        state.displayMode = mode
        state.flushPendingChanges()
        let before = state.documents.map { $0.id }
        let firstGroup = state.groupedDocuments.first?.documents.map { $0.id } ?? []
        let single = state.groupedDocuments.last?.documents.dropFirst().first?.id

        func isCurrent(_ step: String, _ expected: [Int]) -> Bool {
            state.flushPendingChanges()
            window?.layoutIfNeeded()
            let shows = mode == .grid ? gridVC.showsCurrentDocuments : listVC.showsCurrentDocuments
            let ok = shows && state.documents.map { $0.id }.sorted() == expected.sorted()
            if !ok { print("Partial update failed: \(mode.rawValue), \(step)") }
            return ok
        }
        func wait(_ next: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: next)
        }

        guard let removed = single, !firstGroup.isEmpty, isCurrent("start", before) else {
            completion(false)
            return
        }
        state.deleteDocument(id: removed) { _ in }
        wait {
            let oneLess = isCurrent("one document less", before.filter { $0 != removed })
            firstGroup.forEach { state.deleteDocument(id: $0) { _ in } }
            wait {
                let groupLess = isCurrent(
                    "first group gone",
                    before.filter { $0 != removed && !firstGroup.contains($0) }
                )
                state.restoreFromTrash(documentIds: firstGroup + [removed]) { _ in }
                wait {
                    let restored = isCurrent("all back", before)
                    guard oneLess, groupLess, restored else {
                        completion(false)
                        return
                    }
                    self.checkPartialUpdates(in: Array(modes.dropFirst()), completion: completion)
                }
            }
        }
    }

    /// Clicks filter pills the way the mouse does and compares with the rules of the web interface.
    private func checkFilterPills() -> Bool {
        let types = state.documentTypes.map { $0.id }
        guard types.count >= 2 else { return false }

        func click(_ id: Int, right: Bool = false) {
            refreshAllUI()
            window?.layoutIfNeeded()
            guard let point = filterBar.pointOnPill(documentType: id),
                  let down = mouseEvent(right ? .rightMouseDown : .leftMouseDown, at: point),
                  let up = mouseEvent(right ? .rightMouseUp : .leftMouseUp, at: point) else {
                print("Filter pill \(id) cannot be clicked")
                return
            }
            window?.sendEvent(down)
            window?.sendEvent(up)
        }
        func isRight(_ step: String, _ expected: QuickFilter) -> Bool {
            let ok = state.documentTypeFilter == expected
            if !ok { print("Filter pills failed: \(step), \(state.documentTypeFilter)") }
            return ok
        }

        state.clearDocumentTypeFilters()
        gridVC.scrollToTop()
        click(types[0], right: true)
        var ok = isRight("right click excludes", QuickFilter(excluded: [types[0]]))
        click(types[1])
        ok = isRight("click excludes as well", QuickFilter(excluded: [types[0], types[1]])) && ok
        click(types[0], right: true)
        click(types[1])
        ok = isRight("both are back", QuickFilter()) && ok
        click(types[0])
        ok = isRight("click filters", QuickFilter(selected: [types[0]])) && ok
        click(types[0])
        ok = isRight("second click excludes", QuickFilter(excluded: [types[0]])) && ok
        click(types[0])
        return isRight("third click resets", QuickFilter()) && ok
    }

    /// Filters, favourites and sections of the sidebar in their less common states.
    private func captureFiltersAndSidebar(snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void) {
        var arePillsRight = false
        var areRowsRight = true
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)

        func checkRows(_ step: String) {
            guard !sidebarVC.showsCurrentRows else { return }
            areRowsRight = false
            print("Sidebar rows failed: \(step)")
        }

        let steps: [() -> Void] = [
            {
                self.window?.setContentSize(NSSize(width: 1320, height: 840))
                self.window?.appearance = light
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
                self.sidebarVC.toggleAllSections()
            },
            {
                checkRows("sections toggled")
                arePillsRight = self.checkFilterPills()
                if let type = self.state.documentTypes.first?.id { self.state.toggleDocumentType(type, exclude: true) }
                if let one = self.state.correspondents.dropFirst().first?.id { self.state.toggleCorrespondent(one) }
            },
            {
                snap("11-filter-excluded-light.png")
                self.window?.appearance = dark
                self.sidebarVC.toggleAllSections()
                self.state.clearCorrespondentFilters()
                for item in self.state.correspondents.prefix(2) {
                    self.state.toggleCorrespondent(item.id, exclude: true)
                }
            },
            {
                checkRows("sections toggled back")
                snap("11b-filter-excluded-dark.png")
                self.state.resetFilters()
                for number in 1...14 {
                    let name = number == 2 ? "Rechnungen und Belege für die Steuererklärung" : "Beispielansicht \(number)"
                    self.state.createSavedView(SavedViewPayload(name: name, showInSidebar: true)) { _ in }
                }
            },
            {
                checkRows("many favourites")
                if let view = self.state.sidebarSavedViews.first(where: { $0.name.hasPrefix("Rechnungen") }) {
                    self.state.selectDestination(.savedView(view.id))
                }
                self.window?.setContentSize(NSSize(width: 1060, height: 620))
            },
            {
                snap("12-sidebar-many-favorites-dark.png")
                self.window?.setContentSize(NSSize(width: 960, height: 620))
                self.state.isSidebarCollapsed = true
            },
            {
                checkRows("collapsed")
                snap("12b-sidebar-many-favorites-collapsed-dark.png")
                self.state.isSidebarCollapsed = false
                self.window?.appearance = light
                self.state.selectDestination(.dashboard)
            },
            { self.state.showDemoOfFailedViews() },
            {
                checkRows("views not loaded")
                snap("13-views-not-loaded-light.png")
            }
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                print("Filter pills: \(arePillsRight ? "ok" : "WRONG")")
                print("Sidebar rows: \(areRowsRight ? "ok" : "WRONG")")
                completion(arePillsRight && areRowsRight)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run(index + 1) }
        }
        run(0)
    }

    /// Start page and sidebar of step 6 (H1–H4, N1–N7) in both appearances and in the smallest window.
    private func checkHome(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window else { return completion(false) }
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        var failures: [String] = []
        var cardsBefore: [NSView] = []

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        func composited(_ filename: String) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            Self.capture(["-o", "-l", String(window.windowNumber)], to: outputDirectory.appendingPathComponent(filename))
        }
        func click(_ view: NSView) {
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            guard let down = mouseEvent(.leftMouseDown, at: point), let up = mouseEvent(.leftMouseUp, at: point) else { return }
            // Buttons wait for the second event themselves.
            if view is NSButton { NSApp.postEvent(up, atStart: false) }
            window.sendEvent(down)
            if !(view is NSButton) { window.sendEvent(up) }
        }
        func pill(_ kind: DashboardFigure.Kind) -> DashboardFigureButton? {
            dashboardVC.figures.shownButtons.first { $0.kind == kind }
        }
        func checkLayout(_ name: String, width: CGFloat, columns: Int) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            check("window \(name)", window.contentView?.bounds.width == width, "\(window.contentView?.bounds.width ?? 0)")
            let pills = dashboardVC.figures.shownButtons
            check("figures \(name)", pills.count == DashboardFigure.Kind.allCases.count, "\(pills.count)")
            for (index, pill) in pills.enumerated() {
                check("figure is cut off \(name)", pill.frame.width >= pill.fullWidth - 1 && pill.frame.maxX <= pill.superview!.bounds.width + 1)
                check("figures overlap \(name)", !pills.dropFirst(index + 1).contains { $0.frame.intersects(pill.frame) })
            }
            var bottom = dashboardVC.figures.frame.maxY
            for section in dashboardVC.sections {
                check("order \(name)", section.frame.minY > bottom)
                bottom = section.frame.maxY
                guard section.isNearby else { continue }
                let cards = section.shownCards
                // The view of the demo has five documents.
                let expected = section === dashboardVC.sections.last ? columns : min(columns, 5)
                check("columns \(name)", cards.count == expected, "\(cards.count) instead of \(expected)")
                guard expected == columns else { continue }
                let right = cards.last?.view.frame.maxX ?? 0
                check("row \(name)", right <= section.bounds.width && right > section.bounds.width - 6, "\(right) of \(section.bounds.width)")
            }
        }

        let steps: [() -> Void] = [
            {
                check("icons", VectorIcons.unreadableNames.isEmpty, "\(VectorIcons.unreadableNames)")
                window.setContentSize(NSSize(width: 1320, height: 840))
                window.appearance = light
                self.state.isSidebarCollapsed = false
                // The rows of the demo alone; the one with opened documents has its own check.
                self.state.reading.clearList()
                self.state.selectDestination(.dashboard)
            },
            {
                checkLayout("1320", width: 1320, columns: 5)
                cardsBefore = self.dashboardVC.sections.flatMap { $0.shownCards.map { $0.view } }
                let rows = Set(self.dashboardVC.figures.shownButtons.prefix(6).map { $0.frame.minY })
                check("first six figures in one row", rows.count == 1)
                self.dashboardVC.sections.first?.setDemoHover(onCardAt: 1)
            },
            {
                composited("22-home-hover-light-composited.png")
                window.appearance = dark
            },
            {
                snap("22b-home-hover-dark.png")
                composited("22c-home-hover-dark-composited.png")
                self.dashboardVC.sections.first?.setDemoHover(onCardAt: nil)
                window.appearance = light
                window.setContentSize(NSSize(width: 960, height: 620))
            },
            {
                checkLayout("960", width: 960, columns: 3)
                snap("22d-home-960-light.png")
                self.dashboardVC.scroll(toEnd: true)
            },
            {
                checkLayout("960 end", width: 960, columns: 3)
                check("all rows have cards", self.dashboardVC.sections.allSatisfy { $0.isNearby })
                snap("22e-home-960-end-light.png")
                window.setContentSize(NSSize(width: 1320, height: 840))
                self.state.isSidebarCollapsed = true
                self.dashboardVC.scroll(toEnd: false)
            },
            {
                checkLayout("collapsed", width: 1320, columns: 6)
                let after = self.dashboardVC.sections.flatMap { $0.shownCards.map { $0.view } }
                check("cards are reused", !cardsBefore.isEmpty && cardsBefore.allSatisfy { old in after.contains { $0 === old } })
                let rows = self.sidebarVC.demoRows
                let initials = rows.compactMap { $0.initials }
                check("initials", !initials.isEmpty && Set(initials).count == initials.count, "\(initials)")
                check("no management", !rows.contains { [.tasks, .trash, .manage(.tags)].contains($0.destination) })
                snap("22f-home-collapsed-light.png")
                composited("22g-collapsed-light-composited.png")
                window.appearance = dark
                if let view = self.state.sidebarSavedViews.first { self.state.selectDestination(.savedView(view.id)) }
            },
            {
                snap("22h-favorite-collapsed-dark.png")
                composited("22i-favorite-collapsed-dark-composited.png")
                window.appearance = light
                click(self.sidebarVC.userButton)
                check("initials open the settings", self.state.destination == .settings)
                self.state.isSidebarCollapsed = false
                self.state.selectDestination(.dashboard)
            },
            { self.topBar.toggleInboxForDemo() },
            {
                let inbox = self.topBar.demoInbox
                let rows = inbox?.rows ?? []
                check("inbox has versions", rows.contains { $0.contains("Version 2") }, "\(rows)")
                check("inbox has the merged document", rows.contains { $0.contains("aus 3 Dokumenten zusammengeführt") }, "\(rows)")
                if let popover = inbox?.window {
                    Self.capture(["-o", "-l", String(popover.windowNumber)], to: outputDirectory.appendingPathComponent("22j-inbox-light.png"))
                } else {
                    check("window of the inbox", false)
                }
                self.topBar.toggleInboxForDemo()
            },
            {
                if let button = pill(.tags) { click(button) }
                check("tags pill", self.state.destination == .manage(.tags))
                self.state.selectDestination(.dashboard)
            },
            {
                if let button = pill(.inbox) { click(button) }
                check("inbox pill", self.state.destination == .inbox)
                self.state.selectDestination(.dashboard)
            },
            { HoverCheck.moveMouse(to: nil) },
            {
                // Documents can be picked here as in every list: with the circle, and from then on with a click anywhere.
                let cards = self.dashboardVC.sections.first?.shownCards ?? []
                check("no circle at rest", cards.count > 2 && cards.allSatisfy { $0.demoCircle == nil })
                cards.first?.setSimulatedHover(true)
                window.layoutIfNeeded()
                check("circle below the mouse", cards.filter { $0.demoCircle != nil }.map { $0.shownDocumentID } == [cards.first?.shownDocumentID])
                let eye = cards.first?.demoEye
                let onEye = eye.map { $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) }
                check("the eye takes its clicks", eye != nil && onEye.flatMap { window.contentView?.superview?.hitTest($0) } === eye)
                if let circle = cards.first?.demoCircle { click(circle) }
                cards.first?.setSimulatedHover(false)
                check("the circle picks", self.state.selectedDocumentIDs == Set([cards.first?.shownDocumentID].compactMap { $0 }))
                check("the circle opens nothing", self.state.openDocument == nil)
            },
            {
                let cards = self.dashboardVC.sections.flatMap { $0.shownCards }
                check("circles while picking", cards.allSatisfy { $0.demoCircle != nil })
                if cards.count > 1 { click(cards[1].view) }
                check("a click picks", self.state.selectedDocumentIDs.count == 2 && self.state.openDocument == nil)
            },
            {
                let picked = self.state.selectedDocumentsInListOrder.map { $0.id }
                let shown = (self.dashboardVC.sections.first?.shownCards ?? []).prefix(2).compactMap { $0.shownDocumentID }
                check("order of the picked ones", picked == shown, "\(picked) instead of \(shown)")
                check("bar on the start page", !self.bulkActionBar.isHidden && self.bulkActionBar.canMerge)
                snap("22k-home-picked-light.png")
                composited("22l-home-picked-light-composited.png")
                self.state.selectAllLoadedDocuments()
                self.dashboardVC.scroll(toEnd: true)
                window.appearance = dark
            },
            {
                let shown = Set(self.dashboardVC.sections.flatMap { $0.documents }.map { $0.id })
                check("all of the page", !shown.isEmpty && self.state.selectedDocumentIDs == shown)
                snap("22m-home-all-picked-dark.png")
                window.appearance = light
                shown.forEach(self.state.toggleDocumentSelection)
                check("over with the last one", !self.state.isSelectionMode)
                self.dashboardVC.scroll(toEnd: false)
            },
            {
                check("circles leave", self.dashboardVC.sections.flatMap { $0.shownCards }.allSatisfy { $0.demoCircle == nil })
                check("bar leaves", self.bulkActionBar.isHidden)
                let card = self.dashboardVC.sections.first?.shownCards.first
                if let view = card?.view { click(view) }
                check("a click opens the document", card != nil && self.state.openDocument?.id == card?.shownDocumentID, "\(self.state.openDocument?.id ?? 0)")
                if let view = card?.view, self.state.openDocument == nil {
                    let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                    let hit = window.contentView?.superview?.hitTest(point)
                    print("Card at \(point), hit \(hit.map { "\(type(of: $0))" } ?? "nothing"), key \(window.isKeyWindow)")
                }
                self.state.closeDocumentDetail()
                self.state.selectDestination(.allDocuments)
            }
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Start page failed: \($0)") }
                print("Start page: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run(index + 1) }
        }
        run(0)
    }

    /// Step 2 verification: history navigation (T1), wrapping correspondents (F3), upload ring (T7),
    /// scrolling header under translucent / solid top bar (X5, T6).
    private func captureStep2States(snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void) {
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        var historyOk = false
        var correspondentsOk = false
        var scrollHeaderOk = false

        let steps: [() -> Void] = [
            {
                // Restore clean demo state after views-not-loaded test.
                self.state.activateDemoMode()
                self.window?.setContentSize(NSSize(width: 1320, height: 840))
                self.window?.appearance = light
                self.state.isGlassEnabled = true
                self.state.isSidebarCollapsed = false
                self.state.displayMode = .grid

                // T1: Navigate pages, filters and open document, then step back and forward.
                self.state.selectDestination(.dashboard)
                self.state.selectDestination(.allDocuments)
                if let typeID = self.state.documentTypes.first?.id {
                    self.state.toggleDocumentType(typeID)
                }
                if let doc = self.state.documents.first {
                    self.state.openDocumentDetail(doc)
                }
                let canBackFromDoc = self.state.canGoBack && self.state.openDocument != nil
                self.state.goBack()
                let backToFiltered = self.state.openDocument == nil && !self.state.documentTypeFilter.isEmpty
                self.state.goBack()
                let backToUnfiltered = self.state.documentTypeFilter.isEmpty && self.state.destination == .allDocuments
                self.state.goBack()
                let backToDashboard = self.state.destination == .dashboard
                self.state.goForward()
                self.state.goForward()
                let forwardToFiltered = self.state.destination == .allDocuments && !self.state.documentTypeFilter.isEmpty
                self.state.goForward()
                let forwardToDoc = self.state.openDocument != nil
                historyOk = canBackFromDoc && backToFiltered && backToUnfiltered && backToDashboard && forwardToFiltered && forwardToDoc
                if !historyOk {
                    print("History navigation failed: \(canBackFromDoc) \(backToFiltered) \(backToUnfiltered) \(backToDashboard) \(forwardToFiltered) \(forwardToDoc)")
                }
                self.state.closeDocumentDetail()
                self.state.resetFilters()
                self.state.selectDestination(.allDocuments)
            },
            {
                // X5: Scroll down so filter bar scrolls completely out of sight under topBar.
                self.window?.layoutIfNeeded()
                self.gridVC.scrollToOffset(280)
                self.window?.layoutIfNeeded()
                scrollHeaderOk = self.filterBar.isHidden && self.gridVC.currentScrollOffset >= 200
                if !scrollHeaderOk {
                    print("Scroll header failed: hidden=\(self.filterBar.isHidden) offset=\(self.gridVC.currentScrollOffset)")
                }
                snap("14-scrolled-light.png")
                self.window?.appearance = dark
                self.refreshAllUI()
            },
            {
                snap("14b-scrolled-dark.png")
                self.window?.appearance = light
                self.gridVC.scrollToTop()
                // F3: Activate last correspondent at narrow-ish width so it is hidden in row 1 -> blue expand button.
                self.window?.setContentSize(NSSize(width: 1060, height: 620))
                self.window?.layoutIfNeeded()
                if let lastCorr = self.state.correspondents.last?.id {
                    self.state.toggleCorrespondent(lastCorr)
                }
            },
            {
                self.window?.layoutIfNeeded()
                let overflow = self.filterBar.hasCorrespondentOverflow
                let hiddenActive = self.filterBar.hasHiddenActiveCorrespondent
                snap("15-correspondents-overflow-hidden-active-light.png")
                self.filterBar.setCorrespondentsExpanded(true)
                self.window?.layoutIfNeeded()
                let expandedClearsHidden = !self.filterBar.hasHiddenActiveCorrespondent
                correspondentsOk = overflow && hiddenActive && expandedClearsHidden
                if !correspondentsOk {
                    print("Correspondents overflow failed: overflow=\(overflow) hiddenActive=\(hiddenActive) expandedClears=\(expandedClearsHidden)")
                }
            },
            {
                snap("15b-correspondents-expanded-light.png")
                self.filterBar.setCorrespondentsExpanded(false)
                self.state.resetFilters()
                // T7 + T6: Active upload ring pill + glass disabled (solid topBar fallback).
                self.window?.setContentSize(NSSize(width: 1320, height: 840))
                self.state.isGlassEnabled = false
                self.state.setDemoUploads([
                    UploadQueueItem(id: UUID(), fileName: "Beispielrechnung.pdf", progress: 0.64, status: .uploading, taskId: nil)
                ])
            },
            {
                self.window?.layoutIfNeeded()
                self.gridVC.scrollToOffset(240)
                snap("16-upload-ring-and-no-glass-light.png")
                self.state.setDemoUploads([])
                self.state.isGlassEnabled = true
                self.gridVC.scrollToTop()
            }
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                print("History navigation: \(historyOk ? "ok" : "WRONG")")
                print("Correspondents overflow: \(correspondentsOk ? "ok" : "WRONG")")
                print("Scroll header: \(scrollHeaderOk ? "ok" : "WRONG")")
                completion(historyOk && correspondentsOk && scrollHeaderOk)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { run(index + 1) }
        }
        run(0)
    }

    /// Step 3 verification: grid hover/selection/badges (R2–R7), list group cards & narrow title >= 220 pt (L1–L8),
    /// Trash B5/L5, and standalone PDF preview window (X3: tabbingMode, deduplication, search, session close).
    private func captureStep3States(
        outputDirectory: URL,
        snap: @escaping (String) -> Void,
        completion: @escaping (Bool) -> Void
    ) {
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        var listMinTitleOk = false
        var previewWindowOk = false
        var circleFailures: [String] = []
        var previewCtrl: PreviewWindowController?
        var mouseCard: DocumentCardItem?

        func checkCircles(_ name: String, _ isRight: Bool) {
            if !isRight { circleFailures.append(name) }
        }
        func putMouseOnCard(_ choose: ([DocumentCardItem]) -> DocumentCardItem?) {
            mouseCard = choose(self.gridVC.demoCards.filter { HoverCheck.isInReach($0.view) })
            HoverCheck.moveMouse(to: mouseCard?.view)
        }
        func checkMouse(_ place: String) {
            guard let below = mouseCard else { return print("Mouse on a card, \(place): none in reach") }
            let cards = self.gridVC.demoCards
            HoverCheck.mouseRests(
                on: below.view, isHovered: below.isHovered,
                othersHovered: cards.filter { $0 !== below && $0.isHovered }.count, of: cards.count, place: place
            )
        }

        func snapWindowComposited(_ targetWindow: NSWindow, filename: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [
                "-x", "-o", "-l", String(targetWindow.windowNumber),
                outputDirectory.appendingPathComponent(filename).path
            ]
            guard (try? process.run()) != nil else { return }
            let deadline = Date().addingTimeInterval(10)
            while process.isRunning && Date() < deadline { usleep(50_000) }
            if process.isRunning { process.terminate() }
        }

        let steps: [() -> Void] = [
            {
                // Grid hover (Light): hover doc 1 (has VL 08 + unread v2 + wrapped dots) next to doc 2 (blue VL 06 •).
                self.window?.setContentSize(NSSize(width: 1320, height: 840))
                self.window?.appearance = light
                self.state.isGlassEnabled = true
                self.state.isSidebarCollapsed = false
                self.state.setSelectionMode(false)
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
                self.gridVC.scrollToTop()
            },
            {
                if let firstDoc = self.state.documents.first {
                    self.gridVC.setDemoHover(documentID: firstDoc.id)
                }
                snap("17-grid-hover-light.png")

                // Grid dark: select card 1 (2 pt blue border + 5 pt outer ring) and hover card 2.
                self.window?.appearance = dark
                if let firstDoc = self.state.documents.first {
                    self.state.toggleDocumentSelection(firstDoc.id)
                }
                if self.state.documents.count > 1 {
                    self.gridVC.setDemoHover(documentID: self.state.documents[1].id)
                }
                self.refreshAllUI()
            },
            {
                snap("17b-grid-hover-selected-dark.png")
                self.gridVC.setDemoHover(documentID: nil)

                // The real mouse on a card: no other card may answer. It only counts in the key window.
                self.window?.appearance = light
                self.state.setSelectionMode(false)
                NSApp.activate(ignoringOtherApps: true)
                self.window?.makeKeyAndOrderFront(nil)
                self.refreshAllUI()
            },
            { putMouseOnCard { $0.dropFirst().first } },
            {
                checkMouse("at rest")
                if let window = self.window { snapWindowComposited(window, filename: "17c-grid-mouse-light-composited.png") }
                HoverCheck.moveMouse(to: nil)
                self.window?.setContentSize(NSSize(width: 1100, height: 760))
                self.gridVC.scrollToOffset(300)
            },
            { putMouseOnCard { $0.last } },
            {
                checkMouse("scrolled in a smaller window")
                HoverCheck.moveMouse(to: nil)
                self.window?.setContentSize(NSSize(width: 1320, height: 840))
                self.gridVC.scrollToTop()
                self.window?.appearance = dark
                if let firstDoc = self.state.documents.first { self.state.toggleDocumentSelection(firstDoc.id) }

                // List dark: group cards with 2 selected rows in group 1 + 1 hovered row in group 2 + bulk bar.
                self.state.displayMode = .list
                if self.state.documents.count > 1 {
                    self.state.toggleDocumentSelection(self.state.documents[1].id)
                }
                if self.state.documents.count > 2 {
                    self.listVC.setDemoHover(documentID: self.state.documents[2].id)
                }
                self.refreshAllUI()
            },
            {
                snap("18-list-group-card-dark.png")
                let documents = self.state.documents
                checkCircles("list while picking", self.listVC.demoCircles.isSuperset(of: documents.prefix(4).map { $0.id }))
                self.listVC.setDemoHover(documentID: nil)
                self.state.setSelectionMode(false)
                self.window?.appearance = light
                self.refreshAllUI()
            },
            {
                checkCircles("list at rest", self.listVC.demoCircles.isEmpty)
                let id = self.state.documents.dropFirst(2).first?.id
                self.listVC.setDemoHover(documentID: id)
                checkCircles("list below the mouse", self.listVC.demoCircles == Set([id].compactMap { $0 }))
                snap("18b-list-hover-light.png")
                self.listVC.setDemoHover(documentID: nil)

                // L6 runtime check: at 960×620 list title column stays >= 220 pt.
                self.window?.setContentSize(NSSize(width: 960, height: 620))
                self.window?.appearance = light
                self.refreshAllUI()
            },
            {
                self.window?.layoutIfNeeded()
                let titleW = self.listVC.firstVisibleTitleColumnWidth
                listMinTitleOk = titleW >= 220
                if !listMinTitleOk {
                    print("List minimum title failed: width=\(titleW)")
                }

                // Trash (B5 circular checkboxes + L5 full-width table)
                self.window?.setContentSize(NSSize(width: 1320, height: 840))
                self.state.selectDestination(.trash)
                self.refreshAllUI()
            },
            {
                snap("20-trash-light.png")
                checkCircles("trash at rest", self.trashVC.demoCircles == [false, false])
                self.trashVC.setDemoHover(true)
                checkCircles("trash below the mouse", self.trashVC.demoCircles.filter { $0 }.count == 1)
                snap("20b-trash-hover-light.png")
                self.trashVC.setDemoHover(false)
                self.trashVC.selectFirstForDemo()
            },
            {
                snap("20c-trash-selected-light.png")
                checkCircles("trash while picking", self.trashVC.demoCircles == [true, true])
                self.trashVC.selectFirstForDemo()
                checkCircles("trash afterwards", self.trashVC.demoCircles == [false, false])
                self.state.selectDestination(.allDocuments)

                // X3: Open standalone PDF preview windows, verify tabbingMode, deduplication, and multi-window.
                let docs = self.state.documents
                if docs.count >= 2 {
                    let c1 = PreviewWindowManager.shared.open(document: docs[0], state: self.state)
                    let c1Again = PreviewWindowManager.shared.open(document: docs[0], state: self.state)
                    let countAfterDedup = PreviewWindowManager.shared.openWindowCount
                    let c2 = PreviewWindowManager.shared.open(document: docs[1], state: self.state)
                    let countTwoDocs = PreviewWindowManager.shared.openWindowCount

                    let isDisallowed = (c1.window?.tabbingMode == .disallowed) && (c2.window?.tabbingMode == .disallowed)
                    let isStandalone = (c1.window !== self.window) && (c2.window !== self.window) && (c1.window !== c2.window)
                    let isDeduped = (c1 === c1Again) && countAfterDedup == 1 && countTwoDocs == 2

                    previewCtrl = c1
                    c1.window?.appearance = light
                    previewWindowOk = isDisallowed && isStandalone && isDeduped
                    if !previewWindowOk {
                        print("Preview window open failed: disallowed=\(isDisallowed) standalone=\(isStandalone) dedup=\(isDeduped)")
                    }
                }
            },
            {
                // Allow background PDF loading to finish, then run PDF search.
                previewCtrl?.setDemoSearchQuery("Musterstadt")
            },
            {
                if let ctrl = previewCtrl, let win = ctrl.window {
                    let loaded = ctrl.hasLoadedPDF
                    let foundMatches = ctrl.currentSearchMatchCount >= 1
                    if !loaded || !foundMatches {
                        print("Preview window content failed: loaded=\(loaded) matches=\(ctrl.currentSearchMatchCount)")
                    }
                    previewWindowOk = previewWindowOk && loaded && foundMatches
                    ctrl.captureSnapshot(to: outputDirectory.appendingPathComponent("19-preview-window-light.png"))
                    snapWindowComposited(win, filename: "19b-preview-window-composited.png")
                    win.appearance = dark
                }
            },
            {
                if let ctrl = previewCtrl {
                    ctrl.captureSnapshot(to: outputDirectory.appendingPathComponent("19c-preview-window-dark.png"))
                }
                // X3 security check: session change must close and clear ALL open preview windows.
                self.state.activateDemoMode()
                let closedOnSessionChange = (PreviewWindowManager.shared.openWindowCount == 0)
                if !closedOnSessionChange {
                    print("Preview window session close failed: remaining=\(PreviewWindowManager.shared.openWindowCount)")
                }
                previewWindowOk = previewWindowOk && closedOnSessionChange
                previewCtrl = nil
            }
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                print("List minimum title: \(listMinTitleOk ? "ok" : "WRONG")")
                print("Preview window: \(previewWindowOk ? "ok" : "WRONG")")
                print("Circles in rows: \(circleFailures.isEmpty ? "ok" : "WRONG (\(circleFailures.joined(separator: ", ")))")")
                completion(listMinTitleOk && previewWindowOk && circleFailures.isEmpty)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { run(index + 1) }
        }
        run(0)
    }

    /// Lets the window server take a picture: PDFKit draws in layers that `cacheDisplay` cannot see.
    static func capture(_ arguments: [String], to file: URL) {
        if let number = arguments.last.flatMap({ Int($0) }), let window = NSApp.window(withWindowNumber: number) {
            ShadowCheck.look(at: window.contentView, place: file.lastPathComponent)
            HoverCheck.look(at: window.contentView, place: file.lastPathComponent)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x"] + arguments + [file.path]
        guard (try? process.run()) != nil else { return }
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { process.terminate() }
    }

    /// Step 5 verification: header, viewer and inspector of an open document (B3, B4, D1–D10).
    private func checkDetailPage(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window,
              let invoice = state.documents.first(where: { $0.id == 1002 }),
              let annual = state.documents.first(where: { $0.id == 1001 }) else {
            print("Detail page: WRONG (documents are missing)")
            completion(false)
            return
        }
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        let saveTitles = ["Verwerfen", "Speichern", "Speichern & Weiter"]
        var failures: [String] = []
        var dateBefore = "", tagsBefore = 0

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        func composited(_ filename: String, of other: NSWindow? = nil) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            Self.capture(
                ["-o", "-l", String((other ?? window).windowNumber)], to: outputDirectory.appendingPathComponent(filename)
            )
        }
        func resize(_ width: CGFloat, _ height: CGFloat) { window.setContentSize(NSSize(width: width, height: height)) }
        /// Nothing in the header may lie on top of its neighbour or stick out.
        func checkHeader(_ name: String) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            var end: CGFloat = 0
            for control in topBar.demoDetailControls {
                let frame = control.convert(control.bounds, to: topBar)
                check("header \(name)", frame.minX >= end - 0.5, "\(type(of: control)) \(frame) starts before \(end)")
                if !(control is BreadcrumbView) { check("height \(name)", frame.height == 34, "\(frame.height)") }
                end = frame.maxX
            }
            check("header end \(name)", end <= topBar.bounds.width - 19, "\(end) of \(topBar.bounds.width)")
        }

        let steps: [(delay: TimeInterval, action: () -> Void)] = [
            (1.2, {
                resize(1320, 840)
                window.appearance = light
                self.state.isSidebarCollapsed = false
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
                self.state.isInspectorOpen = true
                self.state.openDocumentDetail(invoice)
            }),
            (0.4, {
                let detail = self.detailVC, viewer = detail.demoViewer
                check("no save buttons", self.topBar.demoSaveTitles.isEmpty, "\(self.topBar.demoSaveTitles)")
                check("file row", detail.demoFileText.hasPrefix("PDF · 2 Seiten · "), detail.demoFileText)
                check("page number", viewer.demoPill.text.contains("Seite 1 von 2"), viewer.demoPill.text)
                check("previews", viewer.demoStrip.drawn == [0, 1] && viewer.demoStrip.current == 0, "\(viewer.demoStrip)")
                check("inspector column", detail.demoInspectorFrame.width == 332 && !self.state.isInspectorFloating,
                      "\(detail.demoInspectorFrame)")
                let titles = detail.makeMoreMenu().items.map { $0.title }.filter { !$0.isEmpty }
                check("menu", titles == [
                    "Im Finder zeigen", "Archivversion anzeigen", "Original anzeigen", "Drucken…", "Ähnliche Dokumente",
                    "OCR-Text anzeigen", "Datei-Metadaten & Info"
                ], "\(titles)")
                checkHeader("wide")

                dateBefore = detail.demoDateText
                check("date shown", GermanDateInput.isoDate(from: dateBefore, currentYear: 2026) != nil, dateBefore)
                let typed = detail.typeDateForDemo("5.3.2026")
                check("date typed", typed == "2026-03-05", typed ?? "nothing")
                check("date tidied", detail.demoDateText == "05.03.2026", detail.demoDateText)
                detail.typeTitleForDemo("Handwerkerrechnung Herdanschluss (geprüft)")
                viewer.showPageForDemo(1)
                window.appearance = dark
                check("save buttons", self.topBar.demoSaveTitles == saveTitles, "\(self.topBar.demoSaveTitles)")
                checkHeader("with changes")
            }),
            (0.4, {
                check("second page", self.detailVC.demoViewer.demoPill.text.contains("Seite 2 von 2")
                        && self.detailVC.demoViewer.demoStrip.current == 1, self.detailVC.demoViewer.demoPill.text)
                snap("05c-detail-dark-unsaved.png")
                composited("05d-detail-dark-unsaved-composited.png")
                self.perform(.discard, from: self.topBar)
                check("discarded", self.detailVC.demoDateText == dateBefore && self.topBar.demoSaveTitles.isEmpty)
                self.detailVC.typeTitleForDemo("Handwerkerrechnung geprüft")
                self.perform(.save, from: self.topBar)
            }),
            (0.6, {
                check("saved", self.state.openDocument?.title == "Handwerkerrechnung geprüft" && self.topBar.demoSaveTitles.isEmpty,
                      "\(self.state.openDocument?.title ?? "–"), \(self.topBar.demoSaveTitles)")
                self.detailVC.typeTitleForDemo("Handwerkerrechnung Herdanschluss")
                self.perform(.save, from: self.topBar)
            }),
            (0.5, {
                window.appearance = light
                self.detailVC.openSubpage(.content)
            }),
            (0.5, {
                check("text page", self.detailVC.demoPage == .content)
                snap("05e-inspector-text-light.png")
                self.detailVC.openSubpage(.info)
            }),
            (0.5, {
                check("info page", self.detailVC.demoPage == .info)
                snap("05f-inspector-info-light.png")
                self.detailVC.goBackForDemo()
                check("back to details", self.detailVC.demoPage == .details)

                // The menu keeps the run loop to itself until it is closed.
                let timer = Timer(timeInterval: 0.8, repeats: false) { _ in
                    Self.capture([], to: outputDirectory.appendingPathComponent("15-more-menu-screen.png"))
                    self.detailVC.openMenu?.cancelTracking()
                }
                RunLoop.main.add(timer, forMode: .common)
                self.topBar.openMoreMenuForDemo()
            }),
            (1.2, {
                // Edits left over would ask before the next document opens.
                self.perform(.discard, from: self.topBar)
                self.state.openDocumentDetail(annual)
            }),
            (0.6, { self.detailVC.scrollInspectorForDemo(to: 10_000) }),
            (0.6, { self.detailVC.scrollInspectorForDemo(to: 10_000) }),
            (0.6, {
                check("notes and versions", self.detailVC.demoBuiltSections == [true, true], "\(self.detailVC.demoBuiltSections)")
                snap("05g-inspector-end-light.png")
                self.detailVC.scrollInspectorForDemo(to: 0)
                tagsBefore = self.detailVC.demoTagCount
                let picker = self.detailVC.openTagPickerForDemo()
                picker?.setQueryForDemo("Steuer 2027")
                check("tag picker", picker?.shownTitles.last?.contains("Steuer 2027") == true, "\(picker?.shownTitles ?? [])")
                picker?.setQueryForDemo("")
            }),
            (0.6, {
                if let popover = self.detailVC.openTagPicker?.view.window { composited("05h-tag-picker.png", of: popover) }
                self.detailVC.closeTagPickerForDemo()
                self.detailVC.createTagForDemo("Steuer 2027")
            }),
            (0.6, {
                check("new tag", self.detailVC.demoTagCount == tagsBefore + 1 && !self.topBar.demoSaveTitles.isEmpty,
                      "\(self.detailVC.demoTagCount)")
                check("no field takes the focus", !(window.firstResponder is NSTextView))
                snap("05i-detail-new-tag-light.png")
                self.perform(.discard, from: self.topBar)
                self.state.openDocumentDetail(invoice)
                resize(1060, 620)
            }),
            (0.6, {
                check("floating and closed", self.state.isInspectorFloating && !self.state.isInspectorOpen
                        && self.detailVC.demoInspectorFrame == .zero)
                self.state.isInspectorOpen = true
                self.detailVC.typeTitleForDemo("Handwerkerrechnung Herdanschluss (geprüft)")
                checkHeader("1060")
            }),
            (0.6, {
                check("width stays", window.contentView?.bounds.width == 1060, "\(window.contentView?.bounds.width ?? 0)")
                check("floating and open", self.detailVC.demoInspectorFrame.width == 332)
                snap("10c-detail-floating-light.png")
                composited("10d-detail-floating-composited.png")
                resize(960, 620)
            }),
            (0.5, {
                checkHeader("960")
                check("narrowest", window.contentView?.bounds.width == 960, "\(window.contentView?.bounds.width ?? 0)")
                check("stays open", self.state.isInspectorOpen)
                snap("10e-detail-960-unsaved-light.png")
                self.perform(.discard, from: self.topBar)
                let escape = (window as? EscHandlingWindow)?.onEscapeKey
                _ = escape?()
                check("escape closes the inspector first", !self.state.isInspectorOpen && self.state.openDocument != nil)
                _ = escape?()
                check("then the document", self.state.openDocument == nil)
                resize(1320, 840)
            }),
            (0.4, { check("column is back", !self.state.isInspectorFloating && self.state.isInspectorOpen) })
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Detail page failed: \($0)") }
                print("Detail page: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index].action()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }

    /// Going on where reading stopped, table of contents, two pages and the opened documents on the start
    /// page, with a long invented document.
    private func checkReading(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window, let long = state.documents.first(where: { DemoPDFGenerator.pageCount(of: $0) > 10 }),
              let short = state.documents.first(where: { $0.id == 1002 }) else {
            print("Reading: WRONG (documents are missing)")
            completion(false)
            return
        }
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        let pages = DemoPDFGenerator.pageCount(of: long)
        var viewer: DocumentViewerView { detailVC.demoViewer }
        var pdfWindow: PreviewWindowController?
        var isWritten = false, wrongFiles: [String] = []
        var formerMark: Int?
        var failures: [String] = []

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        func composited(_ filename: String, of other: NSWindow? = nil) {
            state.flushPendingChanges()
            Self.capture(
                ["-o", "-l", String((other ?? window).windowNumber)], to: outputDirectory.appendingPathComponent(filename)
            )
        }
        func resize(_ width: CGFloat, _ height: CGFloat) { window.setContentSize(NSSize(width: width, height: height)) }
        func isAt(_ page: Int) -> Bool { viewer.demoPill.text.contains("Seite \(page) von \(pages)") }
        func markedPage() -> Int? { state.reading.history.mark(for: long.id)?.page }

        let steps: [(delay: TimeInterval, action: () -> Void)] = [
            (0.9, {
                resize(1320, 840)
                window.appearance = light
                self.state.reading.clearList()
                self.state.showsTwoPages = false
                self.state.openDocumentDetail(long)
            }),
            (0.4, {
                check("begins at the front", isAt(1) && viewer.demoHint == nil, "\(viewer.demoPill.text), \(viewer.demoHint ?? "–")")
                check("table of contents", viewer.demoOutline?.lines == 7 && viewer.demoOutline?.isShown == false,
                      "\(String(describing: viewer.demoOutline))")
                viewer.showOutlineForDemo(true)
                viewer.openSectionForDemo(5)
            }),
            (0.4, {
                check("section", isAt(8) && viewer.demoOutline?.current == 5 && viewer.demoOutline?.isShown == true,
                      "\(viewer.demoPill.text), \(String(describing: viewer.demoOutline))")
                check("page is noted", markedPage() == 8, "\(markedPage() ?? 0)")
                self.state.openDocumentDetail(short)
            }),
            (0.6, {
                check("no switch without a table of contents", viewer.demoOutline == nil && viewer.demoStrip.drawn == [0, 1],
                      "\(viewer.demoStrip)")
                self.state.closeDocumentDetail()
                self.state.selectDestination(.dashboard)
            }),
            (0.4, {
                let cards = self.dashboardVC.demoOpenedSection?.shownCards ?? []
                check("opened documents", cards.map { $0.shownDocumentID } == [short.id, long.id], "\(cards.map { $0.shownDocumentID })")
                let label = cards.last?.view.accessibilityLabel() ?? ""
                check("card says how far", label.contains("Seite 8 von \(pages)"), label)
                snap("42-home-opened-light.png")
                resize(960, 620)
            }),
            (0.4, {
                window.layoutIfNeeded()
                let home = self.dashboardVC
                check("start page at 960", home.demoIsTidy && home.demoOpenedSection != nil
                        && home.inboxButton.isHidden == (self.state.inboxCount < 1), "\(self.state.inboxCount) in the inbox")
                snap("42g-home-opened-960-light.png")
                resize(1320, 840)
                self.state.openDocumentDetail(long)
            }),
            (0.4, {
                check("goes on", isAt(8) && viewer.demoHint == "Weiter auf Seite 8", "\(viewer.demoPill.text), \(viewer.demoHint ?? "–")")
                check("nothing overlaps", viewer.demoIsTidy)
                snap("42b-reading-outline-light.png")
                composited("42c-reading-outline-composited.png")
                viewer.pressHintForDemo()
            }),
            (0.4, {
                check("back to the front", isAt(1) && viewer.demoHint == nil, viewer.demoPill.text)
                // Next to the inspector there is no room for two pages and the table of contents.
                viewer.showOutlineForDemo(false)
                window.layoutIfNeeded()
                viewer.pressTwoPagesForDemo()
                viewer.showPageForDemo(3)
                window.appearance = dark
            }),
            (0.4, {
                check("two pages", viewer.demoIsTwoUp && self.state.showsTwoPages)
                check("nothing overlaps with two pages", viewer.demoIsTidy)
                composited("42d-reading-two-pages-dark-composited.png")
                formerMark = markedPage()
                viewer.showOutlineForDemo(true)
                resize(960, 620)
            }),
            (0.4, {
                check("another size is not reading", markedPage() == formerMark, "\(markedPage() ?? 0) instead of \(formerMark ?? 0)")
                check("nothing overlaps at 960", viewer.demoIsTidy)
                check("window at 960", window.contentView?.bounds.width == 960, "\(window.contentView?.bounds.width ?? 0)")
                snap("42e-reading-960-dark.png")
                resize(1320, 840)
                viewer.showOutlineForDemo(false)
            }),
            (0.4, { viewer.showPageForDemo(5) }),
            (0.4, {
                check("two pages again", viewer.demoIsTwoUp)
                self.state.showsTwoPages = false
                viewer.showPageForDemo(5)
            }),
            (0.4, {
                check("one page again", !viewer.demoIsTwoUp && isAt(6), viewer.demoPill.text)
                check("page before the PDF window", markedPage() == 6, "\(markedPage() ?? 0)")
                self.state.closeDocumentDetail()
                window.appearance = light
                pdfWindow = PreviewWindowManager.shared.open(document: long, state: self.state)
                pdfWindow?.window?.appearance = light
            }),
            (0.9, {}),
            (0.4, {
                guard let reader = pdfWindow, let other = reader.window else { return }
                let shown = reader.demoReading
                check("PDF window goes on", shown.page == 6 && shown.hint == "Weiter auf Seite 6" && shown.lines == 7, "\(shown)")
                other.setContentSize(NSSize(width: 1000, height: 700))
                reader.toggleOutlineForDemo()
            }),
            (0.4, {
                check("another size of the PDF window is not reading", markedPage() == 6, "\(markedPage() ?? 0)")
                pdfWindow?.openSectionForDemo(3)
            }),
            (0.4, {
                guard let reader = pdfWindow, let other = reader.window else { return }
                let shown = reader.demoReading, buttons = reader.demoReadingButtons
                check("section in the PDF window", shown.page == 5 && shown.currentLine == 3 && markedPage() == 5, "\(shown)")
                check("buttons of the PDF window", buttons.outline && buttons.twoPages && buttons.fits, "\(buttons)")
                composited("42f-pdf-window-outline-composited.png", of: other)
                self.state.showsTwoPages = true
                check("two pages in the PDF window", reader.demoReading.isTwoUp)
                reader.enterEditModeForDemo()
                check("one page while editing", reader.isInEditMode && !reader.demoReading.isTwoUp)
                reader.showPageForDemo(9)
            }),
            (0.4, {
                guard let reader = pdfWindow, let other = reader.window else { return }
                check("editing is not reading", reader.demoReading.page == 10 && markedPage() == 5, "\(reader.demoReading), \(markedPage() ?? 0)")
                reader.leaveEditModeForDemo()
                check("nor is the end of it", !reader.isInEditMode && markedPage() == 5, "\(markedPage() ?? 0)")
                self.state.showsTwoPages = false
                for width in [other.minSize.width, 730, 880] {
                    other.setFrame(NSRect(origin: other.frame.origin, size: NSSize(width: width, height: 600)), display: true)
                    let buttons = reader.demoReadingButtons
                    check("buttons at \(width)", buttons.fits && buttons.outline == (width >= 730), "\(buttons)")
                }
                reader.setDemoSearchQuery("Seite")
            }),
            (0.9, {
                guard let reader = pdfWindow, let other = reader.window else { return }
                check("matches", reader.currentSearchMatchCount > 1)
                for width in [other.minSize.width, 729, 730, 880] {
                    other.setFrame(NSRect(origin: other.frame.origin, size: NSSize(width: width, height: 600)), display: true)
                    let buttons = reader.demoReadingButtons
                    check("buttons with matches at \(width)", buttons.fits && buttons.outline == (width >= 730), "\(buttons)")
                }
                other.setContentSize(NSSize(width: 900, height: 700))
            }),
            (0.4, { pdfWindow?.showEndForDemo() }),
            (0.4, {
                check("read to the end", markedPage() == pages && self.state.reading.history.mark(for: long.id)?.isStarted == false,
                      "\(markedPage() ?? 0), \(String(describing: pdfWindow?.demoReading))")
                PreviewWindowManager.shared.closeAll()
                pdfWindow = nil
                self.state.selectDestination(.dashboard)
            }),
            (0.4, {
                check("the document of the PDF window comes first",
                      self.dashboardVC.demoOpenedSection?.shownCards.first?.shownDocumentID == long.id)
                self.dashboardVC.demoOpenedSection?.demoLinkButton.performClick(nil)
                check("emptied", self.dashboardVC.demoOpenedSection == nil && self.state.reading.history.recentIDs.isEmpty)
                self.state.selectDestination(.allDocuments)
                OutlineDemoCheck.run(long, state: self.state) {
                    wrongFiles = $0
                    isWritten = true
                }
            }),
            (2, {}),
            (0, {
                check("written files", isWritten)
                failures += wrongFiles.map { "Saving: \($0)" }
            })
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Reading failed: \($0)") }
                print("Reading: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index].action()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }

    /// The PDF editor (X6) from opening to splitting, with invented documents: tools and ⌫ with real
    /// mouse and key events, undo through the window, page order in viewer and previews, saving.
    private func checkPDFEditor(outputDirectory: URL, completion: @escaping (Bool) -> Void) {
        guard let document = state.documents.first(where: { (3...5).contains($0.pageCount ?? 0) }) else {
            print("PDF editor: WRONG (no document with three pages)")
            completion(false)
            return
        }
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        let documentsBefore = state.documents.count
        let versionsBefore = document.versions?.count ?? 0
        var controller: PreviewWindowController?
        var failures: [String] = []
        var savedAnnotations = 0

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        func checkOrder(_ name: String, _ expected: [Int]) {
            guard let orders = controller?.demoPageOrders else { return }
            check(name, orders.model == expected && orders.viewer == expected
                    && !orders.previews.isEmpty && orders.previews == Array(expected.prefix(orders.previews.count)),
                  "expected \(expected), got \(orders)")
        }
        func captureComposited(_ window: NSWindow, filename: String) {
            Self.capture(["-o", "-l", String(window.windowNumber)], to: outputDirectory.appendingPathComponent(filename))
        }
        /// The new version is accepted, but the server is not done with it.
        func checkProcessing(_ tries: Int = 100) {
            guard let editor = controller, !editor.isProcessingVersion, tries > 0 else {
                check("unsaved until processed", controller?.isProcessingVersion == true && controller?.hasUnsavedChanges == true
                        && controller?.canUseTools == true && controller?.canSave == false)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { checkProcessing(tries - 1) }
        }

        let steps: [(delay: TimeInterval, action: () -> Void)] = [
            (0.9, {
                controller = PreviewWindowManager.shared.open(document: document, state: self.state)
                controller?.window?.appearance = light
                check("starts reading", controller?.isInEditMode == false && controller?.isEditButtonEnabled == false)
            }),
            (0.9, {
                guard let editor = controller else { return }
                check("can edit", editor.isEditButtonEnabled)
                editor.enterEditModeForDemo()
                check("enters clean", editor.isInEditMode && !editor.hasUnsavedChanges && editor.window?.isDocumentEdited == false)
                check("toolbar fits", editor.demoToolbarFits)
                check("own title bar", editor.demoHasOwnTitleBar)
            }),
            (0.4, {
                guard let editor = controller else { return }
                // Real events: draw, then select and delete the drawing with the keyboard.
                editor.setDemoEditorTool(.ink, color: .green)
                editor.dragForDemo(along: [NSPoint(x: 420, y: 560), NSPoint(x: 440, y: 540), NSPoint(x: 480, y: 590)], onPage: 0)
                check("ink by mouse", editor.editorAnnotationCount == 1,
                      "\(editor.editorAnnotationCount), \(editor.demoClickTarget(at: NSPoint(x: 440, y: 540), onPage: 0))")
                editor.deleteAnnotationForDemo(at: NSPoint(x: 440, y: 560), onPage: 0)
                check("delete by key", editor.editorAnnotationCount == 0, "\(editor.editorAnnotationCount)")
                editor.undoForDemo()
                check("undo delete", editor.editorAnnotationCount == 1)
                editor.setDemoEditorTool(.square, color: .red)
                editor.dragForDemo(along: [NSPoint(x: 342, y: 744), NSPoint(x: 450, y: 700), NSPoint(x: 546, y: 662)], onPage: 0)
                editor.setDemoEditorTool(.highlight, color: .yellow)
                editor.dragForDemo(along: [NSPoint(x: 50, y: 629), NSPoint(x: 200, y: 629), NSPoint(x: 330, y: 629)], onPage: 0)
                check("marker by mouse", editor.editorAnnotationCount == 3, "\(editor.editorAnnotationCount)")
                editor.setDemoEditorTool(.underline, color: .blue)
                editor.dragForDemo(along: [NSPoint(x: 50, y: 556), NSPoint(x: 150, y: 556), NSPoint(x: 300, y: 556)], onPage: 0)
                check("tools by mouse", editor.editorAnnotationCount == 4, "\(editor.editorAnnotationCount)")
                let note = NSPoint(x: 50, y: 400)
                editor.writeTextForDemo("Geprüft, Betrag stimmt", size: 20, at: note, onPage: 0)
                check("text by mouse", editor.editorAnnotationCount == 5 && editor.demoTextSize == 20,
                      "\(editor.editorAnnotationCount), \(editor.demoClickTarget(at: note, onPage: 0))")
                editor.changeTextSize(larger: true)
                check("larger text", editor.demoTextSize == 24)
                editor.undoForDemo()
                check("undo larger text", editor.demoTextSize == 20)

                editor.selectPagesForDemo([1])
                editor.performDemoPageAction(.rotateRight)
                editor.selectPagesForDemo([0])
                editor.performDemoPageAction(.toggleSplit)
                check("edited", editor.hasUnsavedChanges && editor.window?.isDocumentEdited == true)
                check("dot in the close button", editor.demoHasOwnTitleBar)
                check("two parts", editor.editorSplitPartCount == 2)
            }),
            (0.9, {
                guard let editor = controller, let window = editor.window else { return }
                editor.captureSnapshot(to: outputDirectory.appendingPathComponent("21-pdf-editor-light.png"))
                captureComposited(window, filename: "21b-pdf-editor-composited.png")
                window.appearance = dark
            }),
            (0.5, {
                guard let editor = controller, let window = editor.window else { return }
                editor.captureSnapshot(to: outputDirectory.appendingPathComponent("21c-pdf-editor-dark.png"))
                captureComposited(window, filename: "21d-pdf-editor-composited-dark.png")
                window.appearance = light
                let frame = window.frame
                window.setFrame(NSRect(origin: frame.origin, size: window.minSize), display: true)
                editor.captureSnapshot(to: outputDirectory.appendingPathComponent("21e-pdf-editor-smallest.png"))
                window.setFrame(frame, display: true)

                editor.undoForDemo()
                check("undo split", editor.editorSplitPartCount == 1)
                editor.undoForDemo()
                editor.undoForDemo()
                check("undo note", editor.editorAnnotationCount == 4)
                editor.redoForDemo()
                check("redo note", editor.editorAnnotationCount == 5)

                let pages = Array(0..<editor.editorPageCount)
                editor.performDemoPageAction(.selectAll)
                check("select all", editor.demoSelectedPages == pages, "\(editor.demoSelectedPages)")
                editor.performDemoPageAction(.delete)
                checkOrder("one page stays", pages)
                editor.selectPagesForDemo([0])
                editor.performDemoPageAction(.moveDown)
            }),
            (0.6, {
                guard let editor = controller else { return }
                let rest = Array(2..<editor.editorPageCount)
                checkOrder("move", [1, 0] + rest)
                editor.dropPages([0], at: 3)
            }),
            (0.6, {
                guard let editor = controller else { return }
                let rest = Array(3..<editor.editorPageCount)
                checkOrder("drop", [0, 2, 1] + rest)
                editor.selectPagesForDemo([1])
                editor.performDemoPageAction(.delete)
                editor.undoForDemo()
                checkOrder("undo delete page", [0, 2, 1] + rest)
                editor.redoForDemo()
            }),
            (0.6, {
                guard let editor = controller else { return }
                checkOrder("delete page", [0, 1] + (0..<(editor.editorPageCount - 2)).map { $0 + 3 })
                savedAnnotations = editor.demoShownAnnotationCount(onPage: 0)
                check("annotations shown", savedAnnotations >= 5, "\(savedAnnotations)")
                editor.saveVersionForDemo { check("save", $0) }
                checkProcessing()
            }),
            (1.3, {
                guard let editor = controller else { return }
                let updated = self.state.documents.first { $0.id == document.id }
                check("clean after save", !editor.hasUnsavedChanges && editor.window?.isDocumentEdited == false)
                check("new version", (updated?.versions?.count ?? 0) > versionsBefore, "\(updated?.versions?.count ?? 0)")
                check("saved pages", editor.editorPageCount == updated?.pageCount, "\(editor.editorPageCount)")
                let shown = editor.demoShownAnnotationCount(onPage: 0)
                check("saved annotations stay", shown >= 5, "\(shown)")
                // From here on they come from the saved file, and can be changed there as well.
                editor.toggleEditing()
                check("shows what was saved", !editor.isInEditMode && editor.demoShownAnnotationCount(onPage: 0) == shown)
                editor.toggleEditing()
            }),
            // PDFKit fits the page to its new place a little later. Without the wide page it is larger than
            // before, so the note has to be scrolled into view.
            (0.5, {
                guard let editor = controller else { return }
                let shown = editor.demoShownAnnotationCount(onPage: 0), note = NSPoint(x: 70, y: 385)
                editor.showPageForDemo(0, from: 620)
                editor.selectAnnotationForDemo(at: note, onPage: 0)
                check("saved text keeps its size", editor.demoTextSize == 20,
                      "\(editor.demoTextSize ?? 0), \(editor.demoClickTarget(at: note, onPage: 0))")
                editor.deleteAnnotationForDemo(at: NSPoint(x: 440, y: 560), onPage: 0)
                check("delete saved one", editor.demoShownAnnotationCount(onPage: 0) == shown - 1 && editor.hasUnsavedChanges,
                      "\(editor.demoShownAnnotationCount(onPage: 0)) of \(shown), \(editor.demoClickTarget(at: NSPoint(x: 440, y: 560), onPage: 0))")
                editor.undoForDemo()
                check("undo delete saved", editor.demoShownAnnotationCount(onPage: 0) == shown && !editor.hasUnsavedChanges)

                editor.selectPagesForDemo([0])
                editor.performDemoPageAction(.toggleSplit)
                editor.splitForDemo(deleteOriginal: true)
            }),
            (3.0, {}),
            (0, {
                let parts = self.state.documents.filter { $0.displayTitle.hasPrefix("\(document.displayTitle) – Teil") }
                check("split", parts.count == 2, "\(parts.count)")
                check("original deleted", !self.state.documents.contains { $0.id == document.id }
                        && self.state.documents.count == documentsBefore + 1, "\(self.state.documents.count)")
                check("closed after split", PreviewWindowManager.shared.controller(for: document.id) == nil)
                PreviewWindowManager.shared.closeAll()
            })
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("PDF editor failed: \($0)") }
                print("PDF editor: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index].action()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }

    /// Step 7 verification: filter card, waiting cards, focus ring, dialogs, studies, management and
    /// settings (G5, B7, F6, R8, K1–K6, P1–P4, V1–V3), then every page in the smallest window.
    private func checkStep7(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window else { return completion(false) }
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        var failures: [String] = []
        var answers: [ConfirmDialog.Answer] = []
        var dialog: DialogController?

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        func file(_ name: String) -> URL { outputDirectory.appendingPathComponent(name) }
        /// A window of its own, such as a sheet or a popover.
        func capture(_ other: NSWindow?, _ name: String) {
            guard let other = other else { return check("window for \(name)", false) }
            other.displayIfNeeded()
            Self.capture(["-o", "-l", String(other.windowNumber)], to: file(name))
        }
        func press(_ keyCode: UInt16, _ characters: String, in target: NSWindow?) {
            guard let target = target, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: target.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ) else { return check("key", false) }
            target.sendEvent(event)
        }
        func checkWidth(_ name: String, _ width: CGFloat = 960) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            check("window \(name)", window.contentView?.bounds.size == NSSize(width: width, height: 620), "\(window.contentView?.bounds.size ?? .zero)")
            let page = self.shownPage.flatMap { self.pageViews[$0] }
            check("page \(name)", (page?.frame.maxX ?? 0) <= self.workspaceContainer.bounds.width + 1, "\(page?.frame ?? .zero)")
        }
        func ask(_ question: ConfirmDialog.Question) {
            dialog = ConfirmDialog.ask(question, in: window) { answers.append($0) }
        }
        let deletion = ConfirmDialog.Question(
            title: "Dokument löschen?", message: "„Beispielrechnung“ wird in den Papierkorb verschoben.",
            confirmTitle: "Löschen", isDestructive: true
        )
        let saving = ConfirmDialog.Question(
            title: "Änderungen speichern?", message: "Du hast Angaben geändert, die noch nicht gespeichert sind.",
            confirmTitle: "Speichern", sideTitle: "Nicht speichern"
        )

        var steps: [() -> Void] = [
            {
                window.setContentSize(NSSize(width: 1320, height: 840))
                window.appearance = light
                self.state.activateDemoMode()
                self.state.isSidebarCollapsed = false
                self.state.closeDocumentDetail()
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
                self.state.isAdvancedFilterOpen = true
            },
            {
                let panel = self.filterBar.advancedFilterPanel
                check("filter card", panel?.isTidy == true)
                snap("30-filter-card-light.png")
                panel?.toggleTagsForDemo()
            },
            {
                capture(self.filterBar.advancedFilterPanel?.openPopoverWindow, "30b-filter-tags-light.png")
                self.filterBar.advancedFilterPanel?.toggleTagsForDemo()
                window.appearance = dark
                var filter = self.state.advancedFilter
                filter.owner = .unowned
                if let tag = self.state.tags.first?.id { filter.toggleTag(tag, exclude: false, matchesAny: false) }
                self.state.updateAdvancedFilter(filter)
                self.filterBar.advancedFilterPanel?.refresh()
            },
            {
                check("filter card in use", self.filterBar.advancedFilterPanel?.isTidy == true)
                snap("30c-filter-card-dark.png")
                self.filterBar.advancedFilterPanel?.toggleDatesForDemo()
            },
            {
                capture(self.filterBar.advancedFilterPanel?.openPopoverWindow, "30d-filter-dates-dark.png")
                self.filterBar.advancedFilterPanel?.toggleDatesForDemo()
                window.appearance = light
                window.setContentSize(NSSize(width: 960, height: 620))
            },
            {
                checkWidth("filter card")
                check("narrow filter card", self.filterBar.advancedFilterPanel?.isTidy == true)
                snap("30e-filter-card-960-light.png")
                self.state.resetFilters()
                self.state.isAdvancedFilterOpen = false
                window.setContentSize(NSSize(width: 1320, height: 840))
                self.gridVC.setDemoLoading(true)
            },
            {
                let shown = self.gridVC.placeholderState
                check("waiting cards", shown.cards >= 5, "\(shown.cards)")
                check("light passes three times", shown.passes == (Motion.isReduced ? nil : 3), "\(String(describing: shown.passes))")
                snap("31-loading-light.png")
                Self.capture(["-o", "-l", String(window.windowNumber)], to: file("31b-loading-light-composited.png"))
                window.appearance = dark
            },
            {
                Self.capture(["-o", "-l", String(window.windowNumber)], to: file("31c-loading-dark-composited.png"))
                self.gridVC.setDemoLoading(false)
                window.appearance = light
                self.state.selectDestination(.studiumCalendar)
                self.studiumCalendarVC.showForDemo(.week)
            },
            {
                let calendar = self.studiumCalendarVC
                check("week", calendar.areEventsTidy)
                check("columns", calendar.areColumnsAligned)
                snap("32-calendar-week-light.png")
                calendar.setDemoScrollerWidth(15)
                check("columns beside a scroller", calendar.areColumnsAligned)
                calendar.setDemoScrollerWidth(0)
                calendar.showForDemo(.week, date: StudiumLogic.addDays(Date(), days: -7))
            },
            {
                check("week before", self.studiumCalendarVC.areEventsTidy)
                snap("32b-calendar-week-before-light.png")
                window.appearance = dark
            },
            {
                snap("32c-calendar-week-before-dark.png")
                self.studiumCalendarVC.showForDemo(.month)
            },
            {
                check("month", self.studiumCalendarVC.areEventsTidy)
                snap("32d-calendar-month-dark.png")
                window.appearance = light
            },
            {
                snap("32e-calendar-month-light.png")
                let pages = self.studiumCalendarVC.demoPages
                check("calendar pages are built ahead", pages == (3, 1), "\(pages)")
                let failedGestures = self.studiumCalendarVC.failedGestures()
                check("calendar gestures", failedGestures.isEmpty, "\(failedGestures)")
            },
            {
                self.studiumCalendarVC.startDemoTurn()
                let pages = self.studiumCalendarVC.demoPages
                check("both calendar pages are seen while they move", pages.visible == (Motion.isReduced ? 1 : 2), "\(pages)")
            },
            {},
            {
                let pages = self.studiumCalendarVC.demoPages
                check("one calendar page is left", pages.visible == 1, "\(pages)")
                snap("32f-calendar-after-gestures-light.png")
                for view in StudiumCalendarView.allCases {
                    let times = self.studiumCalendarVC.demoTurnTimes(view)
                    print(String(format: "Calendar turn, %@: %.1f ms, %.1f ms without the page ahead", view.rawValue, times.ready, times.built))
                }
                check("problem counts agree", self.state.studiumProblemCount == 3, "\(self.state.studiumProblemCount)")
                self.state.selectDestination(.studiumEvents)
            },
            {
                snap("33-events-light.png")
                window.appearance = dark
            },
            {
                snap("33b-events-dark.png")
                window.appearance = light
                self.state.selectDestination(.studiumProblems)
            },
            { self.studiumProblemsVC.showTabForDemo(0) },
            {
                let shown = self.studiumProblemsVC.demoState
                check("problems", shown.cards > 0 && shown.isTidy, "\(shown)")
                check("events to pick", shown.suggestions > 0, "\(shown)")
                snap("34-problems-light.png")
                window.appearance = dark
            },
            {
                snap("34b-problems-dark.png")
                window.appearance = light
                self.studiumProblemsVC.showTabForDemo(1)
            },
            {
                check("hints", self.studiumProblemsVC.demoState.isTidy)
                snap("34c-hints-light.png")
                self.studiumProblemsVC.showTabForDemo(2)
            },
            {
                check("hidden hints", self.studiumProblemsVC.demoState.isTidy)
                snap("34d-hidden-light.png")
                self.studiumProblemsVC.showTabForDemo(3)
            },
            {
                check("manual", self.studiumProblemsVC.demoState.isTidy)
                snap("34e-manual-light.png")
                self.studiumProblemsVC.showTabForDemo(0)
                self.state.selectDestination(.manage(.tags))
            },
            {
                snap("35-management-light.png")
                Self.capture(["-o", "-l", String(window.windowNumber)], to: file("35c-management-light-composited.png"))
                window.appearance = dark
            },
            {
                snap("35b-management-dark.png")
                window.appearance = light
                self.state.selectDestination(.settings)
                self.settingsVC.scrollToTop()
            },
            {
                snap("36-settings-light.png")
                window.appearance = dark
            },
            {
                snap("36b-settings-dark.png")
                window.appearance = light
                self.state.selectDestination(.studiumSettings)
            },
            {
                snap("36c-study-settings-light.png")
                self.state.selectDestination(.allDocuments)
                self.presentUploadDialog()
            },
            {
                check("upload is a sheet", window.attachedSheet != nil)
                capture(window.attachedSheet, "37-upload-light.png")
                press(53, "\u{1b}", in: window.attachedSheet)
            },
            {
                check("Escape closes the upload", window.attachedSheet == nil)
                if let type = self.state.documentTypes.first?.id { self.state.toggleDocumentType(type) }
                self.presentSaveViewDialog()
            },
            {
                capture(window.attachedSheet, "37b-save-view-light.png")
                window.attachedSheet?.appearance = dark
            },
            {
                capture(window.attachedSheet, "37c-save-view-dark.png")
                press(53, "\u{1b}", in: window.attachedSheet)
                self.state.resetFilters()
            },
            {
                check("Escape closes saving a view", window.attachedSheet == nil)
                StudiumAssignSheetController(
                    state: self.state, documentId: 1009, documentTitle: "LA2 Mitschrift Zusatztermin",
                    documentCreated: StudiumLogic.toDateKey(Date()), correspondentId: self.state.correspondents.first?.id,
                    currentEventId: nil, onCompleted: { _ in }
                ).presentSheet(from: window)
            },
            {},
            {
                capture(window.attachedSheet, "37d-assign-light.png")
                press(53, "\u{1b}", in: window.attachedSheet)
            },
            {
                check("Escape closes the assignment", window.attachedSheet == nil)
                self.presentLoginSheet(showsCancel: true)
            },
            {
                capture(window.attachedSheet, "37e-login-light.png")
                window.attachedSheet?.appearance = dark
            },
            {
                capture(window.attachedSheet, "37f-login-dark.png")
                press(53, "\u{1b}", in: window.attachedSheet)
            },
            {
                check("Escape closes the login", window.attachedSheet == nil)
                PDFEditorSaveSheetController(documentID: 0, defaultTitle: "LA2 Mitschrift", splitPartCount: 3, onConfirm: { _ in }).present(from: window)
            },
            {
                capture(window.attachedSheet, "37g-split-light.png")
                press(53, "\u{1b}", in: window.attachedSheet)
            },
            {
                check("Escape closes splitting", window.attachedSheet == nil)
                ask(deletion)
            },
            {
                Self.capture(["-o", "-l", String(window.windowNumber)], to: file("38-question-window-light.png"))
                capture(dialog?.window, "38b-question-delete-light.png")
                press(53, "\u{1b}", in: dialog?.window)
            },
            {
                check("Escape leaves everything", answers == [.cancel] && window.attachedSheet == nil, "\(answers)")
                ask(deletion)
                dialog?.window?.appearance = dark
            },
            {
                capture(dialog?.window, "38c-question-delete-dark.png")
                press(36, "\r", in: dialog?.window)
            },
            {
                check("Return confirms", answers == [.cancel, .confirm] && window.attachedSheet == nil, "\(answers)")
                ask(saving)
            },
            {
                capture(dialog?.window, "38d-question-save-light.png")
                press(53, "\u{1b}", in: dialog?.window)
                dialog = nil
            },
            {
                FocusRing.isAlwaysShown = true
                self.state.selectDestination(.studiumProblems)
            },
            {
                window.selectNextKeyView(nil)
                let ring = Self.focusable(in: self.studiumProblemsVC.view)
                check("controls take the keyboard", ring.count >= 4, "\(ring.count)")
                if let first = ring.first(where: { String(describing: type(of: $0)).contains("Segment") }) { window.makeFirstResponder(first) }
            },
            {
                snap("39-focus-switch-light.png")
                if let pill = Self.focusable(in: self.studiumProblemsVC.view).first(where: { $0 is PillTextButton }) {
                    window.makeFirstResponder(pill)
                }
                window.appearance = dark
            },
            {
                check("focus on a pill", (window.firstResponder as? RingButton)?.hasKeyboardFocus == true, "\(String(describing: window.firstResponder))")
                snap("39b-focus-pill-dark.png")
                window.appearance = light
                self.state.isAdvancedFilterOpen = true
                self.state.selectDestination(.allDocuments)
            },
            {
                if let panel = self.filterBar.advancedFilterPanel,
                   let field = Self.focusable(in: panel).first(where: { $0 is NSTextField }) { window.makeFirstResponder(field) }
            },
            {
                snap("39c-focus-field-light.png")
                if let panel = self.filterBar.advancedFilterPanel,
                   let choice = Self.focusable(in: panel).last(where: { $0 is RingButton }) { window.makeFirstResponder(choice) }
            },
            {
                check("focus on a choice", (window.firstResponder as? RingButton)?.hasKeyboardFocus == true, "\(String(describing: window.firstResponder))")
                snap("39d-focus-choice-light.png")
                self.state.isAdvancedFilterOpen = false
                self.state.selectDestination(.dashboard)
            },
            {
                if let card = self.dashboardVC.sections.first?.shownCards.first?.view { window.makeFirstResponder(card) }
            },
            {
                snap("39e-focus-card-light.png")
                window.makeFirstResponder(nil)
                FocusRing.isAlwaysShown = false
                window.setContentSize(NSSize(width: 960, height: 620))
            }
        ]

        // Every page in the smallest window, one after the other.
        let pages: [(name: String, show: () -> Void, isTidy: () -> Bool)] = [
            ("home", { self.state.selectDestination(.dashboard) }, { true }),
            ("grid", { self.state.displayMode = .grid; self.state.selectDestination(.allDocuments) }, { true }),
            ("list", { self.state.displayMode = .list; self.state.selectDestination(.allDocuments) }, { true }),
            ("calendar", {
                self.state.selectDestination(.studiumCalendar)
                self.studiumCalendarVC.showForDemo(.week)
            }, { self.studiumCalendarVC.areEventsTidy && self.studiumCalendarVC.areColumnsAligned }),
            ("calendar-month", { self.studiumCalendarVC.showForDemo(.month) }, { self.studiumCalendarVC.areEventsTidy }),
            ("events", { self.state.selectDestination(.studiumEvents) }, { true }),
            ("problems", { self.state.selectDestination(.studiumProblems) }, { self.studiumProblemsVC.demoState.isTidy }),
            ("study-settings", { self.state.selectDestination(.studiumSettings) }, { true }),
            ("management", { self.state.selectDestination(.manage(.tags)) }, { self.managementVC.areSectionsTidy }),
            ("management-fields", { self.state.selectDestination(.manage(.customFields)) }, { true }),
            ("settings", { self.state.selectDestination(.settings) }, { true }),
            ("tasks", { self.state.selectDestination(.tasks) }, { true }),
            ("trash", { self.state.selectDestination(.trash) }, { true })
        ]
        for (index, page) in pages.enumerated() {
            steps.append {
                window.setContentSize(NSSize(width: 960, height: 620))
                page.show()
            }
            steps.append {
                checkWidth(page.name)
                check("tidy \(page.name)", page.isTidy())
                snap(String(format: "40-%02d-%@-960.png", index + 1, page.name))
            }
        }
        steps += [
            {
                window.setContentSize(NSSize(width: 1060, height: 620))
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
                if let document = self.state.documents.first(where: { $0.id == 1002 }) { self.state.openDocumentDetail(document) }
            },
            {},
            {
                checkWidth("detail", 1060)
                Self.capture(["-o", "-l", String(window.windowNumber)], to: file("40-14-detail-1060.png"))
                self.state.closeDocumentDetail()
            }
        ]

        // Merging: order, name and pages before anything is uploaded.
        var merging: MergeDialogController?
        var merged: [PaperlessDocument] = []
        func pageCount(of documents: [PaperlessDocument]) -> Int {
            documents.reduce(0) { $0 + DemoPDFGenerator.shared.filePageCount(of: $1) }
        }
        steps += [
            {
                window.setContentSize(NSSize(width: 960, height: 620))
                self.state.selectDestination(.allDocuments)
                self.state.setSelectionMode(true)
                merged = Array(self.state.groupedDocuments.flatMap { $0.documents }.prefix(3))
                merged.forEach { self.state.toggleDocumentSelection($0.id) }
                merging = self.bulkActionBar.openMergeDialog()
            },
            {}, {}, {},
            {
                let shown = merging?.demoState
                check("merge preview", shown?.pageCount == pageCount(of: merged) && shown?.isTidy == true, "\(String(describing: shown))")
                check("suggested name", shown?.name.hasSuffix(" (zusammengeführt)") == true, "\(String(describing: shown))")
                capture(merging?.window, "41-merge-960-light.png")
                if let last = shown?.order.last { merging?.moveForDemo(last, up: true) }
                check("no upload without a new preview", merging?.dialog.confirmButton.isEnabled == false)
            },
            {}, {},
            {
                let shown = merging?.demoState
                check("order of the merge", shown?.order == [0, 2, 1].compactMap { merged.indices.contains($0) ? merged[$0].id : nil })
                check("preview after moving", shown?.pageCount == pageCount(of: merged), "\(String(describing: shown))")
                merging?.fillForDemo(name: "Unterlagen Semester", detailsID: shown?.order.last, deletesOriginals: true)
                merging?.window?.appearance = dark
            },
            {
                check("filled merge dialog", merging?.demoState.isTidy == true)
                capture(merging?.window, "41b-merge-960-dark.png")
                press(36, "\r", in: merging?.window)
            },
            {}, {}, {},
            {
                check("dialog closes after the upload", window.attachedSheet == nil && merging?.isShown == false)
                merging = nil
                let documents = self.state.demoStore.documents
                let new = documents.first { $0.title == "Unterlagen Semester" }
                check("merged document", new?.pageCount == pageCount(of: merged) && new?.tags == merged[1].tags, "\(String(describing: new))")
                check("originals are gone", !merged.isEmpty && merged.allSatisfy { old in !documents.contains { $0.id == old.id } })
                check("nothing left to delete", self.state.pendingOriginalDeletions == 0 && !self.state.isSelectionMode)
            }
        ]

        // The same, but only opened: there is no document until it is saved in its window.
        var opened: PreviewWindowController?
        var documentCount = 0, title = ""
        steps += [
            {
                self.state.setSelectionMode(true)
                merged = Array(self.state.groupedDocuments.flatMap { $0.documents }.prefix(2))
                merged.forEach { self.state.toggleDocumentSelection($0.id) }
                merging = self.bulkActionBar.openMergeDialog()
            },
            {}, {}, {},
            {
                documentCount = self.state.demoStore.documents.count
                check("merge can be opened only", merging?.dialog.sideButton?.isEnabled == true && merging?.demoState.isTidy == true)
                merging?.openForDemo()
            },
            {}, {},
            {
                opened = PreviewWindowManager.shared.demoOnlyHere
                opened?.window?.appearance = light
                check("merge opens in a window", window.attachedSheet == nil && merging?.isShown == false && opened?.hasLoadedPDF == true)
                check("pages of the opened merge", opened?.editorPageCount == pageCount(of: merged), "\(opened?.editorPageCount ?? 0)")
                check("no document yet", self.state.demoStore.documents.count == documentCount && opened?.hasUnsavedChanges == false)
                check("says that it is only here", opened?.demoOnlyHere.isShown == true && opened?.demoOnlyHere.canSave == true)
                merging = nil
            },
            {
                capture(opened?.window, "41c-merge-opened-light.png")
                if let other = opened?.window {
                    let frame = other.frame
                    other.setFrame(NSRect(origin: frame.origin, size: other.minSize), display: true)
                    check("bar of the opened merge", opened?.demoReadingButtons.fits == true)
                    capture(other, "41d-merge-opened-smallest.png")
                    other.setFrame(frame, display: true)
                }
                opened?.enterEditModeForDemo()
            },
            {},
            {
                check("tools for the opened merge", opened?.isInEditMode == true && opened?.demoToolbarFits == true)
                opened?.selectPagesForDemo([0])
                opened?.performDemoPageAction(.delete)
                capture(opened?.window, "41e-merge-edited-light.png")
                opened?.toggleEditing()
            },
            {}, {},
            {
                check("changes stay without a document", opened?.isInEditMode == false && opened?.hasUnsavedChanges == true
                        && opened?.editorPageCount == pageCount(of: merged) - 1
                        && self.state.demoStore.documents.count == documentCount, "\(opened?.editorPageCount ?? 0)")
                title = opened?.demoOnlyHere.title ?? ""
                opened?.saveDocumentAction()
            },
            {
                capture(opened?.window?.attachedSheet, "41f-merge-save-light.png")
                press(36, "\r", in: opened?.window?.attachedSheet)
            },
            {}, {}, {},
            {
                let documents = self.state.demoStore.documents
                let new = documents.first { $0.title == title }
                check("opened merge becomes a document", documents.count == documentCount + 1
                        && new?.pageCount == pageCount(of: merged) - 1, "\(title), \(String(describing: new))")
                check("its originals stay", merged.allSatisfy { old in documents.contains { $0.id == old.id } })
                check("its window closes", PreviewWindowManager.shared.demoOnlyHere == nil && opened?.window?.isVisible == false)
                opened = nil
                if let id = new?.id { self.state.deleteDocument(id: id, isUndoable: false) { _ in } }
                self.state.endSelection()
            }
        ]
        steps += importer.demoSteps(
            in: window, showLogin: { self.presentLoginSheet(showsCancel: true) },
            check: { check($0, $1, $2) }, capture: capture, press: press
        )

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Step 7 failed: \($0)") }
                print("Step 7: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run(index + 1) }
        }
        run(0)
    }

    /// The glass above real content, its opaque versions, how many see-through pieces there are at once,
    /// and movements that are turned around on their way. Whatever moves, the new state counts right away.
    private func checkGlass(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window else { return completion(false) }
        let light = NSAppearance(named: .aqua), dark = NSAppearance(named: .darkAqua)
        let environment = GlassEnvironment.shared
        var failures: [String] = []

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        func checkPieces(_ name: String, _ expected: Int) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            let owners = Self.visibleMaterials(in: rootView)
            // AppKit has some of its own, around the insertion point of a text for example.
            let own = owners.filter { Bundle(for: $0) == Bundle(for: MainWindowController.self) }
            check("pieces of glass \(name)", own.count == expected, "\(own) instead of \(expected)")
            if own.count != owners.count { print("Glass \(name), with those of the system: \(owners)") }
        }
        func composited(_ filename: String) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            Self.capture(["-o", "-l", String(window.windowNumber)], to: outputDirectory.appendingPathComponent(filename))
        }
        func checkInspector(_ name: String, isOpen: Bool) {
            state.isInspectorOpen = isOpen
            state.flushPendingChanges()
            check("inspector \(name)", (detailVC.demoInspectorFrame.width > 0) == isOpen, "\(detailVC.demoInspectorFrame)")
        }

        /// Clicked again and again without moving the mouse, a toggle does what it says every time.
        func checkToggle(_ name: String, _ button: NSButton, isOpen: () -> Bool) {
            let place = button.convert(button.bounds, to: nil)
            let wasOpen = isOpen()
            check("size of the toggle \(name)", place.width >= 40 && place.height >= 34, "\(place)")
            check("shortcut of the toggle \(name)", button.toolTip?.contains("⌥⌘") == true, button.toolTip ?? "no tooltip")
            for click in 1...4 {
                button.performClick(nil)
                state.flushPendingChanges()
                window.layoutIfNeeded()
                check("toggle \(name) \(click)", isOpen() == (wasOpen == (click % 2 == 0)))
                check("place of the toggle \(name) \(click)", button.convert(button.bounds, to: nil) == place)
                let middle = NSPoint(x: place.midX, y: place.midY)
                let hit = window.contentView.flatMap { $0.hitTest($0.superview?.convert(middle, from: nil) ?? middle) }
                check("toggle \(name) can be hit \(click)", hit?.isDescendant(of: button) == true, "\(String(describing: hit))")
            }
        }
        var iconFrames: [SidebarDestination: NSRect] = [:]

        let steps: [() -> Void] = [
            {
                window.setContentSize(NSSize(width: 1320, height: 840))
                window.appearance = light
                // Runners may have another setting than the pictures are meant to show.
                environment.forcedMode = .glass
                self.state.isSidebarCollapsed = false
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
                self.state.setSelectionMode(true)
                self.state.documents.prefix(2).forEach { self.state.toggleDocumentSelection($0.id) }
                self.state.showToast("2 Dokumente wurden aktualisiert.")
            },
            {
                self.gridVC.scrollToOffset(150)
                checkPieces("above the grid", 4) // sidebar, top bar, bulk bar, toast
                snap("41-glass-over-grid-light.png")
                composited("41b-glass-over-grid-light-composited.png")
                self.fileDropOverlay.showDropHighlight(fileCount: 2)
                checkPieces("with dropped files", 5)
                self.fileDropOverlay.hideDropHighlight()
                window.appearance = dark
            },
            {
                composited("41c-glass-over-grid-dark-composited.png")
                environment.forcedMode = .solid
                checkPieces("with reduced transparency", 0)
                composited("41d-reduced-transparency-dark-composited.png")
                window.appearance = light
                environment.forcedMode = .highContrast
            },
            {
                checkPieces("with more contrast", 0)
                composited("41e-more-contrast-light-composited.png")
                environment.forcedMode = nil
                self.state.isGlassEnabled = false
                checkPieces("switched off", 0)
                self.state.isGlassEnabled = true
                environment.forcedMode = .glass
                self.state.dismissToast()
                self.state.setSelectionMode(false)
            },
            {
                checkPieces("above the grid alone", 2)
                self.state.isInspectorOpen = true
                if let document = self.state.documents.first { self.state.openDocumentDetail(document) }
                self.state.flushPendingChanges()
                window.layoutIfNeeded()
                check("document is there at once", self.shownPage == .detail && self.detailVC.demoViewer.frame.width > 400,
                      "\(self.detailVC.demoViewer.frame)")
                checkInspector("closes at once", isOpen: false)
                checkInspector("comes back on its way out", isOpen: true)
                for _ in 0..<2 {
                    self.state.isSidebarCollapsed.toggle()
                    self.state.flushPendingChanges()
                }
                check("sidebar is back", self.sidebarWidthConstraint?.constant == RedesignTheme.sidebarWidth)
                checkToggle("of the sidebar", self.sidebarVC.demoToggle) { !self.state.isSidebarCollapsed }
                checkToggle("of the inspector", self.topBar.demoInspectorButton) { self.state.isInspectorOpen }
                check("window buttons stay free", self.sidebarVC.demoWindowButtons.isHidden || !self.sidebarVC.demoToggle
                    .convert(self.sidebarVC.demoToggle.bounds, to: self.sidebarVC.demoWindowButtons)
                    .intersects(self.sidebarVC.demoWindowButtons.bounds))
                iconFrames = self.sidebarVC.demoIconFrames
                self.state.isSidebarCollapsed = true
            },
            {
                check("rows of the narrow sidebar", self.sidebarVC.showsCurrentRows)
                let narrow = self.sidebarVC.demoIconFrames
                check("icons of the narrow sidebar", narrow.count >= 6, "\(narrow.count)")
                for (destination, frame) in narrow {
                    guard let former = iconFrames[destination] else { continue }
                    // Views change from an icon to letters, but around the same middle.
                    check("icon stays: \(destination)",
                          abs(former.midX - frame.midX) <= 1 && abs(former.midY - frame.midY) <= 1, "\(former) \(frame)")
                }
                composited("44-sidebar-collapsed-light-composited.png")
                self.state.isSidebarCollapsed = false
                // Typing changes neither the place of the text nor is anything of the frame cut off.
                let title = self.detailVC.demoTitle
                window.layoutIfNeeded()
                let resting = title.field.convert(title.field.bounds, to: nil)
                window.makeFirstResponder(title.field)
                window.layoutIfNeeded()
                check("text stays when typing begins", title.field.convert(title.field.bounds, to: nil) == resting)
                check("frame of the title is complete", Self.isComplete(title.ground), "\(title.ground.frame)")
            },
            {
                check("rows of the wide sidebar", self.sidebarVC.showsCurrentRows)
                composited("45-focused-title-light-composited.png")
                window.makeFirstResponder(nil)
            },
            {},
            {
                checkPieces("around a document", 3) // sidebar, viewer bar, inspector
                check("inspector stays", self.detailVC.demoInspectorFrame.width == RedesignTheme.inspectorWidth)
                check("nothing moves at rest", !Self.isMoving(self.rootView.layer))
                composited("42-glass-around-document-light-composited.png")
                self.state.closeDocumentDetail()
                self.state.selectDestination(.dashboard)
                self.state.flushPendingChanges()
                self.dashboardVC.scroll(toEnd: true)
            },
            {
                checkPieces("above the home page", 2)
                snap("43-glass-over-home-light.png")
                composited("43b-glass-over-home-light-composited.png")
                self.dashboardVC.scroll(toEnd: false)
                self.state.selectDestination(.settings)
                checkPieces("beside the settings", 1)
                environment.forcedMode = nil
            }
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Glass failed: \($0)") }
                print("Glass: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { run(index + 1) }
        }
        run(0)
    }

    /// The views that hold a material, one entry for each.
    private static func visibleMaterials(in view: NSView) -> [AnyClass] {
        guard !view.isHidden else { return [] }
        let own: [AnyClass] = view is NSVisualEffectView ? [type(of: view.superview ?? view)] : []
        return view.subviews.reduce(own) { $0 + visibleMaterials(in: $1) }
    }

    /// Whether every view around it is large enough. Before macOS 14 they cut off whatever lies outside of them,
    /// newer systems do not show it.
    private static func isComplete(_ view: NSView) -> Bool {
        var parent = view.superview
        while let outer = parent, !(outer is NSClipView) {
            if !outer.bounds.insetBy(dx: -0.5, dy: -0.5).contains(outer.convert(view.bounds, from: view)) { return false }
            parent = outer.superview
        }
        return true
    }

    /// Whether a movement of the app is still under way somewhere.
    private static func isMoving(_ layer: CALayer?) -> Bool {
        guard let layer = layer else { return false }
        return Motion.isMoving(layer) || (layer.sublayers ?? []).contains { isMoving($0) }
    }

    private static func focusable(in view: NSView) -> [NSView] {
        guard !view.isHidden else { return [] }
        let own = view.acceptsFirstResponder && (view is NSControl) ? [view] : []
        return own + view.subviews.flatMap { focusable(in: $0) }
    }

    // MARK: - Headless Demo Screenshot Capture for CI (Fictional Data Only)

    private func checkFolderWatch(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window, let uploads = automaticUploads, let settings = settingsVC.automaticUploadSettings else {
            print("Watched folder: WRONG (not there)")
            return completion(false)
        }
        FolderWatchDemoCheck(
            state: state, window: window, service: uploads.folder, settings: settings,
            outputDirectory: outputDirectory, snap: snap
        ).run(completion: completion)
    }

    private func inboxDemoViews(snap: @escaping (String) -> Void) -> InboxDemoCheck.Views {
        InboxDemoCheck.Views(
            page: { self.detailVC }, startButton: { self.dashboardVC.inboxButton }, bulkBar: { self.bulkActionBar }, snap: snap
        )
    }

    private func checkSelection(
        outputDirectory: URL, snap: @escaping (String) -> Void, completion: @escaping (Bool) -> Void
    ) {
        guard let window = window, let drop = rootView.documentDrop else { return completion(false) }
        SelectionDemoCheck(
            state: state, window: window,
            views: SelectionDemoCheck.Views(sidebar: sidebarVC, drop: drop, bulkBar: bulkActionBar, snap: snap),
            outputDirectory: outputDirectory
        ).run(completion: completion)
    }

    func captureDemoScreenshots(to outputDirectory: URL, completion: @escaping (Bool) -> Void) {
        guard let window = window else {
            completion(false)
            return
        }

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        (window as? EscHandlingWindow)?.ignoresScreenBounds = true
        window.setContentSize(NSSize(width: 1320, height: 840))
        window.orderFrontRegardless()
        state.activateDemoMode()

        func snap(_ filename: String) {
            state.flushPendingChanges()
            window.layoutIfNeeded()
            rootView.layoutSubtreeIfNeeded()
            // The frame view also contains the window buttons.
            let target: NSView = rootView.superview ?? rootView
            ShadowCheck.look(at: rootView, place: filename)
            HoverCheck.look(at: rootView, place: filename)
            guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
            target.cacheDisplay(in: target.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let file = outputDirectory.appendingPathComponent(filename)
                try? png.write(to: file, options: .atomic)
            }
        }

        /// PDFKit draws pages in its own tiled layers, which `cacheDisplay` cannot see. Let the window
        /// server deliver the composited window instead (best effort).
        func snapComposited(_ filename: String) {
            Self.capture(["-o", "-l", String(window.windowNumber)], to: outputDirectory.appendingPathComponent(filename))
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            // 1. Dashboard (Light)
            window.appearance = NSAppearance(named: .aqua)
            self.state.isGlassEnabled = true
            self.state.showsTwoPages = false
            self.state.selectDestination(.dashboard)
            self.refreshAllUI()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                snap("01-dashboard-light.png")

                // 2. Document Grid with Glass & Studium Badges (Light)
                self.state.selectDestination(.allDocuments)
                self.state.displayMode = .grid
                self.refreshAllUI()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    snap("02-grid-light.png")

                    // 3. Document Grid (Dark)
                    window.appearance = NSAppearance(named: .darkAqua)
                    self.refreshAllUI()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        snap("03-grid-dark.png")

                        // 4. List View with Bulk Selection Bar (Light)
                        window.appearance = NSAppearance(named: .aqua)
                        self.state.displayMode = .list
                        self.state.setSelectionMode(true)
                        for doc in self.state.documents.prefix(3) {
                            self.state.toggleDocumentSelection(doc.id)
                        }
                        self.refreshAllUI()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            snap("04-list-bulk-light.png")

                            // 5. PDF Detail View + Editable Inspector + Studium Card
                            self.state.setSelectionMode(false)
                            if let shown = self.state.documents.first(where: { $0.id == 1002 }) {
                                self.state.isInspectorOpen = true
                                self.state.openDocumentDetail(shown)
                            }
                            self.refreshAllUI()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                                snap("05-detail-editor-light.png")
                                snapComposited("05b-detail-composited.png")

                                // 6. Studium Calendar
                                self.state.closeDocumentDetail()
                                self.state.selectDestination(.studiumCalendar)
                                self.refreshAllUI()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                                    snap("06-studium-calendar-light.png")

                                    // 7. Studium Problems
                                    self.state.selectDestination(.studiumProblems)
                                    self.refreshAllUI()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                        snap("07-studium-problems-light.png")

                                        // 8. Management View (Tags)
                                        self.state.selectDestination(.manage(.tags))
                                        self.refreshAllUI()
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                            snap("08-management-light.png")

                                            // 8b. Settings, plus the collapsed sidebar in both appearances
                                            self.state.selectDestination(.settings)
                                            self.refreshAllUI()
                                            snap("08b-settings-light.png")
                                            self.settingsVC.scrollToEnd()
                                            snap("08b2-settings-end-light.png")
                                            assert(window.contentView?.bounds.width == 1320, "A page must not resize the window")
                                            self.state.isSidebarCollapsed = true
                                            self.state.selectDestination(.inbox)
                                            snap("08c-sidebar-collapsed-light.png")
                                            window.appearance = NSAppearance(named: .darkAqua)
                                            self.state.selectDestination(.settings)
                                            self.refreshAllUI()
                                            snap("08d-settings-collapsed-dark.png")
                                            snapComposited("08e-collapsed-composited.png")
                                            window.appearance = NSAppearance(named: .aqua)
                                            self.state.isSidebarCollapsed = false

                                            // 9. + 10. Smallest window: nothing may overlap or be cut off
                                            window.setContentSize(NSSize(width: 960, height: 620))
                                            self.state.selectDestination(.allDocuments)
                                            for doc in self.state.documents.prefix(2) {
                                                self.state.toggleDocumentSelection(doc.id)
                                            }
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                                snap("09-list-bulk-minimum-size.png")
                                                let listWidth = window.contentView?.bounds.width ?? 0
                                                self.state.setSelectionMode(false)
                                                window.setContentSize(NSSize(width: 1060, height: 620))
                                                if let doc = self.state.documents.first(where: { $0.id == 1002 }) {
                                                    self.state.openDocumentDetail(doc)
                                                }
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                                                    snap("10-detail-minimum-size.png")
                                                    snapComposited("10b-detail-minimum-size-composited.png")
                                                    let detailWidth = window.contentView?.bounds.width ?? 0
                                                    let fits = listWidth == 960 && detailWidth == 1060
                                                    let widths = self.pageViews.map { "\($0.key) \(Int($0.value.fittingSize.width))" }
                                                    print("Narrowest pages: \(widths.sorted().joined(separator: ", ")), top bar \(Int(self.topBar.fittingSize.width))")
                                                    print("Smallest windows: \(fits ? "ok" : "WRONG (\(listWidth), \(detailWidth))")")
                                                    self.state.closeDocumentDetail()
                                                    let ok = self.checkClicksAtTopEdge()
                                                    print("Clicks at the top edge: \(ok ? "ok" : "BLOCKED")")
                                                    self.checkPartialUpdates(in: [.grid, .list]) { isCurrent in
                                                        print("Partial updates: \(isCurrent ? "ok" : "WRONG")")
                                                        self.checkHome(outputDirectory: outputDirectory, snap: snap) { isHomeRight in
                                                            self.captureFiltersAndSidebar(snap: snap) { areRight in
                                                                self.captureStep2States(snap: snap) { step2Right in
                                                                    self.captureStep3States(outputDirectory: outputDirectory, snap: snap) { step3Right in
                                                                        self.checkDetailPage(outputDirectory: outputDirectory, snap: snap) { step5Right in
                                                                            self.checkReading(outputDirectory: outputDirectory, snap: snap) { readingRight in
                                                                                self.checkPDFEditor(outputDirectory: outputDirectory) { step4Right in
                                                                                    let isRight = ok && fits && isCurrent && isHomeRight && areRight
                                                                                        && step2Right && step3Right && step5Right && readingRight && step4Right
                                                                                    self.checkStep7(outputDirectory: outputDirectory, snap: snap) { step7Right in
                                                                                        let areKeysRight = self.checkHistoryKeys()
                                                                                        print("Keys for back and forward: \(areKeysRight ? "ok" : "WRONG")")
                                                                                        self.checkGlass(outputDirectory: outputDirectory, snap: snap) { glassRight in
                                                                                            QuickLookDemoCheck(
                                                                                                state: self.state, window: window, quickLook: self.quickLook,
                                                                                                outputDirectory: outputDirectory
                                                                                            ).run { quickLookRight in
                                                                                                InboxDemoCheck(
                                                                                                    state: self.state, window: window,
                                                                                                    views: self.inboxDemoViews(snap: snap),
                                                                                                    outputDirectory: outputDirectory
                                                                                                ).run { inboxRight in
                                                                                                    let areAllRight = isRight && step7Right && areKeysRight
                                                                                                        && glassRight && quickLookRight && inboxRight
                                                                                                    self.checkFolderWatch(outputDirectory: outputDirectory, snap: snap) { watchRight in
                                                                                                        self.checkSelection(outputDirectory: outputDirectory, snap: snap) { selectionRight in
                                                                                                            UndoDemoCheck(
                                                                                                                state: self.state, window: window,
                                                                                                                views: UndoDemoCheck.Views(
                                                                                                                    page: { self.detailVC }, toast: self.toastBanner, snap: snap
                                                                                                                )
                                                                                                            ).run { undoRight in
                                                                                                                self.checkMenus(outputDirectory: outputDirectory) {
                                                                                                                    completion(areAllRight && watchRight && selectionRight && undoRight && $0)
                                                                                                                }
                                                                                                            }
                                                                                                        }
                                                                                                    }
                                                                                                }
                                                                                            }
                                                                                        }
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private final class CanvasRootView: NSView {
    var onDragEnteredFiles: (([URL]) -> Void)?
    var onDragExitedFiles: (() -> Void)?
    var onDroppedFiles: (([URL]) -> Void)?
    /// Asked when files arrive over the window and once more when they are dropped.
    var mayDropFiles: (() -> Bool)?
    /// Takes the documents of the app itself. They never become an upload.
    var documentDrop: DocumentDrop?
    /// Read once per drag: the mouse moves a lot, and a network drive takes its time.
    private var draggedFiles: [URL] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgCanvas, for: effectiveAppearance)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let drop = documentDrop, drop.isMeant(by: sender) { return drop.move(sender) }
        let isAllowed = mayDropFiles?() ?? true
        draggedFiles = isAllowed ? FileDropOverlayView.extractDroppableFileURLs(from: sender) : []
        guard !draggedFiles.isEmpty else { return [] }
        onDragEnteredFiles?(draggedFiles)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let drop = documentDrop, drop.isMeant(by: sender) { return drop.move(sender) }
        return draggedFiles.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        documentDrop?.leave()
        draggedFiles = []
        onDragExitedFiles?()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        draggedFiles = []
        onDragExitedFiles?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let drop = documentDrop, drop.isMeant(by: sender) { return drop.perform(sender) }
        let urls = draggedFiles
        draggedFiles = []
        guard !urls.isEmpty, mayDropFiles?() ?? true else {
            onDragExitedFiles?()
            return false
        }
        onDroppedFiles?(urls)
        return true
    }
}

final class ToastBannerView: PresentableView {
    private static let height: CGFloat = 36
    var onDismiss: (() -> Void)?
    var onUndo: (() -> Void)?
    private let surface = FloatingSurfaceView(kind: .bar, shadow: .floating, cornerRadius: ToastBannerView.height / 2)
    /// Red ground of an error, cut to shape by the glass.
    private let errorGround = NSView()
    private let label = NSTextField(labelWithString: "")
    private let undoButton = ToastUndoButton()
    private let closeBtn = NSButton()
    private var isError = false
    private var endWithUndo: [NSLayoutConstraint] = []
    private var endWithoutUndo: [NSLayoutConstraint] = []

    /// One in every window that shows messages.
    private static var all: [() -> ToastBannerView?] = []

    /// Whether somebody is about to use the message: it must not go away below the mouse or the keyboard.
    static var isAnyInUse: Bool {
        all.contains { $0().map { !$0.isHidden && !$0.isLeaving && ($0.isUnderMouse || $0.undoButton.hasKeyboardFocus) } ?? false }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        Self.all.removeAll { $0() == nil }
        Self.all.append { [weak self] in self }
        wantsLayer = true
        layer?.masksToBounds = false
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        errorGround.wantsLayer = true
        errorGround.translatesAutoresizingMaskIntoConstraints = false
        surface.glass.addSubview(errorGround)

        label.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        undoButton.target = self
        undoButton.action = #selector(undoClicked)
        undoButton.isHidden = true
        undoButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(undoButton)

        closeBtn.isBordered = false
        closeBtn.image = VectorIcons.icon(.close, size: 11, template: true)
        closeBtn.target = self
        closeBtn.action = #selector(dismissClicked)
        closeBtn.toolTip = "Meldung schließen"
        closeBtn.setAccessibilityLabel("Meldung schließen")
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeBtn)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            undoButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            undoButton.heightAnchor.constraint(equalToConstant: 26),
            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            closeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 18),
            closeBtn.heightAnchor.constraint(equalToConstant: 18)
        ])
        endWithoutUndo = [closeBtn.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8)]
        endWithUndo = [
            undoButton.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 6),
            closeBtn.leadingAnchor.constraint(equalTo: undoButton.trailingAnchor, constant: 4)
        ]
        NSLayoutConstraint.activate(endWithoutUndo)
        for ground in [surface, errorGround] {
            NSLayoutConstraint.activate([
                ground.leadingAnchor.constraint(equalTo: leadingAnchor),
                ground.trailingAnchor.constraint(equalTo: trailingAnchor),
                ground.topAnchor.constraint(equalTo: topAnchor),
                ground.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(message: String, isError: Bool, offersUndo: Bool) {
        self.isError = isError
        label.stringValue = message
        if undoButton.isHidden == offersUndo {
            undoButton.isHidden = !offersUndo
            NSLayoutConstraint.deactivate(offersUndo ? endWithoutUndo : endWithUndo)
            NSLayoutConstraint.activate(offersUndo ? endWithUndo : endWithoutUndo)
        }
        // A long one is cut off at its end.
        toolTip = message
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        errorGround.layer?.backgroundColor = isError
            ? RedesignTheme.resolveCGColor(RedesignTheme.dangerLens, for: effectiveAppearance)
            : NSColor.clear.cgColor
        label.textColor = isError ? RedesignTheme.dangerOnGlass : RedesignTheme.textPrimary
        closeBtn.contentTintColor = isError ? RedesignTheme.dangerOnGlass : RedesignTheme.secondaryOnGlass
    }

    @objc private func dismissClicked() {
        onDismiss?()
    }

    @objc private func undoClicked() {
        onUndo?()
    }

    /// For the demo run.
    var demoUndoButton: NSButton { undoButton }
    /// Whether the text, the button and the cross stand next to each other within the banner.
    var demoIsTidy: Bool {
        layoutSubtreeIfNeeded()
        let parts: [NSRect] = [label.frame] + (undoButton.isHidden ? [] : [undoButton.frame]) + [closeBtn.frame]
        return zip(parts, parts.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 2 } && parts.allSatisfy { $0.width > 10 }
            && parts.allSatisfy { bounds.insetBy(dx: -1, dy: -1).contains($0) }
    }
}

/// "Rückgängig" within a message. The text gives way before it does.
private final class ToastUndoButton: RingButton {
    private var hover: HoverTracker?
    private var isHovered = false { didSet { applyColors() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        layer?.cornerRadius = 13
        toolTip = "Rückgängig (⌘Z)"
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        hover = HoverTracker(self) { [weak self] in self?.isHovered = $0 }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attributedTitle.size().width) + 20, height: 26)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        attributedTitle = NSAttributedString(string: "Rückgängig", attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: RedesignTheme.accentOnGlass
        ])
        layer?.backgroundColor = isHovered
            ? RedesignTheme.resolveCGColor(RedesignTheme.hoverOnGlass, for: effectiveAppearance) : NSColor.clear.cgColor
    }
}

private final class ListWorkspaceView: NSView {
    var onWidthChanged: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard !isHidden, bounds.width > 100, abs(bounds.width - lastWidth) > 0.5 else { return }
        lastWidth = bounds.width
        onWidthChanged?(bounds.width)
    }
}

private final class EscHandlingWindow: NSWindow {
    var onEscapeKey: (() -> Bool)?
    var onNavigateBack: (() -> Void)?
    var onNavigateForward: (() -> Void)?
    /// Who takes what an iPhone or iPad scans or photographs.
    var requestor: ((NSPasteboard.PasteboardType?, NSPasteboard.PasteboardType?) -> Any?)?
    /// CI runners have small displays; screenshots still need the real window size.
    var ignoresScreenBounds = false
    /// The last action on documents, for the menu.
    var undoName: (() -> String?)?
    var onUndo: (() -> Void)?
    private weak var undoItem: NSMenuItem?

    // The window is where the menu's undo: ends up.
    /// Whoever types means the text.
    private var isTyping: Bool { (firstResponder as? NSTextView)?.isEditable == true }

    @objc func undo(_ sender: Any?) {
        if isTyping { firstResponder?.undoManager?.undo() } else if attachedSheet == nil { onUndo?() }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(undo(_:)) else { return super.validateMenuItem(menuItem) }
        undoItem = menuItem
        let name = isTyping || attachedSheet != nil ? nil : undoName?()
        menuItem.title = name.map { "Widerrufen: \($0)" } ?? "Widerrufen"
        return isTyping ? firstResponder?.undoManager?.canUndo == true : name != nil
    }

    /// Other windows undo something else.
    override func resignKey() {
        super.resignKey()
        undoItem?.title = "Widerrufen"
    }

    /// Skips the open document of the inbox. Returns `false` if there is none to go on from.
    var onSkipInboxDocument: (() -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Arrow keys always carry `.function` and `.numericPad` as well.
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // With Return the menu does not look at the shift key: the item for command return, which is the first of
        // the two, would take this one as well and the document would be done instead of skipped.
        if attachedSheet == nil, mods == [.command, .shift], event.keyCode == 36, onSkipInboxDocument?() == true {
            return true
        }
        if attachedSheet == nil, mods == .command, !(firstResponder is NSTextView) {
            if event.keyCode == 123 { // Left arrow
                onNavigateBack?()
                return true
            }
            if event.keyCode == 124 { // Right arrow
                onNavigateForward?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        // The menu of the menu bar is meant, not the context menus of documents: those get devices, too, if they can.
        let event = NSApp.currentEvent
        let isContextMenu = event?.type == .rightMouseDown
            || (event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true)
        return (isContextMenu ? nil : requestor?(sendType, returnType))
            ?? super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return ignoresScreenBounds ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    /// The sidebar shows its own buttons. In full screen the originals slide in with the menu bar.
    var hidesSystemButtons = false {
        didSet {
            hideSystemButtons(hidesSystemButtons)
        }
    }

    // The `perform…` variants simulate a click on the system buttons; don't depend on hidden ones.
    override func performClose(_ sender: Any?) {
        guard attachedSheet == nil else { NSSound.beep(); return }
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }

    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
    override func performZoom(_ sender: Any?) { zoom(sender) }

    override func keyDown(with event: NSEvent) {
        // Held down, the key that has closed Quick Look must not close the next thing as well.
        if event.keyCode == 53, event.isARepeat || onEscapeKey?() == true {
            return
        }
        super.keyDown(with: event)
    }
}
