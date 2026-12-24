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

        controller.showWindow(nil)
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

    /// What was written for an upload that ended together with the app. It contains documents.
    private func removeLeftUploads() {
        let manager = FileManager.default, folder = manager.temporaryDirectory
        let left = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { file in
            ["paperless-upload-", "paperless-merge-"].contains { file.lastPathComponent.hasPrefix($0) }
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
