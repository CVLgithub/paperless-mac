import AppKit
import PDFKit
import PaperlessCore

/// What the buttons in the header show about the document being edited (D5, D9).
struct DetailEditingState: Equatable {
    var hasChanges = false
    var isSaving = false
    /// There is another document in the list to go on with.
    var hasNext = false
    /// The user may only look at the document.
    var isReadOnly = false
}

/// Buttons in the header that belong to the open document (D9).
enum DetailAction {
    case preview, export, share, trash, more
    case discard, save, saveAndNext
}

/// The open document next to its inspector: one page with everything that can be edited, and two
/// pages behind it for the recognized text and the file (D1–D10).
final class DocumentDetailViewController: NSViewController, NSTextViewDelegate, NSSharingServicePickerDelegate {

    enum InspectorPage {
        case details, content, info
    }

    /// Parts of the inspector that are filled only while they can be seen.
    private enum InspectorSection: CaseIterable {
        case notes, versions, content, metadata, shareLinks, history

        var page: InspectorPage {
            switch self {
            case .notes, .versions: return .details
            case .content: return .content
            case .metadata, .shareLinks, .history: return .info
            }
        }
    }

    private struct Lookups: Equatable {
        let correspondents: [Correspondent]
        let documentTypes: [DocumentType]
        let storagePaths: [StoragePath]
    }

    /// What a click on a suggestion changes.
    private enum Suggestion: Equatable {
        case correspondent(Int, name: String)
        case documentType(Int, name: String)
        case storagePath(Int, name: String)
        case tag(Int, name: String)
        case date(String)

        var label: String {
            switch self {
            case .correspondent(_, let name): return "Korrespondent: \(name)"
            case .documentType(_, let name): return "Typ: \(name)"
            case .storagePath(_, let name): return "Pfad: \(name)"
            case .tag(_, let name): return "+ Tag: \(name)"
            case .date(let date): return "Datum: \(GermanDateInput.displayText(for: date))"
            }
        }

        var value: SuggestedValue {
            switch self {
            case .correspondent(let id, _): return .correspondent(id)
            case .documentType(let id, _): return .documentType(id)
            case .storagePath(let id, _): return .storagePath(id)
            case .tag(let id, _): return .tag(id)
            case .date(let date): return .date(date)
            }
        }
    }

    private static let viewerQueue = DispatchQueue(label: "de.cvl.paperless-mac.viewer", qos: .userInitiated)
    private static let pageInset: CGFloat = 18
    /// Width of everything on the pages of the inspector.
    private static let contentWidth: CGFloat = RedesignTheme.inspectorWidth - 2 * pageInset

    /// Tells the header whether there is something to save.
    var onEditingStateChange: ((DetailEditingState) -> Void)?

    private let state: AppState
    private let studiumSectionBuilder: ((PaperlessDocument) -> NSView?)?

    private var currentDocument: PaperlessDocument?
    private var loadedLocalFileURL: URL? {
        didSet { DragFileManager.shared.viewedFile = loadedLocalFileURL }
    }
    private var shownPageCount: Int?

    // Version & file variant state
    private var documentVersions: [DocumentVersionInfo] = []
    private var selectedVersionId: Int?
    private var latestVersionId: Int? { documentVersions.first?.id }
    private var showOriginal: Bool = false

    // Asynchronous inspector payloads
    private var suggestions: DocumentSuggestions?
    private var notes: [DocumentNote] = []
    private var isLoadingNotes: Bool = false
    private var metadata: DocumentMetadata?
    private var historyEntries: [AuditLogEntry] = []
    private var shareLinks: [ShareLink] = []
    private var isLoadingInfo: Bool = false
    private var isLoadingShareLinks = false
    /// Answers for a version that is no longer shown are dropped.
    private var metadataGeneration = 0
    private var hasMetadataFailed = false
    private var historyError: String?
    private var shareLinksError: String?

    // Form draft & dirty tracking
    private var originalDraft: DocumentDraft?
    private var draft: DocumentDraft?
    private var isSavingDocument: Bool = false
    /// List entries carry no OCR text or only its beginning. It must never be editable or saved.
    private var isContentComplete = false {
        didSet { ocrTextView.isEditable = isContentComplete }
    }
    private var activePage: InspectorPage = .details
    private var staleSections = Set(InspectorSection.allCases)
    private var isVisibilityCheckScheduled = false
    /// History and share links are fetched when their page is opened.
    private var isInfoLoaded = false
    /// The file comes first, see `loadFileAndDetails`.
    private var loading: LoadSteps?
    /// Counts the files shown, so a late one never replaces a newer one.
    private var viewerGeneration = 0
    private var placeholderToken: ThumbnailToken?

    // What the inspector shows. It is rebuilt only where this differs from the draft.
    private var shownLookups: Lookups?
    private var lookupEntries: (correspondents: [ChoiceEntry], documentTypes: [ChoiceEntry], storagePaths: [ChoiceEntry]) = ([], [], [])
    private var shownSuggestions: (items: [Suggestion], fitsAll: Bool)?
    private var shownCustomFields: (values: [CustomFieldInstance]?, definitions: [CustomField])?
    private var customFieldInputs: [Int: TextValueView] = [:]
    private var shownInspector: (isOpen: Bool, isFloating: Bool)?
    private var shownEditingState = DetailEditingState()

    // OCR search state
    private var ocrMatchRanges: [NSRange] = []
    private var ocrCurrentMatchIndex: Int = 0

    // MARK: - Views

    private let rootView = DetailRootView()
    /// Only for documents in the inbox.
    private let inboxStrip = InboxStripView()
    private let viewer = DocumentViewerView()
    private let inspector = FloatingSurfaceView(kind: .panel, shadow: .panel, cornerRadius: GlassRadius.stage)
    /// It comes in from the edge of the window and leaves there, side by side with the edge of the document.
    private lazy var inspectorPresenter = FadingPresenter(inspector, travel: .zero, scale: 1, spring: .shell, fades: false)

    // Details page
    private let detailsScroll = OverlayScrollView()
    private let detailsStack = NSStackView()
    private let titleEditor = TitleEditorView(width: DocumentDetailViewController.contentWidth)
    private let fileRow = DraggableFileChipView()

    private let correspondentChoice = ChoiceButton(style: .inline, placeholder: "Keiner", accessibilityLabel: "Korrespondent")
    private let documentTypeChoice = ChoiceButton(style: .inline, placeholder: "Keiner", accessibilityLabel: "Dokumenttyp")
    private let createdDateView = DateValueView(isOptional: false, accessibilityLabel: "Ausstellungsdatum")
    private let storagePathChoice = ChoiceButton(style: .inline, placeholder: "Keiner", accessibilityLabel: "Speicherpfad")
    private let asnView = TextValueView(placeholder: "Keine", accessibilityLabel: "Archivnummer")
    private let nextAsnButton = PillTextButton(title: "Nächste", style: .neutral, height: 22)
    private let addedView = StaticValueView()

    private let suggestionsContainer = NSView()
    private let suggestionsStack = NSStackView()

    private let studiumDivider = DocumentDetailViewController.makeDivider()
    private let studiumSlot = NSStackView()
    private var studiumView: NSView?

    private let tagFlow = TagFlowView(width: DocumentDetailViewController.contentWidth)
    private lazy var tagPopover = ChoicePopover()

    private let addFieldButton = PillIconButton(icon: .plus, title: "Feld", style: .accentSoft, height: 25, iconSize: 10)
    private let customFieldRows = ValueRowsView()
    private let noCustomFieldsLabel = NSTextField(labelWithString: "")
    /// Says that the full document could not be loaded.
    private let customFieldsNotice = NSStackView()
    private lazy var fieldPopover = ChoicePopover()

    private let notesHeading = SectionHeadingView("Notizen")
    private let notesBody = NSStackView()
    private let noteInputScroll = OverlayScrollView()
    private let noteInputView = FocusReportingTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 58))
    private let addNoteButton = PillTextButton(title: "Notiz hinzufügen", style: .neutral, height: 28)
    private var noteBeingSent: String?
    // Each text has its own, so it can be emptied when another document comes.
    private let noteUndoManager = UndoManager()
    private let contentUndoManager = UndoManager()
    private let notesListStack = NSStackView()

    private let addVersionButton = PillIconButton(icon: .plus, title: "Neue Version…", style: .neutral, height: 25, iconSize: 10)
    private lazy var versionsHeading = SectionHeadingView("Versionen", button: addVersionButton)
    private let versionsBody = NSStackView()
    private var versionsView: DocumentVersionsView?

    // OCR text page
    private var contentPage: NSView?
    private let ocrSearchField = PillSearchField(placeholder: "Im Text suchen", height: 32)
    private let ocrMatchLabel = NSTextField(labelWithString: "")
    private let ocrPrevMatchBtn = PillGroupItemButton(icon: .chevronUp, iconSize: 12, size: 24)
    private let ocrNextMatchBtn = PillGroupItemButton(icon: .chevronDown, iconSize: 12, size: 24)
    private let ocrScroll = OverlayScrollView()
    private let contentNotice: NSStackView = {
        let stack = NSStackView()
        stack.isHidden = true
        return stack
    }()
    private var contentTopWithNotice: NSLayoutConstraint?
    private var contentTopWithoutNotice: NSLayoutConstraint?
    private let ocrTextView = FocusReportingTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 300))

    // Info & history page
    private var infoPage: OverlayScrollView?
    private let metadataStack = NSStackView()
    private let shareHeading = SectionHeadingView("Freigabelinks")
    private let shareLinksListStack = NSStackView()
    private let shareVersionChoice = ChoiceButton(style: .pill, placeholder: "", allowsEmpty: false, accessibilityLabel: "Datei für den Freigabelink")
    private let shareExpirationChoice = ChoiceButton(style: .pill, placeholder: "", allowsEmpty: false, accessibilityLabel: "Gültigkeit des Freigabelinks")
    private var shareFileVersion = ShareLinkFileVersion.archive
    private var shareDays = 7
    private let createShareLinkBtn = PillTextButton(title: "Link erstellen", style: .primary)
    private let historyListStack = NSStackView()
    private var sharingPicker: NSSharingServicePicker?
    /// The menu of the header while it is open.
    private(set) var openMenu: NSMenu?

    // MARK: - Init

    init(state: AppState, studiumSectionBuilder: ((PaperlessDocument) -> NSView?)? = nil) {
        self.state = state
        self.studiumSectionBuilder = studiumSectionBuilder
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Lifecycle

    override func loadView() {
        rootView.addSubview(inboxStrip)
        rootView.addSubview(viewer)
        rootView.addSubview(inspector)
        inboxStrip.isHidden = true
        inboxStrip.onFinish = { [weak self] in self?.finishInboxDocument() }
        inboxStrip.onSkip = { [weak self] in self?.skipInboxDocument() }
        state.inbox.onSearchChange = { [weak self] in self?.updateInboxStrip() }
        rootView.onLayout = { [weak self] in self?.placeColumns() }
        rootView.onAppearanceChange = { [weak self] in self?.applyColors() }
        view = rootView

        viewer.onShowLatestVersion = { [weak self] in
            guard let self = self, let latest = self.latestVersionId else { return }
            self.selectVersion(latest)
        }
        viewer.onPagesShown = { [weak self] pages in
            self?.shownPageCount = pages
            self?.updateFileRow()
        }
        viewer.showsTwoPages = state.showsTwoPages
        viewer.onTwoPagesChange = { [weak self] in self?.state.showsTwoPages = $0 }

        setupDetailsPage()
        updateInspectorVisibility()
        applyColors()

        state.confirmLeavingDocument = { [weak self] in self?.confirmDiscardingChanges() ?? true }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentFileDidChange(_:)),
            name: .paperlessDocumentFileDidChange,
            object: state
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(twoPagesDidChange), name: .paperlessTwoPagesDidChange, object: state
        )
    }

    /// Chosen in this window or in one of the PDF windows.
    @objc private func twoPagesDidChange() { viewer.showsTwoPages = state.showsTwoPages }

    // MARK: - Public API

    /// The document has just been opened and is in its place already. It is seen growing out of its card.
    /// - Parameter card: Frame of the card in the window, if there was one.
    func arrive(from card: NSRect?) {
        guard let layer = viewer.layer, view.window?.isVisible == true, !Motion.isReduced else { return }
        view.layoutSubtreeIfNeeded()
        if let card = card {
            let source = view.convert(card, from: nil)
            Motion.fadeIn(viewer, from: 0.2)
            Motion.spring(layer, from: .covering(source, from: viewer.frame, anchor: layer.anchorPoint), with: .shell)
        } else {
            Motion.arrive(viewer)
        }
        if inspectorPresenter.isVisible { Motion.slide(inspector, fromX: 24) }
    }

    /// Forgets the shown document once it is closed, so reopening it loads everything afresh.
    func resetIfClosed() {
        if currentDocument != nil && state.openDocument == nil { refresh() }
    }

    /// Returns `true` if there is nothing to lose or the user agrees to discard the edits.
    func confirmDiscardingChanges() -> Bool {
        guard hasOpenInput else { return true }
        var question = ConfirmDialog.Question(
            title: "Ungespeicherte Änderungen verwerfen?",
            message: "Deine Änderungen an diesem Dokument wurden noch nicht gespeichert.",
            confirmTitle: "Weiter bearbeiten", cancelTitle: nil, sideTitle: "Verwerfen", icon: .edit
        )
        if !hasUnsavedChanges {
            question.title = "Angefangene Notiz verwerfen?"
            question.message = "Die Notiz wurde noch nicht hinzugefügt."
        } else if !unsentNote.isEmpty {
            question.message = "Deine Änderungen an diesem Dokument und die angefangene Notiz wurden noch nicht gespeichert."
        }
        guard ConfirmDialog.askAndWait(question, in: view.window) == .side else { return false }
        draft = originalDraft
        clearNoteInput()
        return true
    }

    /// Edited fields or a note that was not sent yet.
    var hasOpenInput: Bool { hasUnsavedChanges || !unsentNote.isEmpty }

    /// It is not part of the draft: the note has a button of its own and "Speichern" does not send it.
    private var unsentNote: String {
        let text = noteInputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == noteBeingSent ? "" : text
    }

    private func clearNoteInput() {
        noteInputView.string = ""
        noteBeingSent = nil
        noteUndoManager.removeAllActions()
        addNoteButton.isEnabled = true
    }

    func refresh() {
        updateInspectorVisibility()

        guard let doc = state.openDocument else {
            currentDocument = nil
            loading = nil
            isContentComplete = false
            originalDraft = nil
            draft = nil
            loadedLocalFileURL = nil
            shownPageCount = nil
            clearNoteInput()
            viewerGeneration += 1
            viewer.clear()
            // The next document starts with its details again.
            showPage(.details)
            updateEditingState()
            return
        }

        if currentDocument?.id != doc.id {
            loadDocument(doc)
            return
        }
        // Same document still open: avoid clobbering user's unsaved form edits.
        if !hasUnsavedChanges && doc != currentDocument {
            let versionsChanged = (doc.versions ?? []).map { $0.id } != (currentDocument?.versions ?? []).map { $0.id }
            currentDocument = doc
            let fresh = DocumentDraft.from(doc)
            originalDraft = fresh
            draft = fresh
            showStudiumSection(for: doc)
            reloadStudiumSection()
            if versionsChanged, let versions = doc.versions, !versions.isEmpty {
                documentVersions = DocumentVersionsView.sortNewestFirst(versions)
                selectVersion(documentVersions[0].id)
            }
        }
        showDraft()
    }

    var canSaveCurrentDocument: Bool {
        currentDocument?.isReadOnly == false && hasUnsavedChanges && !isSavingDocument
    }

    func saveCurrentDocument() {
        saveCurrentDocument(openNextAfter: false)
    }

    @objc private func documentFileDidChange(_ notification: Notification) {
        guard let changedID = notification.userInfo?["documentId"] as? Int,
              let current = currentDocument,
              current.id == changedID else { return }
        DragFileManager.shared.invalidateCache(for: current.id)
        isInfoLoaded = false
        loadFileAndDetails(for: current)
    }

    func printCurrentDocument() {
        guard let pdfDoc = viewer.shownDocument, !pdfDoc.isLocked else {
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
        if let win = view.window {
            op.runModal(for: win, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    private var hasUnsavedChanges: Bool {
        guard let orig = originalDraft, let cur = draft else { return false }
        return orig != cur
    }

    // MARK: - Columns (D10)

    /// By frame, not by constraints: those of a hidden page would still keep the window from getting narrower.
    private func placeColumns() {
        let layout = DetailLayout.compute(
            size: view.bounds.size, inspectorWidth: RedesignTheme.inspectorWidth,
            isInspectorOpen: state.isInspectorOpen, isFloating: state.isInspectorFloating,
            stripHeight: inboxStrip.isHidden ? 0 : InboxStripView.height
        )
        let strip = view.roundedToPixels(layout.strip)
        if !inboxStrip.isHidden, inboxStrip.frame != strip { inboxStrip.frame = strip }
        let stage = view.roundedToPixels(layout.stage), column = view.roundedToPixels(layout.inspector)
        if viewer.frame != stage { viewer.frame = stage }
        if inspector.frame != column { inspector.frame = column }
        viewer.coveredWidth = state.isInspectorOpen && state.isInspectorFloating ? max(0, stage.maxX - column.minX) : 0
    }

    private func updateInspectorVisibility() {
        let next = (isOpen: state.isInspectorOpen, isFloating: state.isInspectorFloating)
        let former = shownInspector
        if let shown = former, shown == next { return }
        shownInspector = next
        let turns = former.map { $0.isOpen != next.isOpen } ?? false
        let trace = turns ? LayoutTrace(of: viewer) : nil
        // Above the document it shows the pages below it, in a column of its own the desktop.
        inspector.glass.blending = next.isFloating ? .withinWindow : .behindWindow
        inspector.cornerRadius = next.isFloating
            ? GlassRadius.inner(of: GlassRadius.stage, distance: DetailLayout.floatingInset)
            : GlassRadius.stage
        view.needsLayout = true
        if turns, view.window != nil { view.layoutSubtreeIfNeeded() }
        // Beyond the edge of the window, with its shadow.
        inspectorPresenter.travel.x = view.bounds.maxX - inspector.frame.minX + GlassShadow.panel.margin
        inspectorPresenter.setVisible(next.isOpen)
        if turns { fadePages(isOpen: next.isOpen) }
        trace?.glide(with: .shell)
        scheduleVisibilityCheck()
    }

    /// What is written in the inspector fades first when it leaves, and comes back when half of it is in the window.
    private func fadePages(isOpen: Bool) {
        let way = Double(inspectorPresenter.travel.x)
        let fade = isOpen
            ? EdgeFade.compute(textEnd: way / 2, edgeFrom: 0, to: way, with: .shell)
            : EdgeFade.compute(textEnd: way * 3 / 4, edgeFrom: way, to: 0, with: .shell)
        for page in inspector.glass.subviews where !(page is NSVisualEffectView) {
            // Another page may be chosen while the inspector is closed.
            let isLeaving = !isOpen && !page.isHidden
            page.alphaValue = isLeaving ? 0 : 1
            guard view.window?.isVisible == true, !page.isHidden, let layer = page.layer else { continue }
            Motion.fade(layer, from: isOpen ? 0 : 1, to: isOpen ? 1 : 0, delay: fade.delay, duration: fade.duration)
        }
    }

    // MARK: - Pages of the Inspector

    /// Opens a page behind the details, and the inspector if need be.
    func openSubpage(_ page: InspectorPage) {
        state.isInspectorOpen = true
        showPage(page)
    }

    private func showPage(_ page: InspectorPage) {
        guard page != activePage else { return }
        activePage = page
        if page == .content, contentPage == nil { setupContentPage() }
        if page == .info, infoPage == nil { setupInfoPage() }
        let pages: [(page: InspectorPage, view: NSView?)] = [(.details, detailsScroll), (.content, contentPage), (.info, infoPage)]
        pages.forEach { $0.view?.isHidden = $0.page != page }
        applyColors()
        staleSections.filter { $0.page == page }.forEach(update)
        if page == .info { loadInfoIfNeeded() }
        if let shown = pages.first(where: { $0.page == page })?.view {
            shown.wantsLayer = true
            Motion.fadeIn(shown)
        }
    }

    /// Brings a section up to date, right away if it can be seen, otherwise when it comes into sight.
    private func update(_ section: InspectorSection) {
        staleSections.insert(section)
        if section.page == .details {
            scheduleVisibilityCheck()
        } else if section.page == activePage {
            fill(section)
        }
    }

    private func fill(_ section: InspectorSection) {
        staleSections.remove(section)
        switch section {
        case .notes:
            if notesBody.arrangedSubviews.isEmpty { setupNotesBody() }
            rebuildNotesListUI()
        case .versions:
            guard let doc = currentDocument else { return }
            makeVersionsView().configure(document: doc, versions: documentVersions, selectedVersionId: selectedVersionId)
        case .content:
            let content = draft?.content ?? ""
            if ocrTextView.string != content {
                ocrTextView.string = content
                // What could be undone belongs to the former text.
                contentUndoManager.removeAllActions()
                if !ocrSearchField.stringValue.isEmpty { performOCRSearch() }
            }
            if ocrSearchField.stringValue.isEmpty {
                ocrMatchLabel.stringValue = isWaitingForContent ? "Text wird geladen …" : ""
            }
        case .metadata:
            rebuildMetadataUI()
        case .shareLinks:
            rebuildShareLinksUI()
        case .history:
            rebuildHistoryUI()
        }
    }

    /// Notes and versions are at the end of a long page. They are built when somebody gets there.
    @objc private func scheduleVisibilityCheck() {
        guard !isVisibilityCheckScheduled else { return }
        isVisibilityCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isVisibilityCheckScheduled = false
            self.fillVisibleSections()
        }
    }

    private func fillVisibleSections() {
        guard activePage == .details, currentDocument != nil, view.window != nil, !inspector.isHiddenOrHasHiddenAncestor else { return }
        let visible = detailsScroll.contentView.bounds
        for (section, heading) in [(.notes, notesHeading), (.versions, versionsHeading)] as [(InspectorSection, NSView)]
        where staleSections.contains(section) {
            let frame = heading.convert(heading.bounds, to: detailsScroll.documentView)
            if frame.height > 0, frame.minY < visible.maxY { fill(section) }
        }
    }

    // MARK: - Details Page

    private static func makeDivider() -> NSView {
        let line = HairlineView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    /// A page that scrolls. Everything on it is as wide as the page; only heights are left to be found.
    private func makeScrollPage(_ scroll: OverlayScrollView, stack: NSStackView) {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.edgeInsets = NSEdgeInsets(top: Self.pageInset, left: Self.pageInset, bottom: Self.pageInset, right: Self.pageInset)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = FlippedInspectorView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        content.postsFrameChangedNotifications = true

        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        addPage(scroll)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            content.widthAnchor.constraint(equalToConstant: RedesignTheme.inspectorWidth),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
    }

    /// The glass cuts pages off at its round corners.
    private func addPage(_ page: NSView) {
        page.frame = inspector.glass.bounds
        page.autoresizingMask = [.width, .height]
        inspector.glass.addSubview(page)
    }

    private func add(_ view: NSView, to stack: NSStackView, spacingAfter: CGFloat? = nil) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        if let spacing = spacingAfter { stack.setCustomSpacing(spacing, after: view) }
    }

    private func setupDetailsPage() {
        makeScrollPage(detailsScroll, stack: detailsStack)
        detailsScroll.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(scheduleVisibilityCheck), name: NSView.boundsDidChangeNotification, object: detailsScroll.contentView)
        center.addObserver(self, selector: #selector(scheduleVisibilityCheck), name: NSView.frameDidChangeNotification, object: detailsScroll.documentView)

        let stack = detailsStack
        func addDivider(_ divider: NSView = DocumentDetailViewController.makeDivider()) {
            if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(16, after: last) }
            add(divider, to: stack, spacingAfter: 16)
        }

        // Title and file (D2, D3)
        add(SectionHeadingView("Titel"), to: stack, spacingAfter: 4)
        titleEditor.onChange = { [weak self] in
            self?.draft?.title = $0
            self?.updateEditingState()
        }
        add(titleEditor, to: stack, spacingAfter: 2)
        add(fileRow, to: stack)

        // Information (D3)
        addDivider()
        add(SectionHeadingView("Informationen"), to: stack, spacingAfter: 8)
        setupInformationRows(in: stack)
        setupSuggestions(in: stack)

        // Study event, only if there is one to show
        addDivider(studiumDivider)
        studiumSlot.orientation = .vertical
        studiumSlot.alignment = .leading
        add(studiumSlot, to: stack)
        studiumSlot.isHidden = true
        studiumDivider.isHidden = true

        // Tags (D4)
        addDivider()
        add(SectionHeadingView("Tags"), to: stack, spacingAfter: 9)
        tagFlow.onRemove = { [weak self] in self?.removeTag($0) }
        tagFlow.addButton.target = self
        tagFlow.addButton.action = #selector(addTagClicked)
        add(tagFlow, to: stack)

        // Custom fields
        addDivider()
        addFieldButton.isOnGlass = true
        addFieldButton.setAccessibilityLabel("Eigenes Feld hinzufügen")
        addFieldButton.target = self
        addFieldButton.action = #selector(addFieldClicked)
        add(SectionHeadingView("Eigene Felder", button: addFieldButton), to: stack, spacingAfter: 8)
        noCustomFieldsLabel.font = ValueStyle.labelFont
        noCustomFieldsLabel.textColor = RedesignTheme.secondaryOnGlass
        add(noCustomFieldsLabel, to: stack)
        configureList(customFieldsNotice)
        addLoadingError("Die eigenen Felder ließen sich nicht laden.", to: customFieldsNotice) { [weak self] in
            self?.retryDetails()
        }
        add(customFieldsNotice, to: stack)
        add(customFieldRows, to: stack)

        // Notes and versions get their contents later
        addDivider()
        add(notesHeading, to: stack)
        for body in [notesBody, versionsBody] {
            body.orientation = .vertical
            body.alignment = .leading
            body.spacing = 8
            body.isHidden = true
        }
        add(notesBody, to: stack)

        addDivider()
        addVersionButton.toolTip = "Neue Dateiversion für dieses Dokument hochladen"
        addVersionButton.target = self
        addVersionButton.action = #selector(addVersionClicked)
        add(versionsHeading, to: stack)
        add(versionsBody, to: stack)
    }

    private func setupInformationRows(in stack: NSStackView) {
        correspondentChoice.onSelect = { [weak self] in self?.edit(\.correspondent, $0) }
        documentTypeChoice.onSelect = { [weak self] in self?.edit(\.documentType, $0) }
        storagePathChoice.onSelect = { [weak self] in self?.edit(\.storagePath, $0) }
        createdDateView.onChange = { [weak self] in self?.edit(\.createdDate, $0) }
        createdDateView.onEndEditing = { [weak self] in
            // A document always has a date: an empty field means the one it had.
            guard let self = self, let original = self.originalDraft, self.draft?.createdDate.isEmpty == true else { return }
            self.draft?.createdDate = original.createdDate
            self.showDraft()
        }
        asnView.onChange = { [weak self] in self?.edit(\.archiveSerialNumberText, $0) }
        nextAsnButton.toolTip = "Nächste freie Archivnummer eintragen"
        nextAsnButton.setAccessibilityLabel("Nächste freie Archivnummer eintragen")
        nextAsnButton.target = self
        nextAsnButton.action = #selector(fetchNextASNClicked)

        let rows = ValueRowsView()
        rows.show([
            ValueRowView(label: "Korrespondent", control: correspondentChoice),
            ValueRowView(label: "Dokumenttyp", control: documentTypeChoice),
            ValueRowView(label: "Ausgestellt", control: createdDateView),
            ValueRowView(label: "Speicherpfad", control: storagePathChoice),
            ValueRowView(label: "Archivnummer", control: asnView, button: nextAsnButton),
            ValueRowView(label: "Hinzugefügt", control: addedView)
        ])
        add(rows, to: stack)
    }

    private func edit<Value: Equatable>(_ field: WritableKeyPath<DocumentDraft, Value>, _ value: Value) {
        draft?[keyPath: field] = value
        showSuggestions()
        updateEditingState()
    }

    private func setupSuggestions(in stack: NSStackView) {
        suggestionsContainer.wantsLayer = true
        suggestionsContainer.layer?.cornerRadius = RedesignTheme.radiusSM
        suggestionsContainer.layer?.borderWidth = 1
        suggestionsContainer.isHidden = true

        suggestionsStack.orientation = .vertical
        suggestionsStack.alignment = .leading
        suggestionsStack.spacing = 6
        suggestionsStack.edgeInsets = NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        suggestionsStack.translatesAutoresizingMaskIntoConstraints = false
        suggestionsContainer.addSubview(suggestionsStack)
        NSLayoutConstraint.activate([
            suggestionsStack.topAnchor.constraint(equalTo: suggestionsContainer.topAnchor),
            suggestionsStack.leadingAnchor.constraint(equalTo: suggestionsContainer.leadingAnchor),
            suggestionsStack.trailingAnchor.constraint(equalTo: suggestionsContainer.trailingAnchor),
            suggestionsStack.bottomAnchor.constraint(equalTo: suggestionsContainer.bottomAnchor)
        ])
        add(suggestionsContainer, to: stack)
    }

    private func setupNotesBody() {
        noteInputView.isEditable = true
        noteInputView.isRichText = false
        noteInputView.font = NSFont.systemFont(ofSize: 12.5)
        noteInputView.textColor = RedesignTheme.textPrimary
        noteInputView.insertionPointColor = RedesignTheme.accent
        noteInputView.textContainerInset = NSSize(width: 6, height: 7)
        noteInputView.minSize = NSSize(width: 0, height: 56)
        noteInputView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        noteInputView.isVerticallyResizable = true
        noteInputView.isHorizontallyResizable = false
        noteInputView.autoresizingMask = [.width]
        noteInputView.textContainer?.widthTracksTextView = true
        noteInputView.setAccessibilityLabel("Neue Notiz")
        noteInputView.allowsUndo = true
        noteInputView.delegate = self

        configureTextBox(noteInputScroll, containing: noteInputView)
        noteInputScroll.heightAnchor.constraint(equalToConstant: 58).isActive = true
        add(noteInputScroll, to: notesBody)

        addNoteButton.target = self
        addNoteButton.action = #selector(addNoteClicked)
        notesBody.addArrangedSubview(addNoteButton)

        configureList(notesListStack)
        add(notesListStack, to: notesBody)
        notesBody.isHidden = false
        applyColors()
    }

    private func configureTextBox(_ scroll: OverlayScrollView, containing text: FocusReportingTextView) {
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        // The text grows along with the box, so both start equally wide.
        scroll.frame = NSRect(x: 0, y: 0, width: Self.contentWidth, height: text.frame.height)
        scroll.tile()
        text.frame = NSRect(origin: .zero, size: scroll.contentSize)
        scroll.documentView = text
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = RedesignTheme.radiusSM
        text.onFocusChange = { [weak self, weak scroll, weak text] in
            guard let scroll = scroll, let text = text else { return }
            self?.showFrame(of: scroll, hasFocus: text.hasFocus)
        }
        showFrame(of: scroll, hasFocus: false)
    }

    /// The same frame as around a field.
    private func showFrame(of scroll: OverlayScrollView, hasFocus: Bool) {
        scroll.layer?.borderWidth = hasFocus ? ValueBackdropView.focusWidth : 1
        scroll.layer?.borderColor = RedesignTheme.resolveCGColor(
            hasFocus ? RedesignTheme.accent : RedesignTheme.borderMedium, for: view.effectiveAppearance
        )
    }

    private func configureList(_ stack: NSStackView) {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
    }

    private func makeVersionsView() -> DocumentVersionsView {
        if let known = versionsView { return known }
        let created = DocumentVersionsView(state: state)
        versionsView = created
        created.onSelectVersion = { [weak self] versionId in
            self?.selectVersion(versionId)
        }
        created.onVersionsChanged = { [weak self] documentID, updatedVersions, preferredId in
            guard let self = self, self.currentDocument?.id == documentID else { return }
            self.documentVersions = DocumentVersionsView.sortNewestFirst(updatedVersions)
            self.selectedVersionId = preferredId ?? self.documentVersions.first?.id
            self.updateVersionBanner()
            self.updateCounts()
            if let doc = self.currentDocument {
                self.update(.versions)
                self.loadViewerFile(for: doc)
                self.loadMetadata(for: doc)
            }
        }
        add(created, to: versionsBody)
        versionsBody.isHidden = false
        return created
    }

    // MARK: - Page with the Recognized Text

    private func setupContentPage() {
        let page = NSView()
        contentPage = page
        addPage(page)

        let header = SubpageHeaderView(title: "Erkannter Text (OCR)") { [weak self] in self?.showPage(.details) }

        ocrSearchField.onTextChange = { [weak self] _ in self?.performOCRSearch() }
        ocrSearchField.onClear = { [weak self] in self?.performOCRSearch() }
        ocrSearchField.onSubmit = { [weak self] _ in self?.nextOCRMatchClicked() }

        ocrMatchLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        ocrMatchLabel.textColor = RedesignTheme.secondaryOnGlass

        for (button, name, action) in [
            (ocrPrevMatchBtn, "Vorheriger Treffer", #selector(prevOCRMatchClicked)),
            (ocrNextMatchBtn, "Nächster Treffer", #selector(nextOCRMatchClicked))
        ] {
            button.toolTip = name
            button.setAccessibilityLabel(name)
            button.isEnabled = false
            button.target = self
            button.action = action
        }

        ocrTextView.isEditable = isContentComplete
        ocrTextView.isRichText = false
        ocrTextView.font = NSFont.userFixedPitchFont(ofSize: 11.5) ?? NSFont.systemFont(ofSize: 12)
        ocrTextView.textColor = RedesignTheme.textPrimary
        ocrTextView.insertionPointColor = RedesignTheme.accent
        ocrTextView.textContainerInset = NSSize(width: 10, height: 10)
        ocrTextView.minSize = NSSize(width: 0, height: 120)
        ocrTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        ocrTextView.isVerticallyResizable = true
        ocrTextView.isHorizontallyResizable = false
        ocrTextView.autoresizingMask = [.width]
        ocrTextView.textContainer?.widthTracksTextView = true
        ocrTextView.setAccessibilityLabel("Erkannter Text")
        ocrTextView.allowsUndo = true
        ocrTextView.delegate = self
        configureTextBox(ocrScroll, containing: ocrTextView)

        configureList(contentNotice)
        addLoadingError("Der vollständige Text ließ sich nicht laden.", to: contentNotice) { [weak self] in
            self?.retryDetails()
        }

        for view in [header, ocrSearchField, ocrMatchLabel, ocrPrevMatchBtn, ocrNextMatchBtn, contentNotice, ocrScroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(view)
        }
        let inset = Self.pageInset
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: page.topAnchor, constant: inset),
            header.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: inset),
            header.widthAnchor.constraint(equalToConstant: Self.contentWidth),

            ocrSearchField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            ocrSearchField.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            ocrSearchField.trailingAnchor.constraint(equalTo: header.trailingAnchor),

            ocrMatchLabel.centerYAnchor.constraint(equalTo: ocrNextMatchBtn.centerYAnchor),
            ocrMatchLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 4),

            ocrNextMatchBtn.topAnchor.constraint(equalTo: ocrSearchField.bottomAnchor, constant: 6),
            ocrNextMatchBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            ocrPrevMatchBtn.trailingAnchor.constraint(equalTo: ocrNextMatchBtn.leadingAnchor, constant: -2),
            ocrPrevMatchBtn.centerYAnchor.constraint(equalTo: ocrNextMatchBtn.centerYAnchor),

            contentNotice.topAnchor.constraint(equalTo: ocrNextMatchBtn.bottomAnchor, constant: 6),
            contentNotice.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            contentNotice.trailingAnchor.constraint(equalTo: header.trailingAnchor),

            ocrScroll.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            ocrScroll.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            ocrScroll.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -inset)
        ])
        contentTopWithoutNotice = ocrScroll.topAnchor.constraint(equalTo: ocrNextMatchBtn.bottomAnchor, constant: 6)
        contentTopWithNotice = ocrScroll.topAnchor.constraint(equalTo: contentNotice.bottomAnchor, constant: 8)
        showContentNotice(!contentNotice.isHidden)
    }

    // MARK: - Page with File, Links and History

    private func setupInfoPage() {
        let scroll = OverlayScrollView()
        let stack = NSStackView()
        infoPage = scroll
        makeScrollPage(scroll, stack: stack)

        func addDivider() {
            if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(16, after: last) }
            add(DocumentDetailViewController.makeDivider(), to: stack, spacingAfter: 16)
        }

        add(SubpageHeaderView(title: "Datei-Metadaten & Info") { [weak self] in self?.showPage(.details) }, to: stack, spacingAfter: 10)
        add(SectionHeadingView("Datei"), to: stack)
        configureList(metadataStack)
        add(metadataStack, to: stack)

        addDivider()
        add(shareHeading, to: stack)
        configureList(shareLinksListStack)
        add(shareLinksListStack, to: stack)

        shareVersionChoice.show([
            ChoiceEntry(id: 0, title: ShareLinkFileVersion.archive.displayLabel),
            ChoiceEntry(id: 1, title: ShareLinkFileVersion.original.displayLabel)
        ], selectedID: 0)
        shareVersionChoice.onSelect = { [weak self] in self?.shareFileVersion = $0 == 1 ? .original : .archive }
        shareExpirationChoice.show([
            ChoiceEntry(id: 1, title: "1 Tag"), ChoiceEntry(id: 7, title: "7 Tage"),
            ChoiceEntry(id: 30, title: "30 Tage"), ChoiceEntry(id: 0, title: "Unbegrenzt")
        ], selectedID: shareDays)
        shareExpirationChoice.onSelect = { [weak self] in self?.shareDays = $0 ?? 0 }
        let form = NSStackView(views: [shareVersionChoice, shareExpirationChoice])
        form.orientation = .horizontal
        form.spacing = 6
        stack.addArrangedSubview(form)

        createShareLinkBtn.target = self
        createShareLinkBtn.action = #selector(createShareLinkClicked)
        stack.addArrangedSubview(createShareLinkBtn)

        addDivider()
        add(SectionHeadingView("Verlauf"), to: stack)
        configureList(historyListStack)
        add(historyListStack, to: stack)
    }

    // MARK: - Document Loading

    private func loadDocument(_ document: PaperlessDocument) {
        currentDocument = document
        isContentComplete = false
        loadedLocalFileURL = nil
        shownPageCount = nil
        showOriginal = false
        suggestions = nil
        notes = document.notes ?? []
        isLoadingNotes = document.notes == nil
        isInfoLoaded = false
        metadata = nil
        historyEntries = []
        shareLinks = []
        hasMetadataFailed = false
        historyError = nil
        shareLinksError = nil
        showContentNotice(false)
        clearNoteInput()
        ocrMatchRanges = []
        ocrCurrentMatchIndex = 0
        ocrSearchField.stringValue = ""
        ocrMatchLabel.stringValue = ""

        if let existingVersions = document.versions, !existingVersions.isEmpty {
            documentVersions = DocumentVersionsView.sortNewestFirst(existingVersions)
        } else {
            documentVersions = [
                DocumentVersionInfo(
                    id: document.id,
                    added: document.added,
                    versionLabel: nil,
                    checksum: document.checksum,
                    isRoot: true
                )
            ]
        }
        selectedVersionId = documentVersions.first?.id

        let initialDraft = DocumentDraft.from(document)
        originalDraft = initialDraft
        draft = initialDraft

        updateVersionBanner()
        InspectorSection.allCases.forEach(update)
        showStudiumSection(for: document)
        showDraft()
        updateCounts()
        scrollToTop()

        loadFileAndDetails(for: document, isOpening: true)
    }

    /// Whoever opens a document wants to see it: its file has the server and the connection to itself
    /// until it begins to arrive, but the rest does not wait for long. In the demo nothing has to wait.
    private func loadFileAndDetails(for document: PaperlessDocument, isOpening: Bool = false) {
        let file: LoadSteps.Load = { [weak self] in
            self?.loadViewerFile(for: document, isOpening: isOpening, answered: $0)
        }
        let details: LoadSteps.Load = { [weak self] answered in
            guard let self = self, self.currentDocument?.id == document.id else { return }
            self.fetchRemoteDocumentDetails(for: document)
            self.reloadStudiumSection()
            if self.activePage == .info { self.loadInfoIfNeeded() }
            answered()
        }
        let steps = LoadSteps(state.isDemoMode ? [[file, details]] : [[file], [details]], patience: 1)
        loading = steps
        steps.start()
    }

    private func effectiveVersionParamForAPI() -> Int? {
        guard let selected = selectedVersionId, let latest = latestVersionId, selected != latest else {
            return nil
        }
        return selected
    }

    private func scrollToTop() {
        for scroll in [detailsScroll, infoPage].compactMap({ $0 }) {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// Where reading goes on. An older version has other pages, and so has an original that is no PDF.
    private func bookmark(for document: PaperlessDocument) -> ReadingBookmark? {
        guard effectiveVersionParamForAPI() == nil,
              !showOriginal || document.mimeType == "application/pdf" else { return nil }
        return state.reading.bookmark(for: document.id)
    }

    /// - Parameter isOpening: The document was closed before, so the viewer says where it goes on.
    private func loadViewerFile(
        for document: PaperlessDocument, isOpening: Bool = false, answered: @escaping () -> Void = {}
    ) {
        loadedLocalFileURL = nil
        shownPageCount = nil
        viewer.showLoading(bookmark: bookmark(for: document), explainsStart: isOpening)
        updateFileRow()

        viewerGeneration += 1
        let generation = viewerGeneration
        showPlaceholder(for: document)
        DragFileManager.shared.ensureLocalFile(
            for: document,
            state: state,
            original: showOriginal,
            versionId: effectiveVersionParamForAPI(),
            onAnswer: answered
        ) { [weak self] result in
            answered()
            guard let self = self, self.viewerGeneration == generation else { return }
            switch result {
            case .success(let fileURL):
                self.loadedLocalFileURL = fileURL
                self.updateFileRow()
                // Large files take a while to open.
                Self.viewerQueue.async { [weak self] in
                    let content = DocumentViewerView.Content(contentsOf: fileURL)
                    DispatchQueue.main.async {
                        guard let self = self, self.viewerGeneration == generation else { return }
                        self.viewer.show(content, file: fileURL)
                    }
                }
            case .failure(let error):
                self.viewer.showMessage(error.userMessage) { [weak self] in
                    guard let self = self, let doc = self.currentDocument else { return }
                    self.loadViewerFile(for: doc, isOpening: isOpening)
                }
            }
        }
    }

    /// The list has a picture of the first page already. It is not worth a request that the file would
    /// have to share the server with. Older versions may look different.
    private func showPlaceholder(for document: PaperlessDocument) {
        placeholderToken?.cancel()
        placeholderToken = nil
        guard !showOriginal, effectiveVersionParamForAPI() == nil, document.isShownAsPages else { return }
        let generation = viewerGeneration
        placeholderToken = state.loadThumbnail(
            for: document, size: .card(scale: view.pixelsPerPoint), asksServer: false
        ) { [weak self] image in
            guard let self = self, self.viewerGeneration == generation, let image = image else { return }
            self.viewer.showPlaceholder(image, pageCount: document.pageCount ?? 1)
        }
    }

    private func fetchRemoteDocumentDetails(for document: PaperlessDocument) {
        let docID = document.id

        // Full document (may carry richer content/customFields/versions on live servers)
        state.fetchFullDocument(id: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            if case .success(let fullDoc) = result {
                self.currentDocument = fullDoc
                // Fields edited in the meantime stay as they are, the others follow the server.
                self.adoptServerDraft(DocumentDraft.from(fullDoc), sent: self.originalDraft)
                self.isContentComplete = true
                self.update(.metadata)
                self.state.adoptFullDocument(fullDoc)
            }
            self.showContentNotice(!self.isContentComplete)
            self.update(.content)
            let fullDoc = try? result.get()
            if let known = fullDoc?.notes {
                self.showNotes(known)
            } else {
                self.fetchNotes(docID: docID)
            }
            if let versions = fullDoc?.versions, !versions.isEmpty {
                self.adoptVersions(versions)
            } else {
                self.fetchVersions(docID: docID)
            }
        }

        state.fetchDocumentSuggestions(id: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            if case .success(let sug) = result {
                self.suggestions = sug
                self.showSuggestions()
            }
        }

        loadMetadata(for: document)
    }

    private func fetchNotes(docID: Int) {
        state.fetchDocumentNotes(id: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            self.showNotes((try? result.get()) ?? self.notes)
        }
    }

    private func showNotes(_ newNotes: [DocumentNote]) {
        let isChanged = notes != newNotes || isLoadingNotes
        isLoadingNotes = false
        notes = newNotes
        guard isChanged else { return }
        update(.notes)
        updateCounts()
    }

    private func fetchVersions(docID: Int) {
        state.fetchDocumentVersions(id: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            if case .success(let versions) = result, !versions.isEmpty {
                self.adoptVersions(versions)
            }
        }
    }

    private func adoptVersions(_ versions: [DocumentVersionInfo]) {
        let showsLatest = selectedVersionId == latestVersionId
        documentVersions = DocumentVersionsView.sortNewestFirst(versions)
        // The viewer loads the latest version without naming it, so the selection follows a new one.
        if showsLatest || !documentVersions.contains(where: { $0.id == selectedVersionId }) {
            selectedVersionId = latestVersionId
        }
        updateVersionBanner()
        update(.versions)
        updateCounts()
    }

    private func loadMetadata(for document: PaperlessDocument) {
        let docID = document.id
        let versionParam = effectiveVersionParamForAPI()
        metadataGeneration += 1
        let generation = metadataGeneration
        if hasMetadataFailed {
            hasMetadataFailed = false
            update(.metadata)
        }
        state.fetchDocumentMetadata(id: docID, versionId: versionParam) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID, self.metadataGeneration == generation else { return }
            // Those of another version would be wrong.
            self.metadata = try? result.get()
            self.hasMetadataFailed = self.metadata == nil
            self.updateFileRow()
            self.update(.metadata)
        }
    }

    private func loadInfoIfNeeded() {
        guard let docID = currentDocument?.id, !isInfoLoaded else { return }
        isInfoLoaded = true
        isLoadingInfo = true
        historyError = nil
        update(.history)
        state.fetchDocumentHistory(id: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            self.isLoadingInfo = false
            switch result {
            case .success(let entries): self.historyEntries = entries
            case .failure(let error):
                self.historyError = error.userMessage
                self.isInfoLoaded = false
            }
            self.update(.history)
        }

        isLoadingShareLinks = true
        shareLinksError = nil
        update(.shareLinks)
        state.fetchDocumentShareLinks(documentId: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            self.isLoadingShareLinks = false
            switch result {
            case .success(let links): self.shareLinks = links
            case .failure(let error):
                self.shareLinksError = error.userMessage
                self.isInfoLoaded = false
            }
            self.update(.shareLinks)
        }
    }

    /// Says that a part of the page is missing and offers to load it again.
    private func addLoadingError(_ text: String, to stack: NSStackView, retry: @escaping () -> Void) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = RedesignTheme.secondaryOnGlass
        label.preferredMaxLayoutWidth = Self.contentWidth
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(DetailChipButton(title: "Erneut versuchen", onClick: retry))
    }

    private func retryDetails() {
        guard let doc = currentDocument else { return }
        fetchRemoteDocumentDetails(for: doc)
    }

    /// The text and the custom fields only come with the full document.
    private var isWaitingForContent: Bool { draft != nil && draft?.content == nil && contentNotice.isHidden }

    /// Says that the full document is missing. Until it is there the text cannot be edited.
    private func showContentNotice(_ isShown: Bool) {
        contentNotice.setIsHidden(!isShown)
        showCustomFields()
        // Never both at once, not even in between.
        (isShown ? contentTopWithoutNotice : contentTopWithNotice)?.isActive = false
        (isShown ? contentTopWithNotice : contentTopWithoutNotice)?.isActive = true
    }

    /// The document was changed on the server, so its history has a new entry.
    private func reloadInfo() {
        isInfoLoaded = false
        if activePage == .info { loadInfoIfNeeded() }
    }

    // MARK: - Versions & Variants

    private func selectVersion(_ versionId: Int) {
        guard let doc = currentDocument else { return }
        selectedVersionId = versionId
        updateVersionBanner()
        update(.versions)
        updateCounts()
        loadViewerFile(for: doc)
        loadMetadata(for: doc)
    }

    private func updateVersionBanner() {
        guard documentVersions.count > 1, let selected = selectedVersionId, selected != latestVersionId,
              let index = documentVersions.firstIndex(where: { $0.id == selected }) else {
            viewer.setVersionBanner(nil)
            return
        }
        let version = documentVersions[index]
        var parts = ["Version \(documentVersions.count - index) von \(documentVersions.count)"]
        if let label = version.versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            parts.append(label)
        }
        if let added = version.added, !added.isEmpty { parts.append(DateFormatting.formatMediumGermanDate(added)) }
        viewer.setVersionBanner("Ältere Version wird angezeigt (\(parts.joined(separator: " · ")))")
    }

    private var hasArchiveVersion: Bool {
        metadata?.hasArchiveVersion ?? (currentDocument?.archivedFileName != nil)
    }

    /// Without an archive version the server delivers the original anyway.
    private var isShowingOriginal: Bool { showOriginal || !hasArchiveVersion }

    private func showVariant(original: Bool) {
        guard let doc = currentDocument, original != isShowingOriginal else { return }
        showOriginal = original
        loadViewerFile(for: doc)
    }

    private func updateCounts() {
        notesHeading.setCount(notes.count)
        versionsHeading.setCount(documentVersions.count > 1 ? documentVersions.count : nil)
    }

    // MARK: - Showing the Draft

    private func updateFileRow() {
        guard let document = currentDocument else { return }
        let size = isShowingOriginal ? metadata?.originalSize : (metadata?.archiveSize ?? metadata?.originalSize)
        // The archive version is always a PDF.
        let type = isShowingOriginal ? (metadata?.originalMimeType ?? document.mimeType) : "application/pdf"
        fileRow.configure(
            document: document,
            state: state,
            text: FileSummary.text(
                mimeType: type,
                fileName: document.originalFileName,
                pageCount: shownPageCount ?? document.pageCount,
                size: size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
            ),
            isLocallyReady: loadedLocalFileURL != nil
        )
    }

    /// Shows the draft. Controls that show the right thing already are left alone, so typing,
    /// focus and open lists survive updates from the background.
    private func showDraft() {
        guard let draft = draft else { return }
        titleEditor.show(draft.title)

        updateLookups()
        correspondentChoice.show(lookupEntries.correspondents, selectedID: draft.correspondent)
        documentTypeChoice.show(lookupEntries.documentTypes, selectedID: draft.documentType)
        createdDateView.show(iso: draft.createdDate)
        storagePathChoice.show(lookupEntries.storagePaths, selectedID: draft.storagePath)
        asnView.show(draft.archiveSerialNumberText)
        addedView.show(DateFormatting.formatGermanDateTime(currentDocument?.added))

        showTags()
        showCustomFields()
        showSuggestions()
        update(.content)
        updateEditingState()
    }

    private func updateLookups() {
        let lookups = Lookups(
            correspondents: state.correspondents, documentTypes: state.documentTypes, storagePaths: state.storagePaths
        )
        guard lookups != shownLookups else { return }
        shownLookups = lookups
        lookupEntries = (
            ChoiceEntry.sorted(lookups.correspondents.map { ChoiceEntry(id: $0.id, title: $0.name) }),
            ChoiceEntry.sorted(lookups.documentTypes.map { ChoiceEntry(id: $0.id, title: $0.name) }),
            ChoiceEntry.sorted(lookups.storagePaths.map { ChoiceEntry(id: $0.id, title: $0.name) })
        )
    }

    /// Takes over what the server has, except where the user has typed since `sent`.
    private func adoptServerDraft(_ server: DocumentDraft, sent: DocumentDraft?) {
        if let current = draft, let sent = sent {
            draft = DocumentDraft.merged(sent: sent, current: current, server: server)
        } else {
            draft = server
        }
        originalDraft = server
        showDraft()
    }

    private func updateEditingState() {
        let next = DetailEditingState(
            hasChanges: hasUnsavedChanges, isSaving: isSavingDocument, hasNext: state.canNavigateNextDocument,
            isReadOnly: currentDocument?.isReadOnly == true
        )
        updateInboxStrip()
        guard next != shownEditingState else { return }
        shownEditingState = next
        (studiumView as? StudiumDocumentEventView)?.setHasUnsavedChanges(next.hasChanges)
        onEditingStateChange?(next)
    }

    // MARK: - Suggestions

    private func showSuggestions() {
        let items = currentSuggestions(), fitsAll = items.count > 1 && filledDraft(with: items) != draft
        if let shown = shownSuggestions, shown == (items, fitsAll) { return }
        shownSuggestions = (items, fitsAll)
        clearStack(suggestionsStack)
        suggestionsContainer.setIsHidden(items.isEmpty)
        guard !items.isEmpty else { return }

        let icon = NSImageView()
        icon.image = VectorIcons.icon(.sparkle, size: 12, template: true)
        icon.contentTintColor = RedesignTheme.accentOnGlass
        let title = NSTextField(labelWithString: "Vorschläge (Klick übernimmt)")
        title.font = SectionHeadingView.font
        title.textColor = RedesignTheme.accentOnGlass
        let header = NSStackView(views: [icon, title])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 5
        suggestionsStack.addArrangedSubview(header)

        for item in items {
            suggestionsStack.addArrangedSubview(DetailChipButton(title: item.label) { [weak self] in self?.apply(item) })
        }
        guard fitsAll else { return }
        let all = PillTextButton(title: "Alle Vorschläge übernehmen", style: .accentSoft, height: 25)
        all.isOnGlass = true
        all.toolTip = "Füllt leere Felder und ergänzt Tags. Was schon da ist, bleibt, und gespeichert wird noch nichts."
        all.onClick = { [weak self] in self?.applyAllSuggestions() }
        suggestionsStack.addArrangedSubview(all)
    }

    /// `nil` if there is nothing to fill or the user may only look at the document.
    private func filledDraft(with items: [Suggestion]) -> DocumentDraft? {
        guard currentDocument?.isReadOnly == false else { return draft }
        return draft?.filled(with: items.map { $0.value }, inbox: state.inboxTags)
    }

    private func applyAllSuggestions() {
        draft = filledDraft(with: currentSuggestions())
        showDraft()
    }

    private func currentSuggestions() -> [Suggestion] {
        guard let sug = suggestions, let draft = draft else { return [] }
        var items: [Suggestion] = []
        for id in sug.correspondents ?? [] where draft.correspondent != id {
            if let name = state.correspondent(for: id)?.name { items.append(.correspondent(id, name: name)) }
        }
        for id in sug.documentTypes ?? [] where draft.documentType != id {
            if let name = state.documentType(for: id)?.name { items.append(.documentType(id, name: name)) }
        }
        for id in sug.storagePaths ?? [] where draft.storagePath != id {
            if let name = state.storagePath(for: id)?.name { items.append(.storagePath(id, name: name)) }
        }
        for id in sug.tags ?? [] where !draft.tags.contains(id) {
            if let name = state.tag(for: id)?.name { items.append(.tag(id, name: name)) }
        }
        for rawDate in sug.dates ?? [] {
            let shortDate = String(rawDate.prefix(10))
            if !shortDate.isEmpty && draft.createdDate != shortDate { items.append(.date(shortDate)) }
        }
        return items
    }

    private func apply(_ suggestion: Suggestion) {
        switch suggestion {
        case .correspondent(let id, _): draft?.correspondent = id
        case .documentType(let id, _): draft?.documentType = id
        case .storagePath(let id, _): draft?.storagePath = id
        case .tag(let id, _): addTag(id)
        case .date(let date): draft?.createdDate = date
        }
        showDraft()
    }

    // MARK: - Tags (D4)

    private func showTags() {
        tagFlow.show((draft?.tags ?? []).compactMap { state.tag(for: $0) }.map {
            TagFlowView.Chip(id: $0.id, name: $0.name, color: $0.color)
        })
    }

    private func addTag(_ tagID: Int) {
        guard var d = draft, !d.tags.contains(tagID) else { return }
        d.tags.append(tagID)
        d.tags.sort()
        draft = d
    }

    private func removeTag(_ tagID: Int) {
        draft?.tags.removeAll { $0 == tagID }
        showDraft()
    }

    @objc private func addTagClicked() {
        let used = Set(draft?.tags ?? [])
        let entries = state.tags.filter { !used.contains($0.id) }.map { ChoiceEntry(id: $0.id, title: $0.name, color: $0.color) }
        tagPopover.toggle(
            from: tagFlow.addButton,
            options: ChoicePopover.Options(
                entries: ChoiceEntry.sorted(entries), selectedID: -1, emptyTitle: nil,
                searchPlaceholder: "Tag suchen", emptyListText: "Alle Tags sind zugewiesen"
            ),
            onPick: { [weak self] id in
                guard let self = self, let id = id else { return }
                self.addTag(id)
                self.showDraft()
            },
            onCreate: state.hasPermission("add_tag") ? { [weak self] in self?.createTag(named: $0) } : nil
        )
    }

    /// Makes the tag on the server and gives it to the document that asked for it.
    private func createTag(named name: String) {
        // The list offers only unused tags, so the name may belong to one the document has already.
        if let known = state.tags.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) {
            addTag(known.id)
            showDraft()
            return
        }
        let documentID = currentDocument?.id
        state.createTag(named: name) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let tag):
                self.state.showToast("Tag „\(tag.name)“ angelegt.")
                guard self.currentDocument?.id == documentID else { return }
                self.addTag(tag.id)
                self.showDraft()
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    // MARK: - Custom Fields

    private func showCustomFields() {
        guard let draft = draft else { return }
        let fields = draft.customFields ?? []
        let isKnown = draft.customFields != nil
        let hasFailed = !isKnown && !contentNotice.isHidden
        customFieldsNotice.setIsHidden(!hasFailed)
        noCustomFieldsLabel.setIsHidden(!fields.isEmpty || hasFailed)
        noCustomFieldsLabel.stringValue = isKnown ? "Keine eigenen Felder zugewiesen" : "Eigene Felder werden geladen …"
        if let shown = shownCustomFields, shown.values == draft.customFields, shown.definitions == state.customFields {
            return
        }
        shownCustomFields = (draft.customFields, state.customFields)
        let editedID = customFieldInputs.first { $0.value.isEditing }?.key
        customFieldInputs = [:]
        customFieldRows.show(fields.map(makeCustomFieldRow))
        customFieldRows.setIsHidden(fields.isEmpty)
        if let id = editedID, let input = customFieldInputs[id] { view.window?.makeFirstResponder(input.field) }

        let canAdd = !availableCustomFields.isEmpty
        addFieldButton.isEnabled = canAdd
        addFieldButton.alphaValue = canAdd ? 1 : 0.45
        addFieldButton.toolTip = canAdd ? "Eigenes Feld hinzufügen" : "Keine weiteren Felder verfügbar"
    }

    private var availableCustomFields: [CustomField] {
        guard let used = draft?.customFields.map({ Set($0.map { $0.field }) }) else { return [] }
        return state.customFields.filter { !used.contains($0.id) }
    }

    private func makeCustomFieldRow(for instance: CustomFieldInstance) -> ValueRowView {
        let definition = state.customField(for: instance.field)
        let name = definition?.name ?? "Feld #\(instance.field)"
        let remove = DetailActionIconButton(
            icon: .close, size: 9, tint: RedesignTheme.secondaryOnGlass, tooltip: "\(name) entfernen"
        ) { [weak self] in self?.removeCustomField(fieldID: instance.field) }
        return ValueRowView(
            label: name,
            control: makeCustomFieldControl(instance: instance, definition: definition, name: name),
            removeButton: remove
        )
    }

    private func makeCustomFieldControl(
        instance: CustomFieldInstance, definition: CustomField?, name: String
    ) -> NSView & ValueControl {
        let fieldID = instance.field
        let dataType = definition?.dataType ?? .string
        switch dataType {
        case .boolean:
            let check = CheckValueView(accessibilityLabel: name)
            check.show(instance.value.boolValue == true)
            check.onChange = { [weak self] in self?.setCustomFieldValue(fieldID: fieldID, value: .bool($0)) }
            return check

        case .select:
            // Options have texts as ids, the list works with their positions.
            let options = definition?.extraData?.selectOptions ?? []
            let current = instance.value.stringValue ?? instance.value.intValue.map { String($0) }
            let choice = ChoiceButton(style: .inline, placeholder: "Keine Auswahl", accessibilityLabel: name)
            choice.show(
                options.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.label) },
                selectedID: options.firstIndex { $0.id == current || $0.label == current }
            )
            choice.onSelect = { [weak self] index in
                let value = index.flatMap { options.indices.contains($0) ? AnyCodableValue.string(options[$0].id) : nil }
                self?.setCustomFieldValue(fieldID: fieldID, value: value ?? .null)
            }
            return choice

        case .date:
            let date = DateValueView(isOptional: true, accessibilityLabel: name)
            date.show(iso: instance.value.isNull ? "" : instance.value.displayString)
            date.onChange = { [weak self] in
                self?.setCustomFieldValue(fieldID: fieldID, value: $0.isEmpty ? .null : .string($0))
            }
            customFieldInputs[fieldID] = date
            return date

        default:
            let input = TextValueView(placeholder: placeholder(for: dataType, definition), accessibilityLabel: name)
            input.show(text(of: instance.value, dataType))
            input.onChange = { [weak self] in
                self?.setCustomFieldValue(fieldID: fieldID, value: Self.value(of: $0, dataType))
            }
            customFieldInputs[fieldID] = input
            return input
        }
    }

    private func placeholder(for dataType: CustomFieldDataType, _ definition: CustomField?) -> String {
        switch dataType {
        case .integer: return "0"
        case .float: return "0.0"
        case .monetary: return "\(definition?.extraData?.defaultCurrency ?? "EUR")0.00"
        case .url: return "https://"
        case .documentlink: return "Dokument-IDs, z. B. 12, 18"
        default: return "Kein Wert"
        }
    }

    private func text(of value: AnyCodableValue, _ dataType: CustomFieldDataType) -> String {
        switch dataType {
        case .integer: return value.intValue.map { String($0) } ?? value.stringValue ?? ""
        case .float: return value.doubleValue.map { String($0) } ?? value.stringValue ?? ""
        case .documentlink:
            return (value.arrayValue ?? []).compactMap { $0.intValue.map { String($0) } }.joined(separator: ", ")
        default: return value.isNull ? "" : value.displayString
        }
    }

    private static func value(of text: String, _ dataType: CustomFieldDataType) -> AnyCodableValue {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return dataType == .documentlink ? .array([]) : .null }
        switch dataType {
        case .integer:
            return Int(raw).map { .int($0) } ?? .string(raw)
        case .float:
            return Double(raw.replacingOccurrences(of: ",", with: ".")).map { .double($0) } ?? .string(raw)
        case .documentlink:
            return .array(raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.map { .int($0) })
        default:
            return .string(text)
        }
    }

    private func removeCustomField(fieldID: Int) {
        draft?.customFields?.removeAll { $0.field == fieldID }
        showDraft()
    }

    /// The control shows the value already, so it is not built again.
    private func setCustomFieldValue(fieldID: Int, value: AnyCodableValue) {
        guard var fields = draft?.customFields, let idx = fields.firstIndex(where: { $0.field == fieldID }) else { return }
        fields[idx] = CustomFieldInstance(field: fieldID, value: value)
        draft?.customFields = fields
        shownCustomFields?.values = fields
        updateEditingState()
    }

    @objc private func addFieldClicked() {
        let entries = availableCustomFields.map { ChoiceEntry(id: $0.id, title: "\($0.name) (\($0.dataType.displayName))") }
        fieldPopover.toggle(
            from: addFieldButton,
            options: ChoicePopover.Options(
                entries: ChoiceEntry.sorted(entries), selectedID: -1, emptyTitle: nil, searchPlaceholder: "Feld suchen"
            ),
            onPick: { [weak self] id in
                if let id = id { self?.addCustomField(id) }
            }
        )
    }

    private func addCustomField(_ fieldID: Int) {
        guard let fields = draft?.customFields, !fields.contains(where: { $0.field == fieldID }) else { return }
        let value: AnyCodableValue
        switch state.customField(for: fieldID)?.dataType {
        case .boolean: value = .bool(false)
        case .documentlink: value = .array([])
        default: value = .null
        }
        draft?.customFields = fields + [CustomFieldInstance(field: fieldID, value: value)]
        showDraft()
    }

    // MARK: - Study Event

    private func reloadStudiumSection() {
        (studiumView as? StudiumDocumentEventView)?.reload()
    }

    private func showStudiumSection(for document: PaperlessDocument) {
        if let shown = studiumView as? StudiumDocumentEventView {
            shown.update(document: document)
            return
        }
        clearStack(studiumSlot)
        let section = studiumSectionBuilder?(document)
        studiumView = section
        studiumSlot.isHidden = section == nil
        studiumDivider.isHidden = section == nil
        guard let shown = section else { return }
        add(shown, to: studiumSlot)
        (shown as? StudiumDocumentEventView)?.setHasUnsavedChanges(hasUnsavedChanges)
    }

    // MARK: - Notes UI

    private func rebuildNotesListUI() {
        clearStack(notesListStack)
        // The heading tells how many there are.
        notesListStack.isHidden = notes.isEmpty && !isLoadingNotes

        if isLoadingNotes && notes.isEmpty {
            let lbl = NSTextField(labelWithString: "Notizen werden geladen …")
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = RedesignTheme.secondaryOnGlass
            notesListStack.addArrangedSubview(lbl)
            return
        }

        for note in notes {
            let card = DetailSurfaceCard()
            card.translatesAutoresizingMaskIntoConstraints = false

            let cardStack = NSStackView()
            cardStack.orientation = .vertical
            cardStack.alignment = .leading
            cardStack.spacing = 6
            cardStack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            cardStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cardStack)

            let metaRow = NSStackView()
            metaRow.orientation = .horizontal
            metaRow.alignment = .centerY
            metaRow.spacing = 6

            let authorName: String = {
                if let u = note.user {
                    let full = [u.firstName, u.lastName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
                    if !full.isEmpty { return full }
                    if let un = u.username, !un.isEmpty { return un }
                }
                return "Benutzer"
            }()

            let authorLabel = NSTextField(labelWithString: authorName)
            authorLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            authorLabel.textColor = RedesignTheme.textPrimary

            let dateLabel = NSTextField(labelWithString: DateFormatting.formatMediumGermanDate(note.created))
            dateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            dateLabel.textColor = RedesignTheme.secondaryOnGlass

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let deleteBtn = DetailActionIconButton(icon: .trash, size: 12, tint: RedesignTheme.dangerOnGlass, tooltip: "Notiz löschen") { [weak self] in
                self?.deleteNote(note.id)
            }

            metaRow.addArrangedSubview(authorLabel)
            metaRow.addArrangedSubview(dateLabel)
            metaRow.addArrangedSubview(spacer)
            metaRow.addArrangedSubview(deleteBtn)

            let bodyLabel = NSTextField(wrappingLabelWithString: note.note ?? "")
            bodyLabel.font = NSFont.systemFont(ofSize: 12.5)
            bodyLabel.textColor = RedesignTheme.textPrimary
            bodyLabel.isSelectable = true

            cardStack.addArrangedSubview(metaRow)
            cardStack.addArrangedSubview(bodyLabel)

            NSLayoutConstraint.activate([
                cardStack.topAnchor.constraint(equalTo: card.topAnchor),
                cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                metaRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -20)
            ])

            notesListStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: notesListStack.widthAnchor).isActive = true
        }
    }

    // MARK: - Info, Share Links & History UI

    private func rebuildMetadataUI() {
        clearStack(metadataStack)

        guard let doc = currentDocument else { return }

        if let meta = metadata {
            addInfoRow(to: metadataStack, key: "Original-Dateiname", value: meta.originalFilename ?? doc.originalFileName ?? "–")
            if let origSize = meta.originalSize {
                addInfoRow(to: metadataStack, key: "Originalgröße", value: ByteCountFormatter.string(fromByteCount: Int64(origSize), countStyle: .file))
            }
            if let archSize = meta.archiveSize {
                addInfoRow(to: metadataStack, key: "Archivgröße", value: ByteCountFormatter.string(fromByteCount: Int64(archSize), countStyle: .file))
            }
            addInfoRow(to: metadataStack, key: "MIME-Typ", value: meta.originalMimeType ?? doc.mimeType ?? "–")
            if let lang = meta.lang, !lang.isEmpty {
                addInfoRow(to: metadataStack, key: "Sprache", value: lang)
            }
            addInfoRow(to: metadataStack, key: "Archivversion", value: (meta.hasArchiveVersion == true) ? "Vorhanden" : "Nicht vorhanden")
            if let origSum = meta.originalChecksum, !origSum.isEmpty {
                addInfoRow(to: metadataStack, key: "Original-Checksum", value: origSum, monospace: true)
            }
            if let archSum = meta.archivedChecksum, !archSum.isEmpty {
                addInfoRow(to: metadataStack, key: "Archiv-Checksum", value: archSum, monospace: true)
            }
        } else {
            addInfoRow(to: metadataStack, key: "Dateiname", value: doc.originalFileName ?? FilenameBuilder.suggestedFilename(for: doc))
            addInfoRow(to: metadataStack, key: "MIME-Typ", value: doc.mimeType ?? "–")
            if let pages = doc.pageCount {
                addInfoRow(to: metadataStack, key: "Seiten", value: "\(pages)")
            }
            if hasMetadataFailed {
                addLoadingError("Weitere Metadaten konnten nicht geladen werden.", to: metadataStack) { [weak self] in
                    guard let self = self, let doc = self.currentDocument else { return }
                    self.loadMetadata(for: doc)
                }
                return
            }
            let loading = NSTextField(labelWithString: "Weitere Metadaten werden geladen …")
            loading.font = NSFont.systemFont(ofSize: 11.5)
            loading.textColor = RedesignTheme.secondaryOnGlass
            metadataStack.addArrangedSubview(loading)
        }
    }

    private func rebuildShareLinksUI() {
        clearStack(shareLinksListStack)

        if let error = shareLinksError {
            addLoadingError("Freigabelinks konnten nicht geladen werden: \(error)", to: shareLinksListStack) { [weak self] in
                self?.loadInfoIfNeeded()
            }
        } else if shareLinks.isEmpty {
            let empty = NSTextField(
                labelWithString: isLoadingShareLinks ? "Freigabelinks werden geladen …" : "Keine aktiven Freigabelinks."
            )
            empty.font = NSFont.systemFont(ofSize: 12)
            empty.textColor = RedesignTheme.secondaryOnGlass
            shareLinksListStack.addArrangedSubview(empty)
        }

        for link in shareLinks {
            let card = DetailSurfaceCard()
            card.translatesAutoresizingMaskIntoConstraints = false

            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 4
            stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            stack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(stack)

            let fullURL = state.publicShareURL(for: link.slug)
            let urlField = NSTextField(labelWithString: fullURL)
            urlField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
            urlField.textColor = RedesignTheme.accentOnGlass
            urlField.lineBreakMode = .byTruncatingMiddle

            let expText: String
            if let exp = link.expiration, !exp.isEmpty {
                expText = "Ablauf: \(DateFormatting.formatMediumGermanDate(exp))"
            } else {
                expText = "Kein Ablaufdatum"
            }

            let metaLbl = NSTextField(labelWithString: "\(link.fileVersion.displayLabel) · \(expText)")
            metaLbl.font = NSFont.systemFont(ofSize: 11)
            metaLbl.textColor = RedesignTheme.secondaryOnGlass

            let actionsRow = NSStackView()
            actionsRow.orientation = .horizontal
            actionsRow.alignment = .centerY
            actionsRow.spacing = 6

            let copyBtn = DetailChipButton(title: "Link kopieren") { [weak self] in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fullURL, forType: .string)
                self?.state.showToast("Freigabelink in die Zwischenablage kopiert.")
            }

            let delBtn = DetailActionIconButton(icon: .trash, size: 12, tint: RedesignTheme.dangerOnGlass, tooltip: "Freigabelink löschen") { [weak self] in
                self?.deleteShareLink(link.id)
            }

            actionsRow.addArrangedSubview(copyBtn)
            actionsRow.addArrangedSubview(delBtn)

            stack.addArrangedSubview(urlField)
            stack.addArrangedSubview(metaLbl)
            stack.addArrangedSubview(actionsRow)

            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: card.topAnchor),
                stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                urlField.widthAnchor.constraint(lessThanOrEqualToConstant: Self.contentWidth - 20)
            ])

            shareLinksListStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: shareLinksListStack.widthAnchor).isActive = true
        }
    }

    private func rebuildHistoryUI() {
        clearStack(historyListStack)

        if isLoadingInfo && historyEntries.isEmpty {
            let lbl = NSTextField(labelWithString: "Verlauf wird geladen …")
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = RedesignTheme.secondaryOnGlass
            historyListStack.addArrangedSubview(lbl)
            return
        }

        if let error = historyError {
            addLoadingError("Verlauf konnte nicht geladen werden: \(error)", to: historyListStack) { [weak self] in
                self?.loadInfoIfNeeded()
            }
        } else if historyEntries.isEmpty {
            let lbl = NSTextField(labelWithString: "Keine Verlaufseinträge vorhanden.")
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = RedesignTheme.secondaryOnGlass
            historyListStack.addArrangedSubview(lbl)
            return
        }

        for entry in historyEntries {
            let card = DetailSurfaceCard()
            card.translatesAutoresizingMaskIntoConstraints = false

            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 4
            stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            stack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(stack)

            let actionText: String = {
                switch entry.action.lowercased() {
                case "create": return "Erstellt"
                case "update": return "Geändert"
                case "delete": return "Gelöscht"
                default: return entry.action
                }
            }()

            let actorName = entry.actor?.username ?? "System"
            let dateStr = DateFormatting.formatMediumGermanDate(entry.timestamp)
            let headerLbl = NSTextField(labelWithString: "\(actionText) · \(actorName) · \(dateStr)")
            headerLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            headerLbl.textColor = RedesignTheme.textPrimary
            stack.addArrangedSubview(headerLbl)

            if !entry.changes.isEmpty {
                let changeLines = entry.changes
                    .sorted { $0.key < $1.key }
                    .map { key, val -> String in
                        if let pair = val.arrayValue, pair.count == 2 {
                            return "\(key): \(pair[0].displayString) → \(pair[1].displayString)"
                        }
                        return "\(key): \(val.displayString)"
                    }
                    .joined(separator: "\n")
                let changesLbl = NSTextField(wrappingLabelWithString: changeLines)
                changesLbl.font = NSFont.systemFont(ofSize: 11)
                changesLbl.textColor = RedesignTheme.secondaryOnGlass
                changesLbl.isSelectable = true
                stack.addArrangedSubview(changesLbl)
            }

            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: card.topAnchor),
                stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                stack.bottomAnchor.constraint(equalTo: card.bottomAnchor)
            ])

            historyListStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: historyListStack.widthAnchor).isActive = true
        }
    }

    private func addInfoRow(to stack: NSStackView, key: String, value: String, monospace: Bool = false) {
        let block = NSStackView()
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 1

        let k = NSTextField(labelWithString: key)
        k.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        k.textColor = RedesignTheme.secondaryOnGlass

        let v = NSTextField(wrappingLabelWithString: value)
        v.font = monospace
            ? (NSFont.userFixedPitchFont(ofSize: 11) ?? NSFont.systemFont(ofSize: 11.5))
            : NSFont.systemFont(ofSize: 12.5, weight: .medium)
        v.textColor = RedesignTheme.textPrimary
        v.isSelectable = true

        block.addArrangedSubview(k)
        block.addArrangedSubview(v)
        stack.addArrangedSubview(block)
    }

    private func clearStack(_ stack: NSStackView) {
        for sub in stack.arrangedSubviews {
            stack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
    }

    // MARK: - Save / Discard / Trash

    private struct PatchValidationError: Error {
        let message: String
    }

    private func buildPatch() -> Result<DocumentPatch, PatchValidationError> {
        guard let orig = originalDraft, let cur = draft else {
            return .success(DocumentPatch())
        }
        var patch = DocumentPatch()

        if cur.title != orig.title {
            patch.title = .value(cur.title)
        }

        let trimmedDate = cur.createdDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let origDate = orig.createdDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDate != origDate, !trimmedDate.isEmpty {
            guard GermanDateInput.isValid(iso: trimmedDate) else {
                return .failure(PatchValidationError(message: "„\(trimmedDate)“ ist kein Datum. Bitte wie 22.12.2026 eingeben."))
            }
            patch.created = .value(trimmedDate)
        }

        if cur.correspondent != orig.correspondent {
            patch.correspondent = patchField(cur.correspondent)
        }
        if cur.documentType != orig.documentType {
            patch.documentType = patchField(cur.documentType)
        }
        if cur.storagePath != orig.storagePath {
            patch.storagePath = patchField(cur.storagePath)
        }

        let trimmedASN = cur.archiveSerialNumberText.trimmingCharacters(in: .whitespacesAndNewlines)
        let origASN = orig.archiveSerialNumberText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedASN != origASN {
            if trimmedASN.isEmpty {
                patch.archiveSerialNumber = .null
            } else if let intVal = Int(trimmedASN), intVal >= 0 {
                patch.archiveSerialNumber = .value(intVal)
            } else {
                return .failure(PatchValidationError(message: "Ungültige Archivnummer (nur positive Ganzzahlen erlaubt)."))
            }
        }

        if cur.tags.sorted() != orig.tags.sorted() {
            patch.tags = .value(cur.tags.sorted())
        }

        if let fields = cur.changedCustomFields(since: orig) {
            for field in fields where state.customField(for: field.field)?.dataType == .date {
                if let text = field.value.stringValue, !text.isEmpty, !GermanDateInput.isValid(iso: text) {
                    let name = state.customField(for: field.field)?.name ?? "Eigenes Feld"
                    return .failure(PatchValidationError(message: "\(name): „\(text)“ ist kein Datum. Bitte wie 22.12.2026 eingeben."))
                }
            }
            patch.customFields = .value(fields)
        }

        if isContentComplete, let text = cur.changedContent(since: orig) {
            patch.content = .value(text)
        }

        return .success(patch)
    }

    private func patchField<T>(_ optional: T?) -> PatchField<T> {
        if let val = optional {
            return .value(val)
        }
        return .null
    }

    func saveCurrentDocument(openNextAfter: Bool) {
        guard let doc = currentDocument, !isSavingDocument else { return }

        if !hasUnsavedChanges {
            if openNextAfter && state.canNavigateNextDocument {
                state.openNextDocument()
            }
            return
        }

        guard !doc.isReadOnly else {
            state.showToast("Du darfst dieses Dokument nur ansehen. Deine Änderungen lassen sich nicht speichern.", isError: true)
            return
        }

        let patchResult = buildPatch()
        let patch: DocumentPatch
        switch patchResult {
        case .success(let p):
            patch = p
        case .failure(let err):
            state.showToast(err.message, isError: true)
            return
        }

        if patch.isEmpty {
            // Only spaces or the order differ, which the server would not keep.
            draft = originalDraft
            showDraft()
            if openNextAfter && state.canNavigateNextDocument {
                state.openNextDocument()
            }
            return
        }

        // Saving may drop the document from the current list (e.g. inbox), so remember its neighbour.
        let nextDocument: PaperlessDocument? = {
            guard openNextAfter, let idx = state.currentDocumentIndex, idx + 1 < state.documents.count else { return nil }
            return state.documents[idx + 1]
        }()

        send(patch, for: doc, done: "Dokument gespeichert.") { [weak self] in
            if let next = nextDocument, self?.state.openDocument?.id == doc.id { self?.state.openDocumentDetail(next) }
        }
    }

    /// Saves the edits. If that fails, the document stays open with everything typed.
    private func send(_ patch: DocumentPatch, for doc: PaperlessDocument, done: String, onSaved: @escaping () -> Void) {
        isSavingDocument = true
        updateEditingState()
        let sentDraft = draft
        // The form shows the latest version whatever the viewer shows, so its text belongs to that one.
        state.patchDocument(id: doc.id, patch: patch) { [weak self] result in
            guard let self = self else { return }
            self.isSavingDocument = false
            switch result {
            case .success(let updated):
                if self.currentDocument?.id == updated.id {
                    self.currentDocument = updated
                    // What was typed while the save was running stays, and stays unsaved.
                    self.adoptServerDraft(DocumentDraft.from(updated), sent: sentDraft)
                    self.reloadInfo()
                }
                self.state.showToast(done)
                onSaved()
            case .failure(let error):
                self.state.inbox.report(error)
            }
            self.updateEditingState()
        }
    }

    // MARK: - Inbox

    private func updateInboxStrip() {
        // Another document is about to be shown. It decides about the strip.
        guard currentDocument == nil || currentDocument?.id == state.openDocument?.id else { return }
        guard let doc = currentDocument, isInboxDocument(doc) else {
            if !inboxStrip.isHidden {
                inboxStrip.isHidden = true
                view.needsLayout = true
            }
            return
        }
        inboxStrip.show(InboxStripState(
            progress: state.inbox.progress(for: doc), isReadOnly: doc.isReadOnly,
            isBusy: isSavingDocument || state.inbox.isLooking(from: doc.id)
        ))
        if inboxStrip.isHidden {
            inboxStrip.isHidden = false
            view.needsLayout = true
        }
    }

    /// Also while the next one is looked for: the strip must not go and come back in between.
    private func isInboxDocument(_ document: PaperlessDocument) -> Bool {
        state.inboxTags.contain(document) || state.inbox.isLooking(from: document.id)
    }

    /// Whether the open document is in the inbox and nothing is on its way.
    var canGoOnInInbox: Bool {
        guard let doc = currentDocument, !isSavingDocument else { return false }
        return state.inboxTags.contain(doc) && !state.inbox.isLooking(from: doc.id)
    }

    /// Saves the edits, takes the document out of the inbox in the same request and opens the next one.
    func finishInboxDocument() {
        guard let doc = currentDocument, canGoOnInInbox, !state.inbox.isTooSoon else { return }
        guard !doc.isReadOnly else {
            state.showToast("Du darfst dieses Dokument nur ansehen. Deshalb bleibt es im Posteingang.", isError: true)
            return
        }
        // Undoing in a field that keeps the focus would bring this text into the next document.
        view.window?.makeFirstResponder(nil)
        let patch: DocumentPatch
        switch buildPatch() {
        case .success(let changes): patch = state.inboxTags.finishing(changes)
        case .failure(let error): return state.showToast(error.message, isError: true)
        }
        // Afterwards it would be too late to stay with the document because of the note.
        guard unsentNote.isEmpty || confirmDiscardingNote() else { return }
        let place = state.inbox.place(of: doc.id)
        send(patch, for: doc, done: "Dokument erledigt.") { [weak self] in self?.state.inbox.finish(doc.id, from: place) }
    }

    /// Opens the next one and leaves this one as it is.
    func skipInboxDocument() {
        guard let doc = currentDocument, canGoOnInInbox, !state.inbox.isKeyRepeating, confirmDiscardingChanges() else { return }
        view.window?.makeFirstResponder(nil)
        showDraft()
        state.inbox.skip(doc.id)
    }

    private func confirmDiscardingNote() -> Bool {
        let question = ConfirmDialog.Question(
            title: "Angefangene Notiz verwerfen?",
            message: "Die Notiz wurde noch nicht hinzugefügt. Sonst wird alles gespeichert.",
            confirmTitle: "Weiter bearbeiten", cancelTitle: nil, sideTitle: "Verwerfen", icon: .edit
        )
        guard ConfirmDialog.askAndWait(question, in: view.window) == .side else { return false }
        clearNoteInput()
        return true
    }

    // MARK: - Actions of the Header (D9)

    /// - Parameter button: Where menus and the sharing list open.
    func perform(_ action: DetailAction, from button: NSView) {
        switch action {
        case .preview, .export: break // belongs to the window
        case .share: share(from: button)
        case .trash: moveToTrash()
        case .more:
            let menu = makeMoreMenu()
            openMenu = menu
            menu.popUp(
                positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.height + 6 : -6), in: button
            )
            openMenu = nil
        case .discard: discardChanges()
        case .save: saveCurrentDocument(openNextAfter: false)
        case .saveAndNext: saveCurrentDocument(openNextAfter: true)
        }
    }

    /// Everything that is needed less often. The PDF editor is not here: it belongs to the PDF window (X6).
    func makeMoreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ icon: VectorIcons.Name, _ action: Selector, isEnabled: Bool = true, isOn: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = VectorIcons.icon(icon, size: 15, template: true)
            item.isEnabled = isEnabled
            item.state = isOn ? .on : .off
            menu.addItem(item)
        }
        add("Im Finder zeigen", .folder, #selector(revealInFinderClicked), isEnabled: loadedLocalFileURL != nil)
        menu.addItem(.separator())
        add("Archivversion anzeigen", .document, #selector(showArchiveClicked), isEnabled: hasArchiveVersion, isOn: !isShowingOriginal)
        add("Original anzeigen", .files, #selector(showOriginalClicked), isOn: isShowingOriginal)
        add("Drucken…", .print, #selector(printClicked), isEnabled: viewer.shownDocument != nil)
        add("Ähnliche Dokumente", .sparkle, #selector(similarDocsClicked))
        menu.addItem(.separator())
        add("OCR-Text anzeigen", .textTool, #selector(showContentClicked))
        add("Datei-Metadaten & Info", .info, #selector(showInfoClicked))
        return menu
    }

    @objc private func showArchiveClicked() { showVariant(original: false) }
    @objc private func showOriginalClicked() { showVariant(original: true) }
    @objc private func printClicked() { printCurrentDocument() }
    @objc private func showContentClicked() { openSubpage(.content) }
    @objc private func showInfoClicked() { openSubpage(.info) }

    @objc private func similarDocsClicked() {
        guard let doc = currentDocument else { return }
        state.showSimilarDocuments(to: doc.id)
    }

    @objc private func revealInFinderClicked() {
        withLocalFile { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    }

    /// Hands over the file on screen. If it is gone, for example because the cache was emptied, it is loaded again.
    private func withLocalFile(_ use: @escaping (URL) -> Void) {
        guard let document = currentDocument else { return }
        if let shown = loadedLocalFileURL, DragFileManager.shared.use(shown) {
            use(shown)
            return
        }
        let generation = viewerGeneration
        DragFileManager.shared.ensureLocalFile(
            for: document,
            state: state,
            original: showOriginal,
            versionId: effectiveVersionParamForAPI()
        ) { [weak self] result in
            guard let self = self, self.viewerGeneration == generation else { return }
            switch result {
            case .success(let url):
                self.loadedLocalFileURL = url
                use(url)
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    // MARK: - Sharing

    private func share(from button: NSView) {
        withLocalFile { [weak self, weak button] url in
            guard let self = self, let button = button, button.window != nil else { return }
            let picker = NSSharingServicePicker(items: [url])
            picker.delegate = self
            self.sharingPicker = picker
            picker.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker, sharingServicesForItems items: [Any],
        proposedSharingServices proposedServices: [NSSharingService]
    ) -> [NSSharingService] {
        let link = NSSharingService(
            title: "Freigabelink erstellen…", image: VectorIcons.icon(.link, size: 16, template: true), alternateImage: nil
        ) { [weak self] in self?.openShareLinks() }
        return [link] + proposedServices
    }

    private func openShareLinks() {
        openSubpage(.info)
        guard let page = infoPage else { return }
        page.layoutSubtreeIfNeeded()
        shareHeading.scrollToVisible(shareHeading.bounds.insetBy(dx: 0, dy: -160))
    }

    // MARK: - Inspector Actions

    @objc private func fetchNextASNClicked() {
        nextAsnButton.isEnabled = false
        let documentID = currentDocument?.id
        state.fetchNextASN { [weak self] result in
            guard let self = self else { return }
            self.nextAsnButton.isEnabled = true
            guard self.currentDocument?.id == documentID else { return }
            switch result {
            case .success(let nextASN):
                self.draft?.archiveSerialNumberText = String(nextASN)
                self.showDraft()
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    @objc private func addVersionClicked() {
        if staleSections.contains(.versions) { fill(.versions) }
        makeVersionsView().startAddingVersion()
    }

    @objc private func addNoteClicked() {
        guard let doc = currentDocument else { return }
        let text = noteInputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        addNoteButton.isEnabled = false
        noteBeingSent = text
        state.addDocumentNote(documentId: doc.id, note: text) { [weak self] result in
            guard let self = self else { return }
            // Another document may be open by now, with a note of its own in the field.
            let isShown = self.currentDocument?.id == doc.id
            if isShown {
                self.addNoteButton.isEnabled = true
                self.noteBeingSent = nil
            }
            switch result {
            case .success(let updatedNotes):
                if isShown {
                    if self.unsentNote == text { self.clearNoteInput() }
                    self.showNotes(updatedNotes)
                }
                self.state.showToast("Notiz hinzugefügt.")
            case .failure(.cancelled):
                break
            case .failure(let error) where isShown:
                self.state.showToast(error.userMessage, isError: true)
            case .failure(let error):
                // The field is empty again, so the text would be lost.
                ConfirmDialog.tell(
                    "Notiz nicht hinzugefügt",
                    message: "Die Notiz zu „\(doc.displayTitle)“ ließ sich nicht speichern: \(error.userMessage)\n\nDein Text:\n\(text)",
                    icon: .warning, in: self.view.window
                )
            }
        }
    }

    private func deleteNote(_ noteId: Int) {
        guard let doc = currentDocument else { return }
        state.deleteDocumentNote(documentId: doc.id, noteId: noteId) { [weak self] result in
            guard let self = self, self.currentDocument?.id == doc.id else { return }
            switch result {
            case .success(let updatedNotes):
                self.showNotes(updatedNotes)
                self.state.showToast("Notiz gelöscht.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    @objc private func createShareLinkClicked() {
        guard let doc = currentDocument else { return }
        let expirationDate = shareDays > 0 ? Calendar.current.date(byAdding: .day, value: shareDays, to: Date()) : nil

        createShareLinkBtn.isEnabled = false
        state.createShareLink(documentId: doc.id, fileVersion: shareFileVersion, expiration: expirationDate) { [weak self] result in
            guard let self = self else { return }
            self.createShareLinkBtn.isEnabled = true
            guard self.currentDocument?.id == doc.id else { return }
            switch result {
            case .success(let link):
                self.shareLinks.insert(link, at: 0)
                self.update(.shareLinks)
                let url = self.state.publicShareURL(for: link.slug)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url, forType: .string)
                self.state.showToast("Freigabelink erstellt und kopiert.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    private func deleteShareLink(_ id: Int) {
        guard let doc = currentDocument else { return }
        state.deleteShareLink(id: id) { [weak self] result in
            guard let self = self, self.currentDocument?.id == doc.id else { return }
            switch result {
            case .success:
                self.shareLinks.removeAll { $0.id == id }
                self.update(.shareLinks)
                self.state.showToast("Freigabelink gelöscht.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    private func discardChanges() {
        guard let orig = originalDraft, !isSavingDocument else { return }
        // Ends typing first: a field being edited keeps what is in it.
        view.window?.makeFirstResponder(nil)
        draft = orig
        showDraft()
        state.showToast("Änderungen verworfen.")
    }

    private func moveToTrash() {
        guard let doc = currentDocument, !isSavingDocument else { return }

        let executeTrash: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.state.deleteDocument(id: doc.id) { [weak self] result in
                switch result {
                case .success:
                    self?.state.showToast("Dokument in den Papierkorb verschoben.")
                case .failure(let error):
                    self?.state.showToast(error.userMessage, isError: true)
                }
            }
        }

        ConfirmDialog.askToDelete(
            "In den Papierkorb verschieben?",
            message: "„\(doc.displayTitle)“ wird in den Papierkorb verschoben und kann dort wiederhergestellt werden.",
            confirmTitle: "In den Papierkorb", in: view.window, onConfirm: executeTrash
        )
    }

    // MARK: - Appearance

    private func applyColors() {
        let appearance = view.effectiveAppearance
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: appearance) }
        suggestionsContainer.layer?.backgroundColor = color(RedesignTheme.accent.faded(0.08))
        suggestionsContainer.layer?.borderColor = color(RedesignTheme.accent.faded(0.24))
        showFrame(of: noteInputScroll, hasFocus: noteInputView.hasFocus)
        noteInputView.backgroundColor = RedesignTheme.bgSurface
        showFrame(of: ocrScroll, hasFocus: ocrTextView.hasFocus)
        ocrTextView.backgroundColor = RedesignTheme.bgSurface
    }

    // MARK: - Checks in the Demo

    var demoViewer: DocumentViewerView { viewer }
    var demoFileText: String { fileRow.shownText }
    var demoPage: InspectorPage { activePage }
    var demoInboxStrip: InboxStripView? { inboxStrip.isHidden ? nil : inboxStrip }
    var demoFitsAllSuggestions: Bool { shownSuggestions?.fitsAll == true }
    var demoDraft: DocumentDraft? { draft }
    func applyAllSuggestionsForDemo() { applyAllSuggestions() }
    var demoTitle: TitleEditorView { titleEditor }
    var demoInspectorFrame: NSRect { inspectorPresenter.isVisible ? inspector.frame : .zero }
    /// Which parts at the end of the page have contents.
    var demoBuiltSections: [Bool] { [!notesBody.arrangedSubviews.isEmpty, versionsView != nil] }

    func scrollInspectorForDemo(to offset: CGFloat) {
        guard let content = detailsScroll.documentView else { return }
        let limit = max(0, content.frame.height - detailsScroll.contentView.bounds.height)
        detailsScroll.contentView.scroll(to: NSPoint(x: 0, y: min(offset, limit)))
        detailsScroll.reflectScrolledClipView(detailsScroll.contentView)
    }

    /// Types into the title the way a user does, so all callbacks run.
    func typeTitleForDemo(_ text: String) {
        view.window?.makeFirstResponder(titleEditor.field)
        guard let editor = titleEditor.field.currentEditor() as? NSTextView else { return }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        view.window?.makeFirstResponder(nil)
    }

    func typeDateForDemo(_ text: String) -> String? {
        view.window?.makeFirstResponder(createdDateView.field)
        guard let editor = createdDateView.field.currentEditor() as? NSTextView else { return nil }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        let typed = draft?.createdDate
        view.window?.makeFirstResponder(nil)
        return typed
    }

    var demoDateText: String { createdDateView.text }
    var demoTagCount: Int { draft?.tags.count ?? 0 }
    var openTagPicker: ChoicePickerController? { tagPopover.picker }
    func openTagPickerForDemo() -> ChoicePickerController? {
        addTagClicked()
        return openTagPicker
    }
    func goBackForDemo() { showPage(.details) }
    func closeTagPickerForDemo() { tagPopover.close() }
    func createTagForDemo(_ name: String) { createTag(named: name) }

    // MARK: - OCR Search

    private func performOCRSearch() {
        let query = ocrSearchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        ocrMatchRanges.removeAll()
        ocrCurrentMatchIndex = 0

        guard !query.isEmpty else {
            ocrMatchLabel.stringValue = ""
            ocrPrevMatchBtn.isEnabled = false
            ocrNextMatchBtn.isEnabled = false
            return
        }

        let content = ocrTextView.string as NSString
        var searchRange = NSRange(location: 0, length: content.length)
        while searchRange.location < content.length {
            let found = content.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange)
            if found.location == NSNotFound { break }
            ocrMatchRanges.append(found)
            let nextLoc = found.location + max(1, found.length)
            searchRange = NSRange(location: nextLoc, length: content.length - nextLoc)
        }

        if ocrMatchRanges.isEmpty {
            ocrMatchLabel.stringValue = "0 Treffer"
            ocrPrevMatchBtn.isEnabled = false
            ocrNextMatchBtn.isEnabled = false
        } else {
            ocrPrevMatchBtn.isEnabled = ocrMatchRanges.count > 1
            ocrNextMatchBtn.isEnabled = ocrMatchRanges.count > 1
            focusOCRMatch(at: 0)
        }
    }

    private func focusOCRMatch(at index: Int) {
        guard !ocrMatchRanges.isEmpty else { return }
        let safeIdx = ((index % ocrMatchRanges.count) + ocrMatchRanges.count) % ocrMatchRanges.count
        ocrCurrentMatchIndex = safeIdx
        let range = ocrMatchRanges[safeIdx]
        guard NSMaxRange(range) <= (ocrTextView.string as NSString).length else {
            // The text was changed since the search.
            performOCRSearch()
            return
        }
        ocrMatchLabel.stringValue = "\(safeIdx + 1) / \(ocrMatchRanges.count) Treffer"
        ocrTextView.setSelectedRange(range)
        ocrTextView.scrollRangeToVisible(range)
        ocrTextView.showFindIndicator(for: range)
    }

    @objc private func prevOCRMatchClicked() {
        focusOCRMatch(at: ocrCurrentMatchIndex - 1)
    }

    @objc private func nextOCRMatchClicked() {
        focusOCRMatch(at: ocrCurrentMatchIndex + 1)
    }

    // MARK: - NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? {
        view === noteInputView ? noteUndoManager : contentUndoManager
    }

    func textDidChange(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView, textView === ocrTextView else { return }
        draft?.content = textView.string
        updateEditingState()
    }
}

// MARK: - Helper Views

private final class FlippedInspectorView: NSView {
    override var isFlipped: Bool { true }
}

private final class DetailRootView: NSView {
    var onLayout: (() -> Void)?
    var onAppearanceChange: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

private final class DetailSurfaceCard: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }
}

/// Small pill for a suggestion or a copy action.
private final class DetailChipButton: RingButton {
    private static let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private let onClick: () -> Void
    private var hover: HoverTracker?
    private var isHovered = false { didSet { applyColors() } }

    init(title: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 11.5
        layer?.borderWidth = 1
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Self.titleFont, .foregroundColor: RedesignTheme.textPrimary
        ])
        (cell as? NSButtonCell)?.lineBreakMode = .byTruncatingTail
        toolTip = title
        target = self
        action = #selector(clicked)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hover = HoverTracker(self) { [weak self] in self?.isHovered = $0 }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ValueStyle.width(of: title, font: Self.titleFont) + 20, height: 23)
    }

    @objc private func clicked() { onClick() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let color = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgSurface
        layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }
}

private final class DetailActionIconButton: RingButton {
    private let onClick: () -> Void

    init(icon: VectorIcons.Name, size: CGFloat, tint: NSColor, tooltip: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        isBordered = false
        image = VectorIcons.icon(icon, size: size, template: true)
        contentTintColor = tint
        toolTip = tooltip
        setAccessibilityLabel(tooltip)
        target = self
        action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onClick() }
}
