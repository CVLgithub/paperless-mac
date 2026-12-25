import AppKit
import PaperlessCore
import PDFKit

/// Manages standalone PDF preview & editor windows (X3, X6): strictly one independent `NSWindow`
/// per document ID, lazily created on demand, deduplicated on repeat clicks, and closed + cleared
/// on session change. A PDF that is not on the server has a window of its own every time.
final class PreviewWindowManager {
    static let shared = PreviewWindowManager()

    private var controllers: [PreviewWindowController] = []
    private weak var observedState: AppState?
    private var sessionObserver: NSObjectProtocol?
    private var lastCascadePoint: NSPoint = .zero

    private init() {}

    var openWindowCount: Int { controllers.count }

    var hasUnsavedChanges: Bool { controllers.contains { $0.hasUnsavedChanges } }

    func controller(for documentID: Int) -> PreviewWindowController? {
        controllers.first { $0.paperlessDocument?.id == documentID }
    }

    /// For the check in the demo: the PDF that is only in its window.
    var demoOnlyHere: PreviewWindowController? { controllers.first { $0.paperlessDocument == nil } }

    @discardableResult
    func open(document: PaperlessDocument, state: AppState) -> PreviewWindowController {
        state.noteTitle(of: document)

        if let existing = controller(for: document.id) {
            existing.updateDocumentMetadata(document)
            existing.retryFailedLoading()
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return existing
        }
        return open(.document(document), state: state)
    }

    /// For looking at it, printing and changing it. It only gets to the server if the user saves it there.
    @discardableResult
    func open(_ pdf: MergedPDF, state: AppState) -> PreviewWindowController {
        open(.merged(pdf), state: state)
    }

    private func open(_ content: PreviewWindowController.Content, state: AppState) -> PreviewWindowController {
        observeSessionIfNeeded(for: state)
        let controller = PreviewWindowController(content, state: state) { [weak self] closed in
            self?.controllers.removeAll { $0 === closed }
            if self?.controllers.isEmpty == true {
                self?.lastCascadePoint = .zero
            }
        }
        controllers.append(controller)

        if let window = controller.window {
            let isKnown = WindowFrameMemory.shared.restore(window, as: .pdf)
            if controllers.count > 1 {
                lastCascadePoint = window.cascadeTopLeft(from: lastCascadePoint)
            } else {
                if !isKnown { window.center() }
                lastCascadePoint = window.cascadeTopLeft(from: .zero)
            }
        }

        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.rememberFrame()
        return controller
    }

    func closeAll() {
        let open = controllers
        controllers.removeAll()
        lastCascadePoint = .zero
        for controller in open {
            controller.clearAndClose()
        }
    }

    /// Asks for every window with unsaved changes whether to save them. `completion` gets `true` if
    /// nothing is left to lose; it runs later if something has to be saved first.
    func confirmDiscardingChanges(completion: @escaping (Bool) -> Void) {
        confirm(controllers, completion: completion)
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
/// or new/split documents with safe delete-original). It also shows a PDF that is not on the server.
final class PreviewWindowController: NSWindowController,
    NSWindowDelegate,
    NSTextFieldDelegate,
    NSCollectionViewDataSource,
    NSCollectionViewDelegate {

    private static let pageItemID = NSUserInterfaceItemIdentifier("PreviewEditorPageItem")
    private static let dragPagePasteboardType = NSPasteboard.PasteboardType("de.cvl.paperless-mac.pdf-page-indices")
    private static let sidebarThumbSize = NSSize(width: 220, height: 290)
    private static let editorSidebarWidth: CGFloat = 188
    /// The bar is the title bar as well: the window buttons are in it.
    private static let barHeight: CGFloat = 52
    private static let viewStripHeight: CGFloat = 44
    private static let barInset: CGFloat = 14
    private static let readingSize = NSSize(width: 620, height: 480)
    private static let editingSize = NSSize(width: 1000, height: 520)
    private static let comfortableEditingWidth: CGFloat = 1080

    private static let loaderQueue = DispatchQueue(
        label: "de.cvl.paperless-mac.preview-loader",
        qos: .userInitiated
    )
    /// While typing goes on, the search waits.
    private static let searchPause: TimeInterval = 0.15
    /// When the text to search for was last changed.
    private var lastSearchInput = Date.distantPast
    /// With more matches than this, only those near the pages in view are highlighted.
    private static let mostHighlights = 200

    enum Content {
        case document(PaperlessDocument)
        case merged(MergedPDF)
    }

    /// Nothing if the PDF is only in this window; then there is `mergedPDF`.
    private(set) var paperlessDocument: PaperlessDocument?
    private var mergedPDF: MergedPDF?
    /// The PDF would be missed: it was changed, or should have been saved already. Only looked at, it may go.
    private var isWorthSaving = false
    private let state: AppState
    private let onClosed: (PreviewWindowController) -> Void

    private var displayTitle: String { paperlessDocument?.displayTitle ?? mergedPDF?.merge.title ?? "" }

    // Main window chrome (always built)
    private let rootView = PreviewRootView()
    private let toolbarView = WindowDragView()
    private let windowButtons = WindowButtonsView()
    private let titleLabel = NSTextField(labelWithString: "")
    /// The first thing behind the window buttons, or at the edge in full screen.
    private var barStart: NSLayoutConstraint?
    private let toolbarBottomLine = NSView()

    /// Page, zoom and search, below the page. They stay where they are when the toolbar gets the tools.
    private let viewStrip = NSView()
    private let viewStripTopLine = NSView()

    // Page nav + Zoom: at the left of the strip
    private let viewStack = NSStackView()
    private let pagePill = SurfacePillGroupView(height: 32)
    private let prevPageButton = PillGroupItemButton(icon: .chevronLeft, iconSize: 12)
    private let nextPageButton = PillGroupItemButton(icon: .chevronRight, iconSize: 12)
    private let pageLabel = NSTextField(labelWithString: "–")

    private let zoomPill = SurfacePillGroupView(height: 32)
    private let zoomOutButton = PillGroupItemButton(icon: .minus, iconSize: 12)
    private let zoomInButton = PillGroupItemButton(icon: .plus, iconSize: 12)
    private let zoomFitButton = PillGroupItemButton(icon: .fitPage, iconSize: 12)
    private let zoomLabel = NSTextField(labelWithString: "100 %")

    // Search (B1) + Match nav: at its right end
    private let searchStack = NSStackView()
    private let searchField = PillSearchField(placeholder: "Im PDF suchen", shortcutHint: "⌘F", height: 32)
    private let matchCountLabel = NSTextField(labelWithString: "")
    private let matchNavPill = SurfacePillGroupView(height: 32)
    private let prevMatchButton = PillGroupItemButton(icon: .chevronUp, iconSize: 11)
    private let nextMatchButton = PillGroupItemButton(icon: .chevronDown, iconSize: 11)
    // Right end of the toolbar: Print + Edit toggle (X6)
    private let rightToolbarStack = NSStackView()
    private let outlineButton = PillIconButton(icon: .listBullet, title: nil, style: .surface, height: 32, iconSize: 14)
    private let twoPagesButton = PillIconButton(icon: .pages, title: nil, style: .surface, height: 32, iconSize: 14)
    private let printButton = PillIconButton(icon: .print, title: nil, style: .surface, height: 32, iconSize: 14)
    private let editToggleButton = PillIconButton(icon: .edit, title: "Bearbeiten", style: .surface, height: 32, iconSize: 13.5)
    // Only for a PDF that is not on the server. While editing, the toolbar saves it.
    private var onlyHereLabel: NSTextField?
    private var saveDocumentButton: PillTextButton?

    // Editor toolbar & left page sidebar (lazily populated when Edit Mode first opens)
    private var editorToolbar: PDFEditorToolbarView?
    /// What is shown next to the save button.
    private var saveStatus: PDFEditorToolbarView.Status?
    private let editorSidebarView = NSView()
    private let editorSidebarRightLine = NSView()
    private var editorSidebarWidthConstraint: NSLayoutConstraint?
    private var isEditorUIBuilt = false

    // Lazy editor controls (populated in buildEditorUIIfNeeded)
    private var sidebarHeaderLine: NSView?
    private var sidebarTitleLabel: NSTextField?
    private var sidebarInfoLabel: NSTextField?
    private var sidebarSelectAllButton: PillTextButton?
    private var sidebarRotateLeftButton: PillGroupItemButton?
    private var sidebarRotateRightButton: PillGroupItemButton?
    private var sidebarMoveUpButton: PillGroupItemButton?
    private var sidebarMoveDownButton: PillGroupItemButton?
    private var sidebarSplitButton: PillGroupItemButton?
    private var sidebarDeletePageButton: PillGroupItemButton?
    private var pageCollectionView: PDFEditorPageCollectionView?
    private var activeSaveSheet: DialogController?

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
    private let passwordField = FocusReportingSecureField()
    private let passwordErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let passwordUnlockButton = PillTextButton(title: "Entsperren", style: .primary, height: 32)

    // Reading: table of contents, two pages, going on where it stopped
    private let outlineView = NSView()
    private let outlineRightLine = NSView()
    private let outlineList = OutlineListView()
    private var outlineWidthConstraint: NSLayoutConstraint?
    private var outline: [OutlineEntry] = []
    private var outlineSelection = OutlineSelection()
    private var isOutlineOpen = false
    private let resumeHint = ResumeHint()
    /// Nothing until the pages are in their place.
    private var bookmark: ReadingBookmark?
    /// The hint is for opening the window, not for a new version in it.
    private var hasExplainedStart = false
    /// The pages move without anybody turning them.
    private var isRearranging = false
    private lazy var endWatcher = DocumentEndWatcher(pdfView) { [weak self] in self?.pdfPageOrScaleChanged() }
    private var frameKeeper: WindowFrameKeeper?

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
    /// Typed for the next version, until that one is saved.
    private var versionName = ""
    private var editorHistory: PDFEditorHistory?
    /// What editing began with.
    private var openedSnapshot: PDFEditorSnapshot?
    private var editorDocument: PDFEditorDocument?
    private var pageWorker: PDFPageWorker?
    /// Runs once the current upload is through, successful or not.
    private var afterSaving: [() -> Void] = []

    /// A version the server has accepted. Until it is processed, the changes only exist here.
    private final class SentVersion {
        let data: Data
        /// It was sent although the document had changed elsewhere.
        let replacesNewer: Bool

        init(data: Data, replacesNewer: Bool) {
            self.data = data
            self.replacesNewer = replacesNewer
        }
    }

    private var sentVersion: SentVersion?
    /// Runs when the server is done with it; `true` if it is the current file now.
    private var afterProcessing: [(Bool) -> Void] = []
    /// Newer changes that follow then. The server might finish the second version before the first one.
    private var nextSave: (label: String, completions: [(Bool) -> Void])?
    /// Parts that already reached the server before a later one failed. Trying again goes on there.
    private var interruptedUpload: (snapshot: PDFEditorSnapshot?, options: PDFEditorNewDocumentOptions, taskIds: [String])?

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

    var canExport: Bool { !isCleared && window?.attachedSheet == nil && (mergedPDF == nil || hasSomethingToSave) }

    /// Also `true` as long as the server is not done with a new version.
    var hasUnsavedChanges: Bool {
        isWorthSaving || isInEditMode && (editorHistory?.isDirty == true || pdfView.hasPendingText)
    }

    private var hasUnsentChanges: Bool {
        isInEditMode && (editorHistory?.hasUnsentChanges == true || pdfView.hasPendingText)
    }

    private var hasSplits: Bool { editorHistory?.current.arrangement.hasSplits == true }

    /// `⌘S`: a new version, or the split dialog if the document is to be divided. What is only here becomes a document.
    var canSave: Bool { hasSomethingToSave && window?.attachedSheet == nil }

    private var hasSomethingToSave: Bool {
        guard mergedPDF == nil else { return !isSaving && originalPDFDocument != nil }
        return hasUnsentChanges && !isSaving && nextSave == nil && !(hasSplits && sentVersion != nil)
    }

    var isEditButtonEnabled: Bool { editToggleButton.isEnabled }
    var editorPageCount: Int { editorHistory?.current.arrangement.pages.count ?? (pdfView.document?.pageCount ?? 0) }
    var editorSplitPartCount: Int { editorHistory?.current.arrangement.splitPartCount ?? 1 }
    var editorAnnotationCount: Int { editorHistory?.current.annotations.count ?? 0 }

    init(_ content: Content, state: AppState, onClosed: @escaping (PreviewWindowController) -> Void) {
        switch content {
        case .document(let document): paperlessDocument = document
        case .merged(let pdf): mergedPDF = pdf
        }
        self.state = state
        self.onClosed = onClosed

        let window = PreviewWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // X3: Strictly an independent macOS window — never tabbed or attached to the main window.
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = Self.readingSize
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.title = displayTitle // still used by the Window menu, Dock and Mission Control
        window.delegate = self

        window.onZoomIn = { [weak self] in self?.zoomIn() }
        window.onZoomOut = { [weak self] in self?.zoomOut() }
        window.onZoomReset = { [weak self] in self?.zoomFit() }
        window.onUndo = { [weak self] in self?.performUndo() }
        window.onRedo = { [weak self] in self?.performRedo() }
        window.canUndo = { [weak self] in self?.canUndo == true }
        window.canRedo = { [weak self] in self?.canRedo == true }
        window.onEditedChange = { [weak self] in self?.windowButtons.isDocumentEdited = $0 }

        setupUI()
        setFullScreenChrome(false)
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
        showTitle()
    }

    func focusSearchField() {
        searchField.focus()
    }

    /// Triggered by `⌘S` from `AppDelegate` or the toolbar Save button.
    @objc func saveDocumentAction() {
        guard canSave else { return }
        pdfView.commitText()
        if hasSplits || mergedPDF != nil {
            showSaveSheet()
        } else {
            saveAsNewVersion()
        }
    }

    /// Asks what to do with unsaved changes and does it. `completion` gets `true` if the window may
    /// close; after a running or chosen save it is called later.
    /// - Parameter isWaiting: The user knows already that the server is not done yet.
    func resolveChanges(isWaiting: Bool = false, completion: @escaping (Bool) -> Void) {
        if isSaving {
            afterSaving.append { [weak self] in
                guard let self = self else {
                    completion(true)
                    return
                }
                self.resolveChanges(isWaiting: true, completion: completion)
            }
            return
        }
        pdfView.commitText()
        guard hasUnsavedChanges else {
            completion(true)
            return
        }
        if sentVersion != nil, !hasUnsentChanges || nextSave != nil || hasSplits {
            if isWaiting { waitForServer(completion: completion) } else { askToWait(completion: completion) }
            return
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        guard window?.attachedSheet == nil else {
            NSSound.beep()
            completion(false)
            return
        }

        let hasSplits = self.hasSplits
        // Without a login the server takes nothing; the work is not lost if it goes into a file.
        let isExpired = state.isSessionExpired
        var question = ConfirmDialog.Question(
            title: "Änderungen an „\(displayTitle)“ sichern?",
            message: hasSplits
                ? "Das Dokument hat Trennstellen. Beim Teilen entsteht aus jedem Abschnitt ein eigenes Dokument."
                : "Gesichert wird als neue Version, das Original bleibt erhalten.",
            confirmTitle: hasSplits ? "Teilen …" : "Sichern", sideTitle: "Verwerfen", icon: .save
        )
        if mergedPDF != nil {
            question.title = "„\(displayTitle)“ sichern?"
            if !hasSplits {
                question.message = "Das PDF ist noch nicht im Archiv. Wenn du es nicht sicherst, ist es weg."
                question.confirmTitle = "Sichern …"
            }
        }
        if isExpired {
            question.message = "Die Anmeldung ist abgelaufen, auf dem Server lässt sich gerade nichts sichern."
                + (hasSplits ? " In der Datei stehen alle Seiten zusammen, ohne die Trennstellen." : "")
            question.confirmTitle = "Als Datei sichern …"
        }
        switch ConfirmDialog.askAndWait(question, in: window) {
        case .confirm:
            if isExpired {
                saveAsFile(completion: completion)
            } else if hasSplits || mergedPDF != nil {
                completion(false)
                showSaveSheet()
            } else {
                saveAsNewVersion { [weak self] isSaved in
                    // Drawing goes on while the server works, so there may be something new.
                    guard isSaved, let self = self else {
                        completion(isSaved)
                        return
                    }
                    self.resolveChanges(completion: completion)
                }
            }
        case .side:
            if sentVersion == nil { completion(true) } else { askToWait(discarding: editorHistory?.current, completion: completion) }
        case .cancel:
            completion(false)
        }
    }

    /// - Parameter discarded: Newer changes that have just been given up.
    private func askToWait(discarding discarded: PDFEditorSnapshot? = nil, completion: @escaping (Bool) -> Void) {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        guard window?.attachedSheet == nil else {
            NSSound.beep()
            completion(false)
            return
        }
        switch ConfirmDialog.askAndWait(ConfirmDialog.Question(
            title: "Der Server verarbeitet die neue Version noch",
            message: "Erst danach sind deine Änderungen an „\(displayTitle)“ sicher. Schlägt es fehl, "
                + "kannst du sie nur in diesem Fenster noch einmal sichern.",
            confirmTitle: "Warten", sideTitle: "Nicht warten", icon: .clock
        ), in: window) {
        case .confirm: waitForServer(discarding: discarded, completion: completion)
        case .side: completion(true)
        case .cancel: completion(false)
        }
    }

    private func waitForServer(discarding discarded: PDFEditorSnapshot? = nil, completion: @escaping (Bool) -> Void) {
        // It may have finished while the question was open.
        guard sentVersion != nil else {
            resolveChanges(completion: completion)
            return
        }
        afterProcessing.append { [weak self] isSaved in
            guard isSaved, let self = self else {
                completion(isSaved)
                return
            }
            if let discarded = discarded, self.editorHistory?.current == discarded, !self.pdfView.hasPendingText {
                completion(true)
            } else {
                self.resolveChanges(completion: completion)
            }
        }
    }

    func clearAndClose() {
        activeSaveSheet?.closeDialog()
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
        pdfView.activeColor = color
        updateEditorToolbarStates()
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

    /// Writes a note with real events: click, pick a size, type, Return.
    func writeTextForDemo(_ text: String, size: Double, at point: NSPoint, onPage index: Int) {
        let remembered = state.preferences.pdfTextSize
        defer { state.preferences.pdfTextSize = remembered }
        selectTool(.freeText)
        dragForDemo(along: [point], onPage: index)
        selectTextSize(size)
        guard let input = window?.firstResponder as? NSTextView else { return }
        input.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    /// Size of the text the toolbar is about.
    var demoTextSize: Double? { editorToolbar?.state.textSize }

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
    /// - Parameter height: What is to be at the upper edge, in points of the page; without it, its beginning.
    func showPageForDemo(_ index: Int, from height: CGFloat? = nil) {
        if let page = pdfView.document?.page(at: index) {
            let place = height.map { NSPoint(x: 0, y: $0) } ?? Self.topLeft(of: page)
            pdfView.go(to: PDFDestination(page: page, at: place))
        }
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

    func selectAnnotationForDemo(at point: NSPoint, onPage index: Int) {
        selectTool(.select)
        dragForDemo(along: [point], onPage: index)
    }

    /// Selects what lies at a point of a page and presses ⌫.
    func deleteAnnotationForDemo(at point: NSPoint, onPage index: Int) {
        selectAnnotationForDemo(at: point, onPage: index)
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

    /// Accepted by the server, but not processed yet.
    var isProcessingVersion: Bool { sentVersion != nil }

    func splitForDemo(deleteOriginal: Bool) {
        uploadNewDocuments(PDFEditorNewDocumentOptions(
            baseTitle: displayTitle, detailsID: paperlessDocument?.id, deleteOriginal: deleteOriginal
        ))
    }

    /// What says that the PDF is only here, and the way to a document.
    var demoOnlyHere: (isShown: Bool, canSave: Bool, title: String) {
        (onlyHereLabel?.isHidden == false && saveDocumentButton?.isHidden == false, canSave, titleLabel.stringValue)
    }

    /// Which view gets a click on a point of a page, for messages of the runtime checks.
    func demoClickTarget(at point: NSPoint, onPage index: Int) -> String {
        guard let page = pdfView.document?.page(at: index), let content = window?.contentView else { return "–" }
        let location = pdfView.convert(pdfView.convert(point, from: page), to: content)
        return "\(content.hitTest(location).map { String(describing: type(of: $0)) } ?? "nil") at \(location)"
    }

    /// Whether the bars show everything in full in the smallest window, even with all there is to show.
    var demoToolbarFits: Bool {
        guard let window = window, let toolbar = editorToolbar else { return false }
        let frame = window.frame
        window.setFrame(NSRect(origin: frame.origin, size: window.minSize), display: true)
        let matches = (text: matchCountLabel.stringValue, isHidden: matchCountLabel.isHidden, hasNav: !matchNavPill.isHidden)
        matchCountLabel.stringValue = "128 / 1024"
        matchCountLabel.isHidden = false
        matchNavPill.isHidden = false
        defer {
            matchCountLabel.stringValue = matches.text
            matchCountLabel.isHidden = matches.isHidden
            matchNavPill.isHidden = !matches.hasNav
            updateEditorToolbarStates()
            window.setFrame(frame, display: true)
            window.layoutIfNeeded()
        }
        var fullest = toolbar.state
        fullest.tool = .freeText
        fullest.color = .blue
        fullest.textSize = 11.5
        fullest.hasSelection = true
        fullest.partCount = 12
        for status in [nil, Self.isMakingPDF, Self.isUploading(), Self.isUploading(part: 11, of: 12), Self.isSavedNow] {
            fullest.status = status
            toolbar.show(fullest)
            window.layoutIfNeeded()
            guard window.frame.width <= window.minSize.width, toolbar.demoFits, demoBarsFit else {
                return false
            }
        }
        let sidebar = editorSidebarView.subviews.first { $0 !== editorSidebarRightLine } ?? editorSidebarView
        return !sidebar.bounds.isEmpty && sidebar.subviews.allSatisfy { sidebar.bounds.contains($0.frame) }
    }

    /// Everything in the bar at the top and in the strip below the page is inside and beside each other.
    private var demoBarsFit: Bool {
        [toolbarView, viewStrip].allSatisfy { bar in
            let shown = bar.subviews.filter { !$0.isHidden && $0.bounds.height > 1 }.sorted { $0.frame.minX < $1.frame.minX }
            return !bar.bounds.isEmpty && shown.allSatisfy { bar.bounds.contains($0.frame) }
                && zip(shown, shown.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX }
        }
    }

    /// The buttons of the app are there, those of the system are not, and nothing is above the bar.
    var demoHasOwnTitleBar: Bool {
        guard let window = window, let content = window.contentView else { return false }
        window.layoutIfNeeded()
        let bar = toolbarView.convert(toolbarView.bounds, to: nil)
        return content.frame.height == window.frame.height && abs(bar.maxY - window.frame.height) < 1
            && !windowButtons.isHidden && windowButtons.isDocumentEdited == window.isDocumentEdited
            && [.closeButton, .miniaturizeButton, .zoomButton].allSatisfy { window.standardWindowButton($0)?.isHidden != false }
    }

    // MARK: - NSWindowDelegate

    private func setFullScreenChrome(_ isFullScreen: Bool) {
        (window as? PreviewWindow)?.hidesSystemButtons = !isFullScreen
        windowButtons.isHidden = isFullScreen
        barStart?.constant = isFullScreen ? Self.barInset : 2 * Self.barInset + WindowButtonsView.size.width
    }

    func windowWillEnterFullScreen(_ notification: Notification) { setFullScreenChrome(true) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { setFullScreenChrome(false) }
    func windowDidExitFullScreen(_ notification: Notification) { setFullScreenChrome(false) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        pdfView.commitText()
        guard isSaving || hasUnsavedChanges else { return true }
        resolveChanges { [weak self] isResolved in
            if isResolved, self?.isCleared == false { self?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        clearResources()
        onClosed(self)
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

        windowButtons.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(windowButtons)

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(titleLabel)
        showTitle()

        for stack in [viewStack, searchStack, rightToolbarStack] {
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 8
            stack.detachesHiddenViews = true
            stack.translatesAutoresizingMaskIntoConstraints = false
        }

        // Page and zoom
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
        viewStack.addArrangedSubview(pagePill)

        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        pageLabel.textColor = RedesignTheme.textSecondary
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        viewStack.addArrangedSubview(pageLabel)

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
        viewStack.addArrangedSubview(zoomPill)

        zoomLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = RedesignTheme.textSecondary
        zoomLabel.setContentHuggingPriority(.required, for: .horizontal)
        viewStack.addArrangedSubview(zoomLabel)

        // Search · Match Count · Match Nav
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
        searchStack.addArrangedSubview(searchField)

        matchCountLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        matchCountLabel.textColor = RedesignTheme.textSecondary
        matchCountLabel.isHidden = true
        searchStack.addArrangedSubview(matchCountLabel)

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
        searchStack.addArrangedSubview(matchNavPill)

        // Print · Bearbeiten (X6), which stays in its place while editing
        toolbarView.addSubview(rightToolbarStack)
        printButton.toolTip = "Drucken (⌘P)"
        printButton.setAccessibilityLabel("Drucken")
        printButton.target = self
        printButton.action = #selector(printClicked)
        printButton.isEnabled = false
        printButton.translatesAutoresizingMaskIntoConstraints = false
        setupReadingControls()
        rightToolbarStack.addArrangedSubview(printButton)

        editToggleButton.toolTip = "Dokument wird geladen …"
        editToggleButton.setAccessibilityLabel("PDF bearbeiten")
        editToggleButton.target = self
        editToggleButton.action = #selector(editToggleClicked)
        editToggleButton.isEnabled = false
        editToggleButton.translatesAutoresizingMaskIntoConstraints = false
        rightToolbarStack.addArrangedSubview(editToggleButton)
        if mergedPDF != nil { setupOnlyHereControls() }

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

        viewStrip.wantsLayer = true
        viewStrip.translatesAutoresizingMaskIntoConstraints = false
        viewerContainer.addSubview(viewStrip)
        viewStripTopLine.wantsLayer = true
        viewStripTopLine.translatesAutoresizingMaskIntoConstraints = false
        viewStrip.addSubview(viewStripTopLine)
        viewStrip.addSubview(viewStack)
        viewStrip.addSubview(searchStack)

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
        pdfView.onEndTool = { [weak self] in self?.selectTool(.select) }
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
        setupOutline()

        let preferredSearchW = searchField.widthAnchor.constraint(equalToConstant: 196)
        preferredSearchW.priority = NSLayoutConstraint.Priority(rawValue: 260)

        let barStart = titleLabel.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor)
        self.barStart = barStart

        let edSidebarW = editorSidebarView.widthAnchor.constraint(equalToConstant: 0)
        editorSidebarWidthConstraint = edSidebarW

        NSLayoutConstraint.activate([
            toolbarView.topAnchor.constraint(equalTo: rootView.topAnchor),
            toolbarView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            toolbarView.heightAnchor.constraint(equalToConstant: Self.barHeight),

            windowButtons.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor, constant: Self.barInset),
            windowButtons.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),
            windowButtons.widthAnchor.constraint(equalToConstant: WindowButtonsView.size.width),
            windowButtons.heightAnchor.constraint(equalToConstant: WindowButtonsView.size.height),

            barStart,
            titleLabel.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightToolbarStack.leadingAnchor, constant: -12),

            toolbarBottomLine.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor),
            toolbarBottomLine.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor),
            toolbarBottomLine.bottomAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            toolbarBottomLine.heightAnchor.constraint(equalToConstant: 1),

            rightToolbarStack.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor, constant: -Self.barInset),
            rightToolbarStack.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),

            preferredSearchW,
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 110),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 230),

            printButton.widthAnchor.constraint(equalToConstant: 32),
            printButton.heightAnchor.constraint(equalToConstant: 32),
            editToggleButton.heightAnchor.constraint(equalToConstant: 32),

            bodyContainer.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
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
            pdfView.leadingAnchor.constraint(equalTo: outlineView.trailingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor),
            pdfView.bottomAnchor.constraint(equalTo: viewStrip.topAnchor),

            viewStrip.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor),
            viewStrip.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor),
            viewStrip.bottomAnchor.constraint(equalTo: viewerContainer.bottomAnchor),
            viewStrip.heightAnchor.constraint(equalToConstant: Self.viewStripHeight),

            viewStack.leadingAnchor.constraint(equalTo: viewStrip.leadingAnchor, constant: Self.barInset),
            viewStack.centerYAnchor.constraint(equalTo: viewStrip.centerYAnchor),
            searchStack.leadingAnchor.constraint(greaterThanOrEqualTo: viewStack.trailingAnchor, constant: 12),
            searchStack.trailingAnchor.constraint(equalTo: viewStrip.trailingAnchor, constant: -Self.barInset),
            searchStack.centerYAnchor.constraint(equalTo: viewStrip.centerYAnchor),

            viewStripTopLine.topAnchor.constraint(equalTo: viewStrip.topAnchor),
            viewStripTopLine.leadingAnchor.constraint(equalTo: viewStrip.leadingAnchor),
            viewStripTopLine.trailingAnchor.constraint(equalTo: viewStrip.trailingAnchor),
            viewStripTopLine.heightAnchor.constraint(equalToConstant: 1),

            fallbackScrollView.topAnchor.constraint(equalTo: viewerContainer.topAnchor, constant: 12),
            fallbackScrollView.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor, constant: 12),
            fallbackScrollView.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor, constant: -12),
            fallbackScrollView.bottomAnchor.constraint(equalTo: viewStrip.topAnchor, constant: -12),

            statusLabel.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: viewerContainer.centerYAnchor),

            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
            retryButton.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor)
        ])

        applyColors()
        updatePageAndZoomStatus()
    }

    /// Says at the title that there is no document yet, and offers to make one.
    private func setupOnlyHereControls() {
        let label = NSTextField(labelWithString: "Nicht im Archiv")
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = RedesignTheme.textSecondary
        label.toolTip = "Dieses PDF gibt es nur in diesem Fenster. Ein Dokument wird erst daraus, wenn du es sicherst."
        label.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(label)
        onlyHereLabel = label

        let button = PillTextButton(title: "Als Dokument sichern …", style: .primary, height: 32)
        button.toolTip = "Als neues Dokument ins Archiv (⌘S)"
        button.isEnabled = false
        button.onClick = { [weak self] in self?.saveDocumentAction() }
        button.translatesAutoresizingMaskIntoConstraints = false
        rightToolbarStack.insertArrangedSubview(button, at: 0)
        saveDocumentButton = button

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: rightToolbarStack.leadingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    /// The title and what belongs to it make room for the tools.
    private func showTitleBar(_ isShown: Bool) {
        printButton.isHidden = !isShown
        titleLabel.isHidden = !isShown
        onlyHereLabel?.isHidden = !isShown
        saveDocumentButton?.isHidden = !isShown
    }

    // MARK: - Reading

    /// With less room the page would be too narrow next to a table of contents.
    private static let roomyWidth: CGFloat = 730

    private func setupReadingControls() {
        for (button, name, action) in [
            (outlineButton, "Inhaltsverzeichnis", #selector(outlineClicked)),
            (twoPagesButton, "Zwei Seiten nebeneinander", #selector(twoPagesClicked))
        ] {
            button.toolTip = name
            button.setAccessibilityLabel(name)
            button.target = self
            button.action = action
            button.isHidden = true
            button.translatesAutoresizingMaskIntoConstraints = false
            rightToolbarStack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalToConstant: 32).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateReadingControls), name: .paperlessTwoPagesDidChange, object: state
        )
    }

    private func setupOutline() {
        outlineView.wantsLayer = true
        outlineRightLine.wantsLayer = true
        outlineView.isHidden = true
        outlineList.onSelect = { [weak self] in self?.openSection($0) }
        pdfView.onSettled = { [weak self] in self?.arrive() }
        for view in [outlineList, outlineRightLine] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            outlineView.addSubview(view)
        }
        outlineView.translatesAutoresizingMaskIntoConstraints = false
        viewerContainer.addSubview(outlineView)
        resumeHint.onRestart = { [weak self] in
            guard let self = self, let first = self.pdfView.document?.page(at: 0) else { return }
            self.pdfView.go(to: first)
        }
        let hint = resumeHint.view
        hint.translatesAutoresizingMaskIntoConstraints = false
        viewerContainer.addSubview(hint)

        let width = outlineView.widthAnchor.constraint(equalToConstant: 0)
        outlineWidthConstraint = width
        NSLayoutConstraint.activate([
            width,
            outlineView.topAnchor.constraint(equalTo: viewerContainer.topAnchor),
            outlineView.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor),
            outlineView.bottomAnchor.constraint(equalTo: viewStrip.topAnchor),
            outlineList.topAnchor.constraint(equalTo: outlineView.topAnchor),
            outlineList.leadingAnchor.constraint(equalTo: outlineView.leadingAnchor),
            outlineList.trailingAnchor.constraint(equalTo: outlineView.trailingAnchor),
            outlineList.bottomAnchor.constraint(equalTo: outlineView.bottomAnchor),
            outlineRightLine.topAnchor.constraint(equalTo: outlineView.topAnchor),
            outlineRightLine.trailingAnchor.constraint(equalTo: outlineView.trailingAnchor),
            outlineRightLine.bottomAnchor.constraint(equalTo: outlineView.bottomAnchor),
            outlineRightLine.widthAnchor.constraint(equalToConstant: 1),
            hint.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: pdfView.bottomAnchor, constant: -20)
        ])
    }

    /// There is room for two pages side by side.
    private(set) var canBeTwoUp = false

    /// Buttons, table of contents and two pages, as far as the window has room and nothing is edited.
    @objc private func updateReadingControls() {
        guard !isCleared else { return }
        let width = rootView.bounds.width
        let isRoomy = !isInEditMode && width >= Self.roomyWidth
        let showsOutline = isRoomy && isOutlineOpen && !outline.isEmpty

        outlineButton.setIsHidden(!isRoomy || outline.isEmpty)
        outlineButton.isActiveState = showsOutline
        outlineButton.setAccessibilityValue(showsOutline ? "Ein" : "Aus")
        outlineView.setIsHidden(!showsOutline)
        let outlineWidth = showsOutline ? OutlineListView.width : 0
        if outlineWidthConstraint?.constant != outlineWidth { outlineWidthConstraint?.constant = outlineWidth }

        canBeTwoUp = isRoomy && !pdfView.isHidden
            && TwoPageLayout.fits(width: width - outlineWidth, pageCount: pdfView.document?.pageCount ?? 0)
        twoPagesButton.setIsHidden(!canBeTwoUp)
        twoPagesButton.isActiveState = state.showsTwoPages
        twoPagesButton.setAccessibilityValue(state.showsTwoPages ? "Ein" : "Aus")
        let showsTwoPages = canBeTwoUp && state.showsTwoPages
        guard pdfView.document != nil, pdfView.isTwoUp != showsTwoPages else { return }
        let wasRearranging = isRearranging
        isRearranging = true
        pdfView.setTwoUp(showsTwoPages)
        isRearranging = wasRearranging
        arrive()
    }

    /// Only documents have one.
    private var readingBookmark: ReadingBookmark? { paperlessDocument.flatMap { state.reading.bookmark(for: $0.id) } }

    /// Goes to the page where reading stopped, and from here on every page is noted.
    private func beginReading(_ document: PDFDocument) {
        let mark = readingBookmark
        let start = mark?.startPage(of: document.pageCount)
        // The pages get their size first, which would move them again.
        rootView.layoutSubtreeIfNeeded()
        pdfView.layoutDocumentView()
        if let start = start, let page = document.page(at: start - 1) {
            pdfView.go(to: page)
            if !hasExplainedStart { resumeHint.show(page: start) }
        }
        hasExplainedStart = true
        mark?.open(page: start ?? 1, of: document.pageCount)
        bookmark = mark
        endWatcher.begin()
        arrive()
    }

    /// This page is in view without anybody having turned to it.
    private func arrive() {
        if let page = pdfView.pageRead { bookmark?.arrive(at: page, of: pdfView.document?.pageCount ?? 1) }
        noteReading()
    }

    /// Pages may be missing or moved while editing, so only reading counts.
    private func noteReading() {
        guard !isInEditMode, !isRearranging, let document = pdfView.document,
              let page = pdfView.currentPageNumber else { return }
        outlineList.setCurrentRow(outlineSelection.row(in: outline, page: page))
        if !pdfView.isSettling { bookmark?.read(page: pdfView.pageRead ?? page, of: document.pageCount) }
    }

    private func stopReading() {
        bookmark = nil
        resumeHint.hide()
        showOutline([])
    }

    private func showOutline(_ entries: [OutlineEntry]) {
        outline = entries
        outlineSelection = OutlineSelection()
        outlineList.show(entries)
    }

    private func openSection(_ row: Int) {
        guard outline.indices.contains(row), let page = outline[row].page, let landing = pdfView.go(to: outline[row]) else { return }
        resumeHint.hide()
        outlineSelection.click(row, page: page, landing: landing)
        noteReading()
    }

    @objc private func outlineClicked() {
        isOutlineOpen.toggle()
        updateReadingControls()
    }

    @objc private func twoPagesClicked() { state.showsTwoPages.toggle() }

    /// The window is in its place. While editing it is wider than the user has made it.
    func rememberFrame() {
        guard let window = window else { return }
        frameKeeper = WindowFrameKeeper(window, kind: .pdf) { [weak self] in self?.isInEditMode != false }
    }

    func windowDidResize(_ notification: Notification) { updateReadingControls() }

    /// For the check in the demo.
    var demoReading: (page: Int?, hint: String?, isTwoUp: Bool, lines: Int, currentLine: Int?) {
        (pdfView.currentPageNumber, resumeHint.isVisible ? resumeHint.view.text : nil, pdfView.isTwoUp, outline.count, outlineList.currentRow)
    }
    /// Which of the two buttons are there, and whether the bars still have room for everything.
    var demoReadingButtons: (outline: Bool, twoPages: Bool, fits: Bool) {
        window?.layoutIfNeeded()
        return (!outlineButton.isHidden, !twoPagesButton.isHidden, demoBarsFit)
    }
    func toggleOutlineForDemo() { outlineClicked() }
    func openSectionForDemo(_ row: Int) { openSection(row) }
    /// The end of the document with pages so low that the last one stays below the middle.
    func showEndForDemo() {
        pdfView.autoScales = false
        pdfView.scaleFactor = 0.35
        guard let document = pdfView.document, let last = document.page(at: document.pageCount - 1) else { return }
        pdfView.go(to: PDFDestination(page: last, at: Self.topLeft(of: last)))
    }
    func leaveEditModeForDemo() { if isInEditMode { leaveEditMode() } }

    // MARK: - Lazy Editor UI Setup (Only created on first click of "Bearbeiten")

    private func buildEditorUIIfNeeded() {
        guard !isEditorUIBuilt else { return }
        isEditorUIBuilt = true

        // 1. Editor Toolbar (Undo/Redo · Tools · Color, size · Save actions)
        let toolbar = PDFEditorToolbarView()
        toolbar.onTool = { [weak self] in self?.selectTool($0) }
        toolbar.onColor = { [weak self] in self?.selectColor($0) }
        toolbar.onTextSize = { [weak self] in self?.selectTextSize($0) }
        toolbar.onDelete = { [weak self] in self?.deleteSelectedAnnotation() }
        toolbar.onUndo = { [weak self] in self?.performUndo() }
        toolbar.onRedo = { [weak self] in self?.performRedo() }
        toolbar.onSave = { [weak self] in self?.saveDocumentAction() }
        toolbar.onSaveWithName = { [weak self] in self?.askForVersionName() }
        toolbar.onSaveAsNew = { [weak self] in self?.showSaveSheet() }
        toolbar.onSaveAsFile = { [weak self] in self?.exportPDF() }
        editorToolbar = toolbar

        // 2. Left Page Thumbnail Sidebar (Select All · Rotate · Reorder · Split · Delete + Drag-Drop List)
        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        editorSidebarView.addSubview(headerView)

        let headerLine = NSView()
        headerLine.wantsLayer = true
        headerLine.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(headerLine)
        sidebarHeaderLine = headerLine

        // The tools take the place of the title in the bar.
        let titleLbl = NSTextField(labelWithString: "")
        titleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLbl.textColor = RedesignTheme.textPrimary
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLbl)
        sidebarTitleLabel = titleLbl
        showTitle()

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
            headerView.heightAnchor.constraint(equalToConstant: 92),

            titleLbl.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 10),
            titleLbl.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: headerView.trailingAnchor, constant: -10),

            infoLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 8),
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

        let passwordRow = FormFieldView(passwordField, placeholder: "Passwort eingeben", accessibilityLabel: "Passwort des PDFs")
        passwordField.delegate = self
        passwordField.target = self
        passwordField.action = #selector(unlockClicked)
        stack.addArrangedSubview(passwordRow)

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

            passwordRow.widthAnchor.constraint(equalToConstant: 256)
        ])
    }

    private func applyColors() {
        let appearance = rootView.effectiveAppearance
        let surface = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        let subtle = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        let sidebarBg = RedesignTheme.resolveCGColor(RedesignTheme.bgSidebarSolid, for: appearance)

        // One ground for everything around the page; the white groups stand out on it.
        toolbarView.layer?.backgroundColor = sidebarBg
        toolbarBottomLine.layer?.backgroundColor = subtle
        viewStrip.layer?.backgroundColor = sidebarBg
        viewStripTopLine.layer?.backgroundColor = subtle
        editorSidebarView.layer?.backgroundColor = sidebarBg
        editorSidebarRightLine.layer?.backgroundColor = subtle
        outlineView.layer?.backgroundColor = sidebarBg
        outlineRightLine.layer?.backgroundColor = subtle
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
            toastBanner.onUndo = { [weak self] in self?.state.undoToastStep() }
            toastBanner.translatesAutoresizingMaskIntoConstraints = false
            viewerContainer.addSubview(toastBanner)
            NSLayoutConstraint.activate([
                toastBanner.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor),
                toastBanner.leadingAnchor.constraint(greaterThanOrEqualTo: viewerContainer.leadingAnchor, constant: 16),
                toastBanner.topAnchor.constraint(equalTo: viewerContainer.topAnchor, constant: 10)
            ])
            toastPresenter = FadingPresenter(toastBanner, travel: CGPoint(x: 0, y: 14))
        }
        toastBanner.show(message: message, isError: state.toastIsError, offersUndo: state.toastStep != nil)
        toastPresenter?.setVisible(true)
    }

    // MARK: - Edit Mode Lifecycle

    @objc private func editToggleClicked() {
        if isInEditMode, mergedPDF != nil, !hasSplits {
            keepChanges()
        } else if isInEditMode {
            resolveChanges { [weak self] isResolved in
                if isResolved, self?.isInEditMode == true { self?.leaveEditMode() }
            }
        } else {
            enterEditMode()
        }
    }

    private func enterEditMode() {
        guard isEditablePDF, let source = originalPDFDocument, !source.isLocked, openedSource != nil else { return }
        buildEditorUIIfNeeded()

        let page = currentPageIndex
        isInEditMode = true
        resumeHint.hide()
        // Quiet, as saving is what stands out here.
        editToggleButton.image = VectorIcons.icon(.check, size: 13, template: true)
        editToggleButton.setTitle("Fertig")
        editToggleButton.toolTip = "Bearbeiten beenden"
        editToggleButton.setAccessibilityLabel("Bearbeiten beenden")
        makeRoomForEditor()
        showTitleBar(false)
        showEditorToolbar()
        editorSidebarView.isHidden = false
        editorSidebarWidthConstraint?.constant = Self.editorSidebarWidth
        selectTool(.select)
        // The tools work on one page below the other.
        updateReadingControls()
        startEditing(atPage: page)
        window?.recalculateKeyViewLoop()
        window?.makeFirstResponder(pdfView)
    }

    private func showEditorToolbar() {
        guard let toolbar = editorToolbar else { return }
        toolbarView.addSubview(toolbar)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: toolbarView.topAnchor),
            toolbar.bottomAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            toolbar.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: rightToolbarStack.leadingAnchor, constant: -8)
        ])
    }

    private func showTitle() {
        for label in [titleLabel, sidebarTitleLabel].compactMap({ $0 }) {
            label.setText(displayTitle)
            label.toolTip = displayTitle
        }
    }

    /// Page previews and tools need more width than reading.
    private func makeRoomForEditor() {
        guard let window = window else { return }
        window.minSize = Self.editingSize
        let width = Self.comfortableEditingWidth
        guard window.frame.width < width else { return }
        var frame = window.frame
        frame.origin.x -= (width - frame.width) / 2
        frame.size.width = width
        if let visible = window.screen?.visibleFrame {
            frame.size.width = max(window.minSize.width, min(frame.width, visible.width))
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
        let snapshot = PDFEditorSnapshot(arrangement: PageArrangement(rotations: rotations))
        openedSnapshot = snapshot
        editorHistory = PDFEditorHistory(initial: snapshot)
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

    /// There is no document that could get a new version, so nothing has to be asked: the PDF in this window
    /// becomes what was made of it.
    private func keepChanges() {
        pdfView.commitText()
        guard !isSaving else { return }
        guard let snapshot = editorHistory?.current, snapshot != openedSnapshot, let worker = pageWorker else {
            return leaveEditMode()
        }
        // It may already be in a file as it is.
        let isUnsaved = hasUnsavedChanges
        setSaving(true, Self.isMakingPDF)
        worker.makeData(for: snapshot) { [weak self] files in
            Self.loaderQueue.async { [weak self] in
                let changed = files?.first.flatMap { PDFDocument(data: $0) }
                let contents = changed?.outlineEntries() ?? []
                DispatchQueue.main.async {
                    guard let self = self, !self.isCleared else { return }
                    guard let data = files?.first, let pdf = changed, pdf.pageCount > 0 else {
                        return self.finishSaving(error: "Das PDF konnte nicht erzeugt werden.")
                    }
                    self.originalPDFDocument = pdf
                    self.openedSource = .data(data)
                    self.showOutline(contents)
                    self.isWorthSaving = isUnsaved
                    self.leaveEditMode()
                    self.finishSaving()
                }
            }
        }
    }

    private func leaveEditMode() {
        let index = currentPageIndex
        isRearranging = true
        isInEditMode = false
        pdfView.editorDocument = nil
        cancelPreviews()
        previewCache.removeAllObjects()
        pageWorker = nil
        editorHistory = nil
        openedSnapshot = nil
        editorDocument = nil
        interruptedUpload = nil
        saveStatus = nil
        window?.isDocumentEdited = isWorthSaving
        window?.minSize = Self.readingSize

        // Out of the window with it: it would keep the window as wide as the tools need.
        editorToolbar?.removeFromSuperview()
        showTitleBar(true)
        editorSidebarView.isHidden = true
        editorSidebarWidthConstraint?.constant = 0
        editToggleButton.image = VectorIcons.icon(.edit, size: 13.5, template: true)
        editToggleButton.setTitle("Bearbeiten")
        editToggleButton.toolTip = "PDF bearbeiten (Seiten und Anmerkungen)"
        editToggleButton.setAccessibilityLabel("PDF bearbeiten")

        setViewerDocument(originalPDFDocument) { document in
            document.page(at: max(0, min(index, document.pageCount - 1))).map { PDFDestination(page: $0, at: Self.topLeft(of: $0)) }
        }
        updateReadingControls()
        isRearranging = false
        // Where the last change was made is not where reading stopped, unless somebody goes on from there.
        arrive()
        updatePageAndZoomStatus()
        window?.recalculateKeyViewLoop()
        // The tool that had the keyboard may be gone.
        window?.makeFirstResponder(pdfView)
        forgetSentVersion(isSaved: true)
        if hasNewerFile, !isCleared { showNewerFile() }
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
        updateEditorToolbarStates()
    }

    private func selectColor(_ color: PDFAnnotationColor) {
        pdfView.pickColor(color)
        updateEditorToolbarStates()
    }

    private func selectTextSize(_ size: Double) {
        state.preferences.pdfTextSize = size
        pdfView.pickTextSize(size)
        updateEditorToolbarStates()
    }

    /// Color and size of the text being written, of the selected annotation, or of what comes next.
    private var shownStyle: (color: PDFAnnotationColor?, size: Double?) {
        if let open = pdfView.openTextStyle { return (open.color, open.size) }
        if let selected = pdfView.selectedRecord { return (selected.color, selected.fontSize) }
        switch pdfView.activeTool {
        case .select: return (nil, nil)
        case .freeText: return (pdfView.activeColor, pdfView.activeTextSize)
        case .highlight, .underline, .ink, .square: return (pdfView.activeColor, nil)
        }
    }

    private func deleteSelectedAnnotation() {
        guard let id = pdfView.selectedAnnotationID else { return }
        deleteAnnotation(id: id)
    }

    // MARK: - Edit Menu (Tools)

    var activeTool: PDFEditorTool? { isInEditMode ? pdfView.activeTool : nil }
    var canUseTools: Bool { isInEditMode && !isSaving && window?.attachedSheet == nil }
    var canChangeTextSize: Bool { canUseTools && shownStyle.size != nil }
    var canToggleEditing: Bool { editToggleButton.isEnabled && window?.attachedSheet == nil }

    func chooseTool(_ tool: PDFEditorTool) {
        if canUseTools { selectTool(tool) }
    }

    func changeTextSize(larger: Bool) {
        guard canUseTools, let size = shownStyle.size else { return }
        selectTextSize(PDFTextNote.size(from: size, larger: larger))
    }

    func toggleEditing() {
        if canToggleEditing { editToggleClicked() }
    }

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

    /// What the buttons below the page previews and the main menu do with the selected pages.
    enum PageCommand: Int, CaseIterable {
        case selectAll, rotateLeft, rotateRight, moveUp, moveDown, split, delete
    }

    func canPerform(_ command: PageCommand) -> Bool {
        guard canUseTools, let count = editorHistory?.current.arrangement.pages.count else { return false }
        return isAvailable(command, selected: selectedPageIndices, of: count)
    }

    private func isAvailable(_ command: PageCommand, selected: [Int], of count: Int) -> Bool {
        guard !isSaving else { return false }
        switch command {
        case .selectAll: return selected.count < count
        case .rotateLeft, .rotateRight: return !selected.isEmpty
        case .moveUp: return !selected.isEmpty && selected.first != 0
        case .moveDown: return !selected.isEmpty && selected.last != count - 1
        case .split: return selected.contains { $0 < count - 1 }
        case .delete: return !selected.isEmpty && selected.count < count
        }
    }

    /// The document is divided after all selected pages.
    var isSplitAfterSelection: Bool {
        editorHistory?.current.arrangement.splitsAfterAll(selectedPageIndices) == true
    }

    func perform(_ command: PageCommand) {
        guard canPerform(command) else { return }
        switch command {
        case .selectAll: selectAllPages()
        case .rotateLeft: rotateLeftClicked()
        case .rotateRight: rotateRightClicked()
        case .moveUp: movePageUpClicked()
        case .moveDown: movePageDownClicked()
        case .split: toggleSplitClicked()
        case .delete: deletePagesClicked()
        }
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
        let hasSplits = partCount > 1
        func isAvailable(_ command: PageCommand) -> Bool { self.isAvailable(command, selected: selected, of: count) }

        let pages = count == 1 ? "1 Seite" : "\(count) Seiten"
        sidebarInfoLabel?.setText(hasSplits ? "\(pages) · \(partCount) Teile" : pages)
        sidebarSelectAllButton?.isEnabled = isAvailable(.selectAll)
        sidebarRotateLeftButton?.isEnabled = isAvailable(.rotateLeft)
        sidebarRotateRightButton?.isEnabled = isAvailable(.rotateRight)
        sidebarMoveUpButton?.isEnabled = isAvailable(.moveUp)
        sidebarMoveDownButton?.isEnabled = isAvailable(.moveDown)
        sidebarSplitButton?.isEnabled = isAvailable(.split)
        sidebarSplitButton?.isActiveState = arrangement.splitsAfterAll(selected)
        sidebarDeletePageButton?.isEnabled = isAvailable(.delete)

        pdfView.acceptsEdits = !isSaving
        let style = shownStyle
        editorToolbar?.show(PDFEditorToolbarView.State(
            tool: pdfView.activeTool, color: style.color, textSize: style.size,
            hasSelection: pdfView.selectedAnnotationID != nil, canUndo: canUndo, canRedo: canRedo,
            canEdit: !isSaving, canSave: hasSomethingToSave, canSaveAsNew: !isSaving && sentVersion == nil,
            partCount: partCount, isOnlyHere: mergedPDF != nil, status: saveStatus ?? processingStatus
        ))
    }

    // MARK: - Saving

    private static let isMakingPDF = PDFEditorToolbarView.Status(
        text: "PDF wird erzeugt …", detail: "Das PDF wird erzeugt", isBusy: true
    )
    private static let isSavedNow = PDFEditorToolbarView.Status(text: "Version gesichert", detail: "Als neue Version gesichert")

    private static func isUploading(part: Int = 1, of count: Int = 1) -> PDFEditorToolbarView.Status {
        count > 1
            ? PDFEditorToolbarView.Status(
                text: "Teil \(part) von \(count) …", detail: "Teil \(part) von \(count) wird hochgeladen", isBusy: true
            )
            : PDFEditorToolbarView.Status(text: "Wird hochgeladen …", detail: "Das PDF wird hochgeladen", isBusy: true)
    }

    private func askForVersionName() {
        pdfView.commitText()
        guard canSave, editorHistory?.current.arrangement.hasSplits == false else { return }
        let field = TextValueView(
            placeholder: "z. B. Seite 3 entfernt", accessibilityLabel: "Name der Version", style: .pill
        )
        field.show(versionName)
        field.heightAnchor.constraint(equalToConstant: ChoiceButton.pillHeight).isActive = true
        ConfirmDialog.ask(ConfirmDialog.Question(
            title: "Neue Version sichern",
            message: "Der Name steht in der Versionsliste. Ohne Namen heißt die Version „Bearbeitet“. Das Original bleibt erhalten.",
            confirmTitle: "Sichern", icon: .save
        ), contents: ConfirmContents(rows: [field], firstField: field.field), in: window) { [weak self] answer in
            guard let self = self, answer == .confirm else { return }
            self.versionName = field.text
            self.saveAsNewVersion(label: field.text)
        }
    }

    /// `completion` gets `true` only after the server has made the version the current file.
    private func saveAsNewVersion(label: String = "", replacingNewer: Bool = false, completion: ((Bool) -> Void)? = nil) {
        pdfView.commitText()
        guard !isSaving, let document = paperlessDocument, let worker = pageWorker, let snapshot = editorHistory?.current,
              !snapshot.arrangement.hasSplits else {
            completion?(false)
            return
        }
        guard sentVersion == nil else {
            nextSave = (label, (nextSave?.completions ?? []) + [completion].compactMap { $0 })
            updateEditorToolbarStates()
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
                self.saveAsNewVersion(label: label, replacingNewer: true, completion: completion)
            }
            return
        }
        // From here on it means a change from elsewhere that comes in between.
        hasNewerFile = false
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        setSaving(true, Self.isMakingPDF)
        worker.makeData(for: snapshot) { [weak self] files in
            guard let self = self, !self.isCleared else {
                completion?(false)
                return
            }
            guard let data = files?.first else {
                if replacingNewer { self.hasNewerFile = true }
                self.finishSaving(error: "Das PDF konnte nicht erzeugt werden.")
                completion?(false)
                return
            }
            self.setSaving(true, Self.isUploading())
            let version = SentVersion(data: data, replacesNewer: replacingNewer)
            self.state.uploadDocumentVersion(
                documentId: document.id,
                data: data,
                fileName: FilenameBuilder.suggestedFilename(for: document),
                mimeType: "application/pdf",
                versionLabel: label.isEmpty ? "Bearbeitet" : label,
                pageCount: snapshot.arrangement.pages.count,
                origin: self.origin,
                onProcessed: { [weak self] in self?.versionWasProcessed(version, $0) ?? false }
            ) { [weak self] result in
                guard let self = self, !self.isCleared else {
                    completion?(false)
                    return
                }
                if case .failure(let error) = result {
                    if replacingNewer { self.hasNewerFile = true }
                    self.finishSaving(error: error.userMessage)
                    completion?(false)
                    return
                }
                self.sentVersion = version
                self.editorHistory?.markSent(snapshot)
                if let completion = completion { self.afterProcessing.append(completion) }
                self.finishSaving()
            }
        }
    }

    private var processingStatus: PDFEditorToolbarView.Status? {
        guard sentVersion != nil else { return nil }
        return nextSave == nil
            ? PDFEditorToolbarView.Status(
                text: "Wird verarbeitet …", detail: "Der Server verarbeitet die neue Version. Du kannst weiterarbeiten.", isBusy: true
            )
            : PDFEditorToolbarView.Status(
                text: "Wartet auf Server …",
                detail: "Die neueren Änderungen werden gesichert, sobald der Server mit der vorigen Version fertig ist.", isBusy: true
            )
    }

    /// Returns whether a failure was shown here.
    private func versionWasProcessed(_ version: SentVersion, _ result: Result<Void, PaperlessAPIError>) -> Bool {
        guard !isCleared else { return false }
        guard sentVersion === version else {
            // The editor was left meanwhile, so for this window it is a file from elsewhere.
            if case .success = result { newFileArrived() }
            return false
        }
        switch result {
        case .success:
            Self.loaderQueue.async { [weak self] in
                let saved = PDFDocument(data: version.data)
                let contents = saved?.outlineEntries() ?? []
                DispatchQueue.main.async { self?.adopt(version, opened: saved, contents: contents) }
            }
            return true
        case .failure(let error):
            if version.replacesNewer { hasNewerFile = true }
            editorHistory?.finishSending(isSaved: false)
            forgetSentVersion(isSaved: false)
            updateEditedState()
            var message = "Der Server hat die neue Version nicht übernommen: \(error.userMessage)"
            if case .http(let status, _) = error, status == 403 || status == 408 {
                // It may be there all the same.
                message = "\(error.userMessage) Ob die neue Version angekommen ist, siehst du in der Versionsliste."
            } else if error == .cancelled {
                message = "Die Verbindung wurde getrennt. Ob die neue Version angekommen ist, siehst du in der Versionsliste."
            }
            ConfirmDialog.tell(
                "Noch nicht gesichert", message: "\(message)\n\nDeine Änderungen sind noch in diesem Fenster.",
                icon: .warning, in: window
            )
            return window?.isKeyWindow == true || window?.attachedSheet?.isKeyWindow == true
        }
    }

    /// The new version is what the document consists of now. Editing goes on from where it is.
    private func adopt(_ version: SentVersion, opened saved: PDFDocument?, contents: [OutlineEntry]) {
        guard !isCleared else { return }
        guard sentVersion === version else {
            newFileArrived()
            return
        }
        if let saved = saved, saved.pageCount > 0 {
            originalPDFDocument = saved
            openedSource = .data(version.data)
            showOutline(contents)
        } else {
            hasNewerFile = true
        }
        editorHistory?.finishSending(isSaved: true)
        versionName = ""
        let waiting = afterProcessing, next = nextSave
        sentVersion = nil
        afterProcessing = []
        nextSave = nil
        if !isSaving { finishSaving(Self.isSavedNow) }
        updateEditedState()

        if let next = next {
            func finish(_ isSaved: Bool) { next.completions.forEach { $0(isSaved) } }
            if hasUnsentChanges { saveAsNewVersion(label: next.label, completion: finish) } else { finish(true) }
        }
        waiting.forEach { $0(true) }
        if hasNewerFile, !isCleared, !isSaving, !hasUnsavedChanges { showNewerFile() }
    }

    /// The result does not matter any more, or there is none. Goes on with whoever waited for it.
    private func forgetSentVersion(isSaved: Bool) {
        sentVersion = nil
        let waiting = afterProcessing + (nextSave?.completions ?? [])
        afterProcessing = []
        nextSave = nil
        waiting.forEach { $0(isSaved) }
    }

    /// One PDF for each part, with all changes. While nothing is edited, it is the one that is open.
    private func makeFiles(of snapshot: PDFEditorSnapshot?, completion: @escaping ([Data]?) -> Void) {
        if let snapshot = snapshot, let worker = pageWorker {
            worker.makeData(for: snapshot, completion: completion)
        } else if case .data(let data)? = openedSource {
            completion([data])
        } else {
            completion(nil)
        }
    }

    /// Writes the PDF that is only here into a file, as it looks right now.
    func exportPDF() {
        pdfView.commitText()
        guard mergedPDF != nil, canExport else { return }
        saveAsFile { _ in }
    }

    /// The way out while the server does not take the changes. The document itself stays as it is there.
    private func saveAsFile(completion: @escaping (Bool) -> Void) {
        guard !isSaving, let window = window, isInEditMode || mergedPDF != nil else {
            completion(false)
            return
        }
        let snapshot = editorHistory.map { history -> PDFEditorSnapshot in
            var whole = history.current
            whole.arrangement.clearSplits()
            return whole
        }
        let panel = NSSavePanel()
        if let document = paperlessDocument {
            let name = FilenameBuilder.suggestedFilename(for: document) as NSString
            panel.nameFieldStringValue = "\(name.deletingPathExtension) (bearbeitet).pdf"
        } else if let merge = mergedPDF?.merge {
            panel.nameFieldStringValue = merge.fileName
        }
        panel.allowedFileTypes = ["pdf"]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self = self, !self.isCleared, response == .OK, let target = panel.url else {
                completion(false)
                return
            }
            self.setSaving(true, Self.isMakingPDF)
            self.makeFiles(of: snapshot) { files in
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
                            if self.mergedPDF != nil { self.noteFile(with: snapshot) }
                            self.finishSaving(PDFEditorToolbarView.Status(text: "Datei gesichert", detail: "Als Datei gesichert"))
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

    /// What is only here is in a file now, so it is not lost with this window.
    private func noteFile(with snapshot: PDFEditorSnapshot?) {
        isWorthSaving = false
        if let snapshot = snapshot {
            editorHistory?.markSent(snapshot)
            editorHistory?.finishSending(isSaved: true)
        }
        updateEditedState()
        // While editing, the toolbar says it.
        if !isInEditMode { state.showToast("Als Datei gesichert.") }
    }

    @objc private func showSaveSheet() {
        pdfView.commitText()
        guard !isSaving, let window = window, window.attachedSheet == nil, sentVersion == nil else { return }
        let partCount = editorSplitPartCount
        let sheet: DialogController
        if let merge = mergedPDF?.merge {
            sheet = MergedPDFSaveSheetController(merge, splitPartCount: partCount) { [weak self] in self?.saveMerged($0) }
        } else if let document = paperlessDocument, isInEditMode {
            let title = document.displayTitle
            sheet = PDFEditorSaveSheetController(
                documentID: document.id,
                defaultTitle: partCount > 1 ? title : "\(title) (bearbeitet)",
                splitPartCount: partCount,
                previous: interruptedUpload?.snapshot == editorHistory?.current ? interruptedUpload?.options : nil,
                onConfirm: { [weak self] options in self?.uploadNewDocuments(options) }
            )
        } else {
            return
        }
        activeSaveSheet = sheet
        sheet.present(from: window) { [weak self] in self?.activeSaveSheet = nil }
    }

    /// What was entered is suggested again if it does not work.
    private func saveMerged(_ merge: DocumentMerge) {
        guard !isSaving, mergedPDF != nil else { return }
        mergedPDF?.merge = merge
        window?.title = displayTitle
        showTitle()
        // From now on it must not get lost without a word.
        isWorthSaving = true
        updateEditedState()
        uploadNewDocuments(PDFEditorNewDocumentOptions(
            baseTitle: merge.title, detailsID: merge.detailsID, deleteOriginal: merge.deletesOriginals
        ))
    }

    /// For the end of a message about what went wrong.
    private var whatIsLeft: String {
        mergedPDF == nil ? "Das Original ist unverändert." : "Das PDF ist noch in diesem Fenster."
    }

    private func uploadNewDocuments(_ options: PDFEditorNewDocumentOptions) {
        guard !isSaving, sentVersion == nil, isInEditMode || mergedPDF != nil else { return }
        let snapshot = editorHistory?.current
        var finished: [String] = []
        if let interrupted = interruptedUpload, interrupted.snapshot == snapshot, interrupted.options == options {
            finished = interrupted.taskIds
        }
        interruptedUpload = nil
        setSaving(true, Self.isMakingPDF)
        func upload(detailsOf document: PaperlessDocument?) {
            makeFiles(of: snapshot) { [weak self] files in
                guard let self = self, !self.isCleared else { return }
                guard let files = files else {
                    self.finishSaving(error: "Das PDF konnte nicht erzeugt werden.")
                    return
                }
                self.uploadPart(
                    finished.count, of: files, detailsOf: document, snapshot: snapshot, options: options, taskIds: finished
                )
            }
        }
        guard let detailsID = options.detailsID else { return upload(detailsOf: nil) }
        // This window may have been open for long, and a list entry says nothing about own fields.
        state.fetchFullDocument(id: detailsID) { [weak self] result in
            guard let self = self, !self.isCleared else { return }
            switch result {
            case .success(let document): upload(detailsOf: document)
            case .failure(let error):
                self.finishSaving(error: "Die Metadaten ließen sich nicht laden: \(error.userMessage)\n\n\(self.whatIsLeft)")
            }
        }
    }

    /// One part after the other, so that the documents keep their order and a failure is clear.
    private func uploadPart(
        _ index: Int, of files: [Data], detailsOf document: PaperlessDocument?, snapshot: PDFEditorSnapshot?,
        options: PDFEditorNewDocumentOptions, taskIds: [String]
    ) {
        guard index < files.count else {
            if mergedPDF == nil {
                finishNewDocuments(options: options, archiveNumber: document?.archiveSerialNumber, taskIds: taskIds)
            } else {
                finishMerged(detailsOf: document, taskIds: taskIds)
            }
            return
        }
        let isSplit = files.count > 1
        setSaving(true, Self.isUploading(part: index + 1, of: files.count))

        let title = isSplit ? "\(options.baseTitle) – Teil \(index + 1)" : options.baseTitle
        let name = FilenameBuilder.sanitize(isSplit ? title : mergedPDF?.merge.fileName ?? title)
        let fields = document.map { PostDocumentFields(title: title, detailsOf: $0) } ?? PostDocumentFields(title: title)

        state.uploadFileData(
            data: files[index],
            fileName: name.lowercased().hasSuffix(".pdf") ? name : "\(name).pdf",
            mimeType: "application/pdf",
            fields: fields,
            pageCount: snapshot?.arrangement.splitParts()[index].count ?? originalPDFDocument?.pageCount
        ) { [weak self] result in
            guard let self = self, !self.isCleared else { return }
            switch result {
            case .success(let taskId):
                self.uploadPart(
                    index + 1, of: files, detailsOf: document, snapshot: snapshot, options: options, taskIds: taskIds + [taskId]
                )
            case .failure(let error):
                if index > 0 { self.interruptedUpload = (snapshot, options, taskIds) }
                let done = index > 0
                    ? "\n\n\(index) von \(files.count) Teilen sind schon hochgeladen. Ein neuer Versuch macht mit Teil \(index + 1) weiter."
                    : ""
                self.finishSaving(error: "\(error.userMessage)\(done)\n\n\(self.whatIsLeft)")
            }
        }
    }

    /// Now it is a document, or several. The rest goes on without this window.
    private func finishMerged(detailsOf document: PaperlessDocument?, taskIds: [String]) {
        guard var pdf = mergedPDF else { return }
        // Lists may leave out the archive number.
        if let document = document { pdf.merge.complete(with: document) }
        isWorthSaving = false
        state.finishMerge(pdf.merge, mark: pdf.mark, taskIDs: taskIds)
        close()
    }

    private func finishNewDocuments(options: PDFEditorNewDocumentOptions, archiveNumber: Int?, taskIds: [String]) {
        let count = taskIds.count
        let done = count > 1 ? "Dokument in \(count) neue Dokumente geteilt" : "Als neues Dokument gesichert"
        // The new documents were made from the former version, so the newer one exists nowhere else.
        guard options.deleteOriginal, !hasNewerFile, let original = paperlessDocument else {
            // This window goes on with the original.
            startEditing(atPage: currentPageIndex)
            finishSaving(
                PDFEditorToolbarView.Status(text: count > 1 ? "\(count) neue Dokumente" : "Gesichert", detail: done), announces: false
            )
            state.showToast(options.deleteOriginal
                ? "\(done). Das Original bleibt erhalten, weil es davon inzwischen eine neuere Version gibt." : "\(done).")
            if hasNewerFile, !isCleared, !isSaving, !hasUnsavedChanges { showNewerFile() }
            return
        }
        // The server may take minutes, so this goes on without the window. Until then the original stays.
        let state = self.state
        state.showToast("\(done). Das Original kommt nach der Verarbeitung in den Papierkorb.")
        state.deleteOriginal(id: original.id, archiveNumber: archiveNumber, after: taskIds) { [weak state] result in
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

    private func setSaving(_ saving: Bool, _ status: PDFEditorToolbarView.Status? = nil) {
        isSaving = saving
        editToggleButton.isEnabled = !saving && isEditablePDF
        saveDocumentButton?.isEnabled = hasSomethingToSave
        saveDocumentButton?.setTitle(saving ? "Wird gesichert …" : "Als Dokument sichern …")
        saveStatus = status
        updateEditorToolbarStates()
    }

    /// - Parameter announces: Without a message that is read out anyway, VoiceOver hears of the status.
    private func finishSaving(_ status: PDFEditorToolbarView.Status? = nil, announces: Bool = true, error: String? = nil) {
        setSaving(false, status)
        if let status = status {
            if announces {
                NSAccessibility.post(element: window ?? rootView, notification: .announcementRequested, userInfo: [
                    .announcement: status.detail, .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self = self, !self.isSaving, self.saveStatus == status else { return }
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
        guard !isCleared, let document = paperlessDocument, notification.userInfo?["documentId"] as? Int == document.id,
              notification.userInfo?["origin"] as? UUID != origin else { return }
        newFileArrived()
    }

    private func newFileArrived() {
        guard !isSaving, !hasUnsavedChanges else {
            hasNewerFile = true
            state.showToast(
                "Im PDF-Fenster von „\(displayTitle)“ sind noch Änderungen an der vorigen Version.", isError: true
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
        stopReading()
        passwordCard.isHidden = true
        pdfView.document = nil
        updateReadingControls()
        pdfView.isHidden = false
        fallbackScrollView.isHidden = true
        statusLabel.isHidden = false
        statusLabel.stringValue = "Dokument wird geladen …"
        printButton.isEnabled = false
        editToggleButton.isEnabled = false
        editToggleButton.toolTip = "Dokument wird geladen …"

        guard let document = paperlessDocument else {
            guard let data = mergedPDF?.data else { return }
            Self.loaderQueue.async { [weak self] in
                let loaded = PDFDocument(data: data).map { PreviewContent.pdf($0, outline: $0.outlineEntries()) }
                DispatchQueue.main.async {
                    guard let self = self, !self.isCleared, self.loadGeneration == generation else { return }
                    self.openedSource = .data(data)
                    self.display(loaded ?? .unsupported)
                }
            }
            return
        }
        DragFileManager.shared.ensureLocalFile(for: document, state: state) { [weak self] result in
            guard let self = self, !self.isCleared, self.loadGeneration == generation else { return }
            switch result {
            case .failure(let error):
                self.statusLabel.stringValue = "Dokument konnte nicht geladen werden: \(error.userMessage)"
                self.hasLoadingFailed = true
                self.editToggleButton.isEnabled = false
                self.editToggleButton.toolTip = "Dokument konnte nicht geladen werden"
            case .success(let fileURL):
                self.holdFile(fileURL)
                Self.loaderQueue.async { [weak self] in
                    // Stays readable when the cache is emptied while the window is open.
                    let mapped = try? Data(contentsOf: fileURL, options: .mappedIfSafe)
                    let loaded = PreviewContent(contentsOf: fileURL)
                    DispatchQueue.main.async {
                        guard let self = self, !self.isCleared, self.loadGeneration == generation else { return }
                        self.openedSource = mapped.map { .data($0) } ?? .file(fileURL)
                        self.display(loaded)
                    }
                }
            }
        }
    }

    private func display(_ content: PreviewContent) {
        switch content {
        case .pdf(let pdfDoc, let contents):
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
                displayUnlockedPDF(pdfDoc, contents: contents, editable: true)
            }
        case .imagePDF(let pdfDoc):
            // Non-PDF image wrapped for viewing; editing stays off per X6 spec for other formats.
            statusLabel.isHidden = true
            displayUnlockedPDF(pdfDoc, contents: [], editable: false)
        case .text(let text):
            readingBookmark?.open()
            statusLabel.isHidden = true
            pdfView.isHidden = true
            fallbackScrollView.isHidden = false
            fallbackTextView.string = text
            isEditablePDF = false
            editToggleButton.isEnabled = false
            editToggleButton.toolTip = "Dieses Dateiformat kann nicht bearbeitet werden"
            updatePageAndZoomStatus()
        case .unsupported:
            readingBookmark?.open()
            pdfView.isHidden = true
            statusLabel.isHidden = false
            statusLabel.stringValue = "Vorschau für dieses Dateiformat nicht verfügbar."
            isEditablePDF = false
            editToggleButton.isEnabled = false
            editToggleButton.toolTip = "Dieses Dateiformat kann nicht bearbeitet werden"
            updatePageAndZoomStatus()
        }
    }

    private func displayUnlockedPDF(_ pdfDoc: PDFDocument, contents: [OutlineEntry], editable: Bool) {
        lockedPDFDocument = nil
        passwordCard.isHidden = true
        pdfView.isHidden = false
        fallbackScrollView.isHidden = true
        originalPDFDocument = pdfDoc
        isEditablePDF = editable && !pdfDoc.isEncrypted && pdfDoc.pageCount > 0
        showOutline(contents)
        pdfView.document = pdfDoc
        updateReadingControls()
        pdfView.autoScales = true
        beginReading(pdfDoc)
        printButton.isEnabled = true
        saveDocumentButton?.isEnabled = hasSomethingToSave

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
        isWorthSaving = false
        stopReading()
        loadGeneration += 1
        cancelSearch()
        cancelPreviews()
        previewCache.removeAllObjects()
        pdfView.editorDocument = nil
        editorDocument = nil
        pageWorker = nil
        editorHistory = nil
        openedSnapshot = nil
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
        let waiting = afterSaving, processed = afterProcessing + (nextSave?.completions ?? [])
        afterSaving = []
        afterProcessing = []
        nextSave = nil
        sentVersion = nil
        guard !waiting.isEmpty || !processed.isEmpty else { return }
        DispatchQueue.main.async {
            waiting.forEach { $0() }
            processed.forEach { $0(true) }
        }
    }

    // MARK: - Search

    /// The first letter is searched for at once: PDFKit reads the text of all pages then, which takes by far
    /// the longest. While typing goes on, a pause makes one search out of many.
    /// - Parameter jumps: `false` keeps the page in view, for searching again after a change.
    private func performSearch(_ rawQuery: String, jumps: Bool = true) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let pdfDoc = pdfView.document, !pdfDoc.isLocked else {
            clearSearch()
            return
        }

        dropSearch()
        openSearch = (query, jumps)
        let isFirstInput = Date().timeIntervalSince(lastSearchInput) > 2 * Self.searchPause
        lastSearchInput = Date()
        // After a change of the pages, the next one may follow just as quickly.
        guard !(jumps && isFirstInput) else { return startSearch() }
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
            self.updateReadingControls()
        }
    }

    /// Forgets a waiting or running search; the matches of the last one stay.
    private func dropSearch() {
        searchTimer?.cancel()
        searchTimer = nil
        openSearch = nil
        textSearch.drop()
    }

    /// The same before the pages change: afterwards no search reads them any more.
    private func cancelSearch() {
        dropSearch()
        textSearch.cancel()
    }

    private func clearSearch() {
        dropSearch()
        setMatches([])
        currentMatchIndex = -1
        pdfView.clearSelection()
        matchCountLabel.setIsHidden(true)
        matchNavPill.setIsHidden(true)
        updateReadingControls()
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

    /// Several places were found with the search field.
    var canStepThroughMatches: Bool { searchMatches.count > 1 }

    func stepThroughMatches(forward: Bool) {
        if forward { selectNextMatch() } else { selectPreviousMatch() }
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
        noteReading()
    }

    private func updatePageAndZoomStatus() {
        if let doc = pdfView.document, !doc.isLocked {
            let total = max(1, doc.pageCount)
            let current = pdfView.currentPage.map { doc.index(for: $0) + 1 } ?? 1
            pageLabel.setText("Seite \(current) von \(total)")
            prevPageButton.isEnabled = current > 1
            nextPageButton.isEnabled = (pdfView.pageRead ?? current) < total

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

    var showsPages: Bool { pdfView.document?.isLocked == false }

    func zoom(_ step: ZoomStep) {
        guard showsPages else { return }
        switch step {
        case .closer: zoomIn()
        case .farther: zoomOut()
        case .fit: zoomFit()
        }
    }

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
            displayUnlockedPDF(pdfDoc, contents: pdfDoc.outlineEntries(), editable: false)
        } else {
            passwordErrorLabel.stringValue = "Falsches Passwort. Bitte erneut versuchen."
            passwordErrorLabel.isHidden = false
            passwordField.selectText(nil)
            NSSound.beep()
        }
    }
}

private enum PreviewContent {
    case pdf(PDFDocument, outline: [OutlineEntry])
    case imagePDF(PDFDocument)
    case text(String)
    case unsupported

    init(contentsOf url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" || ext.isEmpty {
            if let pdf = PDFDocument(url: url) {
                self = .pdf(pdf, outline: pdf.outlineEntries())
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
            self = .pdf(pdf, outline: pdf.outlineEntries())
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
    var onEditedChange: ((Bool) -> Void)?

    /// The bar shows its own buttons. In full screen the originals slide in with the menu bar.
    var hidesSystemButtons = false {
        didSet { hideSystemButtons(hidesSystemButtons) }
    }

    override var isDocumentEdited: Bool {
        didSet { onEditedChange?(isDocumentEdited) }
    }

    // The `perform…` variants simulate a click on the system buttons; don't depend on hidden ones.
    override func performClose(_ sender: Any?) {
        guard attachedSheet == nil else { NSSound.beep(); return }
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }

    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
    override func performZoom(_ sender: Any?) { zoom(sender) }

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
