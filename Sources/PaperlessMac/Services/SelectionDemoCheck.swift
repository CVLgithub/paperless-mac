import AppKit
import PaperlessCore

/// Part of the demo run in CI: the menu of a checked document, dragging the selection onto the sidebar, own fields
/// for all of them, and saving them as files and as a ZIP file. Invented documents only.
final class SelectionDemoCheck {
    struct Views {
        let sidebar: SidebarViewController
        let drop: DocumentDrop
        let bulkBar: BulkActionBarView
        let snap: (String) -> Void
    }

    private let state: AppState
    private let window: NSWindow
    private let views: Views
    private let outputDirectory: URL
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paperless-mac-selection-\(UUID().uuidString)")
    private let ids = [1004, 1006, 1011]
    private var fields: CustomFieldsDialogController?
    private var download: SelectionDownloadDialogController?
    private var isPrepared = true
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

    private func document(_ id: Int) -> PaperlessDocument? { state.documents.first { $0.id == id } }

    private func capture(_ dialog: DialogController?, _ name: String) {
        guard let window = dialog?.window else { return check("dialog for \(name)", false) }
        MainWindowController.capture(["-o", "-l", String(window.windowNumber)], to: outputDirectory.appendingPathComponent(name))
    }

    // MARK: - Menu

    private func menu(for id: Int) -> NSMenu {
        let menu = NSMenu()
        guard let document = document(id), let anchor = window.contentView else { return menu }
        DocumentMenu.fill(menu, for: document, own: [NSMenuItem(title: "PDF öffnen", action: nil, keyEquivalent: "")], state: state, anchor: anchor)
        return menu
    }

    private func submenu(_ title: String, of menu: NSMenu) -> NSMenu? {
        guard let submenu = menu.item(withTitle: title)?.submenu else { return nil }
        check("\(title) is filled late", submenu.items.isEmpty)
        submenu.delegate?.menuNeedsUpdate?(submenu)
        return submenu
    }

    private func checkMarks(_ name: String, _ menu: NSMenu?, _ expected: [String: NSControl.StateValue]) {
        for (title, mark) in expected {
            let shown = menu?.item(withTitle: title)?.state
            check("\(name), \(title)", shown == mark, "\(shown.map { String($0.rawValue) } ?? "missing") instead of \(mark.rawValue)")
        }
    }

    private func pick(_ title: String, in menu: NSMenu?) {
        guard let menu = menu, let index = menu.items.firstIndex(where: { $0.title == title }) else { return check("item \(title)", false) }
        menu.performActionForItem(at: index)
    }

    private func checkMenus() {
        let several = menu(for: 1006)
        check("menu names the selection", several.items.first?.title == "3 ausgewählte Dokumente", several.items.first?.title ?? "none")
        check("own items below", several.items.last?.title == "PDF öffnen")
        checkMarks("selection", submenu("Tags", of: several), ["Steuer 2026": .on, "Wichtig": .mixed, "Versicherung": .off])
        checkMarks("selection", submenu("Korrespondent", of: several), ["Finanzamt Mitte": .mixed, "Kein Korrespondent": .off])
        checkMarks("selection", submenu("Dokumenttyp", of: several), ["Bescheid": .on, "Rechnung": .off])
        let single = menu(for: 1008)
        check("menu of one document", single.items.first?.title == "PDF öffnen" && single.item(withTitle: "Herunterladen…") == nil)
        let types = submenu("Dokumenttyp", of: single)
        checkMarks("one document", types, ["Rechnung": .on, "Vertrag": .off])
        pick("Vertrag", in: types)
    }

    // MARK: - Dragging

    private func drag(over destination: SidebarDestination) -> SidebarDrop? {
        guard let place = views.sidebar.demoPlace(of: destination) else {
            check("row for \(destination)", false)
            return nil
        }
        return views.sidebar.dragMoves(to: place)
    }

    private func drop(on destination: SidebarDestination, expecting expected: SidebarDrop) {
        let drop = drag(over: destination)
        check("drop on \(destination)", drop == expected, "\(String(describing: drop))")
        check("lit up \(destination)", views.sidebar.demoDropTarget == destination)
        if let drop = drop, let targets = state.documentActions.dragged { views.drop.perform(drop, with: targets) }
    }

    // MARK: - Files

    private func startDownload(to place: URL, asFiles: Bool, _ content: DownloadContent) {
        download = state.documentActions.download(state.documentActions.selection, in: window)
        download?.startForDemo(at: place, asFiles: asFiles, content: content)
    }

    private var firstName: String { document(ids[0]).flatMap { DownloadContent.archive.files(of: $0).first?.name } ?? "" }
    private var savedFiles: URL { folder.appendingPathComponent("Dateien", isDirectory: true) }
    private var savedArchive: URL { folder.appendingPathComponent("Auswahl.zip") }

    private func checkBar(_ name: String) {
        window.layoutIfNeeded()
        let bar = views.bulkBar
        guard let room = bar.superview?.bounds else { return check("bar \(name)", false) }
        check("bar \(name)", !bar.isHidden && bar.frame.minX >= 12 && bar.frame.maxX <= room.width - 12
                && bar.frame.width >= bar.fittingSize.width - 1, "\(bar.frame) in \(room)")
    }

    // MARK: - Steps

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
            (0.9, {
                self.isPrepared = self.ids.allSatisfy { self.document($0) != nil }
                self.check("documents", self.isPrepared)
                self.ids.forEach(self.state.toggleDocumentSelection)
            }),
            (0.8, {
                self.checkBar("light")
                self.checkMenus()
                guard let dragged = self.document(1006) else { return }
                self.state.documentActions.beginDragging(dragged)
                self.check("drags all of them", self.state.documentActions.dragged?.ids.sorted() == self.ids)
                self.check("nowhere to drop", self.drag(over: .allDocuments) == nil)
                self.check("a closed section waits", self.drag(over: .correspondent(1)) == nil)
            }),
            (0.8, {
                self.check("menu changed the type", self.document(1008)?.documentType == 3)
                self.check("a closed section opens", self.drag(over: .correspondent(1)) == nil)
            }),
            (0.6, {
                self.check("lit up", self.drag(over: .correspondent(1)) == .assign(.correspondent(1)))
                self.views.snap("54-selection-drop-light.png")
                self.drop(on: .tag(5), expecting: .assign(.addTag(5)))
                self.state.documentActions.endDragging()
                self.check("light goes out", self.views.sidebar.demoDropTarget == nil && self.state.documentActions.dragged == nil)
            }),
            (0.9, {
                self.check("all have the tag", self.ids.allSatisfy { self.document($0)?.tags?.contains(5) == true })
                self.check("other tags stay", self.document(1004)?.tags?.contains(4) == true)
                self.check("still checked", self.state.selectedDocumentIDs == Set(self.ids))
                if let dragged = self.document(1011) { self.state.documentActions.beginDragging(dragged) }
                self.drop(on: .trash, expecting: .trash)
                self.state.documentActions.endDragging()
            }),
            (0.8, {
                guard let sheet = self.window.attachedSheet as? DialogPanel else { return self.check("question before the trash", false) }
                sheet.cancelOperation(nil)
            }),
            (0.8, {
                self.check("nothing in the trash", self.ids.allSatisfy { self.document($0) != nil })
                self.views.bulkBar.assign(.storagePath(4))
            }),
            (0.8, {
                self.check("the bar sets the path", self.ids.allSatisfy { self.document($0)?.storagePath == 4 })
                self.check("the bar is ready again", self.views.bulkBar.demoCanAct)
                let all = self.state.customFields
                self.fields = self.state.documentActions.editCustomFields(of: self.state.documentActions.selection, in: self.window)
                for field in all where field.id == 1 || field.id == 2 { self.fields?.addForDemo(field, text: field.id == 1 ? "zwölf" : nil) }
                for field in all where field.id == 3 { self.fields?.addForDemo(field, isRemoved: true) }
            }),
            (0.8, {
                self.check("rows fit", self.fields?.demoFits == true)
                self.check("says what is lost", self.fields?.demoHint == [
                    "Vorhandene Werte werden ersetzt: „Betrag“ (1 Dokument), „Steuerrelevant“ (3 Dokumente).",
                    "Felder verschwinden mit ihrem Wert: „Aktenzeichen“ (1 Dokument)."
                ].joined(separator: "\n"), self.fields?.demoHint ?? "none")
                self.fields?.confirm()
                self.check("a wrong value is not sent", self.fields?.isShown == true)
                self.capture(self.fields, "54b-selection-fields-composited.png")
                self.window.appearance = NSAppearance(named: .darkAqua)
                self.fields?.typeForDemo("1.234,5", at: 0)
                self.fields?.confirm()
            }),
            (0.9, {
                self.check("dialog is done", self.fields?.isShown == false && self.window.attachedSheet == nil)
                for id in self.ids {
                    self.state.fetchFullDocument(id: id) { result in
                        let values = (try? result.get())?.customFields ?? []
                        self.check("fields of \(id)", values.first { $0.field == 1 }?.value == .string("EUR1234.5")
                                    && values.first { $0.field == 2 }?.value == .bool(false) && !values.contains { $0.field == 3 }, "\(values)")
                    }
                }
                do {
                    try FileManager.default.createDirectory(at: self.savedFiles, withIntermediateDirectories: true)
                    try Data("alt".utf8).write(to: self.savedFiles.appendingPathComponent(self.firstName))
                } catch { self.check("folder", false, error.localizedDescription) }
                self.startDownload(to: self.savedFiles, asFiles: true, .archive)
            }),
            (1.6, {
                let saved = self.download?.demoFiles ?? []
                let names = (try? FileManager.default.contentsOfDirectory(atPath: self.savedFiles.path)) ?? []
                self.check("three files", saved.count == 3 && names.count == 4, "\(names)")
                self.check("they are PDFs", saved.allSatisfy { (try? Data(contentsOf: $0))?.starts(with: Data("%PDF".utf8)) == true })
                let old = try? Data(contentsOf: self.savedFiles.appendingPathComponent(self.firstName))
                self.check("the old file stays", old == Data("alt".utf8))
                self.capture(self.download, "54c-selection-download-dark-composited.png")
                self.download?.cancel()
            }),
            (0.6, { self.startDownload(to: self.savedArchive, asFiles: false, .both) }),
            (2.0, {
                let start = (try? Data(contentsOf: self.savedArchive))?.prefix(2)
                self.check("ZIP file", self.download?.demoFiles == [self.savedArchive] && start == Data("PK".utf8))
                self.download?.cancel()
                self.window.setContentSize(NSSize(width: 960, height: 620))
            }),
            (0.8, {
                self.checkBar("960")
                self.views.snap("54d-selection-960-dark.png")
                self.window.setContentSize(NSSize(width: 1320, height: 840))
                self.window.appearance = NSAppearance(named: .aqua)
                self.state.setSelectionMode(false)
                self.state.activateDemoMode()
            })
        ]
    }

    func run(completion: @escaping (Bool) -> Void) {
        let steps = self.steps
        func run(_ index: Int) {
            guard index < steps.count, isPrepared else {
                try? FileManager.default.removeItem(at: folder)
                failures.forEach { print("Selection failed: \($0)") }
                print("Selection: \(failures.isEmpty ? "ok" : "WRONG")")
                return completion(failures.isEmpty)
            }
            steps[index].action()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[index].delay) { run(index + 1) }
        }
        run(0)
    }
}
