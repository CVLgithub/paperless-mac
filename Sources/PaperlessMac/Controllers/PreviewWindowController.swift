import AppKit
import PaperlessCore
import PDFKit

/// Manages standalone PDF preview & editor windows (X3, X6): strictly one independent `NSWindow`
/// per document ID, lazily created on demand, deduplicated on repeat clicks, and closed + cleared
/// on session change.
final class PreviewWindowManager {
    static let shared = PreviewWindowManager()

    private var controllers: [Int: PreviewWindowController] = [:]
    private weak var observedState: AppState?
    private var sessionObserver: NSObjectProtocol?
    private var lastCascadePoint: NSPoint = .zero

    private init() {}

    var openWindowCount: Int { controllers.count }

    var hasUnsavedChanges: Bool { controllers.values.contains { $0.hasUnsavedChanges } }

    func controller(for documentID: Int) -> PreviewWindowController? {
        controllers[documentID]
    }

    @discardableResult
    func open(document: PaperlessDocument, state: AppState) -> PreviewWindowController {
        observeSessionIfNeeded(for: state)

        if let existing = controllers[document.id] {
            existing.updateDocumentMetadata(document)
            existing.retryFailedLoading()
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return existing
        }

        let controller = PreviewWindowController(document: document, state: state) { [weak self] closedID in
            self?.controllers.removeValue(forKey: closedID)
            if self?.controllers.isEmpty == true {
                self?.lastCascadePoint = .zero
            }
        }
        controllers[document.id] = controller

        if let window = controller.window {
            if controllers.count > 1 {
                lastCascadePoint = window.cascadeTopLeft(from: lastCascadePoint)
            } else {
                window.center()
                lastCascadePoint = window.cascadeTopLeft(from: .zero)
            }
        }

        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        return controller
    }

    func closeAll() {
        let open = Array(controllers.values)
        controllers.removeAll()
        lastCascadePoint = .zero
        for controller in open {
            controller.clearAndClose()
        }
    }

    /// Asks for every window with unsaved changes whether to save them. `completion` gets `true` if
    /// nothing is left to lose; it runs later if something has to be saved first.
    func confirmDiscardingChanges(completion: @escaping (Bool) -> Void) {
        confirm(Array(controllers.values), completion: completion)
    }

    private func confirm(_ remaining: [PreviewWindowController], completion: @escaping (Bool) -> Void) {
        guard let next = remaining.first else {
            completion(true)
            return
        }
        next.resolveChanges { [weak self] isResolved in
            guard isResolved, let self = self else {
                completion(false)
                return
            }
            self.confirm(Array(remaining.dropFirst()), completion: completion)
        }
    }

    private func observeSessionIfNeeded(for state: AppState) {
        if observedState === state, sessionObserver != nil { return }
        if let old = sessionObserver {
            NotificationCenter.default.removeObserver(old)
            sessionObserver = nil
        }
        observedState = state
        sessionObserver = NotificationCenter.default.addObserver(
            forName: .paperlessSessionDidChange,
            object: state,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                self?.closeAll()
            } else {
                DispatchQueue.main.async { self?.closeAll() }
            }
        }
    }
}

/// Standalone macOS window displaying a single PDF document (X3) and hosting the exclusive
/// in-window PDF editor (X6: page rotation/deletion/drag-reordering/select-all/splitting,
/// direct-on-page PDFKit annotations with color palette & undo/redo, saving as new version
/// or new/split documents with safe delete-original).
final class PreviewWindowController: NSWindowController,
    NSWindowDelegate,
    NSTextFieldDelegate,
    NSCollectionViewDataSource,
    NSCollectionViewDelegate {

    private static let pageItemID = NSUserInterfaceItemIdentifier("PreviewEditorPageItem")
    private static let dragPagePasteboardType = NSPasteboard.PasteboardType("de.cvl.paperless-mac.pdf-page-indices")
    private static let sidebarThumbSize = NSSize(width: 220, height: 290)
    private static let editorSidebarWidth: CGFloat = 188
    private static let editorToolbarHeight: CGFloat = 44

    private static let loaderQueue = DispatchQueue(
        label: "de.cvl.paperless-mac.preview-loader",
        qos: .userInitiated
    )
    /// While typing goes on, the search waits.
    private static let searchPause: TimeInterval = 0.2
    /// With more matches than this, only those near the pages in view are highlighted.
    private static let mostHighlights = 200

    private(set) var paperlessDocument: PaperlessDocument
    private let state: AppState
    private let onClosed: (Int) -> Void

    // Main window chrome (always built)
    private let rootView = PreviewRootView()
    private let toolbarView = NSView()
    private let toolbarBottomLine = NSView()

    // Left main toolbar: Page nav + Zoom
    private let pagePill = SurfacePillGroupView(height: 32)
    private let prevPageButton = PillGroupItemButton(icon: .chevronLeft, iconSize: 12)
    private let nextPageButton = PillGroupItemButton(icon: .chevronRight, iconSize: 12)
    private let pageLabel = NSTextField(labelWithString: "–")

    private let zoomPill = SurfacePillGroupView(height: 32)
    private let zoomOutButton = PillGroupItemButton(icon: .minus, iconSize: 12)
    private let zoomInButton = PillGroupItemButton(icon: .plus, iconSize: 12)
    private let zoomFitButton = PillGroupItemButton(icon: .fitPage, iconSize: 12)
    private let zoomLabel = NSTextField(labelWithString: "100 %")

    // Right main toolbar: Search (B1) + Match nav + Print + Edit toggle (X6)
    private let rightToolbarStack = NSStackView()
    private let searchField = PillSearchField(placeholder: "Im PDF suchen", shortcutHint: "⌘F", height: 32)
    private let matchCountLabel = NSTextField(labelWithString: "")
    private let matchNavPill = SurfacePillGroupView(height: 32)
    private let prevMatchButton = PillGroupItemButton(icon: .chevronUp, iconSize: 11)
    private let nextMatchButton = PillGroupItemButton(icon: .chevronDown, iconSize: 11)
    private let printButton = PillIconButton(icon: .print, title: nil, style: .surface, height: 32, iconSize: 14)
    private let editToggleButton = PillIconButton(icon: .edit, title: "Bearbeiten", style: .surface, height: 32, iconSize: 13.5)

    // Secondary editor toolbar & left page sidebar (lazily populated when Edit Mode first opens)
    private let editorToolbarView = NSView()
    private let editorToolbarBottomLine = NSView()
    private var editorToolbarHeightConstraint: NSLayoutConstraint?
    private let editorSidebarView = NSView()
    private let editorSidebarRightLine = NSView()
    private var editorSidebarWidthConstraint: NSLayoutConstraint?
    private var isEditorUIBuilt = false

    // Lazy editor controls (populated in buildEditorUIIfNeeded)
    private var toolButtons: [PDFEditorTool: PillGroupItemButton] = [:]
    private var deleteAnnotationButton: PillIconButton?
    private var colorSwatchButtons: [PDFEditorColorSwatchButton] = []
    private var textSizeButton: ChoiceButton?
    private var undoButton: PillGroupItemButton?
    private var redoButton: PillGroupItemButton?
    private var saveSpinner: NSProgressIndicator?
    private var saveStatusLabel: NSTextField?
    private var saveAsNewButton: PillTextButton?
    private var saveVersionButton: PillTextButton?

    private let versionLabelField = NSTextField()

    private var sidebarHeaderLine: NSView?
    private var sidebarInfoLabel: NSTextField?
    private var sidebarSelectAllButton: PillTextButton?
    private var sidebarRotateLeftButton: PillGroupItemButton?
    private var sidebarRotateRightButton: PillGroupItemButton?
    private var sidebarMoveUpButton: PillGroupItemButton?
    private var sidebarMoveDownButton: PillGroupItemButton?
    private var sidebarSplitButton: PillGroupItemButton?
    private var sidebarDeletePageButton: PillGroupItemButton?
    private var pageCollectionView: PDFEditorPageCollectionView?
    private var activeSaveSheet: PDFEditorSaveSheetController?

    // Body content
    private let bodyContainer = NSView()
    private let viewerContainer = NSView()
    private let toastBanner = ToastBannerView()
    private var toastPresenter: FadingPresenter?
    private let pdfView = AnnotatingPDFView()
    private let fallbackScrollView = OverlayScrollView()
    private let fallbackTextView = NSTextView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = PillTextButton(title: "Erneut versuchen", style: .neutral, height: 30)

    // Password overlay for encrypted PDFs
    private let passwordCard = NSView()
    private let passwordField = NSSecureTextField()
    private let passwordErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let passwordUnlockButton = PillTextButton(title: "Entsperren", style: .primary, height: 32)

    // Viewer & Editor state
    private var originalPDFDocument: PDFDocument?
    /// Where `originalPDFDocument` was read from; the editor reads it again in the background.
    private var openedSource: PDFPageWorker.Source?
    private var isEditablePDF: Bool = false
    private var lockedPDFDocument: PDFDocument?
    private var heldFileURL: URL?
    private var loadGeneration: Int = 0
    private var hasLoadingFailed = false {
        didSet { retryButton.isHidden = !hasLoadingFailed }
    }
    private let textSearch = PDFTextSearch()
    /// What is searched for next or right now; nothing once the matches are there.
    private var openSearch: (query: String, jumps: Bool)?
    private var searchTimer: DispatchWorkItem?
    private var searchMatches: [PDFSelection] = []
    /// Only filled if there are many matches.
    private var matchesByPage: [ObjectIdentifier: [PDFSelection]] = [:]
    private var highlightedPages: Range<Int>?
    private var currentMatchIndex: Int = -1
    private var isCleared = false
    /// Tells the versions saved here from those that come from somewhere else in the app.
    private let origin = UUID()
    /// The changes here were made to a file that is no longer the latest one.
    private var hasNewerFile = false

    // Active Edit Mode state
    private(set) var isInEditMode: Bool = false
    private var isSaving: Bool = false
    private var editorHistory: PDFEditorHistory?
    private var editorDocument: PDFEditorDocument?
    private var pageWorker: PDFPageWorker?
    /// Runs once the current save is through, successful or not.
    private var afterSaving: [() -> Void] = []
    /// Parts that already reached the server before a later one failed. Trying again goes on there.
    private var interruptedUpload: (snapshot: PDFEditorSnapshot, options: PDFEditorNewDocumentOptions, taskIds: [String])?

    private final class PreviewKey: NSObject {
        let content: PDFPageContent
        init(_ content: PDFPageContent) { self.content = content }
        override var hash: Int { content.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? PreviewKey)?.content == content }
    }

    private let previewCache: NSCache<PreviewKey, NSImage> = {
        let cache = NSCache<PreviewKey, NSImage>()
        cache.countLimit = 160
        return cache
    }()
    /// With the cell that asked last. After the list is filled anew, a page may already be in another
    /// cell when its old one ends.
    private var runningPreviews: [PDFPageContent: (operation: Operation, cell: ObjectIdentifier)] = [:]
    private var draggedIndices: [Int] = []

    var canPrint: Bool {
        guard let pdf = pdfView.document else { return false }
        return !pdf.isLocked
    }

    var canExport: Bool { !isCleared && window?.attachedSheet == nil }

    var hasUnsavedChanges: Bool {
        isInEditMode && (editorHistory?.isDirty == true || pdfView.hasPendingText)
    }

    /// `⌘S`: a new version, or the split dialog if the document is to be divided.
    var canSave: Bool {
        hasUnsavedChanges && !isSaving && window?.attachedSheet == nil
    }

    var isEditButtonEnabled: Bool { editToggleButton.isEnabled }
    var editorPageCount: Int { editorHistory?.current.arrangement.pages.count ?? (pdfView.document?.pageCount ?? 0) }
    var editorSplitPartCount: Int { editorHistory?.current.arrangement.splitPartCount ?? 1 }
    var editorAnnotationCount: Int { editorHistory?.current.annotations.count ?? 0 }

    init(document: PaperlessDocument, state: AppState, onClosed: @escaping (Int) -> Void) {
        self.paperlessDocument = document
        self.state = state
        self.onClosed = onClosed

        let window = PreviewWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        // X3: Strictly an independent macOS window — never tabbed or attached to the main window.
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary]
        window.title = document.displayTitle
        window.minSize = NSSize(width: 620, height: 480)
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self

        window.onZoomIn = { [weak self] in self?.zoomIn() }
        window.onZoomOut = { [weak self] in self?.zoomOut() }
        window.onZoomReset = { [weak self] in self?.zoomFit() }
        window.onUndo = { [weak self] in self?.performUndo() }
        window.onRedo = { [weak self] in self?.performRedo() }
        window.canUndo = { [weak self] in self?.canUndo == true }
        window.canRedo = { [weak self] in self?.canRedo == true }

        setupUI()
        observePDFNotifications()
        loadDocumentFile()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        cancelPreviews()
        releaseHeldFile()
    }

    func updateDocumentMetadata(_ updated: PaperlessDocument) {
        paperlessDocument = updated
        window?.title = updated.displayTitle
    }

    func focusSearchField() {
        searchField.focus()
    }

    /// Triggered by `⌘S` from `AppDelegate` or the toolbar Save button.
    @objc func saveDocumentAction() {
        guard canSave else { return }
        pdfView.commitText()
        if editorHistory?.current.arrangement.hasSplits == true {
            showSaveSheet()
        } else {
            saveAsNewVersion()
        }
    }

    /// Asks what to do with unsaved changes and does it. `completion` gets `true` if the window may
    /// close; after a running or chosen save it is called later.
    func resolveChanges(completion: @escaping (Bool) -> Void) {
        if isSaving {
            afterSaving.append { [weak self] in
                guard let self = self else {
                    completion(true)
                    return
                }
                self.resolveChanges(completion: completion)
            }
            return
        }
        pdfView.commitText()
        guard hasUnsavedChanges else {
            completion(true)
            return
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        guard window?.attachedSheet == nil else {
            NSSound.beep()
            completion(false)
            return
        }

        let hasSplits = editorHistory?.current.arrangement.hasSplits == true
        // Without a login the server takes nothing; the work is not lost if it goes into a file.
        let isExpired = state.isSessionExpired
        var question = ConfirmDialog.Question(
            title: "Änderungen an „\(paperlessDocument.displayTitle)“ sichern?",
            message: hasSplits
                ? "Das Dokument hat Trennstellen. Beim Teilen entsteht aus jedem Abschnitt ein eigenes Dokument."
                : "Gesichert wird als neue Version, das Original bleibt erhalten.",
            confirmTitle: hasSplits ? "Teilen …" : "Sichern", sideTitle: "Verwerfen", icon: .save
        )
        if isExpired {
            question.message = "Die Anmeldung ist abgelaufen, auf dem Server lässt sich gerade nichts sichern."
                + (hasSplits ? " In der Datei stehen alle Seiten zusammen, ohne die Trennstellen." : "")
            question.confirmTitle = "Als Datei sichern …"
        }
        switch ConfirmDialog.askAndWait(question, in: window) {
        case .confirm:
            if isExpired {
                saveAsFile(completion: completion)
            } else if hasSplits {
                completion(false)
                showSaveSheet()
            } else {
                saveAsNewVersion(completion: completion)
            }
        case .side:
            completion(true)
        case .cancel:
            completion(false)
        }
    }

    func clearAndClose() {
        if let sheet = activeSaveSheet?.window { window?.endSheet(sheet) }
        clearResources()
        close()
    }

    func printDocument() {
        guard let pdfDoc = pdfView.document, !pdfDoc.isLocked else {
            state.showToast("Kein entsperrtes PDF zum Drucken geladen.", isError: true)
            return
        }
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = true
        guard let op = pdfDoc.printOperation(for: printInfo, scalingMode: .pageScaleToFit, autoRotate: true) else {
            state.showToast("Druckvorgang konnte nicht erstellt werden.", isError: true)
            return
        }
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        if let win = window {
            op.runModal(for: win, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    // MARK: - Edit Menu (⌘Z, ⇧⌘Z)

    private var canUndo: Bool { isInEditMode && !isSaving && editorHistory?.canUndo == true }
    private var canRedo: Bool { isInEditMode && !isSaving && editorHistory?.canRedo == true }

    // MARK: - Headless CI Demo Helpers

    func captureSnapshot(to fileURL: URL) {
        guard let window = window else { return }
        (window as? PreviewWindow)?.ignoresScreenBounds = true
        window.layoutIfNeeded()
        rootView.layoutSubtreeIfNeeded()
        let target: NSView = rootView.superview ?? rootView
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
        target.cacheDisplay(in: target.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: fileURL, options: .atomic)
        }
    }

    func setDemoSearchQuery(_ query: String) {
        searchField.stringValue = query
        performSearch(query)
    }

    var currentSearchMatchCount: Int { searchMatches.count }
    var hasLoadedPDF: Bool { pdfView.document != nil }

    func enterEditModeForDemo() {
        guard !isInEditMode, isEditablePDF else { return }
        enterEditMode()
    }

    func setDemoEditorTool(_ tool: PDFEditorTool, color: PDFAnnotationColor) {
        selectTool(tool)
        selectColor(color)
    }

    func selectPagesForDemo(_ indices: [Int]) {
        pageCollectionView?.selectionIndexPaths = Set(indices.map { IndexPath(item: $0, section: 0) })
        updateEditorToolbarStates()
    }

    func performDemoPageAction(_ action: DemoPageAction) {
        switch action {
        case .selectAll: pdfView.selectAll(nil)
        case .rotateRight: rotateRightClicked()
        case .moveDown: movePageDownClicked()
        case .toggleSplit: toggleSplitClicked()
        case .delete: deletePagesClicked()
        }
    }

    enum DemoPageAction { case selectAll, rotateRight, moveDown, toggleSplit, delete }

    func addAnnotationForDemo(_ record: PDFAnnotationRecord) { addAnnotations([record]) }

    /// Page numbers of the opened file in the order of the editor, of the viewer and of the previews.
    var demoPageOrders: (model: [Int], viewer: [Int], previews: [Int]) {
        let model = editorHistory?.current.arrangement.pages.map { $0.id } ?? []
        let viewer = (0..<(pdfView.document?.pageCount ?? 0)).compactMap { index in
            pdfView.document?.page(at: index).flatMap { editorDocument?.pageID(of: $0) }
        }
        pageCollectionView?.layoutSubtreeIfNeeded()
        let previews = model.indices.compactMap { index in
            (pageCollectionView?.item(at: index) as? PDFEditorThumbnailItem)?.content?.page.id
        }
        return (model, viewer, previews)
    }

    /// Clicks only reach what is in view.
    func showPageForDemo(_ index: Int) {
        if let page = pdfView.document?.page(at: index) { pdfView.go(to: PDFDestination(page: page, at: Self.topLeft(of: page))) }
        pdfView.layoutSubtreeIfNeeded()
    }

    var demoSelectedPages: [Int] { selectedPageIndices }
    /// Annotations PDFKit shows on a page, new ones and those of the file.
    func demoShownAnnotationCount(onPage index: Int) -> Int { pdfView.document?.page(at: index)?.annotations.count ?? 0 }

    /// Sends real mouse events through the window, along points given on a page.
    func dragForDemo(along points: [NSPoint], onPage index: Int) {
        guard let window = window, let page = pdfView.document?.page(at: index), let first = points.first,
              let last = points.last else { return }
        pdfView.acceptsFirstClick = true // the app is not in front while the checks run
        func send(_ type: NSEvent.EventType, _ point: NSPoint) {
            let location = pdfView.convert(pdfView.convert(point, from: page), to: nil)
            guard let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { return }
            window.sendEvent(event)
        }
        send(.leftMouseDown, first)
        for point in points.dropFirst() { send(.leftMouseDragged, point) }
        send(.leftMouseUp, last)
    }

    /// Selects what lies at a point of a page and presses ⌫.
    func deleteAnnotationForDemo(at point: NSPoint, onPage index: Int) {
        selectTool(.select)
        dragForDemo(along: [point], onPage: index)
        guard pdfView.selectedAnnotationID != nil, let window = window, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}",
            isARepeat: false, keyCode: 51
        ) else { return }
        window.sendEvent(event)
    }

    /// Widerrufen and Wiederholen the way the menu calls them.
    func undoForDemo() { window?.tryToPerform(#selector(PreviewWindow.undo(_:)), with: nil) }
    func redoForDemo() { window?.tryToPerform(#selector(PreviewWindow.redo(_:)), with: nil) }

    func saveVersionForDemo(completion: @escaping (Bool) -> Void) {
        saveAsNewVersion(completion: completion)
    }

    func splitForDemo(deleteOriginal: Bool) {
        uploadNewDocuments(PDFEditorNewDocumentOptions(
            baseTitle: paperlessDocument.displayTitle, copyMetadata: true, deleteOriginal: deleteOriginal
        ))
    }

    /// Which view gets a click on a point of a page, for messages of the runtime checks.
    func demoClickTarget(at point: NSPoint, onPage index: Int) -> String {
        guard let page = pdfView.document?.page(at: index), let content = window?.contentView else { return "–" }
        let location = pdfView.convert(pdfView.convert(point, from: page), to: content)
        return "\(content.hitTest(location).map { String(describing: type(of: $0)) } ?? "nil") at \(location)"
    }

    var demoToolbarFits: Bool {
        window?.layoutIfNeeded()
        return [editorToolbarView, editorSidebarView.subviews.first { $0 !== editorSidebarRightLine } ?? editorSidebarView]
            .allSatisfy { view in
                !view.bounds.isEmpty && view.subviews.allSatisfy { view.bounds.contains($0.frame) }
            }
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        pdfView.commitText()
        guard isSaving || hasUnsavedChanges else { return true }
        resolveChanges { [weak self] isResolved in
            if isResolved { self?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        clearResources()
        onClosed(paperlessDocument.id)
    }

    // MARK: - Main UI Setup (Read Mode)

    private func setupUI() {
        guard let window = window else { return }
        rootView.onAppearanceChanged = { [weak self] in self?.applyColors() }
        window.contentView = rootView

        toolbarView.wantsLayer = true
        toolbarView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(toolbarView)

        toolbarBottomLine.wantsLayer = true
        toolbarBottomLine.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(toolbarBottomLine)

        // Left toolbar stack
        let leftStack = NSStackView()
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 8
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(leftStack)

        pagePill.setAccessibilityLabel("Seitennavigation")
        pagePill.translatesAutoresizingMaskIntoConstraints = false
        prevPageButton.toolTip = "Vorherige Seite"
        prevPageButton.setAccessibilityLabel("Vorherige Seite")
        prevPageButton.target = self
        prevPageButton.action = #selector(prevPage)
        pagePill.addItem(prevPageButton)

        nextPageButton.toolTip = "Nächste Seite"
        nextPageButton.setAccessibilityLabel("Nächste Seite")
        nextPageButton.target = self
        nextPageButton.action = #selector(nextPage)
        pagePill.addItem(nextPageButton)
        leftStack.addArrangedSubview(pagePill)

        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        pageLabel.textColor = RedesignTheme.textSecondary
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        leftStack.addArrangedSubview(pageLabel)

        zoomPill.setAccessibilityLabel("Zoom")
        zoomPill.translatesAutoresizingMaskIntoConstraints = false
        zoomOutButton.toolTip = "Verkleinern (⌘−)"
        zoomOutButton.setAccessibilityLabel("Verkleinern")
        zoomOutButton.target = self
        zoomOutButton.action = #selector(zoomOut)
        zoomPill.addItem(zoomOutButton)

        zoomInButton.toolTip = "Vergrößern (⌘+)"
        zoomInButton.setAccessibilityLabel("Vergrößern")
        zoomInButton.target = self
        zoomInButton.action = #selector(zoomIn)
        zoomPill.addItem(zoomInButton)

        zoomFitButton.toolTip = "An Fenster anpassen (⌘0)"
        zoomFitButton.setAccessibilityLabel("An Fenster anpassen")
        zoomFitButton.target = self
        zoomFitButton.action = #selector(zoomFit)
        zoomPill.addItem(zoomFitButton)
        leftStack.addArrangedSubview(zoomPill)

        zoomLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = RedesignTheme.textSecondary
        zoomLabel.setContentHuggingPriority(.required, for: .horizontal)
        leftStack.addArrangedSubview(zoomLabel)

        // Right toolbar stack: Search · Match Count · Match Nav · Print · Bearbeiten (X6)
        rightToolbarStack.orientation = .horizontal
        rightToolbarStack.alignment = .centerY
        rightToolbarStack.spacing = 8
        rightToolbarStack.detachesHiddenViews = true
        rightToolbarStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(rightToolbarStack)

        searchField.onTextChange = { [weak self] query in
            self?.performSearch(query)
        }
        searchField.onSubmit = { [weak self] _ in
            guard let self = self else { return }
            // Return does not wait for the end of the pause; before the matches are there, there is no next one.
            if self.openSearch == nil { self.selectNextMatch() } else if self.searchTimer != nil { self.startSearch() }
        }
        searchField.onClear = { [weak self] in
            self?.clearSearch()
        }
        searchField.onCancel = { [weak self] in
            self?.searchField.stringValue = ""
            self?.clearSearch()
        }
        searchField.translatesAutoresizingMaskIntoConstraints = false
        rightToolbarStack.addArrangedSubview(searchField)

        matchCountLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        matchCountLabel.textColor = RedesignTheme.textSecondary
        matchCountLabel.isHidden = true
        rightToolbarStack.addArrangedSubview(matchCountLabel)

        matchNavPill.setAccessibilityLabel("Suchtreffer durchblättern")
        matchNavPill.isHidden = true
        matchNavPill.translatesAutoresizingMaskIntoConstraints = false
        prevMatchButton.toolTip = "Vorheriger Treffer"
        prevMatchButton.setAccessibilityLabel("Vorheriger Treffer")
        prevMatchButton.target = self
        prevMatchButton.action = #selector(selectPreviousMatch)
        matchNavPill.addItem(prevMatchButton)

        nextMatchButton.toolTip = "Nächster Treffer"
        nextMatchButton.setAccessibilityLabel("Nächster Treffer")
        nextMatchButton.target = self
        nextMatchButton.action = #selector(selectNextMatch)
        matchNavPill.addItem(nextMatchButton)
        rightToolbarStack.addArrangedSubview(matchNavPill)

        printButton.toolTip = "Drucken (⌘P)"
        printButton.setAccessibilityLabel("Drucken")
        printButton.target = self
        printButton.action = #selector(printClicked)
        printButton.isEnabled = false
        printButton.translatesAutoresizingMaskIntoConstraints = false
        rightToolbarStack.addArrangedSubview(printButton)

        editToggleButton.toolTip = "Dokument wird geladen …"
        editToggleButton.setAccessibilityLabel("PDF bearbeiten")
        editToggleButton.target = self
        editToggleButton.action = #selector(editToggleClicked)
        editToggleButton.isEnabled = false
        editToggleButton.translatesAutoresizingMaskIntoConstraints = false
        rightToolbarStack.addArrangedSubview(editToggleButton)

        // Editor secondary toolbar shell (0 pt tall until Edit Mode opens)
        editorToolbarView.wantsLayer = true
        editorToolbarView.isHidden = true
        editorToolbarView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(editorToolbarView)

        editorToolbarBottomLine.wantsLayer = true
        editorToolbarBottomLine.translatesAutoresizingMaskIntoConstraints = false
        editorToolbarView.addSubview(editorToolbarBottomLine)

        // Body container holding optional left page sidebar + main viewer area
        bodyContainer.wantsLayer = true
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(bodyContainer)

        editorSidebarView.wantsLayer = true
        editorSidebarView.isHidden = true
        editorSidebarView.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(editorSidebarView)

        editorSidebarRightLine.wantsLayer = true
        editorSidebarRightLine.translatesAutoresizingMaskIntoConstraints = false
        editorSidebarView.addSubview(editorSidebarRightLine)

        viewerContainer.wantsLayer = true
        viewerContainer.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(viewerContainer)

        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.pageShadowsEnabled = true
        pdfView.pageBreakMargins = NSEdgeInsets(top: 20, left: 28, bottom: 20, right: 28)
        pdfView.autoScales = true
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        pdfView.onAddAnnotations = { [weak self] in self?.addAnnotations($0) }
        pdfView.onUpdateAnnotation = { [weak self] in self?.updateAnnotation($0) }
        pdfView.onDeleteAnnotation = { [weak self] in self?.deleteAnnotation(id: $0) }
        pdfView.onSelectionChanged = { [weak self] in self?.updateEditorToolbarStates() }
        pdfView.onSelectAllPages = { [weak self] in self?.selectAllPages() }
        pdfView.onTextInput = { [weak self] in self?.updateEditedState() }
        viewerContainer.addSubview(pdfView)

        fallbackTextView.isEditable = false
        fallbackTextView.font = NSFont.userFixedPitchFont(ofSize: 12.5)
        fallbackTextView.textColor = RedesignTheme.textPrimary
        fallbackTextView.backgroundColor = RedesignTheme.bgSurface
        fallbackTextView.textContainerInset = NSSize(width: 20, height: 20)
        // A text view made without a size would never grow with its text.
        fallbackTextView.isVerticallyResizable = true
        fallbackTextView.isHorizontallyResizable = false
        fallbackTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        fallbackTextView.textContainer?.widthTracksTextView = true
        fallbackTextView.autoresizingMask = [.width]
        fallbackScrollView.documentView = fallbackTextView
        fallbackScrollView.hasVerticalScroller = true
        fallbackScrollView.borderType = .noBorder
        fallbackScrollView.isHidden = true
        fallbackScrollView.translatesAutoresizingMaskIntoConstraints = false
        viewerContainer.addSubview(fallbackScrollView)

        statusLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        statusLabel.textColor = RedesignTheme.textSecondary
        statusLabel.alignment = .center
        statusLabel.preferredMaxLayoutWidth = 380
        statusLabel.stringValue = "Dokument wird geladen …"
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        viewerContainer.addSubview(statusLabel)

        retryButton.target = self
        retryButton.action = #selector(retryFailedLoading)
        retryButton.isHidden = true
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        viewerContainer.addSubview(retryButton)

        setupPasswordCard(in: viewerContainer)

        let preferredSearchW = searchField.widthAnchor.constraint(equalToConstant: 196)
        preferredSearchW.priority = NSLayoutConstraint.Priority(rawValue: 260)

        let edToolbarH = editorToolbarView.heightAnchor.constraint(equalToConstant: 0)
        editorToolbarHeightConstraint = edToolbarH

        let edSidebarW = editorSidebarView.widthAnchor.constraint(equalToConstant: 0)
        editorSidebarWidthConstraint = edSidebarW

        NSLayoutConstraint.activate([
            toolbarView.topAnchor.constraint(equalTo: rootView.topAnchor),
            toolbarView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            toolbarView.heightAnchor.constraint(equalToConstant: 48),

            toolbarBottomLine.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor),
            toolbarBottomLine.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor),
            toolbarBottomLine.bottomAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            toolbarBottomLine.heightAnchor.constraint(equalToConstant: 1),

            leftStack.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor, constant: 14),
            leftStack.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),

            rightToolbarStack.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 12),
            rightToolbarStack.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor, constant: -14),
            rightToolbarStack.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),

            preferredSearchW,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 110),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 230),

            printButton.widthAnchor.constraint(equalToConstant: 32),
            printButton.heightAnchor.constraint(equalToConstant: 32),
            editToggleButton.heightAnchor.constraint(equalToConstant: 32),

            editorToolbarView.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            editorToolbarView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            editorToolbarView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            edToolbarH,

            editorToolbarBottomLine.leadingAnchor.constraint(equalTo: editorToolbarView.leadingAnchor),
            editorToolbarBottomLine.trailingAnchor.constraint(equalTo: editorToolbarView.trailingAnchor),
            editorToolbarBottomLine.bottomAnchor.constraint(equalTo: editorToolbarView.bottomAnchor),
            editorToolbarBottomLine.heightAnchor.constraint(equalToConstant: 1),

            bodyContainer.topAnchor.constraint(equalTo: editorToolbarView.bottomAnchor),
            bodyContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            bodyContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            editorSidebarView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            editorSidebarView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            editorSidebarView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            edSidebarW,

            editorSidebarRightLine.topAnchor.constraint(equalTo: editorSidebarView.topAnchor),
            editorSidebarRightLine.trailingAnchor.constraint(equalTo: editorSidebarView.trailingAnchor),
            editorSidebarRightLine.bottomAnchor.constraint(equalTo: editorSidebarView.bottomAnchor),
            editorSidebarRightLine.widthAnchor.constraint(equalToConstant: 1),

            viewerContainer.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            viewerContainer.leadingAnchor.constraint(equalTo: editorSidebarView.trailingAnchor),
            viewerContainer.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            viewerContainer.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            pdfView.topAnchor.constraint(equalTo: viewerContainer.topAnchor),
            pdfView.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor),
            pdfView.bottomAnchor.constraint(equalTo: viewerContainer.bottomAnchor),

            fallbackScrollView.topAnchor.constraint(equalTo: viewerContainer.topAnchor, constant: 12),
            fallbackScrollView.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor, constant: 12),
            fallbackScrollView.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor, constant: -12),
            fallbackScrollView.bottomAnchor.constraint(equalTo: viewerContainer.bottomAnchor, constant: -12),

            statusLabel.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: viewerContainer.centerYAnchor),

            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
            retryButton.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor)
        ])

        applyColors()
        updatePageAndZoomStatus()
    }

    // MARK: - Lazy Editor UI Setup (Only created on first click of "Bearbeiten")

    private func buildEditorUIIfNeeded() {
        guard !isEditorUIBuilt else { return }
        isEditorUIBuilt = true

        // 1. Secondary Editor Toolbar (Annotation tools · Colors · Undo/Redo · Save actions)
        let leftGroup = NSStackView()
        leftGroup.orientation = .horizontal
        leftGroup.alignment = .centerY
        leftGroup.spacing = 8
        leftGroup.translatesAutoresizingMaskIntoConstraints = false
        editorToolbarView.addSubview(leftGroup)

        let toolsPill = SurfacePillGroupView(height: 30)
        toolsPill.setAccessibilityLabel("Anmerkungswerkzeuge")
        let toolDefs: [(PDFEditorTool, VectorIcons.Name, String)] = [
            (.select, .cursor, "Auswählen & Lesen"),
            (.freeText, .textTool, "Text-Anmerkung platzieren"),
            (.highlight, .highlighter, "Textmarker"),
            (.underline, .underline, "Unterstreichen"),
            (.ink, .pen, "Freihand zeichnen"),
            (.square, .rectangle, "Rechteck zeichnen")
        ]
        for (tool, icon, tip) in toolDefs {
            let btn = PillGroupItemButton(icon: icon, iconSize: 13.5)
            btn.toolTip = tip
            btn.setAccessibilityLabel(tool.germanTitle)
            btn.tag = PDFEditorTool.allCases.firstIndex(of: tool) ?? 0
            btn.target = self
            btn.action = #selector(toolButtonClicked(_:))
            toolsPill.addItem(btn)
            toolButtons[tool] = btn
        }
        leftGroup.addArrangedSubview(toolsPill)

        let delAnnBtn = PillIconButton(icon: .trash, title: nil, style: .surface, height: 30, iconSize: 13)
        delAnnBtn.toolTip = "Markierte Anmerkung löschen (⌫)"
        delAnnBtn.setAccessibilityLabel("Markierte Anmerkung löschen")
        delAnnBtn.target = self
        delAnnBtn.action = #selector(deleteSelectedAnnotationClicked)
        delAnnBtn.isEnabled = false
        delAnnBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            delAnnBtn.widthAnchor.constraint(equalToConstant: 30),
            delAnnBtn.heightAnchor.constraint(equalToConstant: 30)
        ])
        deleteAnnotationButton = delAnnBtn
        leftGroup.addArrangedSubview(delAnnBtn)

        let colorStack = NSStackView()
        colorStack.orientation = .horizontal
        colorStack.alignment = .centerY
        colorStack.spacing = 4
        for color in PDFAnnotationColor.allCases {
            let swatch = PDFEditorColorSwatchButton(color: color)
            swatch.target = self
            swatch.action = #selector(colorSwatchClicked(_:))
            colorStack.addArrangedSubview(swatch)
            colorSwatchButtons.append(swatch)
        }
        leftGroup.addArrangedSubview(colorStack)

        let sizeButton = ChoiceButton(style: .pill, placeholder: "–", allowsEmpty: false, accessibilityLabel: "Textgröße")
        sizeButton.onSelect = { [weak self] id in
            if let id = id { self?.selectTextSize(PDFTextNote.size(forChoice: id)) }
        }
        sizeButton.widthAnchor.constraint(equalToConstant: 80).isActive = true
        sizeButton.isHidden = true
        textSizeButton = sizeButton
        leftGroup.addArrangedSubview(sizeButton)

        let undoPill = SurfacePillGroupView(height: 30)
        undoPill.setAccessibilityLabel("Widerrufen und Wiederholen")
        let undoBtn = PillGroupItemButton(icon: .undo, iconSize: 13)
        undoBtn.toolTip = "Widerrufen (⌘Z)"
        undoBtn.setAccessibilityLabel("Widerrufen")
        undoBtn.target = self
        undoBtn.action = #selector(undoClicked)
        undoPill.addItem(undoBtn)
        undoButton = undoBtn

        let redoBtn = PillGroupItemButton(icon: .redo, iconSize: 13)
        redoBtn.toolTip = "Wiederholen (⇧⌘Z)"
        redoBtn.setAccessibilityLabel("Wiederholen")
        redoBtn.target = self
        redoBtn.action = #selector(redoClicked)
        undoPill.addItem(redoBtn)
        redoButton = redoBtn
        leftGroup.addArrangedSubview(undoPill)

        let rightGroup = NSStackView()
        rightGroup.orientation = .horizontal
        rightGroup.alignment = .centerY
        rightGroup.spacing = 8
        rightGroup.detachesHiddenViews = true
        rightGroup.translatesAutoresizingMaskIntoConstraints = false
        editorToolbarView.addSubview(rightGroup)

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isHidden = true
        saveSpinner = spinner
        rightGroup.addArrangedSubview(spinner)

        let status = NSTextField(labelWithString: "")
        status.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        status.textColor = RedesignTheme.textSecondary
        status.isHidden = true
        saveStatusLabel = status
        rightGroup.addArrangedSubview(status)

        versionLabelField.placeholderString = "Versionsname (optional)"
        versionLabelField.font = NSFont.systemFont(ofSize: 12)
        versionLabelField.bezelStyle = .roundedBezel
        versionLabelField.cell?.usesSingleLineMode = true
        versionLabelField.cell?.isScrollable = true
        versionLabelField.toolTip = "Bezeichnung der neuen Version, z. B. „Seite 3 entfernt“"
        versionLabelField.setAccessibilityLabel("Versionsname")
        versionLabelField.widthAnchor.constraint(equalToConstant: 120).isActive = true
        rightGroup.addArrangedSubview(versionLabelField)

        let saveNewBtn = PillTextButton(title: "Als neues Dokument…", style: .neutral, height: 30)
        saveNewBtn.toolTip = "Bearbeitetes PDF als eigenständiges neues Dokument (oder geteilt) speichern"
        saveNewBtn.setAccessibilityLabel("Als neues Dokument speichern")
        saveNewBtn.target = self
        saveNewBtn.action = #selector(showSaveSheet)
        saveAsNewButton = saveNewBtn
        rightGroup.addArrangedSubview(saveNewBtn)

        let saveVerBtn = PillTextButton(title: "Sichern", style: .primary, height: 30)
        saveVerBtn.toolTip = "Als neue Version dieses Dokuments speichern (⌘S)"
        saveVerBtn.setAccessibilityLabel("Als neue Version speichern")
        saveVerBtn.target = self
        saveVerBtn.action = #selector(saveDocumentAction)
        saveVersionButton = saveVerBtn
        rightGroup.addArrangedSubview(saveVerBtn)

        NSLayoutConstraint.activate([
            leftGroup.leadingAnchor.constraint(equalTo: editorToolbarView.leadingAnchor, constant: 14),
            leftGroup.centerYAnchor.constraint(equalTo: editorToolbarView.centerYAnchor),

            rightGroup.leadingAnchor.constraint(greaterThanOrEqualTo: leftGroup.trailingAnchor, constant: 12),
            rightGroup.trailingAnchor.constraint(equalTo: editorToolbarView.trailingAnchor, constant: -14),
            rightGroup.centerYAnchor.constraint(equalTo: editorToolbarView.centerYAnchor)
        ])

        // 2. Left Page Thumbnail Sidebar (Select All · Rotate · Reorder · Split · Delete + Drag-Drop List)
        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        editorSidebarView.addSubview(headerView)

        let headerLine = NSView()
        headerLine.wantsLayer = true
        headerLine.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(headerLine)
        sidebarHeaderLine = headerLine

        let infoLbl = NSTextField(labelWithString: "Seiten")
        infoLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        infoLbl.textColor = RedesignTheme.textSecondary
        infoLbl.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(infoLbl)
        sidebarInfoLabel = infoLbl

        let selectAllBtn = PillTextButton(title: "Alle", style: .neutral, height: 22)
        selectAllBtn.toolTip = "Alle Seiten auswählen (⌘A)"
        selectAllBtn.setAccessibilityLabel("Alle Seiten auswählen")
        selectAllBtn.target = self
        selectAllBtn.action = #selector(selectAllPages)
        selectAllBtn.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(selectAllBtn)
        sidebarSelectAllButton = selectAllBtn

        let pageActionsPill = SurfacePillGroupView(height: 28)
        pageActionsPill.setAccessibilityLabel("Seitenaktionen")
        pageActionsPill.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(pageActionsPill)

        func makePageAction(_ icon: VectorIcons.Name, tip: String, label: String, action: Selector) -> PillGroupItemButton {
            let btn = PillGroupItemButton(icon: icon, iconSize: 12, size: 26)
            btn.toolTip = tip
            btn.setAccessibilityLabel(label)
            btn.target = self
            btn.action = action
            pageActionsPill.addItem(btn)
            return btn
        }

        sidebarRotateLeftButton = makePageAction(.restore, tip: "90° links drehen", label: "90 Grad links drehen", action: #selector(rotateLeftClicked))
        sidebarRotateRightButton = makePageAction(.rotateRight, tip: "90° rechts drehen", label: "90 Grad rechts drehen", action: #selector(rotateRightClicked))
        sidebarMoveUpButton = makePageAction(.chevronUp, tip: "Nach oben verschieben (⌥↑)", label: "Seite nach oben", action: #selector(movePageUpClicked))
        sidebarMoveDownButton = makePageAction(.chevronDown, tip: "Nach unten verschieben (⌥↓)", label: "Seite nach unten", action: #selector(movePageDownClicked))
        sidebarSplitButton = makePageAction(.scissors, tip: "Nach jeder ausgewählten Seite teilen", label: "Nach Auswahl teilen", action: #selector(toggleSplitClicked))
        sidebarDeletePageButton = makePageAction(.trash, tip: "Ausgewählte Seiten löschen (⌫)", label: "Seiten löschen", action: #selector(deletePagesClicked))

        let flow = NSCollectionViewFlowLayout()
        flow.itemSize = PDFEditorThumbnailItem.itemSize
        flow.minimumLineSpacing = 4
        flow.minimumInteritemSpacing = 0
        flow.sectionInset = NSEdgeInsets(top: 8, left: 27, bottom: 12, right: 27)

        let collection = PDFEditorPageCollectionView()
        collection.onDelete = { [weak self] in self?.deletePagesClicked() }
        collection.onMove = { [weak self] isUp in
            if isUp { self?.movePageUpClicked() } else { self?.movePageDownClicked() }
        }
        collection.setAccessibilityLabel("Seiten")
        collection.collectionViewLayout = flow
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [.clear]
        collection.dataSource = self
        collection.delegate = self
        collection.register(PDFEditorThumbnailItem.self, forItemWithIdentifier: Self.pageItemID)
        collection.registerForDraggedTypes([Self.dragPagePasteboardType])
        collection.setDraggingSourceOperationMask(.move, forLocal: true)
        pageCollectionView = collection

        let thumbScroll = OverlayScrollView()
        thumbScroll.documentView = collection
        thumbScroll.drawsBackground = false
        thumbScroll.hasVerticalScroller = true
        thumbScroll.autohidesScrollers = true
        thumbScroll.borderType = .noBorder
        thumbScroll.translatesAutoresizingMaskIntoConstraints = false
        editorSidebarView.addSubview(thumbScroll)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: editorSidebarView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: editorSidebarView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: editorSidebarView.trailingAnchor, constant: -1),
            headerView.heightAnchor.constraint(equalToConstant: 66),

            infoLbl.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 8),
            infoLbl.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),

            selectAllBtn.centerYAnchor.constraint(equalTo: infoLbl.centerYAnchor),
            selectAllBtn.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            selectAllBtn.heightAnchor.constraint(equalToConstant: 22),

            pageActionsPill.topAnchor.constraint(equalTo: infoLbl.bottomAnchor, constant: 8),
            pageActionsPill.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),

            headerLine.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            headerLine.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerLine.heightAnchor.constraint(equalToConstant: 1),

            thumbScroll.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            thumbScroll.leadingAnchor.constraint(equalTo: editorSidebarView.leadingAnchor),
            thumbScroll.trailingAnchor.constraint(equalTo: editorSidebarView.trailingAnchor, constant: -1),
            thumbScroll.bottomAnchor.constraint(equalTo: editorSidebarView.bottomAnchor)
        ])

        pdfView.activeColor = .blue
        pdfView.activeTextSize = state.preferences.pdfTextSize
        selectTool(.select)
        applyColors()
    }

    private func setupPasswordCard(in container: NSView) {
        passwordCard.wantsLayer = true
        passwordCard.layer?.cornerRadius = RedesignTheme.radiusLG
        passwordCard.layer?.borderWidth = 1
        passwordCard.isHidden = true
        passwordCard.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(passwordCard)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        passwordCard.addSubview(stack)

        let lockIcon = NSImageView()
        lockIcon.image = VectorIcons.icon(.lock, size: 28, template: true)
        lockIcon.contentTintColor = RedesignTheme.accentText
        stack.addArrangedSubview(lockIcon)

        let title = NSTextField(labelWithString: "Passwortgeschütztes PDF")
        title.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        title.textColor = RedesignTheme.textPrimary
        stack.addArrangedSubview(title)

        let subtitle = NSTextField(wrappingLabelWithString: "Dieses Dokument ist verschlüsselt. Bitte Passwort eingeben.")
        subtitle.font = NSFont.systemFont(ofSize: 12.5)
        subtitle.textColor = RedesignTheme.textSecondary
        subtitle.alignment = .center
        subtitle.preferredMaxLayoutWidth = 260
        stack.addArrangedSubview(subtitle)

        passwordField.placeholderString = "Passwort eingeben"
        passwordField.font = NSFont.systemFont(ofSize: 13)
        passwordField.delegate = self
        passwordField.target = self
        passwordField.action = #selector(unlockClicked)
        passwordField.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(passwordField)

        passwordErrorLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        passwordErrorLabel.textColor = RedesignTheme.danger
        passwordErrorLabel.alignment = .center
        passwordErrorLabel.isHidden = true
        passwordErrorLabel.preferredMaxLayoutWidth = 260
        stack.addArrangedSubview(passwordErrorLabel)

        passwordUnlockButton.target = self
        passwordUnlockButton.action = #selector(unlockClicked)
        stack.addArrangedSubview(passwordUnlockButton)

        NSLayoutConstraint.activate([
            passwordCard.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            passwordCard.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            passwordCard.widthAnchor.constraint(equalToConstant: 320),

            stack.topAnchor.constraint(equalTo: passwordCard.topAnchor),
            stack.leadingAnchor.constraint(equalTo: passwordCard.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: passwordCard.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: passwordCard.bottomAnchor),

            passwordField.widthAnchor.constraint(equalToConstant: 256)
        ])
    }

    private func applyColors() {
        let appearance = rootView.effectiveAppearance
        let surface = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        let subtle = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        let sidebarBg = RedesignTheme.resolveCGColor(RedesignTheme.bgSidebarSolid, for: appearance)

        toolbarView.layer?.backgroundColor = surface
        toolbarBottomLine.layer?.backgroundColor = subtle
        editorToolbarView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgCanvas, for: appearance)
        editorToolbarBottomLine.layer?.backgroundColor = subtle
        editorSidebarView.layer?.backgroundColor = sidebarBg
        editorSidebarRightLine.layer?.backgroundColor = subtle
        sidebarHeaderLine?.layer?.backgroundColor = subtle
        bodyContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgViewerCanvas, for: appearance)
        viewerContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgViewerCanvas, for: appearance)
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        passwordCard.layer?.backgroundColor = surface
        passwordCard.layer?.borderColor = subtle
    }

    private func observePDFNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pdfPageOrScaleChanged),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pdfPageOrScaleChanged),
            name: .PDFViewScaleChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(visiblePagesChanged), name: .PDFViewVisiblePagesChanged, object: pdfView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(documentFileDidChange(_:)), name: .paperlessDocumentFileDidChange, object: state
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(toastDidChange), name: .paperlessToastDidChange, object: state
        )
    }

    /// The main window shows every message, but may be behind this one.
    @objc private func toastDidChange() {
        let isInUse = window?.isKeyWindow == true || window?.attachedSheet != nil
        guard !isCleared, isInUse, let message = state.toastMessage, !message.isEmpty else {
            toastPresenter?.setVisible(false)
            return
        }
        if toastPresenter == nil {
            toastBanner.isHidden = true
            toastBanner.onDismiss = { [weak self] in self?.state.dismissToast() }
            toastBanner.translatesAutoresizingMaskIntoConstraints = false
            viewerContainer.addSubview(toastBanner)
            NSLayoutConstraint.activate([
                toastBanner.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor),
                toastBanner.leadingAnchor.constraint(greaterThanOrEqualTo: viewerContainer.leadingAnchor, constant: 16),
                toastBanner.topAnchor.constraint(equalTo: viewerContainer.topAnchor, constant: 10)
            ])
            toastPresenter = FadingPresenter(toastBanner, travel: -8)
        }
        toastBanner.show(message: message, isError: state.toastIsError)
        toastPresenter?.setVisible(true)
    }

    // MARK: - Edit Mode Lifecycle

    @objc private func editToggleClicked() {
        if isInEditMode {
            resolveChanges { [weak self] isResolved in
                if isResolved { self?.leaveEditMode() }
            }
        } else {
            enterEditMode()
        }
    }

    private func enterEditMode() {
        guard isEditablePDF, let source = originalPDFDocument, !source.isLocked, openedSource != nil else { return }
        buildEditorUIIfNeeded()

        isInEditMode = true
        editToggleButton.style = .accentSoft
        editToggleButton.setTitle("Fertig")
        editToggleButton.toolTip = "Bearbeiten beenden"
        editToggleButton.setAccessibilityLabel("Bearbeiten beenden")
        editorToolbarView.isHidden = false
        editorToolbarHeightConstraint?.constant = Self.editorToolbarHeight
        editorSidebarView.isHidden = false
        editorSidebarWidthConstraint?.constant = Self.editorSidebarWidth
        makeRoomForEditor()
        selectTool(.select)
        startEditing(atPage: currentPageIndex)
        window?.makeFirstResponder(pdfView)
    }

    /// Page previews and both rows of tools need more width than reading.
    private func makeRoomForEditor() {
        guard let window = window else { return }
        window.minSize = NSSize(width: 940, height: 520)
        guard window.frame.width < 1040 else { return }
        var frame = window.frame
        frame.origin.x -= (1040 - frame.width) / 2
        frame.size.width = 1040
        if let visible = window.screen?.visibleFrame {
            frame.size.width = max(940, min(frame.width, visible.width))
            frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        }
        window.setFrame(frame, display: true, animate: !Motion.isReduced && window.isVisible)
    }

    /// Begins with the opened or just saved file, without any changes.
    private func startEditing(atPage index: Int) {
        guard let source = originalPDFDocument, let openedSource = openedSource else { return }
        // It must not read the pages while they are copied; it goes on in the copy.
        cancelSearch()
        cancelPreviews()
        previewCache.removeAllObjects()
        interruptedUpload = nil
        pdfView.selectAnnotation(nil)

        let rotations = (0..<source.pageCount).map { source.page(at: $0)?.rotation ?? 0 }
        editorHistory = PDFEditorHistory(initial: PDFEditorSnapshot(arrangement: PageArrangement(rotations: rotations)))
        let editorDocument = PDFEditorDocument(source: source)
        self.editorDocument = editorDocument
        pageWorker = PDFPageWorker(source: openedSource, pageCount: source.pageCount)
        pdfView.editorDocument = editorDocument
        let first = max(0, min(index, source.pageCount - 1))
        updateViewer(showing: first)

        pageCollectionView?.reloadData()
        pageCollectionView?.layoutSubtreeIfNeeded()
        selectPages([first])
        updateEditedState()
    }

    private func leaveEditMode() {
        let index = currentPageIndex
        isInEditMode = false
        pdfView.editorDocument = nil
        cancelPreviews()
        previewCache.removeAllObjects()
        pageWorker = nil
        editorHistory = nil
        editorDocument = nil
        interruptedUpload = nil
        window?.isDocumentEdited = false
        window?.minSize = NSSize(width: 620, height: 480)

        editorToolbarView.isHidden = true
        editorToolbarHeightConstraint?.constant = 0
        editorSidebarView.isHidden = true
        editorSidebarWidthConstraint?.constant = 0
        editToggleButton.style = .surface
        editToggleButton.setTitle("Bearbeiten")
        editToggleButton.toolTip = "PDF bearbeiten (Seiten und Anmerkungen)"
        editToggleButton.setAccessibilityLabel("PDF bearbeiten")

        setViewerDocument(originalPDFDocument) { document in
            document.page(at: max(0, min(index, document.pageCount - 1))).map { PDFDestination(page: $0, at: Self.topLeft(of: $0)) }
        }
        updatePageAndZoomStatus()
        if hasNewerFile { showNewerFile() }
    }

    // MARK: - Showing Changes

    private func commitEdit(_ next: PDFEditorSnapshot, selecting selection: [Int]? = nil) {
        guard !isSaving, var history = editorHistory, history.current != next else { return }
        let old = history.current
        history.commit(next)
        editorHistory = history
        showChange(from: old, selecting: selection)
    }

    private func performUndo() {
        pdfView.commitText()
        guard canUndo, let old = editorHistory?.current else { return }
        editorHistory?.undo()
        showChange(from: old)
    }

    private func performRedo() {
        pdfView.commitText()
        guard canRedo, let old = editorHistory?.current else { return }
        editorHistory?.redo()
        showChange(from: old)
    }

    private func showChange(from old: PDFEditorSnapshot, selecting selection: [Int]? = nil) {
        guard let new = editorHistory?.current else { return }
        updateViewer(showing: selection?.first)
        if let id = pdfView.selectedAnnotationID, editorDocument?.annotation(withID: id) == nil {
            pdfView.selectAnnotation(nil)
        }
        updatePreviews(from: old, to: new, selecting: selection)
        updateEditedState()
    }

    private func updateEditedState() {
        let isEdited = hasUnsavedChanges
        if window?.isDocumentEdited != isEdited { window?.isDocumentEdited = isEdited }
        updateEditorToolbarStates()
    }

    private var currentPageIndex: Int {
        guard let document = pdfView.document, let page = pdfView.currentPage else { return 0 }
        let index = document.index(for: page)
        return index == NSNotFound ? 0 : index
    }

    /// - Parameter index: Page to scroll to; without one the part in view stays where it is.
    private func updateViewer(showing index: Int?) {
        guard let editorDocument = editorDocument, let snapshot = editorHistory?.current else { return }
        let position = pdfView.currentDestination
        let positionID = position?.page.flatMap { editorDocument.pageID(of: $0) }
        let interrupted = openSearch
        cancelSearch()

        if editorDocument.show(snapshot) {
            setViewerDocument(editorDocument.document) { document in
                if let index = index, let page = document.page(at: index), editorDocument.pageID(of: page) != positionID {
                    return PDFDestination(page: page, at: Self.topLeft(of: page))
                }
                guard let point = position?.point, let page = positionID.flatMap({ editorDocument.page(withID: $0) }) else { return nil }
                return PDFDestination(page: page, at: point)
            }
        } else {
            pdfView.layoutDocumentView()
            pdfView.documentView?.needsDisplay = true
            if let search = interrupted { performSearch(search.query, jumps: search.jumps) }
        }
        pdfView.updateSelectionFrame()
        updatePageAndZoomStatus()
    }

    private static func topLeft(of page: PDFPage) -> NSPoint {
        let bounds = page.bounds(for: .cropBox)
        return NSPoint(x: bounds.minX, y: bounds.maxY)
    }

    /// Replaces the shown document, but keeps the zoom and brings the search up to date.
    private func setViewerDocument(_ document: PDFDocument?, destination: (PDFDocument) -> PDFDestination?) {
        guard let document = document, pdfView.document !== document else { return }
        let scale = pdfView.scaleFactor, isFitted = pdfView.autoScales
        // Matches of the former document lead nowhere; the search below brings the new ones.
        cancelSearch()
        setMatches([])
        pdfView.document = document
        if isFitted { pdfView.autoScales = true } else { pdfView.scaleFactor = scale }
        if let destination = destination(document) { pdfView.go(to: destination) }
        if !searchField.stringValue.isEmpty { performSearch(searchField.stringValue, jumps: false) }
    }

    // MARK: - Annotations

    private func addAnnotations(_ records: [PDFAnnotationRecord]) {
        guard var snapshot = editorHistory?.current else { return }
        records.forEach { snapshot.addAnnotation($0) }
        commitEdit(snapshot)
    }

    /// The changed annotation stays selected, so that size and color can be tried one after the other.
    private func updateAnnotation(_ record: PDFAnnotationRecord) {
        guard var snapshot = editorHistory?.current else { return }
        var changed = record
        if !snapshot.updateAnnotation(record) {
            // A note of the file: the changed one takes its place.
            guard let original = editorDocument?.original(withID: record.id) else { return }
            changed = PDFAnnotationRecord(pageID: record.pageID, bounds: record.bounds, color: record.color, kind: record.kind)
            snapshot.removeOriginal(original)
            snapshot.addAnnotation(changed)
        }
        commitEdit(snapshot)
        if editorDocument?.annotation(withID: changed.id) != nil { pdfView.selectAnnotation(changed.id) }
    }

    private func deleteAnnotation(id: UUID) {
        guard var snapshot = editorHistory?.current else { return }
        if !snapshot.removeAnnotation(id: id) {
            guard let original = editorDocument?.original(withID: id) else { return }
            snapshot.removeOriginal(original)
        }
        commitEdit(snapshot)
    }

    private func selectTool(_ tool: PDFEditorTool) {
        // The other color of the marker must not reach a text that is still being typed.
        pdfView.commitText()
        if tool == .highlight, pdfView.activeColor == .black { pdfView.activeColor = .yellow }
        if tool == .highlight || tool == .underline { _ = pdfView.markCurrentSelection(with: tool) }
        pdfView.activeTool = tool
        for (candidate, button) in toolButtons {
            button.isActiveState = candidate == tool
            button.setAccessibilityValue(candidate == tool ? "ausgewählt" : "")
        }
        updateStyleControls()
    }

    private func selectColor(_ color: PDFAnnotationColor) {
        pdfView.pickColor(color)
        updateStyleControls()
    }

    private func selectTextSize(_ size: Double) {
        state.preferences.pdfTextSize = size
        pdfView.pickTextSize(size)
        updateStyleControls()
    }

    /// Color and size of the text being written, of the selected annotation, or of what comes next.
    private var shownStyle: (color: PDFAnnotationColor, size: Double?) {
        if let open = pdfView.openTextStyle { return (open.color, open.size) }
        if let selected = pdfView.selectedRecord { return (selected.color, selected.fontSize) }
        return (pdfView.activeColor, pdfView.activeTool == .freeText ? pdfView.activeTextSize : nil)
    }

    private func updateStyleControls() {
        let style = shownStyle
        for swatch in colorSwatchButtons { swatch.isSelectedSwatch = swatch.annotationColor == style.color }
        textSizeButton?.setIsHidden(style.size == nil)
        textSizeButton?.isEnabled = !isSaving
        if let size = style.size {
            textSizeButton?.show(PDFTextNote.choices(including: size), selectedID: PDFTextNote.choice(for: size))
        }
    }

    @objc private func toolButtonClicked(_ sender: NSButton) {
        guard PDFEditorTool.allCases.indices.contains(sender.tag) else { return }
        selectTool(PDFEditorTool.allCases[sender.tag])
    }

    @objc private func colorSwatchClicked(_ sender: PDFEditorColorSwatchButton) {
        selectColor(sender.annotationColor)
    }

    @objc private func deleteSelectedAnnotationClicked() {
        guard let id = pdfView.selectedAnnotationID else { return }
        deleteAnnotation(id: id)
    }

    @objc private func undoClicked() { performUndo() }
    @objc private func redoClicked() { performRedo() }

    // MARK: - Page Actions

    private var selectedPageIndices: [Int] {
        let count = editorHistory?.current.arrangement.pages.count ?? 0
        return (pageCollectionView?.selectionIndexPaths ?? []).map { $0.item }.filter { $0 < count }.sorted()
    }

    private func selectPages(_ indices: [Int]) {
        guard let collection = pageCollectionView else { return }
        let count = editorHistory?.current.arrangement.pages.count ?? 0
        let paths = Set(indices.filter { $0 >= 0 && $0 < count }.map { IndexPath(item: $0, section: 0) })
        if collection.selectionIndexPaths != paths { collection.selectionIndexPaths = paths }
        if let first = paths.min(), let frame = collection.layoutAttributesForItem(at: first)?.frame {
            collection.scrollToVisible(frame)
        }
        updateEditorToolbarStates()
    }

    @objc private func selectAllPages() {
        guard let pages = editorHistory?.current.arrangement else { return }
        pageCollectionView?.selectionIndexPaths = Set(pages.allIndices.map { IndexPath(item: $0, section: 0) })
        updateEditorToolbarStates()
    }

    /// Lets `change` work on the selected pages; it returns which ones to select then.
    private func changePages(_ change: (inout PDFEditorSnapshot, [Int]) -> [Int]) {
        pdfView.commitText()
        let selected = selectedPageIndices
        guard !isSaving, !selected.isEmpty, var snapshot = editorHistory?.current else { return }
        let selection = change(&snapshot, selected)
        commitEdit(snapshot, selecting: selection)
    }

    @objc private func rotateLeftClicked() { rotateSelectedPages(by: -90) }
    @objc private func rotateRightClicked() { rotateSelectedPages(by: 90) }

    private func rotateSelectedPages(by degrees: Int) {
        changePages { snapshot, selected in
            snapshot.arrangement.rotate(selected, by: degrees)
            return selected
        }
    }

    @objc private func movePageUpClicked() {
        changePages { snapshot, selected in snapshot.arrangement.moveLeft(selected) }
    }

    @objc private func movePageDownClicked() {
        changePages { snapshot, selected in snapshot.arrangement.moveRight(selected) }
    }

    @objc private func toggleSplitClicked() {
        changePages { snapshot, selected in
            snapshot.arrangement.toggleSplits(after: selected)
            return selected
        }
    }

    @objc private func deletePagesClicked() {
        changePages { snapshot, selected in
            guard let next = snapshot.arrangement.delete(selected) else {
                NSSound.beep() // one page stays
                return selected
            }
            snapshot.pruneOrphanedAnnotations()
            return [next]
        }
    }

    private func updateEditorToolbarStates() {
        guard isEditorUIBuilt, let arrangement = editorHistory?.current.arrangement else { return }
        let count = arrangement.pages.count, partCount = arrangement.splitPartCount
        let selected = selectedPageIndices
        let canChange = !isSaving && !selected.isEmpty
        let hasSplits = partCount > 1

        let pages = count == 1 ? "1 Seite" : "\(count) Seiten"
        sidebarInfoLabel?.setText(hasSplits ? "\(pages) · \(partCount) Teile" : pages)
        sidebarSelectAllButton?.isEnabled = !isSaving && selected.count < count
        sidebarRotateLeftButton?.isEnabled = canChange
        sidebarRotateRightButton?.isEnabled = canChange
        sidebarMoveUpButton?.isEnabled = canChange && selected.first != 0
        sidebarMoveDownButton?.isEnabled = canChange && selected.last != count - 1
        sidebarSplitButton?.isEnabled = canChange && selected.contains { $0 < count - 1 }
        sidebarSplitButton?.isActiveState = arrangement.splitsAfterAll(selected)
        sidebarDeletePageButton?.isEnabled = canChange && selected.count < count

        pdfView.acceptsEdits = !isSaving
        for button in toolButtons.values { button.isEnabled = !isSaving }
        for swatch in colorSwatchButtons { swatch.isEnabled = !isSaving }
        updateStyleControls()
        deleteAnnotationButton?.isEnabled = !isSaving && pdfView.selectedAnnotationID != nil
        undoButton?.isEnabled = canUndo
        redoButton?.isEnabled = canRedo

        saveAsNewButton?.setTitle(hasSplits ? "In \(partCount) Dokumente teilen…" : "Als neues Dokument…")
        saveAsNewButton?.isEnabled = !isSaving
        // With splits this is the only way to save, so it takes over as the main button.
        saveAsNewButton?.style = hasSplits ? .primary : .neutral
        let canSaveVersion = !hasSplits && !isSaving && hasUnsavedChanges
        saveVersionButton?.isEnabled = canSaveVersion
        saveVersionButton?.style = canSaveVersion ? .primary : .neutral
        saveVersionButton?.toolTip = hasSplits
            ? "Mit Trennstellen entstehen neue Dokumente statt einer neuen Version"
            : "Als neue Version sichern, das Original bleibt erhalten (⌘S)"
        versionLabelField.isEnabled = !hasSplits && !isSaving
    }

    // MARK: - Saving

    private func saveAsNewVersion(replacingNewer: Bool = false, completion: ((Bool) -> Void)? = nil) {
        pdfView.commitText()
        guard !isSaving, let worker = pageWorker, let snapshot = editorHistory?.current,
              !snapshot.arrangement.hasSplits else {
            completion?(false)
            return
        }
        if hasNewerFile, !replacingNewer {
            let question = ConfirmDialog.Question(
                title: "Die Datei hat sich inzwischen geändert",
                message: "Von diesem Dokument gibt es eine neuere Version. Deine Änderungen beruhen noch auf der vorigen. "
                    + "Wenn du sicherst, wird deine Version die aktuelle. Die andere bleibt in der Versionsliste.",
                confirmTitle: "Trotzdem sichern", icon: .warning
            )
            ConfirmDialog.ask(question, in: window) { [weak self] answer in
                guard let self = self, !self.isCleared, answer == .confirm else {
                    completion?(false)
                    return
                }
                self.saveAsNewVersion(replacingNewer: true, completion: completion)
            }
            return
        }
        setSaving(true, message: "Version wird gesichert …")
        let label = versionLabelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        worker.makeData(for: snapshot) { [weak self] files in
            guard let self = self, !self.isCleared else {
                completion?(false)
                return
            }
            guard let data = files?.first else {
                self.finishSaving(error: "Das PDF konnte nicht erzeugt werden.")
                completion?(false)
                return
            }
            self.state.uploadDocumentVersion(
                documentId: self.paperlessDocument.id,
                data: data,
                fileName: FilenameBuilder.suggestedFilename(for: self.paperlessDocument),
                mimeType: "application/pdf",
                versionLabel: label.isEmpty ? "Bearbeitet" : label,
                pageCount: snapshot.arrangement.pages.count,
                origin: self.origin
            ) { [weak self] result in
                guard let self = self, !self.isCleared else {
                    completion?(false)
                    return
                }
                if case .failure(let error) = result {
                    self.finishSaving(error: error.userMessage)
                    completion?(false)
                    return
                }
                self.adoptSavedFile(data) {
                    if !self.isCleared {
                        self.versionLabelField.stringValue = ""
                        self.finishSaving(message: "Als neue Version gesichert")
                    }
                    completion?(true)
                }
            }
        }
    }

    /// Goes on with the saved file as the opened one. Nothing can be edited until then.
    private func adoptSavedFile(_ data: Data, completion: @escaping () -> Void) {
        Self.loaderQueue.async { [weak self] in
            let saved = PDFDocument(data: data)
            DispatchQueue.main.async {
                guard let self = self, !self.isCleared else {
                    completion()
                    return
                }
                self.hasNewerFile = false
                if let saved = saved, saved.pageCount > 0 {
                    self.originalPDFDocument = saved
                    self.openedSource = .data(data)
                    self.startEditing(atPage: self.currentPageIndex)
                } else {
                    self.editorHistory?.markSaved()
                    self.updateEditedState()
                }
                completion()
            }
        }
    }

    /// The way out while the server does not take the changes. The document itself stays as it is there.
    private func saveAsFile(completion: @escaping (Bool) -> Void) {
        guard !isSaving, let window = window, let worker = pageWorker, var snapshot = editorHistory?.current else {
            completion(false)
            return
        }
        snapshot.arrangement.clearSplits()
        let name = FilenameBuilder.suggestedFilename(for: paperlessDocument) as NSString
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name.deletingPathExtension) (bearbeitet).pdf"
        panel.allowedFileTypes = ["pdf"]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self = self, !self.isCleared, response == .OK, let target = panel.url else {
                completion(false)
                return
            }
            self.setSaving(true, message: "PDF wird erzeugt …")
            worker.makeData(for: snapshot) { files in
                // A network drive may take its time.
                DispatchQueue.global(qos: .userInitiated).async {
                    let written = Result { () throws -> Void in
                        guard let data = files?.first else { throw CocoaError(.fileWriteUnknown) }
                        try data.write(to: target, options: .atomic)
                    }
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, !self.isCleared else {
                            completion((try? written.get()) != nil)
                            return
                        }
                        switch written {
                        case .success:
                            self.finishSaving(message: "Als Datei gesichert")
                            completion(true)
                        case .failure(let error):
                            self.finishSaving(error: error.localizedDescription)
                            completion(false)
                        }
                    }
                }
            }
        }
    }

    @objc private func showSaveSheet() {
        pdfView.commitText()
        guard !isSaving, let window = window, window.attachedSheet == nil,
              let partCount = editorHistory?.current.arrangement.splitPartCount else { return }
        let title = paperlessDocument.displayTitle
        let sheet = PDFEditorSaveSheetController(
            defaultTitle: partCount > 1 ? title : "\(title) (bearbeitet)",
            splitPartCount: partCount,
            previous: interruptedUpload?.snapshot == editorHistory?.current ? interruptedUpload?.options : nil,
            onConfirm: { [weak self] options in self?.uploadNewDocuments(options) },
            onCancel: {}
        )
        guard let sheetWindow = sheet.window else { return }
        activeSaveSheet = sheet
        window.beginSheet(sheetWindow) { [weak self] _ in self?.activeSaveSheet = nil }
    }

    private func uploadNewDocuments(_ options: PDFEditorNewDocumentOptions) {
        guard !isSaving, let worker = pageWorker, let snapshot = editorHistory?.current else { return }
        var finished: [String] = []
        if let interrupted = interruptedUpload, interrupted.snapshot == snapshot, interrupted.options == options {
            finished = interrupted.taskIds
        }
        interruptedUpload = nil
        setSaving(true, message: "PDF wird erzeugt …")
        worker.makeData(for: snapshot) { [weak self] files in
            guard let self = self, !self.isCleared else { return }
            guard let files = files else {
                self.finishSaving(error: "Das PDF konnte nicht erzeugt werden.")
                return
            }
            self.uploadPart(finished.count, of: files, snapshot: snapshot, options: options, taskIds: finished)
        }
    }

    /// One part after the other, so that the documents keep their order and a failure is clear.
    private func uploadPart(
        _ index: Int, of files: [Data], snapshot: PDFEditorSnapshot, options: PDFEditorNewDocumentOptions, taskIds: [String]
    ) {
        guard index < files.count else {
            finishNewDocuments(options: options, taskIds: taskIds)
            return
        }
        let isSplit = files.count > 1
        setSaving(true, message: isSplit ? "Teil \(index + 1) von \(files.count) wird hochgeladen …" : "Wird hochgeladen …")

        let title = isSplit ? "\(options.baseTitle) – Teil \(index + 1)" : options.baseTitle
        let name = FilenameBuilder.sanitize(title)
        let document = paperlessDocument
        let fields = options.copyMetadata
            ? PostDocumentFields(
                title: title,
                created: document.effectiveCreatedDateString.map { String($0.prefix(10)) },
                correspondent: document.correspondent,
                documentType: document.documentType,
                storagePath: document.storagePath,
                tags: document.tags
            )
            : PostDocumentFields(title: title)

        state.uploadFileData(
            data: files[index],
            fileName: name.lowercased().hasSuffix(".pdf") ? name : "\(name).pdf",
            mimeType: "application/pdf",
            fields: fields,
            pageCount: snapshot.arrangement.splitParts()[index].count
        ) { [weak self] result in
            guard let self = self, !self.isCleared else { return }
            switch result {
            case .success(let taskId):
                self.uploadPart(index + 1, of: files, snapshot: snapshot, options: options, taskIds: taskIds + [taskId])
            case .failure(let error):
                if index > 0 { self.interruptedUpload = (snapshot, options, taskIds) }
                let done = index > 0
                    ? "\n\n\(index) von \(files.count) Teilen sind schon hochgeladen. Ein neuer Versuch macht mit Teil \(index + 1) weiter."
                    : ""
                self.finishSaving(error: "\(error.userMessage)\(done)\n\nDas Original ist unverändert.")
            }
        }
    }

    private func finishNewDocuments(options: PDFEditorNewDocumentOptions, taskIds: [String]) {
        let count = taskIds.count
        let done = count > 1 ? "Dokument in \(count) neue Dokumente geteilt" : "Als neues Dokument gesichert"
        guard options.deleteOriginal else {
            // This window shows the original, and that one has not changed.
            startEditing(atPage: currentPageIndex)
            finishSaving(message: done)
            state.showToast("\(done).")
            return
        }
        // The server may take minutes, so this goes on without the window. Until then the original stays.
        let state = self.state
        state.showToast("\(done). Das Original kommt nach der Verarbeitung in den Papierkorb.")
        state.deleteOriginal(id: paperlessDocument.id, after: taskIds) { [weak state] result in
            switch result {
            case .success:
                state?.showToast("\(done), Original in den Papierkorb verschoben.")
            case .failure(.cancelled):
                break
            case .failure(let error):
                state?.showToast("Original wurde nicht gelöscht: \(error.userMessage)", isError: true)
            }
        }
        startEditing(atPage: 0)
        finishSaving()
        if !isCleared { close() }
    }

    private func setSaving(_ saving: Bool, message: String = "") {
        isSaving = saving
        editToggleButton.isEnabled = !saving && isEditablePDF
        saveSpinner?.isHidden = !saving
        if saving { saveSpinner?.startAnimation(nil) } else { saveSpinner?.stopAnimation(nil) }
        saveStatusLabel?.setText(message)
        saveStatusLabel?.setIsHidden(message.isEmpty)
        versionLabelField.setIsHidden(!message.isEmpty)
        updateEditorToolbarStates()
    }

    private func finishSaving(message: String = "", error: String? = nil) {
        setSaving(false, message: message)
        if !message.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self = self, !self.isSaving, self.saveStatusLabel?.stringValue == message else { return }
                self.setSaving(false)
            }
        }
        if let error = error, let window = window {
            ConfirmDialog.tell("Sichern fehlgeschlagen", message: error, icon: .warning, in: window)
        }
        let waiting = afterSaving
        afterSaving = []
        waiting.forEach { $0() }
    }

    // MARK: - Page Previews

    /// Moves, removes or fills only the previews that differ.
    private func updatePreviews(from old: PDFEditorSnapshot, to new: PDFEditorSnapshot, selecting selection: [Int]?) {
        guard let collection = pageCollectionView else { return }
        let oldIDs = old.arrangement.pages.map { $0.id }, newIDs = new.arrangement.pages.map { $0.id }
        let selectedIDs = Set(collection.selectionIndexPaths.map { $0.item }.filter(oldIDs.indices.contains).map { oldIDs[$0] })
        func path(_ index: Int) -> IndexPath { IndexPath(item: index, section: 0) }

        if oldIDs != newIDs {
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = Motion.isReduced ? 0 : 0.2
            if Set(oldIDs) == Set(newIDs) {
                let places = Dictionary(uniqueKeysWithValues: newIDs.enumerated().map { ($0.element, $0.offset) })
                collection.animator().performBatchUpdates({
                    for (index, id) in oldIDs.enumerated() {
                        if let place = places[id], place != index { collection.moveItem(at: path(index), to: path(place)) }
                    }
                }, completionHandler: nil)
            } else if let difference = RowDifference(from: oldIDs, to: newIDs) {
                collection.animator().performBatchUpdates({
                    collection.deleteItems(at: Set(difference.removed.map(path)))
                    collection.insertItems(at: Set(difference.inserted.map(path)))
                }, completionHandler: nil)
            } else {
                collection.reloadData()
            }
            NSAnimationContext.endGrouping()
        }
        for case let cell as PDFEditorThumbnailItem in collection.visibleItems() {
            if let index = collection.indexPath(for: cell)?.item { fillPreview(cell, at: index) }
        }
        let kept = newIDs.indices.filter { selectedIDs.contains(newIDs[$0]) }
        selectPages(selection ?? (kept.isEmpty ? [min(currentPageIndex, newIDs.count - 1)] : kept))
    }

    private func fillPreview(_ cell: PDFEditorThumbnailItem, at index: Int) {
        guard let snapshot = editorHistory?.current, snapshot.arrangement.pages.indices.contains(index) else { return }
        let content = snapshot.content(of: snapshot.arrangement.pages[index])
        if let old = cell.content, old != content { cancelPreview(of: old, for: cell) }
        let known = previewCache.object(forKey: PreviewKey(content))
        cell.configure(content, number: index + 1, image: known)
        guard known == nil else { return }
        guard runningPreviews[content] == nil else {
            runningPreviews[content]?.cell = ObjectIdentifier(cell)
            return
        }

        let operation = pageWorker?.renderThumbnail(of: content, size: Self.sidebarThumbSize) { [weak self] image in
            guard let self = self else { return }
            self.runningPreviews[content] = nil
            guard let image = image else { return }
            self.previewCache.setObject(image, forKey: PreviewKey(content))
            for case let visible as PDFEditorThumbnailItem in self.pageCollectionView?.visibleItems() ?? []
            where visible.content == content {
                visible.show(image)
            }
        }
        runningPreviews[content] = operation.map { (operation: $0, cell: ObjectIdentifier(cell)) }
    }

    private func cancelPreview(of content: PDFPageContent, for cell: PDFEditorThumbnailItem) {
        guard runningPreviews[content]?.cell == ObjectIdentifier(cell) else { return }
        runningPreviews.removeValue(forKey: content)?.operation.cancel()
    }

    private func cancelPreviews() {
        runningPreviews.values.forEach { $0.operation.cancel() }
        runningPreviews.removeAll()
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        editorHistory?.current.arrangement.pages.count ?? 0
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.pageItemID, for: indexPath)
        if let cell = item as? PDFEditorThumbnailItem { fillPreview(cell, at: indexPath.item) }
        return item
    }

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        if let cell = item as? PDFEditorThumbnailItem { fillPreview(cell, at: indexPath.item) }
    }

    /// Scrolled past: a long document must not draw pages nobody sees.
    func collectionView(
        _ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        if let cell = item as? PDFEditorThumbnailItem, let content = cell.content { cancelPreview(of: content, for: cell) }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let first = indexPaths.min(), let page = pdfView.document?.page(at: first.item) { pdfView.go(to: page) }
        updateEditorToolbarStates()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        updateEditorToolbarStates()
    }

    // MARK: - Dragging Pages

    func collectionView(
        _ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent
    ) -> Bool {
        !isSaving
    }

    func collectionView(
        _ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath
    ) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(indexPath.item), forType: Self.dragPagePasteboardType)
        return item
    }

    func collectionView(
        _ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>
    ) {
        draggedIndices = indexPaths.map { $0.item }.sorted()
    }

    func collectionView(
        _ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation
    ) {
        draggedIndices = []
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        validateDrop draggingInfo: NSDraggingInfo,
        proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        // Pages of another PDF window do not belong here.
        guard !isSaving, !draggedIndices.isEmpty,
              (draggingInfo.draggingSource as? NSCollectionView) === collectionView else { return [] }
        proposedDropOperation.pointee = .before
        return .move
    }

    func collectionView(
        _ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo,
        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation
    ) -> Bool {
        dropPages(draggedIndices, at: indexPath.item)
    }

    @discardableResult
    func dropPages(_ indices: [Int], at destination: Int) -> Bool {
        guard !isSaving, !indices.isEmpty, var snapshot = editorHistory?.current else { return false }
        let moved = snapshot.arrangement.move(indices: indices, toDestination: destination)
        commitEdit(snapshot, selecting: moved)
        return true
    }

    // MARK: - Async File Loading (Never Main Thread)

    /// Shows the file from the server once more if that did not work before.
    @objc func retryFailedLoading() {
        if hasLoadingFailed { loadDocumentFile() }
    }

    /// A new version was uploaded or the document was turned somewhere else in the app.
    @objc private func documentFileDidChange(_ notification: Notification) {
        guard !isCleared, notification.userInfo?["documentId"] as? Int == paperlessDocument.id,
              notification.userInfo?["origin"] as? UUID != origin else { return }
        guard !isSaving, !hasUnsavedChanges else {
            hasNewerFile = true
            state.showToast(
                "Im PDF-Fenster von „\(paperlessDocument.displayTitle)“ sind noch Änderungen an der vorigen Version.", isError: true
            )
            return
        }
        showNewerFile()
    }

    private func showNewerFile() {
        hasNewerFile = false
        if isInEditMode { leaveEditMode() }
        // Everybody else has to know about the change first: the old file is taken out of the cache.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isCleared, !self.isInEditMode else { return }
            self.loadDocumentFile()
        }
    }

    private func loadDocumentFile() {
        loadGeneration += 1
        hasLoadingFailed = false
        let generation = loadGeneration
        releaseHeldFile()
        originalPDFDocument = nil
        openedSource = nil
        isEditablePDF = false
        lockedPDFDocument = nil
        cancelSearch()
        passwordCard.isHidden = true
        pdfView.document = nil
        pdfView.isHidden = false
        fallbackScrollView.isHidden = true
        statusLabel.isHidden = false
        statusLabel.stringValue = "Dokument wird geladen …"
        printButton.isEnabled = false
        editToggleButton.isEnabled = false
        editToggleButton.toolTip = "Dokument wird geladen …"

        DragFileManager.shared.ensureLocalFile(for: paperlessDocument, state: state) { [weak self] result in
            guard let self = self, !self.isCleared, self.loadGeneration == generation else { return }
            switch result {
            case .failure(let error):
                self.statusLabel.stringValue = "Dokument konnte nicht geladen werden: \(error.userMessage)"
                self.hasLoadingFailed = true
                self.editToggleButton.isEnabled = false
                self.editToggleButton.toolTip = "Dokument konnte nicht geladen werden"
            case .success(let fileURL):
                self.holdFile(fileURL)
                self.openedSource = .file(fileURL)
                Self.loaderQueue.async { [weak self] in
                    let loaded = PreviewContent(contentsOf: fileURL)
                    DispatchQueue.main.async {
                        guard let self = self, !self.isCleared, self.loadGeneration == generation else { return }
                        self.display(loaded)
                    }
                }
            }
        }
    }

    private func display(_ content: PreviewContent) {
        switch content {
        case .pdf(let pdfDoc):
            statusLabel.isHidden = true
            if pdfDoc.isLocked {
                lockedPDFDocument = pdfDoc
                isEditablePDF = false
                editToggleButton.isEnabled = false
                editToggleButton.toolTip = "Passwortgeschützte PDFs können nicht bearbeitet werden"
                pdfView.isHidden = true
                passwordField.stringValue = ""
                passwordErrorLabel.isHidden = true
                passwordCard.isHidden = false
                window?.makeFirstResponder(passwordField)
            } else {
                displayUnlockedPDF(pdfDoc, editable: true)
            }
        case .imagePDF(let pdfDoc):
            // Non-PDF image wrapped for viewing; editing stays off per X6 spec for other formats.
            statusLabel.isHidden = true
            displayUnlockedPDF(pdfDoc, editable: false)
        case .text(let text):
            statusLabel.isHidden = true
            pdfView.isHidden = true
            fallbackScrollView.isHidden = false
            fallbackTextView.string = text
            isEditablePDF = false
            editToggleButton.isEnabled = false
            editToggleButton.toolTip = "Dieses Dateiformat kann nicht bearbeitet werden"
            updatePageAndZoomStatus()
        case .unsupported:
            pdfView.isHidden = true
            statusLabel.isHidden = false
            statusLabel.stringValue = "Vorschau für dieses Dateiformat nicht verfügbar."
            isEditablePDF = false
            editToggleButton.isEnabled = false
            editToggleButton.toolTip = "Dieses Dateiformat kann nicht bearbeitet werden"
            updatePageAndZoomStatus()
        }
    }

    private func displayUnlockedPDF(_ pdfDoc: PDFDocument, editable: Bool) {
        lockedPDFDocument = nil
        passwordCard.isHidden = true
        pdfView.isHidden = false
        fallbackScrollView.isHidden = true
        originalPDFDocument = pdfDoc
        isEditablePDF = editable && !pdfDoc.isEncrypted && pdfDoc.pageCount > 0
        pdfView.document = pdfDoc
        pdfView.autoScales = true
        printButton.isEnabled = true

        editToggleButton.isEnabled = isEditablePDF
        if isEditablePDF {
            editToggleButton.toolTip = "PDF bearbeiten (Seiten und Anmerkungen)"
        } else if pdfDoc.isEncrypted {
            editToggleButton.toolTip = "Passwortgeschützte PDFs können nicht bearbeitet werden"
        } else {
            editToggleButton.toolTip = "Dieses Dateiformat kann nicht bearbeitet werden"
        }

        updatePageAndZoomStatus()
        let existingQuery = searchField.stringValue
        if !existingQuery.isEmpty {
            performSearch(existingQuery)
        }
    }

    private func holdFile(_ url: URL) {
        if heldFileURL == url { return }
        releaseHeldFile()
        heldFileURL = url
        DragFileManager.shared.holdFile(url)
    }

    private func releaseHeldFile() {
        guard let url = heldFileURL else { return }
        heldFileURL = nil
        DragFileManager.shared.releaseFile(url)
    }

    private func clearResources() {
        isCleared = true
        loadGeneration += 1
        cancelSearch()
        cancelPreviews()
        previewCache.removeAllObjects()
        pdfView.editorDocument = nil
        editorDocument = nil
        pageWorker = nil
        editorHistory = nil
        originalPDFDocument = nil
        openedSource = nil
        interruptedUpload = nil
        setMatches([])
        currentMatchIndex = -1
        lockedPDFDocument = nil
        pdfView.clearSelection()
        pdfView.document = nil
        fallbackTextView.string = ""
        window?.isDocumentEdited = false
        releaseHeldFile()

        // Nothing is left to be saved here. Whoever waits for it, such as quitting the app, may go on.
        isInEditMode = false
        isSaving = false
        let waiting = afterSaving
        afterSaving = []
        if !waiting.isEmpty { DispatchQueue.main.async { waiting.forEach { $0() } } }
    }

    // MARK: - Search

    /// Begins after a short pause, so that fast typing makes one search and not one per letter.
    /// - Parameter jumps: `false` keeps the page in view, for searching again after a change.
    private func performSearch(_ rawQuery: String, jumps: Bool = true) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let pdfDoc = pdfView.document, !pdfDoc.isLocked else {
            clearSearch()
            return
        }

        cancelSearch()
        openSearch = (query, jumps)
        let timer = DispatchWorkItem { [weak self] in self?.startSearch() }
        searchTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.searchPause, execute: timer)
    }

    private func startSearch() {
        searchTimer?.cancel()
        searchTimer = nil
        guard let search = openSearch, let pdfDoc = pdfView.document else { return }
        textSearch.start(search.query, in: pdfDoc) { [weak self] matches in
            guard let self = self, !self.isCleared else { return }
            self.openSearch = nil
            self.setMatches(matches)
            if matches.isEmpty {
                self.currentMatchIndex = -1
                self.pdfView.clearSelection()
                self.matchCountLabel.setText("0 Treffer")
                self.matchCountLabel.setIsHidden(false)
                self.matchNavPill.setIsHidden(true)
            } else {
                self.currentMatchIndex = search.jumps ? 0 : min(max(0, self.currentMatchIndex), matches.count - 1)
                self.showCurrentMatch(jumps: search.jumps)
            }
        }
    }

    /// Ends a waiting or running search; the matches of the last one stay.
    private func cancelSearch() {
        searchTimer?.cancel()
        searchTimer = nil
        openSearch = nil
        textSearch.cancel()
    }

    private func clearSearch() {
        cancelSearch()
        setMatches([])
        currentMatchIndex = -1
        pdfView.clearSelection()
        matchCountLabel.setIsHidden(true)
        matchNavPill.setIsHidden(true)
    }

    private func setMatches(_ matches: [PDFSelection]) {
        searchMatches = matches
        matchesByPage = [:]
        highlightedPages = nil
        guard matches.count > Self.mostHighlights else {
            pdfView.highlightedSelections = matches.isEmpty ? nil : matches
            return
        }
        for match in matches {
            if let page = match.pages.first { matchesByPage[ObjectIdentifier(page), default: []].append(match) }
        }
        highlightVisibleMatches()
    }

    @objc private func visiblePagesChanged() { highlightVisibleMatches() }

    /// PDFKit goes through all highlighted matches for every page it draws.
    private func highlightVisibleMatches() {
        guard !matchesByPage.isEmpty, let document = pdfView.document else { return }
        let visible = pdfView.visiblePages.map { document.index(for: $0) }.filter { $0 != NSNotFound }
        guard let first = visible.min(), let last = visible.max() else { return }
        // One page more on each side, which comes into view next.
        let pages = max(0, first - 1)..<min(document.pageCount, last + 2)
        guard pages != highlightedPages else { return }
        highlightedPages = pages
        pdfView.highlightedSelections = pages.flatMap { index in
            document.page(at: index).flatMap { matchesByPage[ObjectIdentifier($0)] } ?? []
        }
    }

    private func showCurrentMatch(jumps: Bool = true) {
        guard currentMatchIndex >= 0, currentMatchIndex < searchMatches.count else { return }
        if jumps {
            let selection = searchMatches[currentMatchIndex]
            pdfView.setCurrentSelection(selection, animate: !Motion.isReduced)
            pdfView.go(to: selection)
        }
        matchCountLabel.setText("\(currentMatchIndex + 1) / \(searchMatches.count)")
        matchCountLabel.setIsHidden(false)
        matchNavPill.setIsHidden(searchMatches.count <= 1)
    }

    @objc private func selectNextMatch() {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + 1) % searchMatches.count
        showCurrentMatch()
    }

    @objc private func selectPreviousMatch() {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex - 1 + searchMatches.count) % searchMatches.count
        showCurrentMatch()
    }

    // MARK: - Viewer Controls

    @objc private func pdfPageOrScaleChanged() {
        updatePageAndZoomStatus()
        pdfView.updateSelectionFrame()
    }

    private func updatePageAndZoomStatus() {
        if let doc = pdfView.document, !doc.isLocked {
            let total = max(1, doc.pageCount)
            let current = pdfView.currentPage.map { doc.index(for: $0) + 1 } ?? 1
            pageLabel.setText("Seite \(current) von \(total)")
            prevPageButton.isEnabled = current > 1
            nextPageButton.isEnabled = current < total

            let pct = Int((pdfView.scaleFactor * 100).rounded())
            zoomLabel.setText("\(pct) %")
            zoomOutButton.isEnabled = true
            zoomInButton.isEnabled = true
            zoomFitButton.isEnabled = true
        } else {
            pageLabel.setText("–")
            prevPageButton.isEnabled = false
            nextPageButton.isEnabled = false
            zoomLabel.setText("–")
            zoomOutButton.isEnabled = false
            zoomInButton.isEnabled = false
            zoomFitButton.isEnabled = false
        }
    }

    @objc private func prevPage() { pdfView.goToPreviousPage(nil) }
    @objc private func nextPage() { pdfView.goToNextPage(nil) }

    @objc private func zoomOut() {
        pdfView.autoScales = false
        pdfView.scaleFactor = max(0.35, pdfView.scaleFactor / 1.2)
    }

    @objc private func zoomIn() {
        pdfView.autoScales = false
        pdfView.scaleFactor = min(4.0, pdfView.scaleFactor * 1.2)
    }

    @objc private func zoomFit() {
        pdfView.autoScales = true
        updatePageAndZoomStatus()
    }

    @objc private func printClicked() {
        printDocument()
    }

    @objc private func unlockClicked() {
        guard let pdfDoc = lockedPDFDocument else { return }
        if pdfDoc.unlock(withPassword: passwordField.stringValue) {
            // Password-protected PDFs stay read-only in the editor per X6 specification.
            displayUnlockedPDF(pdfDoc, editable: false)
        } else {
            passwordErrorLabel.stringValue = "Falsches Passwort. Bitte erneut versuchen."
            passwordErrorLabel.isHidden = false
            passwordField.selectText(nil)
            NSSound.beep()
        }
    }
}

private enum PreviewContent {
    case pdf(PDFDocument)
    case imagePDF(PDFDocument)
    case text(String)
    case unsupported

    init(contentsOf url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" || ext.isEmpty {
            if let pdf = PDFDocument(url: url) {
                self = .pdf(pdf)
                return
            }
        }
        if ["png", "jpg", "jpeg", "gif", "tiff", "tif", "bmp", "webp"].contains(ext),
           let image = NSImage(contentsOf: url),
           let page = PDFPage(image: image) {
            let doc = PDFDocument()
            doc.insert(page, at: 0)
            self = .imagePDF(doc)
            return
        }
        if ["txt", "md", "csv", "log", "json", "xml"].contains(ext),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            self = .text(text)
            return
        }
        if let pdf = PDFDocument(url: url) {
            self = .pdf(pdf)
            return
        }
        self = .unsupported
    }
}

private final class PreviewRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class PreviewWindow: NSWindow {
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onZoomReset: (() -> Void)?
    var ignoresScreenBounds = false
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var canUndo: (() -> Bool)?
    var canRedo: (() -> Bool)?

    // The window is where the menu's undo: and redo: end up. What was typed into a focused text
    // field comes first, then the changes to the document.
    private var textUndoManager: UndoManager? { (firstResponder as? NSText)?.undoManager }

    @objc func undo(_ sender: Any?) {
        if let text = textUndoManager, text.canUndo { text.undo() } else { onUndo?() }
    }

    @objc func redo(_ sender: Any?) {
        if let text = textUndoManager, text.canRedo { text.redo() } else { onRedo?() }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)): return textUndoManager?.canUndo == true || canUndo?() == true
        case #selector(redo(_:)): return textUndoManager?.canRedo == true || canRedo?() == true
        default: return super.validateMenuItem(menuItem)
        }
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        ignoresScreenBounds ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Caps lock and the keypad are flags of their own.
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command, let chars = event.charactersIgnoringModifiers {
            switch chars {
            case "+", "=":
                onZoomIn?()
                return true
            case "-":
                onZoomOut?()
                return true
            case "0":
                onZoomReset?()
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
