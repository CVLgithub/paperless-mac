import AppKit
import PaperlessCore

/// Part of the demo run in CI: takes back tags, correspondents, details, the trash and a document that is done,
/// with the button in the message and with the key. Invented documents only.
final class UndoDemoCheck {
    struct Views {
        let page: () -> DocumentDetailViewController
        let toast: ToastBannerView
        let snap: (String) -> Void
    }

    private let state: AppState
    private let window: NSWindow
    private let views: Views
    private let ids = [1004, 1005, 1006, 1007]
    private var before: [Int: DocumentDetails] = [:]
    private var order: [Int] = []
    private var failures: [String] = []

    init(state: AppState, window: NSWindow, views: Views) {
        self.state = state
        self.window = window
        self.views = views
    }

    private func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
        if !isRight { failures.append("\(name) \(detail())") }
    }

    /// As the store has them, which stands for the server here.
    private func stored(_ id: Int) -> DocumentDetails? { state.demoStore.document(id: id).flatMap { DocumentDetails($0) } }

    private func remember() { before = Dictionary(uniqueKeysWithValues: ids.compactMap { id in stored(id).map { (id, $0) } }) }

    private func checkRestored(_ name: String) {
        for id in ids { check("\(name), \(id)", stored(id) == before[id] && before[id] != nil) }
    }

    private var targets: DocumentTargets { DocumentTargets(state.documents.filter { ids.contains($0.id) }) }

    private var menuItem: NSMenuItem? {
        NSApp.mainMenu?.items.compactMap { $0.submenu }.flatMap { $0.items }.first { $0.action == Selector(("undo:")) }
    }

    /// - Parameter isEnabled: Nothing if it does not matter.
    private func checkMenu(_ title: String, isEnabled: Bool? = true) {
        guard let item = menuItem else { return check("item in the menu", false) }
        let isOn = window.validateMenuItem(item)
        check("menu says \(title)", item.title == title && isOn == isEnabled ?? isOn, "\(item.title) \(isOn)")
    }

    /// The key of the menu, or the same without it if the app is not in front.
    private func pressUndo() {
        guard window.isKeyWindow, let menu = NSApp.mainMenu, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z",
            isARepeat: false, keyCode: 6
        ) else { return state.undo.undoLast() }
        check("key for undo", menu.performKeyEquivalent(with: event))
    }

    private func checkToast(_ name: String, _ text: String?, hasButton: Bool) {
        window.layoutIfNeeded()
        check("message \(name)", text == nil || state.toastMessage == text, state.toastMessage ?? "none")
        check("button \(name)", views.toast.demoUndoButton.isHidden != hasButton && (state.toastStep != nil) == hasButton)
        check("room \(name)", views.toast.demoIsTidy, "\(views.toast.bounds)")
    }

    private var steps: [(delay: TimeInterval, action: () -> Void)] {
        [
            (0.9, {
                NSApp.activate(ignoringOtherApps: true)
                self.window.makeKeyAndOrderFront(nil)
                self.window.setContentSize(NSSize(width: 1320, height: 840))
                self.window.appearance = NSAppearance(named: .aqua)
                self.state.activateDemoMode()
                self.state.displayMode = .grid
                self.state.selectDestination(.allDocuments)
            }),
            (0.8, {
                self.check("documents", self.targets.count == 4)
                self.window.makeFirstResponder(nil)
                self.checkMenu("Widerrufen", isEnabled: false)
                self.remember()
                self.state.documentActions.assign(.addTag(5), to: self.targets)
            }),
            (0.8, {
                self.check("all have the tag", self.ids.allSatisfy { self.stored($0)?[.tag(5)] != nil })
                self.checkToast("light", "Tag „Versicherung“ zu 2 Dokumenten hinzugefügt.", hasButton: true)
                self.checkMenu("Widerrufen: Tags ändern")
                self.views.snap("55-undo-toast-light.png")
                self.views.toast.demoUndoButton.performClick(nil)
            }),
            (0.8, {
                self.checkRestored("tags")
                self.checkToast("after it", "Änderung bei 2 Dokumenten rückgängig gemacht.", hasButton: false)
                self.checkMenu("Widerrufen", isEnabled: false)
                // Two steps, one after the other.
                self.state.documentActions.assign(.correspondent(6), to: self.targets)
            }),
            (0.6, { self.state.documentActions.assign(.documentType(nil), to: self.targets) }),
            (0.6, {
                self.check("both are changed", self.ids.allSatisfy {
                    self.stored($0)?[.correspondent] == .int(6) && self.stored($0)?[.documentType] == .null
                })
                self.checkMenu("Widerrufen: Dokumenttyp ändern")
                self.pressUndo()
                self.checkMenu("Widerrufen: Korrespondent ändern")
                self.pressUndo()
            }),
            (0.9, {
                self.checkRestored("two steps")
                // Somebody changes one of two details in the meantime.
                self.state.patchDocument(id: 1006, patch: DocumentPatch(title: .value("Neu"), created: .value("2026-01-02"))) { _ in }
            }),
            (0.6, {
                self.checkMenu("Widerrufen: Angaben ändern")
                _ = self.state.demoStore.patchDocument(id: 1006, patch: DocumentPatch(title: .value("Woanders geändert")))
                self.pressUndo()
            }),
            (0.8, {
                let now = self.stored(1006), old = self.before[1006]
                self.check("newer title stays", now?[.title] == .string("Woanders geändert") && now?[.created] == old?[.created])
                self.checkToast("part", "Nur zum Teil zurückgesetzt. Seitdem geändert und deshalb gelassen: Titel.", hasButton: false)
                self.remember()
                self.state.performBulkDelete(of: self.ids, done: nil) { _ in self.state.showToast("Vier Dokumente sind weg.") }
            }),
            (0.8, {
                self.check("in the trash", self.ids.allSatisfy { self.stored($0) == nil })
                self.window.setContentSize(NSSize(width: 960, height: 620))
                self.window.appearance = NSAppearance(named: .darkAqua)
            }),
            (0.6, {
                self.checkToast("960", nil, hasButton: true)
                self.checkMenu("Widerrufen: In den Papierkorb")
                self.views.snap("55b-undo-toast-960-dark.png")
                // One of them was brought back elsewhere.
                _ = self.state.demoStore.restoreFromTrash(documentIds: [1005])
                self.pressUndo()
            }),
            (0.8, {
                self.checkRestored("trash")
                self.check("back in the list", self.targets.count == 4)
                self.checkToast("trash", "4 Dokumente sind wieder da.", hasButton: false)
                self.window.setContentSize(NSSize(width: 1320, height: 840))
                self.window.appearance = NSAppearance(named: .aqua)
                self.state.inbox.start()
                self.order = self.state.groupedDocuments.flatMap { $0.documents }.map { $0.id }
            }),
            (0.9, {
                self.check("first of the inbox", self.order.count == 3 && self.state.openDocument?.id == self.order.first)
                self.views.page().finishInboxDocument()
            }),
            (1.0, {
                guard self.order.count == 3 else { return }
                self.check("one is done", self.state.inboxCount == 2 && self.state.openDocument?.id == self.order[1])
                self.views.page().typeTitleForDemo("Noch nicht gespeichert")
                self.window.makeFirstResponder(self.views.page().demoTitle.field)
                self.checkMenu("Widerrufen", isEnabled: nil)
                self.window.makeFirstResponder(nil)
                self.checkMenu("Widerrufen: Aus dem Posteingang nehmen")
                self.pressUndo()
            }),
            (0.9, {
                guard self.order.count == 3 else { return }
                self.check("back in the inbox", self.state.inboxCount == 3 && self.stored(self.order[0])?[.tag(1)] != nil)
                self.check("what was typed stays", self.views.page().demoDraft?.title == "Noch nicht gespeichert")
                self.views.page().finishInboxDocument()
            }),
            (1.0, { self.views.page().finishInboxDocument() }),
            (1.0, {
                guard self.order.count == 3 else { return }
                self.check("comes up again", self.state.openDocument?.id == self.order[0], "\(self.state.openDocument?.id ?? 0)")
                self.state.activateDemoMode()
                self.check("nothing left for another account", self.state.undo.nextName == nil && self.state.toastStep == nil)
            })
        ]
    }

    func run(completion: @escaping (Bool) -> Void) {
        let steps = self.steps
        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Undo failed: \($0)") }
                print("Undo: \(failures.isEmpty ? "ok" : "WRONG")")
                return completion(failures.isEmpty)
            }
            steps[index].action()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }
}
