import AppKit
import PaperlessCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let state: AppState

    private let rootView = CanvasRootView()
    private let sidebarVC: SidebarViewController
    private var sidebarWidthConstraint: NSLayoutConstraint?

    private let workspaceContainer = NSView()
    private let topBar: TopBarView

    // Content Views
    private let dashboardVC: DashboardViewController
    private let listWorkspace = NSView()
    private let filterBar: FilterBarView
    private let gridVC: DocumentGridViewController
    private let listVC: DocumentListViewController
    private let bulkActionBar: BulkActionBarView
    private let detailVC: DocumentDetailViewController
    private let tasksVC: TasksViewController
    private let trashVC: TrashViewController
    private let managementVC: ManagementViewController

    // Studium Views
    private let studiumCalendarVC: StudiumCalendarViewController
    private let studiumEventsVC: StudiumEventsViewController
    private let studiumProblemsVC: StudiumProblemsViewController
    private let studiumSettingsVC: StudiumSettingsViewController
    private let settingsVC: SettingsViewController

    // Overlays & Banners
    private let fileDropOverlay = FileDropOverlayView()
    private let toastBanner = ToastBannerView()

    // Active Modal Sheet Controllers
    private var activeLoginController: LoginWindowController?
    private var activeUploadController: UploadDialogController?
    private var activeSaveViewController: SaveViewDialogController?

    private var isShowingUnauthorizedAlert = false
    /// Studium page + data version currently on screen; avoids refetching on unrelated state changes.
    private var shownStudiumKey: String?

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
        window.center()

        var openLoginClosure: (() -> Void)?
        var logoutClosure: (() -> Void)?
        var exportCurrentClosure: (() -> Void)?
        var exportSpecificClosure: ((PaperlessDocument) -> Void)?
        var uploadRequestClosure: (([URL]) -> Void)?
        var printCurrentClosure: (() -> Void)?
        var saveViewClosure: (() -> Void)?
        var hostWindowClosure: (() -> NSWindow?)?

        self.sidebarVC = SidebarViewController(state: state)

        self.settingsVC = SettingsViewController(
            state: state,
            onConnectRequest: { openLoginClosure?() },
            onLogoutRequest: { logoutClosure?() }
        )

        self.topBar = TopBarView(
            state: state,
            onConnectRequest: { openLoginClosure?() },
            onExportDocument: { exportCurrentClosure?() },
            onUploadRequest: { uploadRequestClosure?([]) },
            onPrintDocument: { printCurrentClosure?() }
        )

        self.dashboardVC = DashboardViewController(
            state: state,
            onOpenDocument: { doc in state.openDocumentDetail(doc) },
            onNavigate: { dest in state.selectDestination(dest) }
        )

        self.filterBar = FilterBarView(
            state: state,
            onRequestSaveView: { saveViewClosure?() }
        )

        self.gridVC = DocumentGridViewController(
            state: state,
            onOpenDocument: { doc in state.openDocumentDetail(doc) },
            onExportDocument: { doc in exportSpecificClosure?(doc) }
        )

        self.listVC = DocumentListViewController(
            state: state,
            onOpenDocument: { doc in state.openDocumentDetail(doc) },
            onExportDocument: { doc in exportSpecificClosure?(doc) }
        )

        self.bulkActionBar = BulkActionBarView(
            state: state,
            hostWindowProvider: { hostWindowClosure?() }
        )

        self.detailVC = DocumentDetailViewController(
            state: state,
            onExportDocument: { exportCurrentClosure?() },
            studiumSectionBuilder: { doc in
                StudiumDocumentEventView(
                    state: state,
                    document: doc,
                    hostWindowProvider: { hostWindowClosure?() }
                )
            }
        )

        self.tasksVC = TasksViewController(
            state: state,
            onOpenDocumentID: { docID in state.openDocumentDetail(byID: docID) }
        )

        self.trashVC = TrashViewController(state: state)

        self.managementVC = ManagementViewController(
            state: state,
            onOpenDocumentID: { docID in state.openDocumentDetail(byID: docID) }
        )

        self.studiumCalendarVC = StudiumCalendarViewController(
            state: state,
            onOpenDocumentID: { docID in state.openDocumentDetail(byID: docID) },
            onOpenSettings: { state.selectDestination(.studiumSettings) }
        )

        self.studiumEventsVC = StudiumEventsViewController(
            state: state,
            onOpenDocumentID: { docID in state.openDocumentDetail(byID: docID) },
            onOpenSettings: { state.selectDestination(.studiumSettings) }
        )

        self.studiumProblemsVC = StudiumProblemsViewController(
            state: state,
            onOpenDocumentID: { docID in state.openDocumentDetail(byID: docID) },
            onOpenSettings: { state.selectDestination(.studiumSettings) }
        )

        self.studiumSettingsVC = StudiumSettingsViewController(state: state)

        super.init(window: window)
        window.delegate = self

        window.onEscapeKey = { [weak self] in
            if self?.state.openDocument != nil {
                self?.state.closeDocumentDetail()
                return true
            }
            if self?.state.isSelectionMode == true {
                self?.state.setSelectionMode(false)
                return true
            }
            return false
        }

        hostWindowClosure = { [weak self] in self?.window }
        openLoginClosure = { [weak self] in self?.presentLoginSheet(showsCancel: true) }
        logoutClosure = { [weak self] in self?.handleLogout() }
        exportCurrentClosure = { [weak self] in
            if let doc = self?.state.openDocument {
                self?.exportDocument(doc)
            }
        }
        exportSpecificClosure = { [weak self] doc in
            self?.exportDocument(doc)
        }
        uploadRequestClosure = { [weak self] urls in
            self?.presentUploadDialog(initialURLs: urls)
        }
        printCurrentClosure = { [weak self] in
            self?.printCurrentDocument()
        }
        saveViewClosure = { [weak self] in
            self?.presentSaveViewDialog()
        }

        setupLayout()
        window.hidesSystemButtons = true
        setupGlobalDragIn()
        observeState()
        refreshAllUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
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

        // Document List Workspace (FilterBar + Grid/List + Floating BulkBar)
        listWorkspace.translatesAutoresizingMaskIntoConstraints = false
        workspaceContainer.addSubview(listWorkspace)

        filterBar.translatesAutoresizingMaskIntoConstraints = false
        listWorkspace.addSubview(filterBar)

        let gridView = gridVC.view
        gridView.translatesAutoresizingMaskIntoConstraints = false
        listWorkspace.addSubview(gridView)

        let listView = listVC.view
        listView.translatesAutoresizingMaskIntoConstraints = false
        listWorkspace.addSubview(listView)

        bulkActionBar.isHidden = true
        bulkActionBar.translatesAutoresizingMaskIntoConstraints = false
        listWorkspace.addSubview(bulkActionBar)

        // Attach all secondary & full-page workspaces pinned below topBar
        let pageViews: [NSView] = [
            dashboardVC.view,
            detailVC.view,
            tasksVC.view,
            trashVC.view,
            managementVC.view,
            studiumCalendarVC.view,
            studiumEventsVC.view,
            studiumProblemsVC.view,
            studiumSettingsVC.view,
            settingsVC.view
        ]
        for pv in pageViews {
            pv.isHidden = true
            pv.translatesAutoresizingMaskIntoConstraints = false
            workspaceContainer.addSubview(pv)
            NSLayoutConstraint.activate([
                pv.topAnchor.constraint(equalTo: topBar.bottomAnchor),
                pv.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
                pv.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
                pv.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor)
            ])
        }

        // Global Drag-In Overlay (covers entire window above everything)
        fileDropOverlay.isHidden = true
        fileDropOverlay.updateGlass(state.isGlassEnabled)
        fileDropOverlay.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(fileDropOverlay)

        // Toast Banner (top-center of workspace)
        toastBanner.isHidden = true
        toastBanner.onDismiss = { [weak self] in self?.state.dismissToast() }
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

            listWorkspace.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            listWorkspace.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
            listWorkspace.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
            listWorkspace.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor),

            filterBar.topAnchor.constraint(equalTo: listWorkspace.topAnchor),
            filterBar.leadingAnchor.constraint(equalTo: listWorkspace.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: listWorkspace.trailingAnchor),

            gridView.topAnchor.constraint(equalTo: filterBar.bottomAnchor),
            gridView.leadingAnchor.constraint(equalTo: listWorkspace.leadingAnchor),
            gridView.trailingAnchor.constraint(equalTo: listWorkspace.trailingAnchor),
            gridView.bottomAnchor.constraint(equalTo: listWorkspace.bottomAnchor),

            listView.topAnchor.constraint(equalTo: filterBar.bottomAnchor),
            listView.leadingAnchor.constraint(equalTo: listWorkspace.leadingAnchor),
            listView.trailingAnchor.constraint(equalTo: listWorkspace.trailingAnchor),
            listView.bottomAnchor.constraint(equalTo: listWorkspace.bottomAnchor),

            bulkActionBar.centerXAnchor.constraint(equalTo: listWorkspace.centerXAnchor),
            bulkActionBar.leadingAnchor.constraint(greaterThanOrEqualTo: listWorkspace.leadingAnchor, constant: 12),
            bulkActionBar.bottomAnchor.constraint(equalTo: listWorkspace.bottomAnchor, constant: -16),

            fileDropOverlay.topAnchor.constraint(equalTo: rootView.topAnchor),
            fileDropOverlay.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            fileDropOverlay.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            fileDropOverlay.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            toastBanner.centerXAnchor.constraint(equalTo: workspaceContainer.centerXAnchor),
            toastBanner.leadingAnchor.constraint(greaterThanOrEqualTo: workspaceContainer.leadingAnchor, constant: 16),
            toastBanner.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10)
        ])
    }

    private func setupGlobalDragIn() {
        rootView.registerForDraggedTypes([.fileURL])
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(stateDidChange),
            name: .paperlessStateDidChange,
            object: state
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(glassSettingDidChange),
            name: .paperlessGlassSettingDidChange,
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

    @objc private func stateDidChange() {
        refreshAllUI()
    }

    @objc private func toastDidChange() {
        if let msg = state.toastMessage, !msg.isEmpty {
            toastBanner.show(message: msg, isError: state.toastIsError)
        } else {
            toastBanner.isHidden = true
        }
    }

    @objc private func glassSettingDidChange() {
        let enabled = state.isGlassEnabled
        sidebarVC.updateGlass(enabled)
        topBar.updateGlass(enabled)
        detailVC.updateGlass(enabled)
        bulkActionBar.updateGlass(enabled)
        fileDropOverlay.updateGlass(enabled)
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

    func confirmDiscardingChanges() -> Bool {
        return state.openDocument == nil || detailVC.confirmDiscardingChanges()
    }

    private func updateCompactModes() {
        let sidebar = state.isSidebarCollapsed ? RedesignTheme.sidebarCollapsedWidth : RedesignTheme.sidebarWidth
        let width = (window?.contentView?.bounds.width ?? 0) - sidebar - 2 * RedesignTheme.shellGap
        guard width > 0 else { return }
        topBar.updateCompactMode(availableWidth: width)
        bulkActionBar.updateCompactMode(availableWidth: width)
    }

    @objc private func sessionUnauthorized() {
        // Several parallel requests usually fail at once; ask only a single time.
        guard !isShowingUnauthorizedAlert, state.session != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Anmeldung abgelaufen"
        alert.informativeText = "Das gespeicherte Token wurde vom Server abgelehnt. Bitte melde dich erneut an."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Neu anmelden")
        alert.addButton(withTitle: "Demo-Ansicht")
        guard let win = window else { return }
        isShowingUnauthorizedAlert = true
        alert.beginSheetModal(for: win) { [weak self] response in
            guard let self = self else { return }
            self.isShowingUnauthorizedAlert = false
            self.state.logout()
            if response == .alertFirstButtonReturn {
                self.presentLoginSheet(showsCancel: false)
            } else {
                self.state.activateDemoMode()
            }
        }
    }

    func refreshAllUI() {
        sidebarWidthConstraint?.constant = state.isSidebarCollapsed
            ? RedesignTheme.sidebarCollapsedWidth
            : RedesignTheme.sidebarWidth

        updateCompactModes()

        let inDetail = (state.openDocument != nil)
        if !inDetail { detailVC.resetIfClosed() }

        let studiumKey = inDetail ? nil : "\(state.destination)|\(state.studiumDataVersion)"
        let studiumNeedsLoad = (studiumKey != shownStudiumKey)
        shownStudiumKey = studiumKey

        let settingsWereHidden = settingsVC.view.isHidden

        // Hide all workspaces first
        dashboardVC.view.isHidden = true
        listWorkspace.isHidden = true
        detailVC.view.isHidden = true
        tasksVC.view.isHidden = true
        trashVC.view.isHidden = true
        managementVC.view.isHidden = true
        studiumCalendarVC.view.isHidden = true
        studiumEventsVC.view.isHidden = true
        studiumProblemsVC.view.isHidden = true
        studiumSettingsVC.view.isHidden = true
        settingsVC.view.isHidden = (inDetail || state.destination != .settings)

        sidebarVC.refresh()
        topBar.refresh()

        if inDetail {
            detailVC.view.isHidden = false
            detailVC.refresh()
        } else {
            switch state.destination {
            case .dashboard:
                dashboardVC.view.isHidden = false
                dashboardVC.refresh()
            case .allDocuments, .inbox, .savedView, .tag, .correspondent, .documentType:
                listWorkspace.isHidden = false
                let showGrid = (state.displayMode == .grid)
                gridVC.view.isHidden = !showGrid
                listVC.view.isHidden = showGrid
                filterBar.refresh()
                if showGrid {
                    gridVC.refresh()
                } else {
                    listVC.refresh()
                }
                let showBulk = state.isSelectionMode && !state.selectedDocumentIDs.isEmpty
                bulkActionBar.isHidden = !showBulk
                if showBulk {
                    bulkActionBar.updateGlass(state.isGlassEnabled)
                    bulkActionBar.refresh()
                }
            case .tasks:
                tasksVC.view.isHidden = false
                tasksVC.refresh()
            case .trash:
                trashVC.view.isHidden = false
                trashVC.refresh()
            case .manage:
                managementVC.view.isHidden = false
                managementVC.refresh()
            case .studiumCalendar:
                studiumCalendarVC.view.isHidden = false
                if studiumNeedsLoad { studiumCalendarVC.refresh() }
            case .studiumEvents:
                studiumEventsVC.view.isHidden = false
                if studiumNeedsLoad { studiumEventsVC.refresh() }
            case .studiumProblems:
                studiumProblemsVC.view.isHidden = false
                if studiumNeedsLoad { studiumProblemsVC.refresh() }
            case .studiumSettings:
                studiumSettingsVC.view.isHidden = false
                if studiumNeedsLoad { studiumSettingsVC.refresh() }
            case .settings:
                settingsVC.refresh()
                if settingsWereHidden { settingsVC.updateStorage() }
            }
        }

        if let doc = state.openDocument {
            window?.title = "\(doc.displayTitle) — Paperless"
        } else {
            window?.title = "\(state.pageTitle) — Paperless"
        }
    }

    func focusSearchField() {
        if state.openDocument != nil {
            state.closeDocumentDetail()
        }
        topBar.focusSearch()
    }

    func printCurrentDocument() {
        if state.openDocument != nil {
            detailVC.printCurrentDocument()
        }
    }

    func presentUploadDialog(initialURLs: [URL] = []) {
        guard let parent = window else { return }
        let uploadWC = UploadDialogController(state: state, initialURLs: initialURLs) { [weak self] in
            self?.activeUploadController = nil
        }
        activeUploadController = uploadWC
        if let sheet = uploadWC.window {
            parent.beginSheet(sheet) { [weak self] _ in
                self?.activeUploadController = nil
            }
        }
    }

    func presentSaveViewDialog() {
        guard let parent = window else { return }
        let rules = state.currentFilterRules()
        let saveWC = SaveViewDialogController(
            state: state,
            editingView: nil,
            initialFilterRules: rules
        ) { [weak self] _ in
            self?.activeSaveViewController = nil
        }
        activeSaveViewController = saveWC
        if let sheet = saveWC.window {
            parent.beginSheet(sheet) { [weak self] _ in
                self?.activeSaveViewController = nil
            }
        }
    }

    func presentLoginSheet(showsCancel: Bool) {
        guard let parent = window else { return }
        let loginWC = LoginWindowController(
            state: state,
            showsCancel: showsCancel,
            onAuthenticated: { [weak self] session in
                self?.activeLoginController = nil
                self?.state.activateLiveSession(session)
            },
            onOpenDemo: { [weak self] in
                self?.activeLoginController = nil
                self?.state.activateDemoMode()
            }
        )
        activeLoginController = loginWC
        if let sheetWindow = loginWC.window {
            parent.beginSheet(sheetWindow) { [weak self] _ in
                self?.activeLoginController = nil
            }
        }
    }

    func handleLogout() {
        state.logout()
        presentLoginSheet(showsCancel: false)
    }

    func exportDocument(_ document: PaperlessDocument) {
        guard let win = window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FilenameBuilder.suggestedFilename(for: document)
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: win) { [weak self] response in
            guard response == .OK, let destURL = panel.url, let self = self else { return }
            DragFileManager.shared.ensureLocalFile(for: document, state: self.state) { result in
                switch result {
                case .success(let localURL):
                    do {
                        let fm = FileManager.default
                        if fm.fileExists(atPath: destURL.path) {
                            try fm.removeItem(at: destURL)
                        }
                        try fm.copyItem(at: localURL, to: destURL)
                        self.state.showToast("Dokument exportiert.")
                    } catch {
                        self.presentErrorAlert(title: "Export fehlgeschlagen", message: error.localizedDescription)
                    }
                case .failure(let apiError):
                    self.presentErrorAlert(title: "Download fehlgeschlagen", message: apiError.userMessage)
                }
            }
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        guard let win = window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.beginSheetModal(for: win, completionHandler: nil)
    }

    /// The top bar reaches into the area of the invisible title bar, which must not swallow clicks.
    private func checkClicksAtTopEdge() -> Bool {
        guard let window = window else { return false }
        window.layoutIfNeeded()
        state.displayMode = .list
        let button = topBar.gridToggle
        // 2 pt below the button's upper edge, well inside the title bar
        let local = NSPoint(x: button.bounds.midX, y: button.isFlipped ? 2 : button.bounds.maxY - 2)
        let point = button.convert(local, to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            return NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return false }
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        print("Point \(point), content layout \(window.contentLayoutRect)")
        return state.displayMode == .grid
    }

    // MARK: - Headless Demo Screenshot Capture for CI (Fictional Data Only)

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
            window.layoutIfNeeded()
            rootView.layoutSubtreeIfNeeded()
            // The frame view also contains the window buttons.
            let target: NSView = rootView.superview ?? rootView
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
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [
                "-x", "-o", "-l", String(window.windowNumber),
                outputDirectory.appendingPathComponent(filename).path
            ]
            guard (try? process.run()) != nil else { return }
            let deadline = Date().addingTimeInterval(10)
            while process.isRunning && Date() < deadline { usleep(50_000) }
            if process.isRunning { process.terminate() }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            // 1. Dashboard (Light)
            window.appearance = NSAppearance(named: .aqua)
            self.state.isGlassEnabled = true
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
                            if let firstDoc = self.state.documents.first {
                                self.state.isInspectorOpen = true
                                self.state.openDocumentDetail(firstDoc)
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
                                                self.state.setSelectionMode(false)
                                                if let doc = self.state.documents.first {
                                                    self.state.openDocumentDetail(doc)
                                                }
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                                                    snap("10-detail-minimum-size.png")
                                                    self.state.closeDocumentDetail()
                                                    let ok = self.checkClicksAtTopEdge()
                                                    print("Clicks at the top edge: \(ok ? "ok" : "BLOCKED")")
                                                    completion(ok)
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
        let urls = FileDropOverlayView.extractDroppableFileURLs(from: sender)
        guard !urls.isEmpty else { return [] }
        onDragEnteredFiles?(urls)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = FileDropOverlayView.extractDroppableFileURLs(from: sender)
        return urls.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExitedFiles?()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragExitedFiles?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = FileDropOverlayView.extractDroppableFileURLs(from: sender)
        guard !urls.isEmpty else {
            onDragExitedFiles?()
            return false
        }
        onDroppedFiles?(urls)
        return true
    }
}

private final class ToastBannerView: NSView {
    var onDismiss: (() -> Void)?
    private let label = NSTextField(labelWithString: "")
    private let closeBtn = NSButton()
    private var isError = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.borderWidth = 1

        label.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        closeBtn.isBordered = false
        closeBtn.image = VectorIcons.icon(.close, size: 11, template: true)
        closeBtn.target = self
        closeBtn.action = #selector(dismissClicked)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeBtn)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeBtn.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            closeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 18),
            closeBtn.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(message: String, isError: Bool) {
        self.isError = isError
        label.stringValue = message
        isHidden = false
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isError {
            layer?.backgroundColor = RedesignTheme.resolveOpaque(RedesignTheme.dangerSoft, over: RedesignTheme.bgSurface, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
            label.textColor = RedesignTheme.danger
            closeBtn.contentTintColor = RedesignTheme.danger
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgGlassStrongSolid, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)
            label.textColor = RedesignTheme.textPrimary
            closeBtn.contentTintColor = RedesignTheme.textSecondary
        }
    }

    @objc private func dismissClicked() {
        onDismiss?()
    }
}

private final class EscHandlingWindow: NSWindow {
    var onEscapeKey: (() -> Bool)?
    /// CI runners have small displays; screenshots still need the real window size.
    var ignoresScreenBounds = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return ignoresScreenBounds ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    /// The sidebar shows its own buttons. In full screen the originals slide in with the menu bar.
    var hidesSystemButtons = false {
        didSet {
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                standardWindowButton(type)?.isHidden = hidesSystemButtons
            }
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
        if event.keyCode == 53, onEscapeKey?() == true {
            return
        }
        super.keyDown(with: event)
    }
}
