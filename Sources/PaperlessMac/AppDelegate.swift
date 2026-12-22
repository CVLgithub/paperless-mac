import AppKit
import PaperlessCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private var mainWindowController: MainWindowController?
    private var glassMenuItem: NSMenuItem?
    private var gridMenuItem: NSMenuItem?
    private var listMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        let controller = MainWindowController(state: state)
        mainWindowController = controller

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

        // Headless CI screenshot mode: `PaperlessMac --render-demo-screenshots /path/to/dir`
        if let dirPath = screenshotOutputArgument() {
            let outputURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            controller.captureDemoScreenshots(to: outputURL) { success in
                exit(success ? 0 : 1)
            }
            return
        }

        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        if !state.restoreSavedSessionIfAvailable() {
            // Load Demo view in the background so the window looks rich immediately,
            // and offer Login sheet right away.
            state.activateDemoMode()
            controller.presentLoginSheet(showsCancel: true)
        }
        syncMenuStates()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    private func screenshotOutputArgument() -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--render-demo-screenshots"),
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
        appMenu.addItem(withTitle: "Über Paperless (Prototyp)", action: #selector(showAbout), keyEquivalent: "")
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
        fileMenu.addItem(withTitle: "PDF exportieren…", action: #selector(exportCurrentDocument), keyEquivalent: "e")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Aktualisieren", action: #selector(refreshData), keyEquivalent: "r")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // 3. Bearbeiten (required for Cmd+C/V/A/X in search & login fields)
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
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 4. Ansicht (including Glass Toggle!)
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

        // 5. Fenster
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

    @objc private func syncMenuStates() {
        glassMenuItem?.state = state.isGlassEnabled ? .on : .off
        gridMenuItem?.state = (state.displayMode == .grid) ? .on : .off
        listMenuItem?.state = (state.displayMode == .list) ? .on : .off
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "Paperless für macOS (Prototyp)"
        alert.informativeText = "Nativer AppKit- & PDFKit-Prototyp für macOS 10.15 Catalina und neuer.\n\nStrikt im Nur-Lesen-Modus (nur GET-Anfragen sowie POST /api/token/ zur Anmeldung)."
        alert.runModal()
    }

    @objc private func openLogin() { mainWindowController?.presentLoginSheet(showsCancel: true) }
    @objc private func openDemoMode() { state.activateDemoMode() }
    @objc private func logout() { mainWindowController?.handleLogout() }
    @objc private func refreshData() { state.refreshAll() }
    @objc private func focusSearch() { mainWindowController?.focusSearchField() }
    @objc private func setGridMode() { state.displayMode = .grid }
    @objc private func setListMode() { state.displayMode = .list }
    @objc private func toggleSidebar() { state.isSidebarCollapsed.toggle() }
    @objc private func toggleInspector() { state.isInspectorOpen.toggle() }
    @objc private func toggleGlassEffects() { state.isGlassEnabled.toggle() }
    @objc private func resetFilters() { state.resetFilters() }

    @objc private func exportCurrentDocument() {
        if let doc = state.openDocument {
            mainWindowController?.exportDocument(doc)
        }
    }
}
