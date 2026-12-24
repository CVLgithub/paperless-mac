import AppKit
import PaperlessCore
import Quartz

/// Shows documents of the grid and the list in the Quick Look window of the system. The space bar opens and
/// closes it, the arrow keys move on, and the mark in the list goes along.
///
/// There is one window for the whole app. It looks for its controller along the responder chain of the
/// main window. That is `MainWindowController` alone, which hands everything over to this class.
final class QuickLookController: NSObject {
    /// While an arrow key is held down, the documents in between are only passed by.
    private static let passingTime: TimeInterval = 0.15

    private let state: AppState
    private weak var window: NSWindow?
    private let source: () -> QuickLookSource?

    private var model: QuickLookModel?
    /// The list behind the window, as last seen.
    private var documents: [PaperlessDocument] = []
    private var destination: SidebarDestination = .allDocuments
    private var items: [QuickLookItem] = []
    /// Where the shown document is marked.
    private weak var markedSource: QuickLookSource?

    private var isInControl = false
    private var isReloading = false
    private var willFollowWindow = false
    private var waitingLoad: DispatchWorkItem?
    private var notes: [URL] = []

    /// Stays in the cache as long as it is in the window.
    private var shownFile: URL? {
        didSet {
            guard shownFile != oldValue else { return }
            if let file = shownFile { DragFileManager.shared.holdFile(file) }
            if let file = oldValue { DragFileManager.shared.releaseFile(file) }
        }
    }

    /// - Parameter source: The grid or the list, whichever is in view.
    init(state: AppState, window: NSWindow?, source: @escaping () -> QuickLookSource?) {
        self.state = state
        self.window = window
        self.source = source
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionDidChange), name: .paperlessSessionDidChange, object: state)
        center.addObserver(self, selector: #selector(fileDidChange(_:)), name: .paperlessDocumentFileDidChange, object: state)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Opening and Closing

    /// It is open, or there is something to show.
    var canToggle: Bool { openPanel != nil || modelForMark() != nil }

    /// The space bar.
    func toggle() {
        if !close() { open(modelForMark()) }
    }

    /// „Vorschau“ in the context menu of a document.
    func show(_ document: PaperlessDocument) {
        open(QuickLookModel(clicked: document.id, list: listedDocuments.map { $0.id }, checked: checkedIDs))
    }

    /// - Returns: `false` if it was not open.
    @discardableResult
    func close() -> Bool {
        guard let panel = openPanel else {
            finish()
            return false
        }
        panel.orderOut(nil)
        return true
    }

    private var openPanel: QLPreviewPanel? {
        guard model != nil, QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible else { return nil }
        return panel
    }

    private var listedDocuments: [PaperlessDocument] { state.groupedDocuments.flatMap { $0.documents } }
    private var checkedIDs: Set<Int> { state.isSelectionMode ? state.selectedDocumentIDs : [] }

    private func modelForMark() -> QuickLookModel? {
        guard let source = source() else { return nil }
        return QuickLookModel(
            marked: source.markedDocumentID, list: listedDocuments.map { $0.id }, checked: checkedIDs
        )
    }

    private func open(_ model: QuickLookModel?) {
        guard let model = model, let source = source(), let window = window, let panel = QLPreviewPanel.shared() else { return }
        // The panel begins its search for a controller there. A click with the right button leaves another window in front.
        if !window.isMainWindow { window.makeKeyAndOrderFront(nil) }
        source.focus()
        start(model)
        // Opened again while it was still closing, it keeps its controller and does not ask anew.
        let keepsControl = isInControl
        if !panel.isVisible { panel.makeKeyAndOrderFront(nil) }
        if keepsControl { reloadWindow() }
    }

    private func start(_ model: QuickLookModel) {
        self.model = model
        documents = listedDocuments
        destination = state.destination
        items = []
        markCurrent()
        rebuildItems()
        load()
    }

    /// The items stay: the window may still ask for them while it shrinks.
    private func finish() {
        waitingLoad?.cancel()
        waitingLoad = nil
        model = nil
        documents = []
        shownFile = nil
        markedSource?.showPreviewed(documentID: nil)
        markedSource = nil
        notes.forEach { try? FileManager.default.removeItem(at: $0) }
        notes = []
    }

    // MARK: - Control of the Window

    func canTakeControl(of panel: QLPreviewPanel) -> Bool {
        model != nil || (panel.isVisible && modelForMark() != nil)
    }

    func beginControl(of panel: QLPreviewPanel) {
        isInControl = true
        panel.dataSource = self
        panel.delegate = self
        NotificationCenter.default.addObserver(
            self, selector: #selector(panelDidUpdate), name: NSWindow.didUpdateNotification, object: panel
        )
        // The window has stayed open while something else was in front.
        if model == nil, let model = modelForMark() { start(model) }
        reloadWindow()
    }

    /// Data source and delegate stay set: the window may still ask where it is to shrink to. This object lives as
    /// long as the app.
    func endControl(of panel: QLPreviewPanel) {
        isInControl = false
        NotificationCenter.default.removeObserver(self, name: NSWindow.didUpdateNotification, object: panel)
        finish()
        DispatchQueue.main.async { [weak self] in
            // A PDF window or a text field has taken over, and neither has anything to show here.
            guard let self = self, !self.isInControl, panel.isVisible, NSApp.isActive else { return }
            panel.orderOut(nil)
        }
    }

    // MARK: - Moving On

    /// The user has marked another document in the grid or the list.
    func markDidMove(to documentID: Int) {
        guard model?.move(to: documentID) == true else { return }
        showCurrent(after: Self.passingTime)
    }

    /// Call after the grid or the list shows what the state holds.
    func listDidChange() {
        guard let former = model else { return hideWithoutList() }
        guard let source = source(), state.destination == destination else {
            close()
            finish()
            return hideWithoutList()
        }
        let formerDocument = documents.first { $0.id == former.currentID }
        documents = listedDocuments
        let change = model?.update(list: documents.map { $0.id }, checked: checkedIDs) ?? .closed
        switch change {
        case .closed:
            close()
        case .document:
            showCurrent()
        case .others, .none:
            if markedSource !== source { markCurrent() }
            rebuildItems()
            if change == .others { reloadWindow() }
            guard let old = formerDocument, let new = currentDocument, old != new else { return }
            if old.displayTitle != new.displayTitle, isInControl { openPanel?.refreshCurrentPreviewItem() }
            let files = DragFileManager.shared
            if files.cacheURL(for: old) != files.cacheURL(for: new) { load(keepingContent: true) }
        }
    }

    /// When a page goes, the window may lose its controller before anybody here hears about it. Then it would
    /// stay in front of a page it has nothing to show of.
    private func hideWithoutList() {
        guard source() == nil, QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private var currentDocument: PaperlessDocument? {
        model.flatMap { model in documents.first { $0.id == model.currentID } }
    }

    private func showCurrent(after delay: TimeInterval = 0) {
        markCurrent()
        rebuildItems()
        load(after: delay)
        reloadWindow()
    }

    private func markCurrent() {
        guard let id = model?.currentID, let source = source() else { return }
        if let former = markedSource, former !== source {
            former.showPreviewed(documentID: nil)
            // The grid has made room for the list or the other way round, and what is hidden loses the keyboard.
            source.focus()
        }
        markedSource = source
        if source.markedDocumentID != id { source.mark(documentID: id) }
        source.showPreviewed(documentID: id)
    }

    // MARK: - Files

    private func load(after delay: TimeInterval = 0, keepingContent: Bool = false) {
        waitingLoad?.cancel()
        waitingLoad = nil
        guard let document = currentDocument, let request = model?.startLoading(keepingContent: keepingContent) else { return }
        // A file that is there is shown at once, without asking the server whether only its text has changed.
        if !keepingContent, let file = DragFileManager.shared.localFileURLIfCached(for: document) {
            _ = model?.finishLoading(request, with: .success(file))
            showContent()
            return
        }
        showContent()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            DragFileManager.shared.ensureLocalFile(for: document, state: self.state) { [weak self] result in
                self?.fileDidArrive(request, result)
            }
        }
        waitingLoad = work
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            work.perform()
        }
    }

    private func fileDidArrive(_ request: QuickLookModel.Request, _ result: Result<URL, PaperlessAPIError>) {
        guard model?.finishLoading(request, with: result) == true else { return }
        showContent()
        if isInControl { openPanel?.refreshCurrentPreviewItem() }
    }

    /// Hands the file to the item. Without one the window shows that it is loading.
    private func showContent() {
        guard let model = model else { return }
        let file: URL?
        switch model.content {
        case .loading:
            shownFile = nil
            file = nil
        case .file(let url):
            shownFile = url
            file = url
        case .failed(let error):
            shownFile = nil
            file = makeNote(about: error)
        }
        for item in items { item.file = item.documentID == model.currentID ? file : nil }
    }

    /// The window has no place for a message, so the message comes as a page of its own.
    private func makeNote(about error: PaperlessAPIError) -> URL? {
        let text = "Das Dokument konnte nicht geladen werden.\n\n\(error.userMessage)\n\n"
            + "Schließe die Vorschau und öffne sie noch einmal, um es erneut zu versuchen."
        let page = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 15) ?? .systemFont(ofSize: 15)])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("paperless-note-\(UUID().uuidString).rtf")
        let kind: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: NSAttributedString.DocumentType.rtf]
        guard let data = page.rtf(from: NSRange(location: 0, length: page.length), documentAttributes: kind),
              (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        notes.append(file)
        return file
    }

    @objc private func fileDidChange(_ notification: Notification) {
        guard let id = notification.userInfo?["documentId"] as? Int, id == model?.currentID else { return }
        load(keepingContent: true)
    }

    /// Nothing of the former account may stay in view.
    @objc private func sessionDidChange() {
        close()
        finish()
        items = []
    }

    // MARK: - Contents of the Window

    private func rebuildItems() {
        guard let model = model else { return }
        let known = Dictionary(items.map { ($0.documentID, $0) }, uniquingKeysWith: { first, _ in first })
        let titles = Dictionary(documents.map { ($0.id, $0.displayTitle) }, uniquingKeysWith: { first, _ in first })
        items = model.shownIDs.map { id in
            let item = known[id] ?? QuickLookItem(documentID: id) { [weak self] in self?.fileOfOther(id) }
            item.title = titles[id] ?? item.title
            return item
        }
    }

    /// The window asks for the documents beside the shown one as well, for its overview. They are not loaded for that.
    private func fileOfOther(_ id: Int) -> URL? {
        if items.count > 1, !willFollowWindow {
            willFollowWindow = true
            DispatchQueue.main.async { [weak self] in
                self?.willFollowWindow = false
                self?.followWindow()
            }
        }
        guard id != model?.currentID, let document = documents.first(where: { $0.id == id }) else { return nil }
        return DragFileManager.shared.localFileURLIfCached(for: document)
    }

    private func reloadWindow() {
        guard isInControl, let index = model?.currentIndex, items.indices.contains(index),
              let panel = QLPreviewPanel.shared() else { return }
        isReloading = true
        defer { isReloading = false }
        panel.reloadData()
        if panel.currentPreviewItemIndex != index { panel.currentPreviewItemIndex = index }
        // `reloadData` leaves alone what looks the same, and two documents without a file may do so.
        let item = items[index]
        if item.file == nil || item.isOutdatedInWindow { panel.refreshCurrentPreviewItem() }
    }

    /// Posted after every event the window has dealt with, such as its arrow buttons.
    @objc private func panelDidUpdate() { followWindow() }

    /// With several documents the window moves on by itself.
    private func followWindow() {
        guard isInControl, !isReloading, items.count > 1, let panel = openPanel,
              items.indices.contains(panel.currentPreviewItemIndex) else { return }
        markDidMove(to: items[panel.currentPreviewItemIndex].documentID)
    }

    // MARK: - For the Check in CI

    struct DemoStatus {
        let documentID: Int?
        let shownIDs: [Int]
        let markedID: Int?
        let hasFile: Bool
        let holdsFile: Bool
        let isInControl: Bool
        /// What the window itself has.
        let windowTitle: String?
        let windowHasFile: Bool
    }

    var demoStatus: DemoStatus {
        var hasFile = false
        if case .file? = model?.content { hasFile = true }
        let item = openPanel?.currentPreviewItem as? QuickLookItem
        return DemoStatus(
            documentID: model?.currentID, shownIDs: model?.shownIDs ?? [], markedID: source()?.markedDocumentID,
            hasFile: hasFile, holdsFile: shownFile != nil, isInControl: isInControl,
            windowTitle: item?.title, windowHasFile: item?.file != nil
        )
    }

    func markForDemo(_ documentID: Int) {
        source()?.mark(documentID: documentID)
        source()?.focus()
    }
}

extension QuickLookController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        items.indices.contains(index) ? items[index] : nil
    }

    /// Keys the window has no use for itself.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event = event, event.type == .keyDown, let source = source(),
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              let action = model?.action(forKey: event.keyCode) else { return false }
        switch action {
        case .close:
            if !event.isARepeat { close() }
            return true
        case .step(let forward):
            if model?.step(forward: forward) == true { showCurrent(after: Self.passingTime) }
            return true
        case .moveInList:
            // A click may have taken the mark away in the meantime.
            markCurrent()
            return source.moveMark(with: event)
        case .pressReturn:
            guard !event.isARepeat else { return true }
            markCurrent()
            source.pressReturn()
            return true
        }
    }

    /// Without a card or row in sight the window fades in and out.
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard !Motion.isReduced else { return .zero }
        return page(of: item)?.frameOnScreenInSight ?? .zero
    }

    func previewPanel(
        _ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!, contentRect: UnsafeMutablePointer<NSRect>!
    ) -> Any! {
        guard let image = page(of: item)?.snapshotImage else { return nil }
        contentRect?.pointee = NSRect(origin: .zero, size: image.size)
        return image
    }

    private func page(of item: QLPreviewItem?) -> NSView? {
        (item as? QuickLookItem).flatMap { source()?.pageView(ofDocument: $0.documentID) }
    }
}

/// One document in the window, under its title and not under the name of its file.
private final class QuickLookItem: NSObject, QLPreviewItem {
    let documentID: Int
    var title = ""
    /// Set for the document in view as soon as its file is there.
    var file: URL?
    private let otherFile: () -> URL?
    private var given: URL?
    private var wasAsked = false

    init(documentID: Int, otherFile: @escaping () -> URL?) {
        self.documentID = documentID
        self.otherFile = otherFile
        super.init()
    }

    /// The window was told something else before.
    var isOutdatedInWindow: Bool { wasAsked && given != file }

    var previewItemTitle: String! { title }

    /// Without a file the window says that it is loading.
    var previewItemURL: URL! {
        let other = otherFile()
        given = file ?? other
        wasAsked = true
        return given
    }
}
