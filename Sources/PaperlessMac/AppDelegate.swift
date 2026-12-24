import AppKit
import PaperlessCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let state = AppState()
    private var mainWindowController: MainWindowController?
    private var benchmarkRunner: BenchmarkRunner?
    private var workflowBenchmark: WorkflowBenchmark?
    private var returnRefresher: ReturnRefresher?
    private var automaticUploads: AutomaticUploads?
    private var glassMenuItem: NSMenuItem?
    private var gridMenuItem: NSMenuItem?
    private var listMenuItem: NSMenuItem?
    /// Opened with the app, before there was a window.
    private var filesAtStart: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        applyAppearance()

        // Headless CI performance mode: `PaperlessMac --benchmark /path/to/result.json`
        if let resultPath = argumentValue(after: "--benchmark") {
            benchmarkRunner = BenchmarkRunner(outputURL: URL(fileURLWithPath: resultPath))
            benchmarkRunner?.start()
            return
        }
        // The same for the PDF editor and the study pages: `PaperlessMac --benchmark-editor /path/to/result.json`
        if let resultPath = argumentValue(after: "--benchmark-editor") {
            workflowBenchmark = WorkflowBenchmark(outputURL: URL(fileURLWithPath: resultPath))
            workflowBenchmark?.start()
            return
        }

        removeOldResponseCache()
        removeLeftUploads()

        let controller = MainWindowController(state: state)
        mainWindowController = controller
        automaticUploads = AutomaticUploads(state: state, controller: controller, isQuiet: screenshotOutputArgument() != nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncMenuStates),
            name: .paperlessStateDidChange,
            object: state
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncMenuStates),
            name: .paperlessGlassSettingDidChange,
            object: state
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyAppearance),
            name: .paperlessAppearanceDidChange,
            object: state
        )

        // Headless CI screenshot mode: `PaperlessMac --render-demo-screenshots /path/to/dir`
        if let dirPath = screenshotOutputArgument() {
            let outputURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            controller.captureDemoScreenshots(to: outputURL) { success in
                exit(success ? 0 : 1)
            }
            return
        }

        controller.openWhereItWas()
        NSApp.activate(ignoringOtherApps: true)

        if !state.restoreSavedSessionIfAvailable() {
            state.activateDemoMode()
            controller.presentLoginSheet(showsCancel: true)
        }
        returnRefresher = ReturnRefresher(
            hasUnsavedInput: { [weak controller] in controller?.isBusyWithInput ?? true },
            refresh: { [state] completion in state.refreshAfterReturn(completion: completion) }
        )
        syncMenuStates()
        controller.importer.receive(filesAtStart)
        filesAtStart = []
        controller.importer.registerService()
    }

    /// "Open with" and files dropped on the icon in the Dock. The first ones come before the app has finished
    /// its start.
    func application(_ application: NSApplication, open urls: [URL]) {
        // AppKit may also take a path among the arguments for a file to open. Runs that make pictures or
        // measure must not end up with a dialog.
        let automaticRuns = ["--benchmark", "--benchmark-editor", "--render-demo-screenshots"]
        guard !automaticRuns.contains(where: { argumentValue(after: $0) != nil }) else { return }
        if let controller = mainWindowController {
            controller.importer.receiveAndShow(urls)
        } else {
            filesAtStart += urls
        }
    }

    /// What was written for an upload that ended together with the app. It contains documents.
    private func removeLeftUploads() {
        let manager = FileManager.default, folder = manager.temporaryDirectory
        let left = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { file in
            ["paperless-upload-", "paperless-merge-", ImportFolder.prefix].contains { file.lastPathComponent.hasPrefix($0) }
        }
        guard !left.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { left.forEach { try? manager.removeItem(at: $0) } }
    }

    /// Earlier versions let the system keep server answers on disk, documents included.
    private func removeOldResponseCache() {
        let key = "de.cvl.paperless-mac.removedResponseCache"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        URLCache.shared.removeAllCachedResponses()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let mainWindow = mainWindowController?.window, !mainWindow.isVisible {
            mainWindowController?.showWindow(nil)
            mainWindow.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var reply: NSApplication.TerminateReply?
        var isWaiting = false
        guard let controller = mainWindowController else { return .terminateNow }
        guard controller.importer.mayQuit() else { return .terminateCancel }
        controller.confirmLeaving { mayQuit in
            if isWaiting {
                sender.reply(toApplicationShouldTerminate: mayQuit)
            } else {
                reply = mayQuit ? .terminateNow : .terminateCancel
            }
        }
        if let reply = reply { return reply }
        isWaiting = true
        return .terminateLater
    }

    /// Also while a dialog of the PDF window is open.
    private var activePreviewController: PreviewWindowController? {
        let window = NSApp.keyWindow
        return (window?.sheetParent ?? window)?.windowController as? PreviewWindowController
    }

    private func screenshotOutputArgument() -> String? {
        return argumentValue(after: "--render-demo-screenshots")
    }

    private func argumentValue(after flag: String) -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: flag),
              idx + 1 < args.count else {
            return nil
        }
        return args[idx + 1]
    }

    // MARK: - German macOS Menu Bar

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Über Paperless für macOS", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Einstellungen…", action: #selector(goSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Mit Server verbinden…", action: #selector(openLogin), keyEquivalent: "l")
        let demoItem = NSMenuItem(title: "Demo-Ansicht öffnen", action: #selector(openDemoMode), keyEquivalent: "D")
        demoItem.keyEquivalentModifierMask = [.command, .shift]
        appMenu.addItem(demoItem)
        appMenu.addItem(withTitle: "Abmelden & Token löschen", action: #selector(logout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Paperless ausblenden", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Andere ausblenden", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Alle einblenden", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Paperless beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 2. Ablage
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "Ablage")
        fileMenu.addItem(withTitle: "Dokumente hochladen…", action: #selector(uploadDocuments), keyEquivalent: "u")
        // AppKit gives it its title and the devices nearby.
        let scanItem = NSMenuItem(title: "Vom iPhone oder iPad scannen", action: nil, keyEquivalent: "")
        scanItem.identifier = NSMenuItem.importFromDeviceIdentifier
        fileMenu.addItem(scanItem)
        fileMenu.addItem(withTitle: "Sichern", action: #selector(saveCurrentDocument), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "Erledigt und nächstes öffnen", action: #selector(finishInboxDocument), keyEquivalent: "\r")
        let skipItem = NSMenuItem(title: "Überspringen", action: #selector(skipInboxDocument), keyEquivalent: "\r")
        skipItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(skipItem)
        fileMenu.addItem(withTitle: "PDF exportieren…", action: #selector(exportCurrentDocument), keyEquivalent: "e")
        fileMenu.addItem(withTitle: "Drucken…", action: #selector(printCurrentDocument), keyEquivalent: "p")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Aktualisieren", action: #selector(refreshData), keyEquivalent: "r")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // 3. Bearbeiten
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Bearbeiten")
        editMenu.addItem(withTitle: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Suchen…", action: #selector(focusSearch), keyEquivalent: "f")
        editMenu.addItem(.separator())
        addPDFItems(to: editMenu)
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 4. Gehe zu
        let goItem = NSMenuItem()
        let goMenu = NSMenu(title: "Gehe zu")
        goMenu.addItem(withTitle: "Zurück", action: #selector(goBack), keyEquivalent: "[")
        goMenu.addItem(withTitle: "Vorwärts", action: #selector(goForward), keyEquivalent: "]")
        goMenu.addItem(.separator())
        let dashItem = NSMenuItem(title: "Startseite", action: #selector(goDashboard), keyEquivalent: "H")
        dashItem.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(dashItem)
        let inboxItem = NSMenuItem(title: "Posteingang", action: #selector(goInbox), keyEquivalent: "I")
        inboxItem.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(inboxItem)
        let allItem = NSMenuItem(title: "Alle Dokumente", action: #selector(goAllDocuments), keyEquivalent: "A")
        allItem.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(allItem)
        goMenu.addItem(.separator())
        let calItem = NSMenuItem(title: "Studium · Kalender", action: #selector(goStudiumCalendar), keyEquivalent: "K")
        calItem.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(calItem)
        let evItem = NSMenuItem(title: "Studium · Termine", action: #selector(goStudiumEvents), keyEquivalent: "T")
        evItem.keyEquivalentModifierMask = [.command, .shift]
        goMenu.addItem(evItem)
        goMenu.addItem(withTitle: "Studium · Probleme", action: #selector(goStudiumProblems), keyEquivalent: "")
        goMenu.addItem(withTitle: "Studium · Einstellungen", action: #selector(goStudiumSettings), keyEquivalent: "")
        goMenu.addItem(.separator())
        goMenu.addItem(withTitle: "Aufgaben", action: #selector(goTasks), keyEquivalent: "")
        goMenu.addItem(withTitle: "Papierkorb", action: #selector(goTrash), keyEquivalent: "")
        goMenu.addItem(withTitle: "Stammdaten & Verwaltung", action: #selector(goManage), keyEquivalent: "")
        goItem.submenu = goMenu
        mainMenu.addItem(goItem)

        // 5. Ansicht (including Glass Toggle!)
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "Ansicht")

        let grid = NSMenuItem(title: "Rasteransicht", action: #selector(setGridMode), keyEquivalent: "1")
        gridMenuItem = grid
        viewMenu.addItem(grid)

        let list = NSMenuItem(title: "Listenansicht", action: #selector(setListMode), keyEquivalent: "2")
        listMenuItem = list
        viewMenu.addItem(list)

        viewMenu.addItem(.separator())

        let sidebarItem = NSMenuItem(title: "Seitenleiste ein-/ausblenden", action: #selector(toggleSidebar), keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(sidebarItem)

        let inspectorItem = NSMenuItem(title: "Inspektor ein-/ausblenden", action: #selector(toggleInspector), keyEquivalent: "i")
        inspectorItem.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(inspectorItem)

        viewMenu.addItem(.separator())

        let glass = NSMenuItem(title: "Glas-Effekte aktivieren", action: #selector(toggleGlassEffects), keyEquivalent: "g")
        glass.keyEquivalentModifierMask = [.command, .option]
        glassMenuItem = glass
        viewMenu.addItem(glass)

        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Filter zurücksetzen", action: #selector(resetFilters), keyEquivalent: "0")

        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 6. Fenster
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Fenster")
        windowMenu.addItem(withTitle: "Im Dock ablegen", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoomen", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
        syncMenuStates()
    }

    @objc private func applyAppearance() {
        switch state.appearanceMode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// The tools of the PDF editor, with the keys of Preview.
    private func addPDFItems(to menu: NSMenu) {
        func add(_ title: String, _ action: Selector, _ key: String, to menu: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = [.command, .control]
            menu.addItem(item)
            return item
        }
        _ = add("PDF bearbeiten", #selector(togglePDFEditing), "e", to: menu)
        let tools = NSMenu(title: "PDF-Werkzeuge")
        for (index, tool) in PDFEditorTool.allCases.enumerated() {
            add(tool.germanTitle, #selector(choosePDFTool(_:)), tool.key, to: tools).tag = index
        }
        tools.addItem(.separator())
        _ = add("Text größer", #selector(makePDFTextLarger), "+", to: tools)
        _ = add("Text kleiner", #selector(makePDFTextSmaller), "-", to: tools)
        let toolsItem = NSMenuItem(title: tools.title, action: nil, keyEquivalent: "")
        toolsItem.submenu = tools
        menu.addItem(toolsItem)
    }

    /// Greys out what would do nothing right now.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let hasOpenDocument = state.openDocument != nil
        let hasData = state.isDemoMode || state.session != nil
        // A sheet has to be answered first; its text fields keep the editing commands.
        let isBlocked = mainWindowController?.window?.attachedSheet != nil

        switch menuItem.action {
        case #selector(saveCurrentDocument):
            if let preview = activePreviewController { return preview.canSave }
            return hasOpenDocument && (mainWindowController?.canSaveCurrentDocument == true) && !isBlocked
        case #selector(finishInboxDocument), #selector(skipInboxDocument):
            return mainWindowController?.pageForKeys?.canGoOnInInbox == true && !isBlocked
        case #selector(exportCurrentDocument):
            if let preview = activePreviewController { return preview.canExport }
            return hasOpenDocument && !isBlocked
        case #selector(printCurrentDocument):
            if let preview = activePreviewController { return preview.canPrint }
            return hasOpenDocument && !isBlocked
        case #selector(togglePDFEditing):
            menuItem.title = activePreviewController?.isInEditMode == true ? "Bearbeiten des PDFs beenden" : "PDF bearbeiten"
            return activePreviewController?.canToggleEditing == true
        case #selector(choosePDFTool(_:)):
            menuItem.state = activePreviewController?.activeTool == PDFEditorTool.allCases[menuItem.tag] ? .on : .off
            return activePreviewController?.canUseTools == true
        case #selector(makePDFTextLarger), #selector(makePDFTextSmaller):
            return activePreviewController?.canChangeTextSize == true
        case #selector(toggleInspector):
            return hasOpenDocument
        case #selector(logout):
            return state.session != nil && !isBlocked
        case #selector(uploadDocuments):
            return hasData && !isBlocked
        case #selector(refreshData):
            return hasData
        case #selector(resetFilters):
            return !hasOpenDocument && state.destination.isDocumentListDestination && state.hasActiveFilters
        case #selector(goBack):
            return state.canGoBack && !isBlocked
        case #selector(goForward):
            return state.canGoForward && !isBlocked
        case #selector(setGridMode), #selector(setListMode):
            return !hasOpenDocument && state.destination.isDocumentListDestination
        case #selector(focusSearch):
            if activePreviewController != nil { return true }
            return !isBlocked
        case #selector(openLogin), #selector(openDemoMode),
             #selector(goDashboard), #selector(goInbox), #selector(goAllDocuments), #selector(goStudiumCalendar),
             #selector(goStudiumEvents), #selector(goStudiumProblems), #selector(goStudiumSettings),
             #selector(goSettings), #selector(goTasks), #selector(goTrash), #selector(goManage):
            return !isBlocked
        default:
            return true
        }
    }

    @objc private func syncMenuStates() {
        glassMenuItem?.state = state.isGlassEnabled ? .on : .off
        gridMenuItem?.state = (state.displayMode == .grid) ? .on : .off
        listMenuItem?.state = (state.displayMode == .list) ? .on : .off
    }

    @objc private func showAbout() {
        ConfirmDialog.tell(
            "Paperless für macOS",
            message: "Native App für macOS 10.15 Catalina und neuer.\n\nDokumente lesen, bearbeiten, hochladen und verwalten, PDF-Seiten ordnen und beschriften, Termine im Studium zuordnen.",
            in: mainWindowController?.window
        )
    }

    @objc private func openLogin() { mainWindowController?.presentLoginSheet(showsCancel: true) }
    @objc private func openDemoMode() { mainWindowController?.openDemo() }
    @objc private func logout() { mainWindowController?.handleLogout() }
    @objc private func uploadDocuments() { mainWindowController?.presentUploadDialog(initialURLs: []) }
    @objc private func saveCurrentDocument() {
        if let preview = activePreviewController {
            preview.saveDocumentAction()
            return
        }
        mainWindowController?.saveCurrentDocument()
    }
    @objc private func finishInboxDocument() { mainWindowController?.pageForKeys?.finishInboxDocument() }
    @objc private func skipInboxDocument() { mainWindowController?.pageForKeys?.skipInboxDocument() }
    @objc private func printCurrentDocument() {
        if let preview = activePreviewController {
            preview.printDocument()
            return
        }
        mainWindowController?.printCurrentDocument()
    }
    @objc private func refreshData() { state.refreshAll() }
    @objc private func focusSearch() {
        if let preview = activePreviewController {
            preview.focusSearchField()
            return
        }
        mainWindowController?.focusSearchField()
    }
    @objc private func togglePDFEditing() { activePreviewController?.toggleEditing() }
    @objc private func choosePDFTool(_ sender: NSMenuItem) {
        activePreviewController?.chooseTool(PDFEditorTool.allCases[sender.tag])
    }
    @objc private func makePDFTextLarger() { activePreviewController?.changeTextSize(larger: true) }
    @objc private func makePDFTextSmaller() { activePreviewController?.changeTextSize(larger: false) }
    @objc private func setGridMode() { state.displayMode = .grid }
    @objc private func setListMode() { state.displayMode = .list }
    @objc private func toggleSidebar() { state.isSidebarCollapsed.toggle() }
    @objc private func toggleInspector() { state.isInspectorOpen.toggle() }
    @objc private func toggleGlassEffects() { state.isGlassEnabled.toggle() }
    @objc private func resetFilters() { state.resetFilters() }

    @objc private func goBack() { state.goBack() }
    @objc private func goForward() { state.goForward() }
    @objc private func goDashboard() { state.selectDestination(.dashboard) }
    @objc private func goInbox() { state.selectDestination(.inbox) }
    @objc private func goAllDocuments() { state.selectDestination(.allDocuments) }
    @objc private func goStudiumCalendar() { state.selectDestination(.studiumCalendar) }
    @objc private func goStudiumEvents() { state.selectDestination(.studiumEvents) }
    @objc private func goStudiumProblems() { state.selectDestination(.studiumProblems) }
    @objc private func goStudiumSettings() { state.selectDestination(.studiumSettings) }
    @objc private func goSettings() { state.selectDestination(.settings) }
    @objc private func goTasks() { state.selectDestination(.tasks) }
    @objc private func goTrash() { state.selectDestination(.trash) }
    @objc private func goManage() { state.selectDestination(.manage(.tags)) }

    @objc private func exportCurrentDocument() {
        if let preview = activePreviewController {
            let message = preview.hasUnsavedChanges
                ? "Dokument exportiert, ohne die ungesicherten Änderungen."
                : "Dokument exportiert."
            mainWindowController?.exportDocument(preview.paperlessDocument, from: preview.window, message: message)
            return
        }
        if let doc = state.openDocument {
            mainWindowController?.exportDocument(doc)
        }
    }
}
