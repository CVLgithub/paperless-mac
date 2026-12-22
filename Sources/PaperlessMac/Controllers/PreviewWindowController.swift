import AppKit
import PaperlessCore
import PDFKit

/// Manages standalone PDF preview windows (X3): strictly one independent `NSWindow` per document ID,
/// lazily created on demand, deduplicated on repeat clicks, and closed + cleared on session change.
final class PreviewWindowManager {
    static let shared = PreviewWindowManager()

    private var controllers: [Int: PreviewWindowController] = [:]
    private weak var observedState: AppState?
    private var sessionObserver: NSObjectProtocol?
    private var lastCascadePoint: NSPoint = .zero

    private init() {}

    var openWindowCount: Int { controllers.count }

    func controller(for documentID: Int) -> PreviewWindowController? {
        controllers[documentID]
    }

    @discardableResult
    func open(document: PaperlessDocument, state: AppState) -> PreviewWindowController {
        observeSessionIfNeeded(for: state)

        if let existing = controllers[document.id] {
            existing.updateDocumentMetadata(document)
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

    /// Hook for Step 4 (X6): checks every open preview/editor window before app termination.
    func confirmDiscardingChanges() -> Bool {
        for controller in controllers.values {
            if !controller.confirmDiscardingChanges() {
                return false
            }
        }
        return true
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

/// Standalone macOS window displaying a single PDF document (X3).
/// Never a tab (`tabbingMode = .disallowed`), never a sheet or popover, with its own titlebar,
/// Window menu entry, full-screen space, zoom, background text search (`⌘F`), and printing (`⌘P`).
/// Structured with clean toolbar & content slots so Step 4 (X6: in-window PDF editor) docks directly.
final class PreviewWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private static let loaderQueue = DispatchQueue(
        label: "de.cvl.paperless-mac.preview-loader",
        qos: .userInitiated
    )
    private static let searchQueue = DispatchQueue(
        label: "de.cvl.paperless-mac.preview-search",
        qos: .userInitiated
    )

    private(set) var paperlessDocument: PaperlessDocument
    private let state: AppState
    private let onClosed: (Int) -> Void

    private let rootView = PreviewRootView()
    private let toolbarView = NSView()
    private let toolbarBottomLine = NSView()

    // Left toolbar: Page nav + Zoom
    private let pagePill = SurfacePillGroupView(height: 32)
    private let prevPageButton = PillGroupItemButton(icon: .chevronLeft, iconSize: 12)
    private let nextPageButton = PillGroupItemButton(icon: .chevronRight, iconSize: 12)
    private let pageLabel = NSTextField(labelWithString: "–")

    private let zoomPill = SurfacePillGroupView(height: 32)
    private let zoomOutButton = PillGroupItemButton(icon: .minus, iconSize: 12)
    private let zoomInButton = PillGroupItemButton(icon: .plus, iconSize: 12)
    private let zoomFitButton = PillGroupItemButton(icon: .fitPage, iconSize: 12)
    private let zoomLabel = NSTextField(labelWithString: "100 %")

    // Right toolbar: Search (B1) + Match nav + Print + future Editor slot (X6)
    private let rightToolbarStack = NSStackView()
    private let searchField = PillSearchField(placeholder: "Im PDF suchen", shortcutHint: "⌘F", height: 32)
    private let matchCountLabel = NSTextField(labelWithString: "")
    private let matchNavPill = SurfacePillGroupView(height: 32)
    private let prevMatchButton = PillGroupItemButton(icon: .chevronUp, iconSize: 11)
    private let nextMatchButton = PillGroupItemButton(icon: .chevronDown, iconSize: 11)
    private let printButton = PillIconButton(icon: .print, title: nil, style: .surface, height: 32, iconSize: 14)

    // Content container (ready for Step 4 thumbnail strip + annotation bar)
    private let contentContainer = NSView()
    private let pdfView = PDFView()
    private let fallbackScrollView = OverlayScrollView()
    private let fallbackTextView = NSTextView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    // Password overlay for encrypted PDFs
    private let passwordCard = NSView()
    private let passwordField = NSSecureTextField()
    private let passwordErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let passwordUnlockButton = PillTextButton(title: "Entsperren", style: .primary, height: 32)

    private var lockedPDFDocument: PDFDocument?
    private var heldFileURL: URL?
    private var loadGeneration: Int = 0
    private var searchGeneration: Int = 0
    private var searchMatches: [PDFSelection] = []
    private var currentMatchIndex: Int = -1
    private var isCleared = false

    var canPrint: Bool {
        guard let pdf = pdfView.document else { return false }
        return !pdf.isLocked
    }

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
        window.minSize = NSSize(width: 560, height: 460)
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self

        window.onZoomIn = { [weak self] in self?.zoomIn() }
        window.onZoomOut = { [weak self] in self?.zoomOut() }
        window.onZoomReset = { [weak self] in self?.zoomFit() }

        setupUI()
        observePDFNotifications()
        loadDocumentFile()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        releaseHeldFile()
    }

    func updateDocumentMetadata(_ updated: PaperlessDocument) {
        paperlessDocument = updated
        window?.title = updated.displayTitle
    }

    func focusSearchField() {
        searchField.focus()
    }

    /// Hook for Step 4 (X6); read-only viewer has no unsaved edits.
    func confirmDiscardingChanges() -> Bool {
        true
    }

    func clearAndClose() {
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

    /// Headless CI helper: captures a PNG snapshot of this standalone preview window.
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

    /// Headless CI helper: exercises PDF text search and returns match count.
    func setDemoSearchQuery(_ query: String) {
        searchField.stringValue = query
        performSearch(query)
    }

    var currentSearchMatchCount: Int { searchMatches.count }
    var hasLoadedPDF: Bool { pdfView.document != nil }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmDiscardingChanges()
    }

    func windowWillClose(_ notification: Notification) {
        clearResources()
        onClosed(paperlessDocument.id)
    }

    // MARK: - UI Setup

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

        // Right toolbar stack: Search · Match Count · Match Nav · Print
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
            self?.selectNextMatch()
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

        // Body content container
        contentContainer.wantsLayer = true
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(contentContainer)

        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.pageShadowsEnabled = true
        pdfView.pageBreakMargins = NSEdgeInsets(top: 20, left: 28, bottom: 20, right: 28)
        pdfView.autoScales = true
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(pdfView)

        fallbackTextView.isEditable = false
        fallbackTextView.font = NSFont.userFixedPitchFont(ofSize: 12.5)
        fallbackTextView.textContainerInset = NSSize(width: 20, height: 20)
        fallbackScrollView.documentView = fallbackTextView
        fallbackScrollView.hasVerticalScroller = true
        fallbackScrollView.borderType = .noBorder
        fallbackScrollView.isHidden = true
        fallbackScrollView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(fallbackScrollView)

        statusLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        statusLabel.textColor = RedesignTheme.textSecondary
        statusLabel.alignment = .center
        statusLabel.preferredMaxLayoutWidth = 380
        statusLabel.stringValue = "Dokument wird geladen …"
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(statusLabel)

        setupPasswordCard(in: contentContainer)

        let preferredSearchW = searchField.widthAnchor.constraint(equalToConstant: 210)
        preferredSearchW.priority = NSLayoutConstraint.Priority(rawValue: 260)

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
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 240),

            printButton.widthAnchor.constraint(equalToConstant: 32),
            printButton.heightAnchor.constraint(equalToConstant: 32),

            contentContainer.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            pdfView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            pdfView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            pdfView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            fallbackScrollView.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 12),
            fallbackScrollView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 12),
            fallbackScrollView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -12),
            fallbackScrollView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -12),

            statusLabel.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: contentContainer.centerYAnchor)
        ])

        applyColors()
        updatePageAndZoomStatus()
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
        toolbarView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        toolbarBottomLine.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        contentContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgViewerCanvas, for: appearance)
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        passwordCard.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        passwordCard.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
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
    }

    // MARK: - Async File Loading (Never Main Thread)

    private func loadDocumentFile() {
        loadGeneration += 1
        let generation = loadGeneration
        releaseHeldFile()
        lockedPDFDocument = nil
        passwordCard.isHidden = true
        pdfView.document = nil
        pdfView.isHidden = false
        fallbackScrollView.isHidden = true
        statusLabel.isHidden = false
        statusLabel.stringValue = "Dokument wird geladen …"
        printButton.isEnabled = false

        DragFileManager.shared.ensureLocalFile(for: paperlessDocument, state: state) { [weak self] result in
            guard let self = self, !self.isCleared, self.loadGeneration == generation else { return }
            switch result {
            case .failure(let error):
                self.statusLabel.stringValue = "Dokument konnte nicht geladen werden: \(error.userMessage)"
            case .success(let fileURL):
                self.holdFile(fileURL)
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
                pdfView.isHidden = true
                passwordField.stringValue = ""
                passwordErrorLabel.isHidden = true
                passwordCard.isHidden = false
                window?.makeFirstResponder(passwordField)
            } else {
                displayUnlockedPDF(pdfDoc)
            }
        case .text(let text):
            statusLabel.isHidden = true
            pdfView.isHidden = true
            fallbackScrollView.isHidden = false
            fallbackTextView.string = text
            updatePageAndZoomStatus()
        case .unsupported:
            pdfView.isHidden = true
            statusLabel.isHidden = false
            statusLabel.stringValue = "Vorschau für dieses Dateiformat nicht verfügbar."
            updatePageAndZoomStatus()
        }
    }

    private func displayUnlockedPDF(_ pdfDoc: PDFDocument) {
        lockedPDFDocument = nil
        passwordCard.isHidden = true
        pdfView.isHidden = false
        fallbackScrollView.isHidden = true
        pdfView.document = pdfDoc
        pdfView.autoScales = true
        printButton.isEnabled = true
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
        searchGeneration += 1
        searchMatches = []
        currentMatchIndex = -1
        lockedPDFDocument = nil
        pdfView.highlightedSelections = nil
        pdfView.clearSelection()
        pdfView.document = nil
        fallbackTextView.string = ""
        releaseHeldFile()
    }

    // MARK: - Search

    private func performSearch(_ rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let pdfDoc = pdfView.document, !pdfDoc.isLocked else {
            clearSearch()
            return
        }

        searchGeneration += 1
        let generation = searchGeneration
        Self.searchQueue.async { [weak self] in
            let matches = pdfDoc.findString(query, withOptions: .caseInsensitive)
            DispatchQueue.main.async {
                guard let self = self, !self.isCleared, self.searchGeneration == generation else { return }
                self.searchMatches = matches
                self.pdfView.highlightedSelections = matches
                if matches.isEmpty {
                    self.currentMatchIndex = -1
                    self.pdfView.clearSelection()
                    self.matchCountLabel.setText("0 Treffer")
                    self.matchCountLabel.setIsHidden(false)
                    self.matchNavPill.setIsHidden(true)
                } else {
                    self.currentMatchIndex = 0
                    self.jumpToCurrentMatch()
                }
            }
        }
    }

    private func clearSearch() {
        searchGeneration += 1
        searchMatches = []
        currentMatchIndex = -1
        pdfView.highlightedSelections = nil
        pdfView.clearSelection()
        matchCountLabel.setIsHidden(true)
        matchNavPill.setIsHidden(true)
    }

    private func jumpToCurrentMatch() {
        guard currentMatchIndex >= 0, currentMatchIndex < searchMatches.count else { return }
        let selection = searchMatches[currentMatchIndex]
        pdfView.setCurrentSelection(selection, animate: !Motion.isReduced)
        pdfView.go(to: selection)
        matchCountLabel.setText("\(currentMatchIndex + 1) / \(searchMatches.count)")
        matchCountLabel.setIsHidden(false)
        matchNavPill.setIsHidden(searchMatches.count <= 1)
    }

    @objc private func selectNextMatch() {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + 1) % searchMatches.count
        jumpToCurrentMatch()
    }

    @objc private func selectPreviousMatch() {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex - 1 + searchMatches.count) % searchMatches.count
        jumpToCurrentMatch()
    }

    // MARK: - Actions

    @objc private func pdfPageOrScaleChanged() {
        updatePageAndZoomStatus()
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
            displayUnlockedPDF(pdfDoc)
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
            self = .pdf(doc)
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

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        ignoresScreenBounds ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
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
