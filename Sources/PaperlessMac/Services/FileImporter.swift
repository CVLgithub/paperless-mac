import AppKit
import ImageIO
import PaperlessCore

/// Takes files from the Finder, the Dock, the Services menu, the clipboard and from an iPhone or iPad,
/// and brings them into the upload dialog as soon as it can open. Used on the main thread only.
final class FileImporter: NSObject, NSServicesMenuRequestor {
    private static let readableImages = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    let state: AppState
    private weak var host: MainWindowController?
    private(set) var inbox = ImportInbox()
    private(set) weak var dialog: UploadDialogController?
    /// Files that exist nowhere else: on their way to the server, and those it is making a document of.
    private var sending: [ImportFile] = []
    private var processing: [ImportFile] = []
    /// Looks at files and writes new ones. A network drive or a large scan takes its time.
    private let queue = DispatchQueue(label: "de.cvl.paperless-mac.import", qos: .userInitiated)

    init(state: AppState, host: MainWindowController) {
        self.state = state
        self.host = host
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(placeMayHaveChanged), name: NSWindow.didEndSheetNotification, object: host.window)
        center.addObserver(self, selector: #selector(placeMayHaveChanged), name: NSWindow.didBecomeKeyNotification, object: host.window)
        center.addObserver(self, selector: #selector(placeMayHaveChanged), name: .paperlessStateDidChange, object: state)
    }

    // MARK: - Files That Exist

    /// Files from outside the app, whatever they are. What cannot be uploaded is told.
    func receive(_ urls: [URL]) {
        let urls = urls.filter { $0.isFileURL }.map { ($0 as NSURL).filePathURL ?? $0 }
        guard !urls.isEmpty else { return }
        queue.async {
            var delivery = ImportDelivery()
            for url in urls {
                if let reason = FileFacts.problem(with: url, facts: Self.facts(of: url)) {
                    delivery.rejected.append(RejectedFile(name: url.lastPathComponent, reason: reason))
                } else {
                    delivery.files.append(ImportFile(url: url))
                }
            }
            DispatchQueue.main.async { self.deliver(delivery) }
        }
    }

    /// The same for files that are given to the app while another one is in front.
    func receiveAndShow(_ urls: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        receive(urls)
    }

    private static func facts(of url: URL) -> FileFacts? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isReadableKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        return FileFacts(
            isDirectory: values.isDirectory == true, isPackage: values.isPackage == true,
            isReadable: values.isReadable != false, size: values.fileSize
        )
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    // MARK: - Services Menu

    /// Requests may come in at once.
    func registerService() {
        // Apple about the other way, `NSRegisterServicesProvider`: "You should not use this function to register
        // the services provided by your application." Here AppKit picks the name of the port, so the Info.plist
        // has no `NSPortName` that could differ from it.
        NSApp.servicesProvider = self
    }

    /// `NSMessage` in the Info.plist. The last argument is an `NSString **` for problems, which the app shows itself.
    @objc(uploadToPaperless:userData:error:)
    func uploadToPaperless(_ pasteboard: NSPasteboard, userData: String?, error: UnsafeMutableRawPointer?) {
        receiveAndShow(Self.fileURLs(on: pasteboard))
    }

    // MARK: - Clipboard

    func canPaste(from pasteboard: NSPasteboard = .general) -> Bool {
        guard takesFiles else { return false }
        return pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || !contents(of: pasteboard.pasteboardItems ?? [], isFromDevice: false).isEmpty
    }

    func paste(from pasteboard: NSPasteboard = .general) {
        // Next to a file the Finder also puts its icon on the clipboard, which nobody wants to upload.
        let urls = Self.fileURLs(on: pasteboard)
        if urls.isEmpty { take(pasteboard, isFromDevice: false) } else { receive(urls) }
    }

    private func contents(of items: [NSPasteboardItem], isFromDevice: Bool) -> [ImportContent] {
        ImportContent.contents(
            in: items.map { $0.types.map { $0.rawValue } }, isFromDevice: isFromDevice, readableImages: Self.readableImages
        )
    }

    /// Makes files out of contents that have none.
    @discardableResult
    private func take(_ pasteboard: NSPasteboard, isFromDevice: Bool) -> Bool {
        let items = pasteboard.pasteboardItems ?? []
        let contents = self.contents(of: items, isFromDevice: isFromDevice)
        guard !contents.isEmpty else { return false }
        let change = pasteboard.changeCount, date = Date()
        // The clipboard can only be read here, and only now.
        let parts = contents.map { ($0, items[$0.item].data(forType: NSPasteboard.PasteboardType($0.type))) }
        queue.async {
            var delivery = ImportDelivery(), names: Set<String> = []
            for (content, data) in parts {
                let file = autoreleasepool { data.flatMap { Self.write($0, as: content, date: date, names: &names) } }
                if let file = file {
                    let origin = isFromDevice ? .device : ImportFile.Origin.clipboard(change: change, item: content.item)
                    delivery.files.append(ImportFile(url: file, origin: origin))
                } else {
                    delivery.note = ImportText.notTaken(isFromDevice: isFromDevice)
                }
            }
            DispatchQueue.main.async { self.deliver(delivery) }
        }
        return true
    }

    // MARK: - iPhone and iPad

    /// Asked by AppKit before it offers to take pictures or to scan. It is asked often.
    func requestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        guard sendType?.rawValue.isEmpty != false, let type = returnType?.rawValue,
              type == NSPasteboard.PasteboardType.pdf.rawValue || Self.readableImages.contains(type),
              takesFiles else { return nil }
        return self
    }

    /// What the device has sent. That may be minutes later, and then something else may be on the screen.
    func readSelection(from pboard: NSPasteboard) -> Bool {
        take(pboard, isFromDevice: true)
    }

    // MARK: - Waiting

    private func deliver(_ delivery: ImportDelivery) {
        remove(inbox.receive(delivery))
        offerSoon()
    }

    @objc private func placeMayHaveChanged() {
        if !inbox.isEmpty { offerSoon() }
    }

    /// From a timer, so that it never comes between two steps of a login and never while a question waits.
    func offerSoon() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(offer), object: nil)
        perform(#selector(offer), with: nil, afterDelay: 0.05)
    }

    private var place: ImportInbox.Place {
        guard let host = host, let window = host.window else { return .starting }
        if dialog?.takesFiles == true { return .uploadDialog }
        if host.isSigningIn || (state.session == nil && !state.isDemoMode) { return .signedOut }
        if host.isLeaving || window.attachedSheet != nil || NSApp.modalWindow != nil { return .busy }
        return state.hasPermission("add_document") ? .free : .notAllowed
    }

    private var takesFiles: Bool {
        let place = self.place
        return place == .free || place == .uploadDialog
    }

    @objc private func offer() {
        let place = self.place, shownDialog = dialog
        switch inbox.next(in: place) {
        case .nothing:
            break
        case .hint(let text, let isError):
            state.showToast(text, isError: isError)
        case .tell(let text):
            tell(text)
        case .refuse(let text, let files):
            remove(files)
            tell(text)
        case .openDialog(let delivery):
            show(delivery)
        case .reopenDialog(let files, let message):
            showWindow()
            openDialog(for: files, message: message)
        case .addToDialog(let delivery):
            showWindow()
            shownDialog?.add(delivery)
        }
    }

    private func tell(_ text: String) {
        showWindow()
        ConfirmDialog.tell("Das lässt sich nicht hochladen", message: text, icon: .warning, in: host?.window)
    }

    /// Only a PDF window may be open, or the window may be in the Dock. A sheet that has the keyboard keeps it.
    private func showWindow() {
        guard let window = host?.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        var front = NSApp.keyWindow
        while let parent = front?.sheetParent { front = parent }
        if front !== window { window.makeKeyAndOrderFront(nil) }
    }

    // MARK: - Upload Dialog

    /// Opens it, or adds to the one that is open.
    func show(_ delivery: ImportDelivery) {
        guard let window = host?.window else { return }
        showWindow()
        if let dialog = dialog, dialog.takesFiles { return dialog.add(delivery) }
        let new = newDialog()
        new.add(delivery)
        new.present(from: window)
    }

    private func openDialog(for files: ReturnedFiles, message: String) {
        guard let window = host?.window else { return inbox.takeBack(files) }
        let new = newDialog()
        new.show(files, message: message)
        new.present(from: window)
    }

    private func newDialog() -> UploadDialogController {
        let new = UploadDialogController(state: state, importer: self)
        dialog = new
        return new
    }

    // MARK: - Upload

    /// Temporary files are deleted as soon as nobody needs them any more. What would be lost comes back.
    func upload(_ files: [ImportFile], fields: PostDocumentFields) {
        let account = state.sessionEpoch.current
        var returned: [ReturnedFiles] = []
        sending += files.filter { $0.isOnlyCopy }
        state.uploadFiles(files.map { $0.url }, fields: fields, onResult: { url, result in
            guard let file = files.first(where: { $0.url == url }) else { return }
            self.sending.removeAll { $0.url == url }
            switch UploadFate.afterUpload(of: file, result) {
            case .done:
                self.remove([file])
            case .waitForServer(let task):
                self.wait(for: task, of: file, fields: fields, account: account)
            case .giveBack(let problem):
                let back = ReturnedFiles(file: file, problem: problem, fields: fields, account: account)
                self.sending += back.files
                returned.append(back)
            }
        }, completion: { _, _ in
            // Not one by one: a single dialog can show them all.
            self.sending.removeAll { sent in returned.contains { $0.files.contains(sent) } }
            returned.forEach { self.takeBack($0) }
        })
    }

    /// The server may still turn the file down.
    private func wait(for task: String, of file: ImportFile, fields: PostDocumentFields, account: SessionEpoch.Ticket) {
        processing.append(file)
        state.waitForServerTasks([task]) { result in
            self.processing.removeAll { $0.url == file.url }
            if case .giveBack(let problem) = UploadFate.afterProcessing(result) {
                self.takeBack(ReturnedFiles(file: file, problem: problem, fields: fields, account: account))
            } else {
                self.remove([file])
            }
        }
    }

    func takeBack(_ files: ReturnedFiles) {
        inbox.takeBack(files)
        offerSoon()
    }

    /// Signing in again to the same account must not end the wait for the server.
    var hasOpenUploads: Bool { !sending.isEmpty || !processing.isEmpty || !inbox.onlyCopies.isEmpty }

    /// Asked before the app quits. While the dialog is open that is not possible, but a scan may still wait for
    /// it, be on its way or be processed by the server.
    func mayQuit() -> Bool {
        guard let text = ImportText.quitQuestion(
            unsent: (inbox.onlyCopies + sending).map { $0.url.lastPathComponent },
            processing: processing.map { $0.url.lastPathComponent }
        ) else { return true }
        let question = ConfirmDialog.Question(
            title: text.title, message: text.message,
            confirmTitle: "Warten", cancelTitle: nil, sideTitle: "Trotzdem beenden", icon: .warning
        )
        if ConfirmDialog.askAndWait(question, in: host?.window) == .side { return true }
        // Closing the last window ends the app, too.
        showWindow()
        offerSoon()
        return false
    }

    // MARK: - Temporary Files

    /// Deletes what the app has made. Files of the user stay.
    func remove(_ files: [ImportFile]) {
        let manager = FileManager.default
        let folders = files.filter { $0.isTemporary }.compactMap {
            ImportFolder.folder(of: $0.url, in: manager.temporaryDirectory)
        }
        guard !folders.isEmpty else { return }
        queue.async { folders.forEach { try? manager.removeItem(at: $0) } }
    }

    /// Copies files into a folder the user picks.
    /// - Parameter completion: Gets nothing if the user has changed their mind.
    func save(_ files: [ImportFile], from window: NSWindow, completion: @escaping (Result<Void, Error>?) -> Void) {
        let panel = NSOpenPanel()
        panel.message = files.count == 1 ? "In welchen Ordner soll die Datei?" : "In welchen Ordner sollen die Dateien?"
        panel.prompt = "Sichern"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [queue] response in
            guard response == .OK, let folder = panel.url else { return completion(nil) }
            queue.async {
                let manager = FileManager.default
                let result = Result {
                    for file in files {
                        let name = ImportName.free(file.url.lastPathComponent) {
                            manager.fileExists(atPath: folder.appendingPathComponent($0).path)
                        }
                        try manager.copyItem(at: file.url, to: folder.appendingPathComponent(name))
                    }
                }
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    private static func write(_ data: Data, as content: ImportContent, date: Date, names: inout Set<String>) -> URL? {
        guard let (bytes, ending) = convert(data, as: content) else { return nil }
        let name = ImportName.fileName(content.kind, fileExtension: ending, date: date, taken: names)
        names.insert(name)
        let manager = FileManager.default
        let folder = ImportFolder.new(in: manager.temporaryDirectory)
        let file = folder.appendingPathComponent(name)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
            return file
        } catch {
            try? manager.removeItem(at: folder)
            return nil
        }
    }

    private static func convert(_ data: Data, as content: ImportContent) -> (Data, fileExtension: String)? {
        let type: String, ending: String
        switch content.format {
        case .asItIs(let fileExtension): return data.isEmpty ? nil : (data, fileExtension)
        case .png: (type, ending) = ("public.png", "png")
        case .jpeg: (type, ending) = ("public.jpeg", "jpg")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Only TIFF can have several pages, and the server reads it, too.
        let isTIFF = content.type == NSPasteboard.PasteboardType.tiff.rawValue
        if isTIFF, CGImageSourceGetCount(source) > 1 { return (data, "tiff") }
        let output = NSMutableData()
        if let destination = CGImageDestinationCreateWithData(output as CFMutableData, type as CFString, 1, nil) {
            // Keeps resolution and orientation.
            let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
            CGImageDestinationAddImageFromSource(destination, source, 0, options)
            if CGImageDestinationFinalize(destination) { return (output as Data, ending) }
        }
        return isTIFF ? (data, "tiff") : nil
    }
}

// MARK: - Main Window

extension MainWindowController: NSMenuItemValidation {
    /// ⌘V while no text field has the keyboard: those take it before it gets here.
    @objc func paste(_ sender: Any?) { importer.paste() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(paste(_:)) ? importer.canPaste() : true
    }
}
