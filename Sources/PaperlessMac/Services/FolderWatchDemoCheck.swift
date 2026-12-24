import AppKit
import PaperlessCore

/// Part of the demo run in CI: watches a folder of its own with invented files, through the settings like a user.
/// macOS is neither asked for notifications nor for anything else.
final class FolderWatchDemoCheck {
    private let state: AppState
    private let window: NSWindow
    private let service: FolderWatchService
    private let settings: AutomaticUploadSettings
    private let snap: (String) -> Void
    private let outputDirectory: URL
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("paperless-demo-" + UUID().uuidString, isDirectory: true)
    private var failures: [String] = []
    private var countBefore = 0
    /// In Paperless already without having gone through the folder. The checksum belongs to `knownText`.
    private let known = PaperlessDocument(
        id: 990_100, title: "Schon da", checksum: "23fd09106182038f48c0d5017ccd7bc65ae9c0847106af625fc73be2860a27d3"
    )
    private let knownText = "Von Hand hochgeladen"

    init(
        state: AppState, window: NSWindow, service: FolderWatchService, settings: AutomaticUploadSettings,
        outputDirectory: URL, snap: @escaping (String) -> Void
    ) {
        self.state = state
        self.window = window
        self.service = service
        self.settings = settings
        self.outputDirectory = outputDirectory
        self.snap = snap
    }

    private func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
        if !isRight { failures.append("\(name) \(detail())") }
    }

    private func write(_ name: String, _ text: String) {
        try? Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    private func showSection() {
        settings.footer.scrollToVisible(settings.footer.bounds)
        if let first = settings.rows.first { first.scrollToVisible(first.bounds) }
    }

    private func titles() -> [String] { state.demoStore.documents.compactMap { $0.originalFileName } }
    private var lastState: WatchRecord.State? { service.memory.lastRecord?.state }

    private func states(_ name: String) -> [WatchRecord.State] {
        service.memory.records.filter { $0.file.name == name }.map { $0.state }
    }

    private func isDone(_ name: String) -> Bool {
        states(name).contains { if case .done = $0 { return true } else { return false } }
    }

    private func datasetWithKnownDocument() -> DemoDataset {
        let demo = DemoDataset.make()
        return DemoDataset(
            tags: demo.tags, correspondents: demo.correspondents, documentTypes: demo.documentTypes,
            savedViews: demo.savedViews, documents: demo.documents + [known], inboxTagID: demo.inboxTagID,
            storagePaths: demo.storagePaths, customFields: demo.customFields
        )
    }

    func run(completion: @escaping (Bool) -> Void) {
        /// Goes on as soon as `isReady`, and after half a minute in any case.
        let steps: [(isReady: () -> Bool, action: () -> Void)] = [
            ({ true }, {
                try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
                self.write("Alt.pdf", "%PDF-1.4\n%%EOF")
                self.window.appearance = NSAppearance(named: .aqua)
                self.window.setContentSize(NSSize(width: 960, height: 620))
                self.state.activateDemoMode(dataset: self.datasetWithKnownDocument())
                self.state.selectDestination(.settings)
            }),
            ({ self.service.status == .off }, {
                self.check("off at first", self.service.status == .off, "\(self.service.status)")
                self.settings.watch(self.folder.path)
            }),
            ({ self.window.attachedSheet != nil }, {
                self.check("asked about old files", self.window.attachedSheet != nil && self.service.status == .off)
                if let sheet = self.window.attachedSheet {
                    MainWindowController.capture(
                        ["-o", "-l", String(sheet.windowNumber)],
                        to: self.outputDirectory.appendingPathComponent("53-watch-question-composited.png")
                    )
                    if let key = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: sheet.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                        isARepeat: false, keyCode: 36
                    ) { sheet.sendEvent(key) }
                }
            }),
            ({ self.service.status == .watching(open: 0) && self.window.attachedSheet == nil }, {
                self.check("watched", self.service.status == .watching(open: 0), "\(self.service.status)")
                self.check("nothing uploaded yet", self.service.memory.lastRecord == nil)
                self.countBefore = self.state.demoStore.documents.count
                self.service.setTags(self.state.tags.prefix(1).map { $0.id })
                self.showSection()
                self.snap("53b-watch-light.png")
                self.write("Rechnung Muster.pdf", "%PDF-1.4\n%%EOF")
                self.write("Notizen.txt", "Frei erfunden")
                self.write("Bekannt.txt", self.knownText)
                self.write("Laden.pdf", "%PDF-1.4\n%%EOF")
                self.write("Laden.pdf.part", "%PDF-1.4")
            }),
            ({ ["Rechnung Muster.pdf", "Notizen.txt", "Bekannt.txt"].allSatisfy(self.isDone) }, {
                let names = self.titles()
                self.check("new files are uploaded", names.contains("Rechnung Muster.pdf") && names.contains("Notizen.txt"), "\(names.prefix(5))")
                self.check("the others are not", self.state.demoStore.documents.count == self.countBefore + 2, "\(names.prefix(5))")
                let there = self.service.memory.records.first { $0.file.name == "Bekannt.txt" }
                self.check(
                    "contents Paperless has already", there?.state == .done(document: self.known.id) && there?.wasThere == true
                        && !names.contains("Bekannt.txt"), "\(String(describing: there))"
                )
                let uploaded = self.state.demoStore.documents.first { $0.originalFileName == "Notizen.txt" }
                self.check("tags", uploaded?.tags == self.service.memory.settings.tags, "\(String(describing: uploaded?.tags))")
                self.check("files stay in the demo", self.exists("Notizen.txt") && !self.exists(FolderMove.folderName))
                self.write("Kopie.txt", "Frei erfunden")
                self.window.appearance = NSAppearance(named: .darkAqua)
            }),
            ({ self.lastState == .duplicate }, {
                self.check("same contents", self.lastState == .duplicate && self.exists("Kopie.txt"), "\(String(describing: self.lastState))")
                self.check("not uploaded twice", self.state.demoStore.documents.count == self.countBefore + 2)
                self.showSection()
                self.snap("53c-watch-dark.png")
                self.service.switchOff()
                self.check("switched off", self.service.status == .off, "\(self.service.status)")
                self.state.activateDemoMode()
            }),
            ({ self.service.status == .off }, {
                self.check("forgotten with the demo", self.service.memory == WatchMemory())
                try? FileManager.default.removeItem(at: self.folder)
            })
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Watched folder failed: \($0)") }
                print("Watched folder: \(failures.isEmpty ? "ok" : "WRONG")")
                return completion(failures.isEmpty)
            }
            wait(for: steps[index].isReady, until: Date().addingTimeInterval(30)) {
                steps[index].action()
                self.state.flushPendingChanges()
                run(index + 1)
            }
        }
        run(0)
    }

    private func wait(for isReady: @escaping () -> Bool, until end: Date, completion: @escaping () -> Void) {
        // At least once, so that the window can follow.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if isReady() || Date() > end { completion() } else { self.wait(for: isReady, until: end, completion: completion) }
        }
    }
}
