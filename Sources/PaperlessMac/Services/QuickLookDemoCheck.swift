import AppKit
import PaperlessCore
import Quartz

/// Part of the demo run in CI: opens Quick Look with the space bar, moves on in the grid and the list, goes
/// through checked documents, deletes one of them and leaves the page. Invented documents only.
final class QuickLookDemoCheck {
    private let state: AppState
    private let window: NSWindow
    private let quickLook: QuickLookController
    private let outputDirectory: URL
    private var documents: [PaperlessDocument] = []
    private var failures: [String] = []

    init(state: AppState, window: NSWindow, quickLook: QuickLookController, outputDirectory: URL) {
        self.state = state
        self.window = window
        self.quickLook = quickLook
        self.outputDirectory = outputDirectory
    }

    private var panel: QLPreviewPanel? { QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil }

    private func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
        if !isRight { failures.append("\(name) \(detail())") }
    }

    private func press(_ keyCode: UInt16, _ characters: String, in target: NSWindow?) {
        let isArrow = (123...126).contains(keyCode)
        guard let target = target, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: isArrow ? [.function, .numericPad] : [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ) else { return check("key \(keyCode)", false) }
        target.sendEvent(event)
    }

    private func checkShown(_ name: String, _ document: PaperlessDocument, among ids: [Int]? = nil) {
        let status = quickLook.demoStatus
        check(name, status.documentID == document.id && status.shownIDs == ids ?? [document.id] && status.hasFile
                && panel?.isVisible == true, "\(status) instead of \(document.id)")
        check("\(name), mark", status.markedID == document.id, "\(status.markedID ?? 0) instead of \(document.id)")
        check("\(name), title", status.windowTitle == document.displayTitle, status.windowTitle ?? "none")
        check("\(name), file in the window", status.windowHasFile)
    }

    private func capture(_ name: String) {
        guard let panel = panel else { return }
        MainWindowController.capture(["-o", "-l", String(panel.windowNumber)], to: outputDirectory.appendingPathComponent(name))
    }

    /// - Parameter completion: `true` as well if nothing could be checked: the system hands the window only to the
    ///   app in front.
    func run(completion: @escaping (Bool) -> Void) {
        let steps: [(delay: TimeInterval, action: () -> Void)] = [
            (0.9, {
                NSApp.activate(ignoringOtherApps: true)
                self.window.makeKeyAndOrderFront(nil)
                self.window.setContentSize(NSSize(width: 1320, height: 840))
                self.window.appearance = NSAppearance(named: .aqua)
                self.state.activateDemoMode()
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
            }),
            (1.6, {
                self.documents = self.state.groupedDocuments.flatMap { $0.documents }
                guard self.documents.count >= 5 else { return self.check("five documents", false) }
                self.quickLook.markForDemo(self.documents[0].id)
                DragFileManager.shared.invalidateCache(for: self.documents[0].id)
                self.press(49, " ", in: self.window)
                let status = self.quickLook.demoStatus
                self.check("loading at first", status.documentID == self.documents[0].id && !status.hasFile, "\(status)")
                self.check("space opens no document", self.state.openDocument == nil)
            }),
            (1.2, {
                self.checkShown("space", self.documents[0])
                self.capture("50-quick-look-composited.png")
                MainWindowController.capture([], to: self.outputDirectory.appendingPathComponent("50b-quick-look-screen.png"))
                self.press(124, "\u{F703}", in: self.panel)
            }),
            (1.2, {
                self.checkShown("right in the grid", self.documents[1])
                self.state.displayMode = .list
            }),
            (1.2, {
                self.checkShown("change to the list", self.documents[1])
                self.press(125, "\u{F701}", in: self.panel)
            }),
            (1.2, {
                self.checkShown("down in the list", self.documents[2])
                self.press(53, "\u{1B}", in: self.panel)
            }),
            (1.2, {
                let status = self.quickLook.demoStatus
                self.check("escape closes it", self.panel?.isVisible != true && status.documentID == nil && !status.holdsFile, "\(status)")
                self.check("escape leaves the page alone", self.state.destination == .allDocuments)
                for index in [4, 0, 3] { self.state.toggleDocumentSelection(self.documents[index].id) }
                self.state.flushPendingChanges()
                self.press(49, " ", in: self.window)
            }),
            (1.2, {
                self.checkShown("checked documents", self.documents[0], among: [0, 3, 4].map { self.documents[$0].id })
                // As the buttons of the window do it.
                self.panel?.currentPreviewItemIndex = 1
            }),
            (1.2, {
                self.checkShown("next with the buttons", self.documents[3], among: [0, 3, 4].map { self.documents[$0].id })
                self.capture("50c-quick-look-checked-composited.png")
                self.press(124, "\u{F703}", in: self.panel)
            }),
            (1.2, {
                self.checkShown("right among the checked", self.documents[4], among: [0, 3, 4].map { self.documents[$0].id })
                self.state.deleteDocument(id: self.documents[4].id) { _ in }
            }),
            (1.2, {
                self.checkShown("the last one was deleted", self.documents[3], among: [0, 3].map { self.documents[$0].id })
                self.state.selectDestination(.tasks)
            }),
            (1.2, {
                self.check("another page closes it", self.panel?.isVisible != true && self.quickLook.demoStatus.documentID == nil,
                           "\(self.panel?.isVisible == true), \(self.quickLook.demoStatus)")
                self.state.restoreFromTrash(documentIds: [self.documents[4].id]) { _ in }
            })
        ]

        func end(_ result: String, _ isRight: Bool) {
            failures.forEach { print("Quick Look failed: \($0)") }
            print("Quick Look: \(result)")
            completion(isRight)
        }
        func run(_ index: Int) {
            guard index < steps.count else { return end(failures.isEmpty ? "ok" : "WRONG", failures.isEmpty) }
            if index == 2, !quickLook.demoStatus.isInControl, !NSApp.isActive || !window.isMainWindow {
                quickLook.close()
                return end("NOT CHECKED, the app is not in front", failures.isEmpty)
            }
            steps[index].action()
            state.flushPendingChanges()
            guard !documents.isEmpty || index == 0 else { return end("WRONG", false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }
}
