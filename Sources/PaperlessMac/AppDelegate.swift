import AppKit
import PaperlessCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private var mainWindowController: MainWindowController?
    private var benchmarkRunner: BenchmarkRunner?
    private var workflowBenchmark: WorkflowBenchmark?
    private var returnRefresher: ReturnRefresher?
    private lazy var mainMenu = MainMenuController(state: state) { [weak self] in self?.mainWindowController }
    private var statusItem: StatusItemController?
    private var automaticUploads: AutomaticUploads?
    /// Opened with the app, before there was a window.
    private var filesAtStart: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        mainMenu.install()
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
            selector: #selector(applyAppearance),
            name: .paperlessAppearanceDidChange,
            object: state
        )

        // Headless CI screenshot mode: `PaperlessMac --render-demo-screenshots /path/to/dir`
        if let dirPath = screenshotOutputArgument() {
            let outputURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            controller.captureDemoScreenshots(to: outputURL) { success in
                ShadowCheck.report()
                HoverCheck.report()
                exit(success && ShadowCheck.isFine && HoverCheck.isFine ? 0 : 1)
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(menuBarSettingDidChange),
            name: .paperlessMenuBarSettingDidChange,
            object: state
        )
        updateStatusItem()
        controller.importer.receive(filesAtStart)
        filesAtStart = []
        controller.importer.registerService()
        AppUpdater.shared.start()
    }

    private func updateStatusItem() {
        guard state.isMenuBarItemShown, let window = mainWindowController else {
            statusItem = nil
            return
        }
        if statusItem == nil { statusItem = StatusItemController(state: state, window: window) }
    }

    @objc private func menuBarSettingDidChange() {
        updateStatusItem()
        // Without both there would be nothing left to see of the running app.
        if statusItem == nil, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            mainWindowController?.bringToFront()
        }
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

    /// With the item in the menu bar uploads go on, and new documents still show up there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // The check of the demo closes the window as well, and ends the app itself.
        return statusItem == nil && screenshotOutputArgument() == nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if mainWindowController?.isShown == false { mainWindowController?.bringToFront() }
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

    @objc private func applyAppearance() {
        switch state.appearanceMode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
