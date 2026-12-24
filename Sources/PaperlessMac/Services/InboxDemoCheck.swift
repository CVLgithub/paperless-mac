import AppKit
import PaperlessCore

/// Part of the demo run in CI: works through the inbox from the start page, with keys and suggestions, skips a
/// document, goes on from the last dialog and ends with an empty inbox. Invented documents only.
final class InboxDemoCheck {
    struct Views {
        let page: () -> DocumentDetailViewController
        let startButton: () -> NSButton
        let bulkBar: () -> BulkActionBarView
        let snap: (String) -> Void
    }

    private let state: AppState
    private let window: NSWindow
    private let views: Views
    private let outputDirectory: URL
    private var order: [Int] = []
    private var failures: [String] = []

    init(state: AppState, window: NSWindow, views: Views, outputDirectory: URL) {
        self.state = state
        self.window = window
        self.views = views
        self.outputDirectory = outputDirectory
    }

    private func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
        if !isRight { failures.append("\(name) \(detail())") }
    }

    /// The keys, first for the window and then for the menu like AppKit does it, or the buttons if the app is not
    /// in front.
    private func goOn(finish: Bool) {
        guard window.isKeyWindow, let menu = NSApp.mainMenu, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: finish ? [.command] : [.command, .shift],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ) else { return views.page().demoInboxStrip?.clickForDemo(finish: finish) ?? check("strip to click", false) }
        check(
            finish ? "key for done" : "key for skipping",
            window.performKeyEquivalent(with: event) || menu.performKeyEquivalent(with: event)
        )
    }

    private func checkStrip(_ name: String, _ text: String) {
        window.layoutIfNeeded()
        guard let strip = views.page().demoInboxStrip else { return check("strip \(name)", false) }
        check("text \(name)", strip.demoText == text, strip.demoText)
        check("button \(name)", strip.demoCanFinish)
        let frames = strip.demoButtonFrames
        for (left, right) in zip(frames, frames.dropFirst()) {
            check("overlap \(name)", left.maxX <= right.minX && left.width > 40, "\(frames)")
        }
        check("end \(name)", (frames.last?.maxX ?? 0) < strip.bounds.width, "\(frames) in \(strip.bounds)")
        let viewer = views.page().demoViewer
        check("document below \(name)", viewer.frame.minY >= strip.frame.maxY && viewer.frame.height > 300, "\(viewer.frame)")
    }

    private func checkOpen(_ name: String, _ id: Int?) {
        check(name, state.openDocument?.id == id, "\(state.openDocument?.id ?? 0) instead of \(id ?? 0)")
    }

    private func capture(_ target: NSWindow, _ name: String) {
        MainWindowController.capture(["-o", "-l", String(target.windowNumber)], to: outputDirectory.appendingPathComponent(name))
    }

    private var steps: [(delay: TimeInterval, action: () -> Void)] {
        [
            (0.9, {
                NSApp.activate(ignoringOtherApps: true)
                self.window.makeKeyAndOrderFront(nil)
                self.window.setContentSize(NSSize(width: 1320, height: 840))
                self.window.appearance = NSAppearance(named: .aqua)
                self.state.activateDemoMode()
                self.state.isInspectorOpen = true
                // Something for the suggestions to fill.
                self.state.patchDocument(id: 1003, patch: DocumentPatch(
                    correspondent: .null, documentType: .null, tags: .value([1])
                )) { _ in }
                self.state.selectDestination(.dashboard)
            }),
            (0.9, {
                self.check("button on the start page", !self.views.startButton().isHidden)
                self.views.snap("51-home-inbox-light.png")
                self.views.startButton().performClick(nil)
                self.order = self.state.groupedDocuments.flatMap { $0.documents }.map { $0.id }
                self.check("three documents", self.order.count == 3 && self.order.last == 1003, "\(self.order)")
                self.checkOpen("first document", self.order.first)
            }),
            (1.0, {
                self.checkStrip("light", "Noch 3 im Posteingang")
                self.views.snap("51b-inbox-strip-light.png")
                self.views.page().demoViewer.showPageForDemo(1)
                self.views.page().typeTitleForDemo("Geprüft und erledigt")
                self.goOn(finish: true)
            }),
            (1.0, {
                self.checkOpen("second document", self.order[1])
                let read = self.state.reading.history
                self.check("each keeps its own page", read.mark(for: self.order[0])?.page == 2 && read.mark(for: self.order[1])?.page == 1
                            && read.recentIDs.first == self.order[1], "\(read.recentIDs)")
                self.check("one is done", self.state.inboxCount == 2, "\(self.state.inboxCount)")
                let first = self.order[0]
                self.state.fetchFullDocument(id: first) { result in
                    let saved = try? result.get()
                    self.check("saved with it", saved?.title == "Geprüft und erledigt" && saved?.tags?.contains(1) == false
                                && saved?.tags?.isEmpty == false, "\(saved?.title ?? "–") \(saved?.tags ?? [])")
                }
                self.window.appearance = NSAppearance(named: .darkAqua)
                self.goOn(finish: false)
            }),
            (1.0, {
                self.checkOpen("third document", self.order[2])
                self.checkStrip("dark", "Noch 2 im Posteingang · 1 übersprungen")
                let page = self.views.page(), before = page.demoDraft
                self.check("suggestions fit", page.demoFitsAllSuggestions)
                self.views.snap("51c-inbox-suggestions-dark.png")
                page.applyAllSuggestionsForDemo()
                let after = page.demoDraft
                self.check("fields are filled", after?.correspondent != nil && after?.documentType != nil && (after?.tags.count ?? 0) > 1)
                self.check("the others stay", after?.title == before?.title && after?.storagePath == before?.storagePath
                            && after?.createdDate == before?.createdDate)
                self.check("nothing is saved yet", page.hasOpenInput && !page.demoFitsAllSuggestions)
                self.window.setContentSize(NSSize(width: 960, height: 620))
            }),
            (0.8, {
                self.checkStrip("960", "Noch 2 im Posteingang · 1 übersprungen")
                self.views.snap("51d-inbox-960-dark.png")
                self.window.setContentSize(NSSize(width: 1320, height: 840))
                self.window.appearance = NSAppearance(named: .aqua)
                self.goOn(finish: true)
            }),
            (1.0, {
                self.checkOpen("back to the list", nil)
                guard let sheet = self.window.attachedSheet else { return self.check("dialog at the end", false) }
                self.capture(sheet, "51e-inbox-ending-composited.png")
                (sheet as? DialogPanel)?.confirm()
            }),
            (1.2, {
                self.checkOpen("the skipped one again", self.order[1])
                self.checkStrip("last", "Letztes Dokument im Posteingang")
                self.goOn(finish: true)
            }),
            (1.2, {
                self.checkOpen("nothing left", nil)
                self.check("the page tells the end", self.window.attachedSheet == nil && self.state.documents.isEmpty
                            && self.state.inbox.endingOfShownList?.offer == nil && self.state.inbox.endingOfShownList != nil)
                self.views.snap("51f-inbox-done-light.png")
                for id in self.order.prefix(2) { self.state.patchDocument(id: id, patch: DocumentPatch(tags: .value([1, 2]))) { _ in } }
                self.state.selectDestination(.allDocuments)
            }),
            (0.8, {
                let actions = self.state.documentActions
                let back = self.state.documents.filter { actions.canTakeOutOfInbox(DocumentTargets([$0])) }
                self.check("two are back", back.count == 2 && self.state.inboxCount == 2, "\(back.count), \(self.state.inboxCount)")
                guard back.count == 2 else { return }
                actions.takeOutOfInbox(DocumentTargets([back[0]]))
                self.state.toggleDocumentSelection(back[1].id)
                self.views.bulkBar().takeOutOfInbox()
            }),
            (0.8, {
                self.check("menu and bulk bar", self.state.inboxCount == 0, "\(self.state.inboxCount)")
                self.state.selectDestination(.dashboard)
            }),
            (0.6, {
                self.check("no button without documents", self.views.startButton().isHidden)
                self.state.activateDemoMode()
            })
        ]
    }

    func run(completion: @escaping (Bool) -> Void) {
        let steps = self.steps
        func run(_ index: Int) {
            guard index < steps.count, order.count == 3 || index < 2 else {
                failures.forEach { print("Inbox failed: \($0)") }
                print("Inbox: \(failures.isEmpty ? "ok" : "WRONG")")
                return completion(failures.isEmpty)
            }
            steps[index].action()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }
}
