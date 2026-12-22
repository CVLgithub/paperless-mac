import AppKit
import PaperlessCore

final class MainWindowController: NSWindowController {
    let state: AppState

    private let rootView = CanvasRootView()
    private let sidebarVC: SidebarViewController
    private var sidebarWidthConstraint: NSLayoutConstraint?

    private let workspaceContainer = NSView()
    private let topBar: TopBarView
    private let listWorkspace = NSView()
    private let filterBar: FilterBarView
    private let gridVC: DocumentGridViewController
    private let listVC: DocumentListViewController
    private let detailVC: DocumentDetailViewController

    private var activeLoginController: LoginWindowController?

    init(state: AppState) {
        self.state = state

        let window = EscHandlingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Paperless"
        window.minSize = NSSize(width: 900, height: 600)
        window.center()

        var openLoginClosure: (() -> Void)?
        var logoutClosure: (() -> Void)?
        var exportCurrentClosure: (() -> Void)?
        var exportSpecificClosure: ((PaperlessDocument) -> Void)?

        self.sidebarVC = SidebarViewController(
            state: state,
            onConnectRequest: { openLoginClosure?() },
            onLogoutRequest: { logoutClosure?() }
        )

        self.topBar = TopBarView(
            state: state,
            onConnectRequest: { openLoginClosure?() },
            onExportDocument: { exportCurrentClosure?() }
        )

        self.filterBar = FilterBarView(state: state)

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

        self.detailVC = DocumentDetailViewController(
            state: state,
            onExportDocument: { exportCurrentClosure?() }
        )

        super.init(window: window)

        window.onEscapeKey = { [weak self] in
            if self?.state.openDocument != nil {
                self?.state.closeDocumentDetail()
                return true
            }
            return false
        }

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

        setupLayout()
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

        // Floating rounded sidebar with 12pt outer margin
        let sidebarView = sidebarVC.view
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(sidebarView)

        workspaceContainer.wantsLayer = true
        workspaceContainer.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(workspaceContainer)

        topBar.translatesAutoresizingMaskIntoConstraints = false
        workspaceContainer.addSubview(topBar)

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

        let detailView = detailVC.view
        detailView.translatesAutoresizingMaskIntoConstraints = false
        workspaceContainer.addSubview(detailView)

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

            detailView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            detailView.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
            detailView.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
            detailView.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor)
        ])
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
    }

    @objc private func stateDidChange() {
        refreshAllUI()
    }

    @objc private func glassSettingDidChange() {
        let enabled = state.isGlassEnabled
        sidebarVC.updateGlass(enabled)
        topBar.updateGlass(enabled)
        detailVC.updateGlass(enabled)
    }

    @objc private func sessionUnauthorized() {
        let alert = NSAlert()
        alert.messageText = "Anmeldung abgelaufen"
        alert.informativeText = "Das gespeicherte Token wurde vom Server abgelehnt. Bitte melde dich erneut an."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Neu anmelden")
        alert.addButton(withTitle: "Demo-Ansicht")
        guard let win = window else { return }
        alert.beginSheetModal(for: win) { [weak self] response in
            guard let self = self else { return }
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

        let inDetail = (state.openDocument != nil)
        listWorkspace.isHidden = inDetail
        detailVC.view.isHidden = !inDetail

        if !inDetail {
            let showGrid = (state.displayMode == .grid)
            gridVC.view.isHidden = !showGrid
            listVC.view.isHidden = showGrid
        }

        sidebarVC.refresh()
        topBar.refresh()
        filterBar.refresh()
        if inDetail {
            detailVC.refresh()
        } else if state.displayMode == .grid {
            gridVC.refresh()
        } else {
            listVC.refresh()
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

    // MARK: - Headless Demo Screenshot Capture for CI

    func captureDemoScreenshots(to outputDirectory: URL, completion: @escaping (Bool) -> Void) {
        guard let window = window else {
            completion(false)
            return
        }

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        window.setContentSize(NSSize(width: 1280, height: 820))
        window.orderFrontRegardless()
        state.activateDemoMode()

        func snap(_ filename: String) {
            window.layoutIfNeeded()
            rootView.layoutSubtreeIfNeeded()
            guard let rep = rootView.bitmapImageRepForCachingDisplay(in: rootView.bounds) else { return }
            rootView.cacheDisplay(in: rootView.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let target = outputDirectory.appendingPathComponent(filename)
                try? png.write(to: target, options: .atomic)
            }
        }

        // Wait briefly for async demo PDF thumbnails to finish decoding off the main thread
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            // 1. Light Grid with Glass
            window.appearance = NSAppearance(named: .aqua)
            self.state.isGlassEnabled = true
            self.state.displayMode = .grid
            self.state.closeDocumentDetail()
            self.refreshAllUI()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                snap("01-grid-light.png")

                // 2. Dark Grid with Glass
                window.appearance = NSAppearance(named: .darkAqua)
                self.refreshAllUI()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    snap("02-grid-dark.png")

                    // 3. Light List View
                    window.appearance = NSAppearance(named: .aqua)
                    self.state.displayMode = .list
                    self.refreshAllUI()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        snap("03-list-light.png")

                        // 4. Light Grid without Glass (for visual comparison)
                        self.state.isGlassEnabled = false
                        self.state.displayMode = .grid
                        self.refreshAllUI()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            snap("04-grid-no-glass-light.png")

                            // 5. PDF Detail View + Inspector (Light, Glass on)
                            self.state.isGlassEnabled = true
                            if let firstDoc = self.state.documents.first {
                                self.state.isInspectorOpen = true
                                self.state.openDocumentDetail(firstDoc)
                            }
                            self.refreshAllUI()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                                snap("05-detail-pdf-light.png")
                                completion(true)
                            }
                        }
                    }
                }
            }
        }
    }
}

private final class CanvasRootView: NSView {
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
}

private final class EscHandlingWindow: NSWindow {
    var onEscapeKey: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, onEscapeKey?() == true {
            return
        }
        super.keyDown(with: event)
    }
}
