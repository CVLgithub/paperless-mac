import AppKit
import PDFKit
import PaperlessCore

/// Native PDFKit document viewer with floating frosted-glass controls, older-version banner,
/// password-PDF unlock overlay, PDF page editor sheet, and a full 5-tab editable inspector
/// (Details, Notes, Versions, OCR Content, Info & History + Share Links).
final class DocumentDetailViewController: NSViewController,
    NSTextFieldDelegate,
    NSSearchFieldDelegate,
    NSTextViewDelegate,
    NSMenuDelegate {

    private enum InspectorTab: Int, CaseIterable {
        case details = 0
        case notes = 1
        case versions = 2
        case content = 3
        case info = 4

        var title: String {
            switch self {
            case .details: return "Details"
            case .notes: return "Notizen"
            case .versions: return "Versionen"
            case .content: return "Inhalt"
            case .info: return "Info"
            }
        }
    }

    /// Parts of the inspector outside the details tab. They are filled only while their tab is shown.
    private enum InspectorSection: CaseIterable {
        case notes, versions, content, metadata, shareLinks, history

        var tab: InspectorTab {
            switch self {
            case .notes: return .notes
            case .versions: return .versions
            case .content: return .content
            case .metadata, .shareLinks, .history: return .info
            }
        }
    }

    private struct Lookups: Equatable {
        let tags: [Tag]
        let correspondents: [Correspondent]
        let documentTypes: [DocumentType]
        let storagePaths: [StoragePath]
        let customFields: [CustomField]
    }

    private struct TagChip: Equatable {
        let id: Int
        let name: String
        let color: String?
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
            case .date(let date): return "Datum: \(DateFormatting.formatMediumGermanDate(date))"
            }
        }
    }

    /// Contents of the downloaded file, read off the main thread.
    private enum ViewerContent {
        case pdf(PDFDocument)
        case image(PDFDocument)
        case text(String)
        case unsupported

        init(contentsOf url: URL) {
            if let pdf = PDFDocument(url: url) {
                self = .pdf(pdf)
            } else if let image = NSImage(contentsOf: url), let page = PDFPage(image: image) {
                let document = PDFDocument()
                document.insert(page, at: 0)
                self = .image(document)
            } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                self = .text(text)
            } else {
                self = .unsupported
            }
        }
    }

    private static let viewerQueue = DispatchQueue(label: "de.cvl.paperless-mac.viewer", qos: .userInitiated)

    private let detailInspectorWidth: CGFloat = RedesignTheme.inspectorWidth

    private let state: AppState
    private let onExportDocument: () -> Void
    private let studiumSectionBuilder: ((PaperlessDocument) -> NSView?)?

    private var currentDocument: PaperlessDocument?
    private var loadedLocalFileURL: URL? {
        didSet { DragFileManager.shared.viewedFile = loadedLocalFileURL }
    }
    private var lockedPDFDocument: PDFDocument?
    private var activePageEditor: PDFPageEditorSheetController?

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

    // Form draft & dirty tracking
    private var originalDraft: DocumentDraft?
    private var draft: DocumentDraft?
    private var isSavingDocument: Bool = false
    /// List entries carry truncated OCR text. It must never be editable or saved.
    private var isContentComplete = false {
        didSet { ocrTextView.isEditable = isContentComplete }
    }
    private var isPopulatingForm: Bool = false
    private var activeTab: InspectorTab = .details
    private var builtTabs: Set<InspectorTab> = [.details]
    private var staleSections = Set(InspectorSection.allCases)
    /// History and share links are fetched when their tab is opened.
    private var isInfoLoaded = false
    /// Counts the files shown, so a late one never replaces a newer one.
    private var viewerGeneration = 0

    // What the inspector shows. It is rebuilt only where this differs from the draft.
    private var shownLookups: Lookups?
    private var lookupEntries: (correspondents: [PopUpMenuFiller.Entry], documentTypes: [PopUpMenuFiller.Entry], storagePaths: [PopUpMenuFiller.Entry]) = ([], [], [])
    private var shownTagChips: [TagChip]?
    private var shownSuggestions: [Suggestion]?
    private var shownCustomFields: (values: [CustomFieldInstance], definitions: [CustomField])?
    private var customFieldInputs: [Int: CustomFieldTextField] = [:]
    private var shownInspectorOpen: Bool?
    private var tabTitles: [InspectorTab: String] = [:]

    // OCR search state
    private var ocrMatchRanges: [NSRange] = []
    private var ocrCurrentMatchIndex: Int = 0

    // MARK: - Viewer Stage Views

    private let viewerStage = NSView()

    // Older version banner
    private let versionBanner = NSView()
    private var versionBannerHeightConstraint: NSLayoutConstraint?
    private let versionBannerBottomLine = NSView()
    private let versionBannerIcon = NSImageView()
    private let versionBannerLabel = NSTextField(labelWithString: "")
    private let versionBannerResetButton = PillTextButton(title: "Zur aktuellen Version", primary: false)

    private let viewerContentContainer = NSView()
    private let thumbnailStrip = PDFThumbnailView()
    private var thumbnailStripWidthConstraint: NSLayoutConstraint?
    private let pdfView = PDFView()
    private let fallbackTextView = OverlayScrollView()
    private let fallbackTextContent = NSTextView()
    private let loadingLabel = NSTextField(labelWithString: "Dokument wird geladen …")

    // Password-protected PDF overlay
    private let passwordOverlayCard = NSView()
    private let passwordLockIcon = NSImageView()
    private let passwordTitleLabel = NSTextField(labelWithString: "Dieses PDF ist passwortgeschützt")
    private let passwordSubtitleLabel = NSTextField(wrappingLabelWithString: "Gib das Passwort ein, um den Inhalt anzuzeigen.")
    private let passwordField = NSSecureTextField()
    private let passwordErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let passwordUnlockButton = PillTextButton(title: "Entsperren", primary: true)

    // Floating Glass Bottom Pill (single NSVisualEffectView)
    private let viewerPill = GlassSurfaceView(
        material: .hudWindow,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgGlassStrong,
        solidFallback: RedesignTheme.bgGlassStrongSolid,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: 19,
        showsBorder: true
    )
    private let prevPageBtn = NSButton()
    private let pageStatusLabel = NSTextField(labelWithString: "1 / 1")
    private let nextPageBtn = NSButton()
    private let zoomOutBtn = NSButton()
    private let zoomLabel = NSTextField(labelWithString: "100 %")
    private let zoomInBtn = NSButton()
    private let zoomFitBtn = NSButton()
    private let variantSegment = NSSegmentedControl()
    private let printBtn = NSButton()
    private let editPagesBtn = NSButton()
    private let similarDocsBtn = NSButton()
    private var pillDividers: [NSView] = []

    // MARK: - Right Inspector Views (single NSVisualEffectView)

    private let inspectorPanel = GlassSurfaceView(
        material: .sidebar,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgSidebarGlassTint,
        solidFallback: RedesignTheme.bgInspectorSolid,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusXL,
        showsBorder: true
    )
    private var inspectorWidthConstraint: NSLayoutConstraint?
    private var stageTrailingToInspectorConstraint: NSLayoutConstraint?
    private var stageTrailingToEdgeConstraint: NSLayoutConstraint?

    // Inspector tab bar
    private let tabBarContainer = NSView()
    private let tabBarDivider = NSView()
    private var tabButtons: [InspectorTab: NSButton] = [:]

    // Tab content containers
    private let tabContentArea = NSView()

    // Details tab
    private let detailsScroll = OverlayScrollView()
    private let detailsStack = NSStackView()
    private let dragChip = DraggableFileChipView()
    private let exportQuickBtn = PillTextButton(title: "Exportieren…", primary: false)
    private let revealQuickBtn = PillTextButton(title: "Im Finder", primary: false)
    private let similarQuickBtn = PillTextButton(title: "Ähnliche", primary: false)

    private let suggestionsContainer = NSView()
    private let suggestionsStack = NSStackView()

    private let titleField = NSTextField()
    private let createdDateField = NSTextField()
    private let correspondentPopup = NSPopUpButton()
    private let documentTypePopup = NSPopUpButton()
    private let storagePathPopup = NSPopUpButton()
    private let asnField = NSTextField()
    private let nextAsnButton = PillTextButton(title: "Nächste", primary: false)
    private let tagsContainer = NSStackView()
    private let addTagPopup = NSPopUpButton()
    private let customFieldsStack = NSStackView()
    private let addCustomFieldPopup = NSPopUpButton()
    private let studiumSlotStack = NSStackView()
    private var studiumView: NSView?
    private lazy var correspondentMenu = PopUpMenuFiller(correspondentPopup, placeholder: "Keiner")
    private lazy var documentTypeMenu = PopUpMenuFiller(documentTypePopup, placeholder: "Keiner")
    private lazy var storagePathMenu = PopUpMenuFiller(storagePathPopup, placeholder: "Keiner")

    // Notes tab
    private let notesScroll = OverlayScrollView()
    private let notesStack = NSStackView()
    private let noteInputScroll = OverlayScrollView()
    private let noteInputView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 78))
    private let addNoteButton = PillTextButton(title: "Notiz hinzufügen", primary: true)
    private let notesListStack = NSStackView()

    // Versions tab
    private let versionsScroll = OverlayScrollView()
    private let versionsView: DocumentVersionsView

    // OCR Content tab
    private let ocrContainer = NSView()
    private let ocrSearchField = NSSearchField()
    private let ocrMatchLabel = NSTextField(labelWithString: "")
    private let ocrPrevMatchBtn = NSButton()
    private let ocrNextMatchBtn = NSButton()
    private let ocrScroll = OverlayScrollView()
    private let ocrTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))

    // Info & History tab
    private let infoScroll = OverlayScrollView()
    private let infoStack = NSStackView()
    private let metadataStack = NSStackView()
    private let shareLinksListStack = NSStackView()
    private let shareVersionPopup = NSPopUpButton()
    private let shareExpirationPopup = NSPopUpButton()
    private let createShareLinkBtn = PillTextButton(title: "Link erstellen", primary: true)
    private let historyListStack = NSStackView()

    // Sticky Inspector Footer
    private let footerDivider = NSView()
    private let footerContainer = NSView()
    private let dirtyIndicatorLabel = NSTextField(labelWithString: "")
    private let discardButton = PillTextButton(title: "Verwerfen", primary: false)
    private let saveButton = PillTextButton(title: "Speichern", primary: true)
    private let saveNextButton = PillTextButton(title: "Speichern & Weiter", primary: false)
    private let trashButton = PillIconButton(icon: .trash, title: nil)

    // MARK: - Init

    init(
        state: AppState,
        onExportDocument: @escaping () -> Void,
        studiumSectionBuilder: ((PaperlessDocument) -> NSView?)? = nil
    ) {
        self.state = state
        self.onExportDocument = onExportDocument
        self.studiumSectionBuilder = studiumSectionBuilder
        self.versionsView = DocumentVersionsView(state: state)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Lifecycle

    override func loadView() {
        let root = DetailAppearanceRootView()
        root.onAppearanceChange = { [weak self] in
            self?.applyColors()
        }
        self.view = root

        setupViewerStage(in: root)
        setupInspector(in: root)

        let stageToInspector = viewerStage.trailingAnchor.constraint(equalTo: inspectorPanel.leadingAnchor, constant: -14)
        let stageToEdge = viewerStage.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16)
        stageTrailingToInspectorConstraint = stageToInspector
        stageTrailingToEdgeConstraint = stageToEdge

        let inspWidth = inspectorPanel.widthAnchor.constraint(equalToConstant: detailInspectorWidth)
        inspectorWidthConstraint = inspWidth

        NSLayoutConstraint.activate([
            viewerStage.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            viewerStage.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            viewerStage.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),

            inspectorPanel.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            inspectorPanel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            inspectorPanel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            inspWidth
        ])

        updateInspectorVisibility()
        selectInspectorTab(.details)
        applyColors()

        state.confirmLeavingDocument = { [weak self] in self?.confirmDiscardingChanges() ?? true }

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

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public API

    func updateGlass(_ enabled: Bool) {
        viewerPill.isGlassEnabled = enabled
        inspectorPanel.isGlassEnabled = enabled
    }

    /// Forgets the shown document once it is closed, so reopening it loads everything afresh.
    func resetIfClosed() {
        if currentDocument != nil && state.openDocument == nil { refresh() }
    }

    /// Returns `true` if there is nothing to lose or the user agrees to discard the edits.
    func confirmDiscardingChanges() -> Bool {
        guard hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Ungespeicherte Änderungen verwerfen?"
        alert.informativeText = "Deine Änderungen an diesem Dokument wurden noch nicht gespeichert."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Weiter bearbeiten")
        alert.addButton(withTitle: "Verwerfen")
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        draft = originalDraft
        return true
    }

    func refresh() {
        updateGlass(state.isGlassEnabled)
        updateInspectorVisibility()

        guard let doc = state.openDocument else {
            currentDocument = nil
            isContentComplete = false
            originalDraft = nil
            draft = nil
            loadedLocalFileURL = nil
            lockedPDFDocument = nil
            viewerGeneration += 1
            pdfView.document = nil
            passwordOverlayCard.isHidden = true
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
            if versionsChanged, let versions = doc.versions, !versions.isEmpty {
                documentVersions = DocumentVersionsView.sortNewestFirst(versions)
                selectVersion(documentVersions[0].id)
            }
        }
        showDraft()
    }

    func printCurrentDocument() {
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

    // MARK: - Viewer Stage Setup

    private func setupViewerStage(in root: NSView) {
        viewerStage.wantsLayer = true
        viewerStage.layer?.cornerRadius = RedesignTheme.radiusXL
        viewerStage.layer?.masksToBounds = true
        viewerStage.layer?.borderWidth = 1
        viewerStage.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(viewerStage)

        // Older version banner at top of viewer stage
        versionBanner.wantsLayer = true
        versionBanner.isHidden = true
        versionBanner.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(versionBanner)

        versionBannerIcon.image = VectorIcons.icon(.clock, size: 14, template: true)
        versionBannerIcon.contentTintColor = RedesignTheme.warning
        versionBannerIcon.translatesAutoresizingMaskIntoConstraints = false
        versionBanner.addSubview(versionBannerIcon)

        versionBannerLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        versionBannerLabel.textColor = RedesignTheme.textPrimary
        versionBannerLabel.lineBreakMode = .byTruncatingTail
        versionBannerLabel.translatesAutoresizingMaskIntoConstraints = false
        versionBanner.addSubview(versionBannerLabel)

        versionBannerResetButton.target = self
        versionBannerResetButton.action = #selector(switchToLatestVersionClicked)
        versionBannerResetButton.translatesAutoresizingMaskIntoConstraints = false
        versionBanner.addSubview(versionBannerResetButton)

        versionBannerBottomLine.wantsLayer = true
        versionBannerBottomLine.translatesAutoresizingMaskIntoConstraints = false
        versionBanner.addSubview(versionBannerBottomLine)

        let bannerH = versionBanner.heightAnchor.constraint(equalToConstant: 0)
        versionBannerHeightConstraint = bannerH

        // Viewer content area below banner
        viewerContentContainer.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(viewerContentContainer)

        thumbnailStrip.pdfView = pdfView
        thumbnailStrip.thumbnailSize = NSSize(width: 52, height: 70)
        thumbnailStrip.backgroundColor = .clear
        thumbnailStrip.translatesAutoresizingMaskIntoConstraints = false
        viewerContentContainer.addSubview(thumbnailStrip)

        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = true
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        viewerContentContainer.addSubview(pdfView)

        fallbackTextContent.isEditable = false
        fallbackTextContent.font = NSFont.userFixedPitchFont(ofSize: 12.5)
        fallbackTextContent.textContainerInset = NSSize(width: 20, height: 20)
        fallbackTextView.documentView = fallbackTextContent
        fallbackTextView.hasVerticalScroller = true
        fallbackTextView.borderType = .noBorder
        fallbackTextView.isHidden = true
        fallbackTextView.translatesAutoresizingMaskIntoConstraints = false
        viewerContentContainer.addSubview(fallbackTextView)

        loadingLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        loadingLabel.textColor = RedesignTheme.textSecondary
        loadingLabel.alignment = .center
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        viewerContentContainer.addSubview(loadingLabel)

        setupPasswordOverlay(in: viewerContentContainer)
        setupViewerPill(in: viewerContentContainer)

        let stripW = thumbnailStrip.widthAnchor.constraint(equalToConstant: 80)
        thumbnailStripWidthConstraint = stripW

        NSLayoutConstraint.activate([
            versionBanner.topAnchor.constraint(equalTo: viewerStage.topAnchor),
            versionBanner.leadingAnchor.constraint(equalTo: viewerStage.leadingAnchor),
            versionBanner.trailingAnchor.constraint(equalTo: viewerStage.trailingAnchor),
            bannerH,

            versionBannerIcon.leadingAnchor.constraint(equalTo: versionBanner.leadingAnchor, constant: 14),
            versionBannerIcon.centerYAnchor.constraint(equalTo: versionBanner.centerYAnchor),
            versionBannerIcon.widthAnchor.constraint(equalToConstant: 15),
            versionBannerIcon.heightAnchor.constraint(equalToConstant: 15),

            versionBannerLabel.leadingAnchor.constraint(equalTo: versionBannerIcon.trailingAnchor, constant: 8),
            versionBannerLabel.centerYAnchor.constraint(equalTo: versionBanner.centerYAnchor),
            versionBannerLabel.trailingAnchor.constraint(lessThanOrEqualTo: versionBannerResetButton.leadingAnchor, constant: -10),

            versionBannerResetButton.trailingAnchor.constraint(equalTo: versionBanner.trailingAnchor, constant: -12),
            versionBannerResetButton.centerYAnchor.constraint(equalTo: versionBanner.centerYAnchor),
            versionBannerResetButton.heightAnchor.constraint(equalToConstant: 26),

            versionBannerBottomLine.leadingAnchor.constraint(equalTo: versionBanner.leadingAnchor),
            versionBannerBottomLine.trailingAnchor.constraint(equalTo: versionBanner.trailingAnchor),
            versionBannerBottomLine.bottomAnchor.constraint(equalTo: versionBanner.bottomAnchor),
            versionBannerBottomLine.heightAnchor.constraint(equalToConstant: 1),

            viewerContentContainer.topAnchor.constraint(equalTo: versionBanner.bottomAnchor),
            viewerContentContainer.leadingAnchor.constraint(equalTo: viewerStage.leadingAnchor),
            viewerContentContainer.trailingAnchor.constraint(equalTo: viewerStage.trailingAnchor),
            viewerContentContainer.bottomAnchor.constraint(equalTo: viewerStage.bottomAnchor),

            thumbnailStrip.topAnchor.constraint(equalTo: viewerContentContainer.topAnchor, constant: 8),
            thumbnailStrip.leadingAnchor.constraint(equalTo: viewerContentContainer.leadingAnchor, constant: 4),
            thumbnailStrip.bottomAnchor.constraint(equalTo: viewerContentContainer.bottomAnchor, constant: -8),
            stripW,

            pdfView.topAnchor.constraint(equalTo: viewerContentContainer.topAnchor),
            pdfView.leadingAnchor.constraint(equalTo: thumbnailStrip.trailingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: viewerContentContainer.trailingAnchor),
            pdfView.bottomAnchor.constraint(equalTo: viewerContentContainer.bottomAnchor),

            fallbackTextView.topAnchor.constraint(equalTo: viewerContentContainer.topAnchor, constant: 12),
            fallbackTextView.leadingAnchor.constraint(equalTo: viewerContentContainer.leadingAnchor, constant: 12),
            fallbackTextView.trailingAnchor.constraint(equalTo: viewerContentContainer.trailingAnchor, constant: -12),
            fallbackTextView.bottomAnchor.constraint(equalTo: viewerContentContainer.bottomAnchor, constant: -12),

            loadingLabel.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor),
            loadingLabel.centerYAnchor.constraint(equalTo: pdfView.centerYAnchor)
        ])
    }

    private func setupPasswordOverlay(in container: NSView) {
        passwordOverlayCard.wantsLayer = true
        passwordOverlayCard.layer?.cornerRadius = RedesignTheme.radiusLG
        passwordOverlayCard.layer?.borderWidth = 1
        passwordOverlayCard.isHidden = true
        passwordOverlayCard.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(passwordOverlayCard)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        passwordOverlayCard.addSubview(stack)

        passwordLockIcon.image = VectorIcons.icon(.lock, size: 28, template: true)
        passwordLockIcon.contentTintColor = RedesignTheme.accentText
        stack.addArrangedSubview(passwordLockIcon)

        passwordTitleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        passwordTitleLabel.textColor = RedesignTheme.textPrimary
        passwordTitleLabel.alignment = .center
        stack.addArrangedSubview(passwordTitleLabel)

        passwordSubtitleLabel.font = NSFont.systemFont(ofSize: 12.5)
        passwordSubtitleLabel.textColor = RedesignTheme.textSecondary
        passwordSubtitleLabel.alignment = .center
        passwordSubtitleLabel.preferredMaxLayoutWidth = 260
        stack.addArrangedSubview(passwordSubtitleLabel)

        passwordField.placeholderString = "Passwort eingeben"
        passwordField.font = NSFont.systemFont(ofSize: 13)
        passwordField.delegate = self
        passwordField.target = self
        passwordField.action = #selector(unlockPDFClicked)
        passwordField.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(passwordField)

        passwordErrorLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        passwordErrorLabel.textColor = RedesignTheme.danger
        passwordErrorLabel.alignment = .center
        passwordErrorLabel.isHidden = true
        passwordErrorLabel.preferredMaxLayoutWidth = 260
        stack.addArrangedSubview(passwordErrorLabel)

        passwordUnlockButton.target = self
        passwordUnlockButton.action = #selector(unlockPDFClicked)
        stack.addArrangedSubview(passwordUnlockButton)

        NSLayoutConstraint.activate([
            passwordOverlayCard.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            passwordOverlayCard.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            passwordOverlayCard.widthAnchor.constraint(equalToConstant: 320),

            stack.topAnchor.constraint(equalTo: passwordOverlayCard.topAnchor),
            stack.leadingAnchor.constraint(equalTo: passwordOverlayCard.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: passwordOverlayCard.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: passwordOverlayCard.bottomAnchor),

            passwordField.widthAnchor.constraint(equalToConstant: 256)
        ])
    }

    private func setupViewerPill(in container: NSView) {
        viewerPill.isGlassEnabled = state.isGlassEnabled
        viewerPill.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(viewerPill)

        configureSmallPillButton(prevPageBtn, icon: .chevronLeft, tooltip: "Vorherige Seite", action: #selector(prevPage))
        configureSmallPillButton(nextPageBtn, icon: .chevronRight, tooltip: "Nächste Seite", action: #selector(nextPage))
        configureSmallPillButton(zoomOutBtn, icon: .minus, tooltip: "Verkleinern", action: #selector(zoomOut))
        configureSmallPillButton(zoomInBtn, icon: .plus, tooltip: "Vergrößern", action: #selector(zoomIn))
        configureSmallPillButton(zoomFitBtn, icon: .fitPage, tooltip: "An Fenster anpassen", action: #selector(zoomFit))
        configureSmallPillButton(printBtn, icon: .print, tooltip: "Drucken (⌘P)", action: #selector(printClicked))
        configureSmallPillButton(editPagesBtn, icon: .pages, tooltip: "PDF-Seiten bearbeiten", action: #selector(editPDFPagesClicked))
        configureSmallPillButton(similarDocsBtn, icon: .sparkle, tooltip: "Ähnliche Dokumente anzeigen", action: #selector(similarDocsClicked))

        pageStatusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        pageStatusLabel.textColor = RedesignTheme.textPrimary

        zoomLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        zoomLabel.textColor = RedesignTheme.textSecondary

        variantSegment.segmentCount = 2
        variantSegment.setLabel("Archiv", forSegment: 0)
        variantSegment.setLabel("Original", forSegment: 1)
        variantSegment.selectedSegment = 0
        variantSegment.trackingMode = .selectOne
        variantSegment.segmentStyle = .capsule
        variantSegment.controlSize = .small
        variantSegment.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        variantSegment.toolTip = "Zwischen Archivversion und Originaldatei umschalten"
        variantSegment.target = self
        variantSegment.action = #selector(variantSegmentChanged)

        let div1 = makePillDivider()
        let div2 = makePillDivider()
        let div3 = makePillDivider()
        pillDividers = [div1, div2, div3]

        let pillStack = NSStackView(views: [
            prevPageBtn, pageStatusLabel, nextPageBtn,
            div1,
            zoomOutBtn, zoomLabel, zoomInBtn, zoomFitBtn,
            div2,
            variantSegment,
            div3,
            printBtn, editPagesBtn, similarDocsBtn
        ])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 4
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        // In narrow windows drop the actions that are also available in the top bar/inspector.
        pillStack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        pillStack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 700), for: similarDocsBtn)
        pillStack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 710), for: printBtn)
        viewerPill.addSubview(pillStack)

        NSLayoutConstraint.activate([
            viewerPill.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            viewerPill.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 8),
            viewerPill.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -8),
            viewerPill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            viewerPill.heightAnchor.constraint(equalToConstant: 38),

            pillStack.leadingAnchor.constraint(equalTo: viewerPill.leadingAnchor, constant: 10),
            pillStack.trailingAnchor.constraint(equalTo: viewerPill.trailingAnchor, constant: -10),
            pillStack.centerYAnchor.constraint(equalTo: viewerPill.centerYAnchor)
        ])
    }

    private func makePillDivider() -> NSView {
        let divider = NSView()
        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 16)
        ])
        return divider
    }

    private func configureSmallPillButton(_ button: NSButton, icon: VectorIcons.Name, tooltip: String, action: Selector) {
        button.isBordered = false
        button.image = VectorIcons.icon(icon, size: 13, template: true)
        button.contentTintColor = RedesignTheme.textPrimary
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    // MARK: - Inspector Setup

    private func setupInspector(in root: NSView) {
        inspectorPanel.isGlassEnabled = state.isGlassEnabled
        inspectorPanel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(inspectorPanel)

        setupInspectorTabBar(in: inspectorPanel)
        setupInspectorFooter(in: inspectorPanel)

        tabContentArea.translatesAutoresizingMaskIntoConstraints = false
        inspectorPanel.addSubview(tabContentArea)

        setupDetailsTab(in: tabContentArea)

        NSLayoutConstraint.activate([
            tabContentArea.topAnchor.constraint(equalTo: tabBarDivider.bottomAnchor),
            tabContentArea.leadingAnchor.constraint(equalTo: inspectorPanel.leadingAnchor),
            tabContentArea.trailingAnchor.constraint(equalTo: inspectorPanel.trailingAnchor),
            tabContentArea.bottomAnchor.constraint(equalTo: footerDivider.topAnchor)
        ])
    }

    private func setupInspectorTabBar(in panel: NSView) {
        tabBarContainer.wantsLayer = true
        tabBarContainer.layer?.cornerRadius = 11
        tabBarContainer.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(tabBarContainer)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillProportionally
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(stack)

        for tab in InspectorTab.allCases {
            let btn = NSButton()
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 8
            btn.title = tab.title
            btn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            btn.tag = tab.rawValue
            btn.target = self
            btn.action = #selector(inspectorTabClicked(_:))
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
            stack.addArrangedSubview(btn)
            tabButtons[tab] = btn
        }

        tabBarDivider.wantsLayer = true
        tabBarDivider.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(tabBarDivider)

        NSLayoutConstraint.activate([
            tabBarContainer.topAnchor.constraint(equalTo: panel.topAnchor, constant: 10),
            tabBarContainer.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 10),
            tabBarContainer.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -10),
            tabBarContainer.heightAnchor.constraint(equalToConstant: 32),

            stack.topAnchor.constraint(equalTo: tabBarContainer.topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor, constant: -3),

            tabBarDivider.topAnchor.constraint(equalTo: tabBarContainer.bottomAnchor, constant: 10),
            tabBarDivider.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            tabBarDivider.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            tabBarDivider.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private func setupInspectorFooter(in panel: NSView) {
        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(footerDivider)

        footerContainer.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(footerContainer)

        dirtyIndicatorLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        dirtyIndicatorLabel.textColor = RedesignTheme.warning
        dirtyIndicatorLabel.stringValue = ""
        dirtyIndicatorLabel.translatesAutoresizingMaskIntoConstraints = false
        footerContainer.addSubview(dirtyIndicatorLabel)

        discardButton.target = self
        discardButton.action = #selector(discardChangesClicked)
        discardButton.toolTip = "Ungespeicherte Änderungen verwerfen"

        saveButton.target = self
        saveButton.action = #selector(saveChangesClicked)
        saveButton.toolTip = "Änderungen speichern"

        saveNextButton.target = self
        saveNextButton.action = #selector(saveAndNextClicked)
        saveNextButton.toolTip = "Speichern und nächstes Dokument öffnen"

        trashButton.contentTintColor = RedesignTheme.danger
        trashButton.target = self
        trashButton.action = #selector(moveToTrashClicked)
        trashButton.toolTip = "Dokument in den Papierkorb verschieben"

        let row1 = NSStackView(views: [saveButton, saveNextButton])
        row1.orientation = .horizontal
        row1.distribution = .fill
        row1.alignment = .centerY
        row1.spacing = 6
        row1.translatesAutoresizingMaskIntoConstraints = false
        footerContainer.addSubview(row1)

        let row2Spacer = NSView()
        row2Spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row2 = NSStackView(views: [discardButton, row2Spacer, trashButton])
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.spacing = 6
        row2.translatesAutoresizingMaskIntoConstraints = false
        footerContainer.addSubview(row2)

        NSLayoutConstraint.activate([
            footerDivider.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerContainer.topAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            footerContainer.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            footerContainer.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            footerContainer.bottomAnchor.constraint(equalTo: panel.bottomAnchor),

            dirtyIndicatorLabel.topAnchor.constraint(equalTo: footerContainer.topAnchor, constant: 6),
            dirtyIndicatorLabel.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor, constant: 12),
            dirtyIndicatorLabel.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -12),

            row1.topAnchor.constraint(equalTo: dirtyIndicatorLabel.bottomAnchor, constant: 5),
            row1.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor, constant: 12),
            row1.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -12),

            row2.topAnchor.constraint(equalTo: row1.bottomAnchor, constant: 6),
            row2.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor, constant: 12),
            row2.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -12),
            row2.bottomAnchor.constraint(equalTo: footerContainer.bottomAnchor, constant: -10),

            discardButton.heightAnchor.constraint(equalToConstant: 28),
            saveButton.heightAnchor.constraint(equalToConstant: 30),
            saveNextButton.heightAnchor.constraint(equalToConstant: 30),
            trashButton.widthAnchor.constraint(equalToConstant: 28),
            trashButton.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    // MARK: - Tab 1: Details

    private func setupDetailsTab(in area: NSView) {
        configureVerticalScroll(detailsScroll, stack: detailsStack, in: area)

        // Draggable file chip
        dragChip.translatesAutoresizingMaskIntoConstraints = false
        detailsStack.addArrangedSubview(dragChip)
        dragChip.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true

        // Quick actions row
        exportQuickBtn.target = self
        exportQuickBtn.action = #selector(exportClicked)
        revealQuickBtn.target = self
        revealQuickBtn.action = #selector(revealInFinderClicked)
        similarQuickBtn.target = self
        similarQuickBtn.action = #selector(similarDocsClicked)

        let quickRow = NSStackView(views: [exportQuickBtn, revealQuickBtn, similarQuickBtn])
        quickRow.orientation = .horizontal
        quickRow.alignment = .centerY
        quickRow.spacing = 6
        detailsStack.addArrangedSubview(quickRow)

        // Suggestions section (hidden when empty)
        suggestionsContainer.wantsLayer = true
        suggestionsContainer.layer?.cornerRadius = RedesignTheme.radiusSM
        suggestionsContainer.layer?.borderWidth = 1
        suggestionsContainer.isHidden = true
        suggestionsContainer.translatesAutoresizingMaskIntoConstraints = false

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
        detailsStack.addArrangedSubview(suggestionsContainer)
        suggestionsContainer.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true

        detailsStack.addArrangedSubview(makeInspectorDivider())

        // Editable Fields
        titleField.placeholderString = "Dokumenttitel"
        titleField.font = NSFont.systemFont(ofSize: 13)
        titleField.delegate = self
        detailsStack.addArrangedSubview(makeFieldGroup(label: "Titel", control: titleField))

        createdDateField.placeholderString = "YYYY-MM-DD"
        createdDateField.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        createdDateField.delegate = self
        detailsStack.addArrangedSubview(makeFieldGroup(label: "Erstellungsdatum", control: createdDateField))

        for menu in [correspondentMenu, documentTypeMenu, storagePathMenu] {
            menu.onMissedUpdate = { [weak self] in self?.showDraft() }
        }
        correspondentPopup.target = self
        correspondentPopup.action = #selector(correspondentChanged)
        detailsStack.addArrangedSubview(makeFieldGroup(label: "Korrespondent", control: correspondentPopup))

        documentTypePopup.target = self
        documentTypePopup.action = #selector(documentTypeChanged)
        detailsStack.addArrangedSubview(makeFieldGroup(label: "Dokumenttyp", control: documentTypePopup))

        storagePathPopup.target = self
        storagePathPopup.action = #selector(storagePathChanged)
        detailsStack.addArrangedSubview(makeFieldGroup(label: "Speicherpfad", control: storagePathPopup))

        // ASN row
        asnField.placeholderString = "Keine"
        asnField.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        asnField.delegate = self
        nextAsnButton.target = self
        nextAsnButton.action = #selector(fetchNextASNClicked)
        nextAsnButton.toolTip = "Nächste freie Archiv-Seriennummer abrufen"

        let asnRow = NSStackView(views: [asnField, nextAsnButton])
        asnRow.orientation = .horizontal
        asnRow.alignment = .centerY
        asnRow.spacing = 6
        nextAsnButton.heightAnchor.constraint(equalToConstant: 26).isActive = true
        detailsStack.addArrangedSubview(makeFieldGroup(label: "Archiv-Seriennummer (ASN)", control: asnRow))

        detailsStack.addArrangedSubview(makeInspectorDivider())

        // Tags section
        let tagsLabel = makeSectionFieldLabel("Tags")
        detailsStack.addArrangedSubview(tagsLabel)

        tagsContainer.orientation = .vertical
        tagsContainer.alignment = .leading
        tagsContainer.spacing = 5
        tagsContainer.translatesAutoresizingMaskIntoConstraints = false
        detailsStack.addArrangedSubview(tagsContainer)
        tagsContainer.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true

        addTagPopup.pullsDown = false
        addTagPopup.menu?.delegate = self
        addTagPopup.target = self
        addTagPopup.action = #selector(addTagPopupSelected)
        addTagPopup.translatesAutoresizingMaskIntoConstraints = false
        detailsStack.addArrangedSubview(addTagPopup)
        addTagPopup.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true

        detailsStack.addArrangedSubview(makeInspectorDivider())

        // Custom Fields section
        let cfLabel = makeSectionFieldLabel("Benutzerdefinierte Felder")
        detailsStack.addArrangedSubview(cfLabel)

        customFieldsStack.orientation = .vertical
        customFieldsStack.alignment = .leading
        customFieldsStack.spacing = 10
        customFieldsStack.translatesAutoresizingMaskIntoConstraints = false
        detailsStack.addArrangedSubview(customFieldsStack)
        customFieldsStack.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true

        addCustomFieldPopup.pullsDown = false
        addCustomFieldPopup.menu?.delegate = self
        addCustomFieldPopup.target = self
        addCustomFieldPopup.action = #selector(addCustomFieldPopupSelected)
        addCustomFieldPopup.translatesAutoresizingMaskIntoConstraints = false
        detailsStack.addArrangedSubview(addCustomFieldPopup)
        addCustomFieldPopup.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true

        // Studium slot (optional, populated by studiumSectionBuilder)
        studiumSlotStack.orientation = .vertical
        studiumSlotStack.alignment = .leading
        studiumSlotStack.spacing = 10
        studiumSlotStack.isHidden = true
        studiumSlotStack.translatesAutoresizingMaskIntoConstraints = false
        detailsStack.addArrangedSubview(studiumSlotStack)
        studiumSlotStack.widthAnchor.constraint(equalTo: detailsStack.widthAnchor, constant: -28).isActive = true
    }

    // MARK: - Tab 2: Notes

    private func setupNotesTab(in area: NSView) {
        configureVerticalScroll(notesScroll, stack: notesStack, in: area)

        let heading = NSTextField(labelWithString: "Notizen")
        heading.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        heading.textColor = RedesignTheme.textPrimary
        notesStack.addArrangedSubview(heading)

        noteInputView.isEditable = true
        noteInputView.isRichText = false
        noteInputView.font = NSFont.systemFont(ofSize: 12.5)
        noteInputView.textColor = RedesignTheme.textPrimary
        noteInputView.backgroundColor = RedesignTheme.bgSurface
        noteInputView.insertionPointColor = RedesignTheme.accent
        noteInputView.textContainerInset = NSSize(width: 6, height: 6)
        noteInputView.minSize = NSSize(width: 0, height: 74)
        noteInputView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        noteInputView.isVerticallyResizable = true
        noteInputView.isHorizontallyResizable = false
        noteInputView.autoresizingMask = [.width]
        noteInputView.textContainer?.widthTracksTextView = true
        noteInputView.textContainer?.containerSize = NSSize(width: detailInspectorWidth - 40, height: CGFloat.greatestFiniteMagnitude)

        noteInputScroll.documentView = noteInputView
        noteInputScroll.hasVerticalScroller = true
        noteInputScroll.autohidesScrollers = true
        noteInputScroll.borderType = .noBorder
        noteInputScroll.wantsLayer = true
        noteInputScroll.layer?.cornerRadius = RedesignTheme.radiusSM
        noteInputScroll.layer?.borderWidth = 1
        noteInputScroll.translatesAutoresizingMaskIntoConstraints = false
        notesStack.addArrangedSubview(noteInputScroll)
        NSLayoutConstraint.activate([
            noteInputScroll.widthAnchor.constraint(equalTo: notesStack.widthAnchor, constant: -28),
            noteInputScroll.heightAnchor.constraint(equalToConstant: 78)
        ])

        addNoteButton.target = self
        addNoteButton.action = #selector(addNoteClicked)
        notesStack.addArrangedSubview(addNoteButton)

        notesStack.addArrangedSubview(makeInspectorDivider())

        notesListStack.orientation = .vertical
        notesListStack.alignment = .leading
        notesListStack.spacing = 8
        notesListStack.translatesAutoresizingMaskIntoConstraints = false
        notesStack.addArrangedSubview(notesListStack)
        notesListStack.widthAnchor.constraint(equalTo: notesStack.widthAnchor, constant: -28).isActive = true
    }

    // MARK: - Tab 3: Versions

    private func setupVersionsTab(in area: NSView) {
        let wrapStack = NSStackView()
        configureVerticalScroll(versionsScroll, stack: wrapStack, in: area)

        versionsView.translatesAutoresizingMaskIntoConstraints = false
        versionsView.onSelectVersion = { [weak self] versionId in
            self?.selectVersion(versionId)
        }
        versionsView.onVersionsChanged = { [weak self] updatedVersions, preferredId in
            guard let self = self else { return }
            self.documentVersions = DocumentVersionsView.sortNewestFirst(updatedVersions)
            let nextId = preferredId ?? self.documentVersions.first?.id
            self.selectedVersionId = nextId
            self.updateVersionBanner()
            self.updateTabBadges()
            if let doc = self.currentDocument {
                self.update(.versions)
                self.loadViewerFile(for: doc)
                self.loadMetadata(for: doc)
            }
        }
        wrapStack.addArrangedSubview(versionsView)
        versionsView.widthAnchor.constraint(equalTo: wrapStack.widthAnchor, constant: -28).isActive = true
    }

    // MARK: - Tab 4: OCR Content

    private func setupOCRTab(in area: NSView) {
        ocrContainer.isHidden = true
        ocrContainer.translatesAutoresizingMaskIntoConstraints = false
        area.addSubview(ocrContainer)

        ocrSearchField.placeholderString = "Im OCR-Text suchen…"
        ocrSearchField.font = NSFont.systemFont(ofSize: 12)
        ocrSearchField.sendsSearchStringImmediately = true
        ocrSearchField.delegate = self
        ocrSearchField.translatesAutoresizingMaskIntoConstraints = false
        ocrContainer.addSubview(ocrSearchField)

        ocrMatchLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        ocrMatchLabel.textColor = RedesignTheme.textTertiary
        ocrMatchLabel.translatesAutoresizingMaskIntoConstraints = false
        ocrContainer.addSubview(ocrMatchLabel)

        ocrPrevMatchBtn.isBordered = false
        ocrPrevMatchBtn.image = VectorIcons.icon(.chevronLeft, size: 12, template: true)
        ocrPrevMatchBtn.contentTintColor = RedesignTheme.textSecondary
        ocrPrevMatchBtn.toolTip = "Vorheriger Treffer"
        ocrPrevMatchBtn.isEnabled = false
        ocrPrevMatchBtn.target = self
        ocrPrevMatchBtn.action = #selector(prevOCRMatchClicked)
        ocrPrevMatchBtn.translatesAutoresizingMaskIntoConstraints = false
        ocrContainer.addSubview(ocrPrevMatchBtn)

        ocrNextMatchBtn.isBordered = false
        ocrNextMatchBtn.image = VectorIcons.icon(.chevronRight, size: 12, template: true)
        ocrNextMatchBtn.contentTintColor = RedesignTheme.textSecondary
        ocrNextMatchBtn.toolTip = "Nächster Treffer"
        ocrNextMatchBtn.isEnabled = false
        ocrNextMatchBtn.target = self
        ocrNextMatchBtn.action = #selector(nextOCRMatchClicked)
        ocrNextMatchBtn.translatesAutoresizingMaskIntoConstraints = false
        ocrContainer.addSubview(ocrNextMatchBtn)

        ocrTextView.isEditable = false
        ocrTextView.isRichText = false
        ocrTextView.font = NSFont.userFixedPitchFont(ofSize: 11.5) ?? NSFont.systemFont(ofSize: 12)
        ocrTextView.textColor = RedesignTheme.textPrimary
        ocrTextView.backgroundColor = RedesignTheme.bgSurface
        ocrTextView.insertionPointColor = RedesignTheme.accent
        ocrTextView.textContainerInset = NSSize(width: 10, height: 10)
        ocrTextView.minSize = NSSize(width: 0, height: 120)
        ocrTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        ocrTextView.isVerticallyResizable = true
        ocrTextView.isHorizontallyResizable = false
        ocrTextView.autoresizingMask = [.width]
        ocrTextView.textContainer?.widthTracksTextView = true
        ocrTextView.textContainer?.containerSize = NSSize(width: detailInspectorWidth - 44, height: CGFloat.greatestFiniteMagnitude)
        ocrTextView.delegate = self

        ocrScroll.documentView = ocrTextView
        ocrScroll.hasVerticalScroller = true
        ocrScroll.autohidesScrollers = true
        ocrScroll.borderType = .noBorder
        ocrScroll.wantsLayer = true
        ocrScroll.layer?.cornerRadius = RedesignTheme.radiusSM
        ocrScroll.layer?.borderWidth = 1
        ocrScroll.translatesAutoresizingMaskIntoConstraints = false
        ocrContainer.addSubview(ocrScroll)

        NSLayoutConstraint.activate([
            ocrContainer.topAnchor.constraint(equalTo: area.topAnchor),
            ocrContainer.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            ocrContainer.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            ocrContainer.bottomAnchor.constraint(equalTo: area.bottomAnchor),

            ocrSearchField.topAnchor.constraint(equalTo: ocrContainer.topAnchor, constant: 12),
            ocrSearchField.leadingAnchor.constraint(equalTo: ocrContainer.leadingAnchor, constant: 12),
            ocrSearchField.trailingAnchor.constraint(equalTo: ocrContainer.trailingAnchor, constant: -12),

            ocrMatchLabel.topAnchor.constraint(equalTo: ocrSearchField.bottomAnchor, constant: 6),
            ocrMatchLabel.leadingAnchor.constraint(equalTo: ocrContainer.leadingAnchor, constant: 14),

            ocrNextMatchBtn.trailingAnchor.constraint(equalTo: ocrContainer.trailingAnchor, constant: -12),
            ocrNextMatchBtn.centerYAnchor.constraint(equalTo: ocrMatchLabel.centerYAnchor),
            ocrNextMatchBtn.widthAnchor.constraint(equalToConstant: 22),
            ocrNextMatchBtn.heightAnchor.constraint(equalToConstant: 22),

            ocrPrevMatchBtn.trailingAnchor.constraint(equalTo: ocrNextMatchBtn.leadingAnchor, constant: -2),
            ocrPrevMatchBtn.centerYAnchor.constraint(equalTo: ocrMatchLabel.centerYAnchor),
            ocrPrevMatchBtn.widthAnchor.constraint(equalToConstant: 22),
            ocrPrevMatchBtn.heightAnchor.constraint(equalToConstant: 22),

            ocrScroll.topAnchor.constraint(equalTo: ocrMatchLabel.bottomAnchor, constant: 8),
            ocrScroll.leadingAnchor.constraint(equalTo: ocrContainer.leadingAnchor, constant: 12),
            ocrScroll.trailingAnchor.constraint(equalTo: ocrContainer.trailingAnchor, constant: -12),
            ocrScroll.bottomAnchor.constraint(equalTo: ocrContainer.bottomAnchor, constant: -12)
        ])
    }

    // MARK: - Tab 5: Info & History & Share Links

    private func setupInfoTab(in area: NSView) {
        configureVerticalScroll(infoScroll, stack: infoStack, in: area)

        let metaHeading = NSTextField(labelWithString: "Datei-Metadaten")
        metaHeading.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        metaHeading.textColor = RedesignTheme.textPrimary
        infoStack.addArrangedSubview(metaHeading)

        metadataStack.orientation = .vertical
        metadataStack.alignment = .leading
        metadataStack.spacing = 6
        metadataStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.addArrangedSubview(metadataStack)
        metadataStack.widthAnchor.constraint(equalTo: infoStack.widthAnchor, constant: -28).isActive = true

        infoStack.addArrangedSubview(makeInspectorDivider())

        let shareHeading = NSTextField(labelWithString: "Freigabelinks")
        shareHeading.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        shareHeading.textColor = RedesignTheme.textPrimary
        infoStack.addArrangedSubview(shareHeading)

        shareLinksListStack.orientation = .vertical
        shareLinksListStack.alignment = .leading
        shareLinksListStack.spacing = 6
        shareLinksListStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.addArrangedSubview(shareLinksListStack)
        shareLinksListStack.widthAnchor.constraint(equalTo: infoStack.widthAnchor, constant: -28).isActive = true

        // New share link form
        let newShareTitle = makeSectionFieldLabel("Neuer Freigabelink")
        infoStack.addArrangedSubview(newShareTitle)

        shareVersionPopup.removeAllItems()
        shareVersionPopup.addItems(withTitles: [
            ShareLinkFileVersion.archive.displayLabel,
            ShareLinkFileVersion.original.displayLabel
        ])

        shareExpirationPopup.removeAllItems()
        shareExpirationPopup.addItems(withTitles: ["1 Tag", "7 Tage", "30 Tage", "Nie"])
        shareExpirationPopup.selectItem(at: 1) // 7 Tage default

        let shareFormRow = NSStackView(views: [shareVersionPopup, shareExpirationPopup])
        shareFormRow.orientation = .horizontal
        shareFormRow.distribution = .fillEqually
        shareFormRow.spacing = 6
        shareFormRow.translatesAutoresizingMaskIntoConstraints = false
        infoStack.addArrangedSubview(shareFormRow)
        shareFormRow.widthAnchor.constraint(equalTo: infoStack.widthAnchor, constant: -28).isActive = true

        createShareLinkBtn.target = self
        createShareLinkBtn.action = #selector(createShareLinkClicked)
        infoStack.addArrangedSubview(createShareLinkBtn)

        infoStack.addArrangedSubview(makeInspectorDivider())

        let historyHeading = NSTextField(labelWithString: "Verlauf")
        historyHeading.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        historyHeading.textColor = RedesignTheme.textPrimary
        infoStack.addArrangedSubview(historyHeading)

        historyListStack.orientation = .vertical
        historyListStack.alignment = .leading
        historyListStack.spacing = 6
        historyListStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.addArrangedSubview(historyListStack)
        historyListStack.widthAnchor.constraint(equalTo: infoStack.widthAnchor, constant: -28).isActive = true
    }

    // MARK: - Layout Helpers

    private func configureVerticalScroll(_ scroll: NSScrollView, stack: NSStackView, in parent: NSView) {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 16, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedInspectorView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)

        scroll.documentView = docView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.isHidden = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: parent.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: parent.bottomAnchor),

            docView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),

            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: docView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])
    }

    private func makeSectionFieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = RedesignTheme.textSecondary
        return label
    }

    private func makeFieldGroup(label: String, control: NSView) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = makeSectionFieldLabel(label)
        control.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(control)

        let width = detailInspectorWidth - 28
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func makeInspectorDivider() -> NSView {
        let line = InspectorDividerView()
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.heightAnchor.constraint(equalToConstant: 1),
            line.widthAnchor.constraint(equalToConstant: detailInspectorWidth - 28)
        ])
        return line
    }

    private func updateInspectorVisibility() {
        let open = state.isInspectorOpen
        guard open != shownInspectorOpen else { return }
        let isFirst = shownInspectorOpen == nil
        shownInspectorOpen = open
        inspectorPanel.isHidden = !open
        // One of the two is off at any time, otherwise they contradict each other for a moment.
        (open ? stageTrailingToEdgeConstraint : stageTrailingToInspectorConstraint)?.isActive = false
        (open ? stageTrailingToInspectorConstraint : stageTrailingToEdgeConstraint)?.isActive = true
        if open && !isFirst {
            Motion.fadeIn(inspectorPanel)
            Motion.slide(inspectorPanel, fromX: 24)
        }
    }

    // MARK: - Document Loading

    private func loadDocument(_ document: PaperlessDocument) {
        currentDocument = document
        isContentComplete = false
        loadedLocalFileURL = nil
        lockedPDFDocument = nil
        showOriginal = false
        suggestions = nil
        notes = document.notes ?? []
        isLoadingNotes = document.notes == nil
        isInfoLoaded = false
        metadata = nil
        historyEntries = []
        shareLinks = []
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

        variantSegment.selectedSegment = 0
        variantSegment.setEnabled(true, forSegment: 0)
        variantSegment.setEnabled(true, forSegment: 1)

        updateVersionBanner()
        updateDragChip(for: document, isReady: false)
        InspectorSection.allCases.forEach(update)
        showStudiumSection(for: document)
        showDraft()
        updateTabBadges()

        loadViewerFile(for: document)
        fetchRemoteDocumentDetails(for: document)
        if activeTab == .info { loadInfoIfNeeded() }
    }

    private func effectiveVersionParamForAPI() -> Int? {
        guard let selected = selectedVersionId, let latest = latestVersionId, selected != latest else {
            return nil
        }
        return selected
    }

    private func loadViewerFile(for document: PaperlessDocument) {
        loadedLocalFileURL = nil
        lockedPDFDocument = nil
        passwordOverlayCard.isHidden = true
        passwordField.stringValue = ""
        passwordErrorLabel.isHidden = true

        pdfView.document = nil
        pdfView.isHidden = false
        fallbackTextView.isHidden = true
        viewerPill.isHidden = true
        loadingLabel.isHidden = false
        loadingLabel.stringValue = "Dokument wird geladen …"
        updateDragChip(for: document, isReady: false)

        viewerGeneration += 1
        let generation = viewerGeneration
        DragFileManager.shared.ensureLocalFile(
            for: document,
            state: state,
            original: showOriginal,
            versionId: effectiveVersionParamForAPI()
        ) { [weak self] result in
            guard let self = self, self.viewerGeneration == generation else { return }
            switch result {
            case .success(let fileURL):
                self.loadedLocalFileURL = fileURL
                self.updateDragChip(for: document, isReady: true)
                // Large files take a while to open.
                Self.viewerQueue.async { [weak self] in
                    let content = ViewerContent(contentsOf: fileURL)
                    DispatchQueue.main.async {
                        guard let self = self, self.viewerGeneration == generation else { return }
                        self.show(content)
                    }
                }
            case .failure(let error):
                self.loadingLabel.stringValue = error.userMessage
                self.hideThumbnailStrip()
            }
        }
    }

    private func show(_ content: ViewerContent) {
        switch content {
        case .pdf(let document):
            loadingLabel.isHidden = true
            if document.isLocked {
                presentPasswordOverlay(for: document)
            } else {
                displayUnlockedPDF(document)
            }
        case .image(let document):
            loadingLabel.isHidden = true
            displayUnlockedPDF(document)
            editPagesBtn.isEnabled = false
        case .text(let text):
            loadingLabel.isHidden = true
            pdfView.isHidden = true
            fallbackTextView.isHidden = false
            fallbackTextContent.string = text
            hideThumbnailStrip()
            updatePillForNonPDF()
        case .unsupported:
            loadingLabel.stringValue = "Vorschau für dieses Dateiformat nicht verfügbar. Datei kann exportiert oder herausgezogen werden."
            hideThumbnailStrip()
            updatePillForNonPDF()
        }
    }

    private func hideThumbnailStrip() {
        thumbnailStripWidthConstraint?.constant = 0
        thumbnailStrip.isHidden = true
    }

    private func presentPasswordOverlay(for pdfDoc: PDFDocument) {
        lockedPDFDocument = pdfDoc
        pdfView.document = nil
        pdfView.isHidden = true
        fallbackTextView.isHidden = true
        viewerPill.isHidden = true
        hideThumbnailStrip()

        passwordField.stringValue = ""
        passwordErrorLabel.stringValue = ""
        passwordErrorLabel.isHidden = true
        passwordOverlayCard.isHidden = false
        view.window?.makeFirstResponder(passwordField)
    }

    private func displayUnlockedPDF(_ pdfDoc: PDFDocument) {
        lockedPDFDocument = nil
        passwordOverlayCard.isHidden = true
        pdfView.isHidden = false
        fallbackTextView.isHidden = true
        pdfView.document = pdfDoc
        pdfView.autoScales = true
        viewerPill.isHidden = false
        zoomOutBtn.isEnabled = true
        zoomInBtn.isEnabled = true
        zoomFitBtn.isEnabled = true
        printBtn.isEnabled = true
        editPagesBtn.isEnabled = true
        let showThumbs = pdfDoc.pageCount > 1
        thumbnailStripWidthConstraint?.constant = showThumbs ? 80 : 0
        thumbnailStrip.isHidden = !showThumbs
        pdfPageOrScaleChanged()
    }

    private func updatePillForNonPDF() {
        viewerPill.isHidden = false
        pageStatusLabel.stringValue = "–"
        zoomLabel.stringValue = "–"
        prevPageBtn.isEnabled = false
        nextPageBtn.isEnabled = false
        zoomOutBtn.isEnabled = false
        zoomInBtn.isEnabled = false
        zoomFitBtn.isEnabled = false
        printBtn.isEnabled = false
        editPagesBtn.isEnabled = false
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
        updateTabBadges()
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
        updateTabBadges()
    }

    private func loadMetadata(for document: PaperlessDocument) {
        let docID = document.id
        let versionParam = effectiveVersionParamForAPI()
        state.fetchDocumentMetadata(id: docID, versionId: versionParam) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            if case .success(let meta) = result {
                self.metadata = meta
                self.updateVariantToggleAvailability(with: meta)
                self.update(.metadata)
            }
        }
    }

    private func loadInfoIfNeeded() {
        guard let docID = currentDocument?.id, !isInfoLoaded else { return }
        isInfoLoaded = true
        isLoadingInfo = true
        update(.history)
        state.fetchDocumentHistory(id: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            self.isLoadingInfo = false
            if case .success(let entries) = result { self.historyEntries = entries }
            self.update(.history)
        }

        state.fetchDocumentShareLinks(documentId: docID) { [weak self] result in
            guard let self = self, self.currentDocument?.id == docID else { return }
            if case .success(let links) = result {
                self.shareLinks = links
                self.update(.shareLinks)
            }
        }
    }

    /// The document was changed on the server, so its history has a new entry.
    private func reloadInfo() {
        isInfoLoaded = false
        if activeTab == .info { loadInfoIfNeeded() }
    }

    // MARK: - Inspector Sections

    /// Brings a section up to date, right away if it can be seen, otherwise when its tab is opened.
    private func update(_ section: InspectorSection) {
        guard section.tab == activeTab, builtTabs.contains(activeTab) else {
            staleSections.insert(section)
            return
        }
        staleSections.remove(section)
        switch section {
        case .notes:
            rebuildNotesListUI()
        case .versions:
            guard let doc = currentDocument else { return }
            versionsView.configure(document: doc, versions: documentVersions, selectedVersionId: selectedVersionId)
        case .content:
            let content = draft?.content ?? ""
            if ocrTextView.string != content { ocrTextView.string = content }
        case .metadata:
            rebuildMetadataUI()
        case .shareLinks:
            rebuildShareLinksUI()
        case .history:
            rebuildHistoryUI()
        }
    }

    private func buildTabIfNeeded(_ tab: InspectorTab) {
        guard builtTabs.insert(tab).inserted else { return }
        switch tab {
        case .details: break
        case .notes: setupNotesTab(in: tabContentArea)
        case .versions: setupVersionsTab(in: tabContentArea)
        case .content: setupOCRTab(in: tabContentArea)
        case .info: setupInfoTab(in: tabContentArea)
        }
        applyColors()
    }

    // MARK: - Version Banner & Variant Toggle

    private func selectVersion(_ versionId: Int) {
        guard let doc = currentDocument else { return }
        selectedVersionId = versionId
        updateVersionBanner()
        update(.versions)
        updateTabBadges()
        loadViewerFile(for: doc)
        loadMetadata(for: doc)
    }

    private func updateVersionBanner() {
        let isOlderVersion: Bool
        if documentVersions.count > 1,
           let selected = selectedVersionId,
           let latest = latestVersionId,
           selected != latest,
           let idx = documentVersions.firstIndex(where: { $0.id == selected }) {
            isOlderVersion = true
            let versionInfo = documentVersions[idx]
            let versionNumber = documentVersions.count - idx
            var parts = ["Version \(versionNumber) von \(documentVersions.count)"]
            if let lbl = versionInfo.versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !lbl.isEmpty {
                parts.append(lbl)
            }
            if let added = versionInfo.added, !added.isEmpty {
                parts.append(DateFormatting.formatMediumGermanDate(added))
            }
            versionBannerLabel.stringValue = "Ältere Version wird angezeigt (\(parts.joined(separator: " · ")))"
        } else {
            isOlderVersion = false
        }

        versionBanner.isHidden = !isOlderVersion
        versionBannerHeightConstraint?.constant = isOlderVersion ? 40 : 0
    }

    private func updateVariantToggleAvailability(with meta: DocumentMetadata) {
        let hasArchive = meta.hasArchiveVersion ?? (currentDocument?.archivedFileName != nil)
        variantSegment.setEnabled(hasArchive, forSegment: 0)
        variantSegment.setEnabled(true, forSegment: 1)
        if !hasArchive {
            // The server already delivers the original here. Changing `showOriginal` would make a
            // running download look outdated and leave the viewer stuck in its loading state.
            variantSegment.selectedSegment = 1
        }
    }

    // MARK: - Form Population & UI Builders

    private func updateDragChip(for document: PaperlessDocument, isReady: Bool) {
        let filename = FilenameBuilder.suggestedFilename(for: document)
        dragChip.configure(
            document: document,
            state: state,
            filename: filename,
            isLocallyReady: isReady
        )
        revealQuickBtn.isEnabled = isReady
    }

    /// Shows the draft. Controls that show the right thing already are left alone, so typing,
    /// focus and open menus survive updates from the background.
    private func showDraft() {
        guard let draft = draft else { return }
        isPopulatingForm = true
        defer { isPopulatingForm = false }

        titleField.setText(draft.title)
        createdDateField.setText(draft.createdDate)
        asnField.setText(draft.archiveSerialNumberText)

        updateLookups()
        correspondentMenu.show(lookupEntries.correspondents, selectedID: draft.correspondent)
        documentTypeMenu.show(lookupEntries.documentTypes, selectedID: draft.documentType)
        storagePathMenu.show(lookupEntries.storagePaths, selectedID: draft.storagePath)

        showTags()
        showCustomFields()
        showSuggestions()
        update(.content)
        updateFooterButtons()
    }

    private func updateLookups() {
        let lookups = Lookups(
            tags: state.tags,
            correspondents: state.correspondents,
            documentTypes: state.documentTypes,
            storagePaths: state.storagePaths,
            customFields: state.customFields
        )
        guard lookups != shownLookups else { return }
        shownLookups = lookups

        func entries(_ items: [(id: Int, name: String)]) -> [PopUpMenuFiller.Entry] {
            items
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map { PopUpMenuFiller.Entry(id: $0.id, title: $0.name) }
        }
        lookupEntries = (
            entries(lookups.correspondents.map { ($0.id, $0.name) }),
            entries(lookups.documentTypes.map { ($0.id, $0.name) }),
            entries(lookups.storagePaths.map { ($0.id, $0.name) })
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

    // MARK: - NSMenuDelegate

    /// The lists of what can be added are long and differ per document, so they are built on opening.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let entries: [PopUpMenuFiller.Entry]
        if menu === addTagPopup.menu {
            entries = availableTags.map { PopUpMenuFiller.Entry(id: $0.id, title: $0.name) }
        } else if menu === addCustomFieldPopup.menu {
            entries = availableCustomFields.map {
                PopUpMenuFiller.Entry(id: $0.id, title: "\($0.name) (\($0.dataType.displayName))")
            }
        } else {
            return
        }
        while menu.numberOfItems > 1 { menu.removeItem(at: menu.numberOfItems - 1) }
        for entry in entries.sorted(by: { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) {
            menu.addItem(PopUpMenuFiller.item(title: entry.title, tag: entry.id))
        }
    }

    private var availableTags: [Tag] {
        let used = Set(draft?.tags ?? [])
        return state.tags.filter { !used.contains($0.id) }
    }

    private var availableCustomFields: [CustomField] {
        let used = Set((draft?.customFields ?? []).map { $0.field })
        return state.customFields.filter { !used.contains($0.id) }
    }

    private func showPlaceholder(_ title: String, in popup: NSPopUpButton, isEnabled: Bool) {
        if popup.numberOfItems == 0 {
            popup.menu?.addItem(PopUpMenuFiller.item(title: title, tag: -1))
        } else if popup.item(at: 0)?.title != title {
            popup.item(at: 0)?.title = title
        }
        if popup.indexOfSelectedItem != 0 { popup.selectItem(at: 0) }
        if popup.isEnabled != isEnabled { popup.isEnabled = isEnabled }
    }

    // MARK: - Suggestions UI

    private func showSuggestions() {
        let items = currentSuggestions()
        guard items != shownSuggestions else { return }
        shownSuggestions = items
        clearStack(suggestionsStack)

        guard !items.isEmpty else {
            suggestionsContainer.isHidden = true
            return
        }

        suggestionsContainer.isHidden = false
        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 5

        let sparkIcon = NSImageView()
        sparkIcon.image = VectorIcons.icon(.sparkle, size: 12, template: true)
        sparkIcon.contentTintColor = RedesignTheme.accentText
        header.addArrangedSubview(sparkIcon)

        let title = NSTextField(labelWithString: "Vorschläge (Klick übernimmt)")
        title.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        title.textColor = RedesignTheme.accentText
        header.addArrangedSubview(title)
        suggestionsStack.addArrangedSubview(header)

        for item in items {
            let btn = DetailChipButton(title: item.label, dotColor: nil, showsRemove: false) { [weak self] in
                self?.apply(item)
            }
            suggestionsStack.addArrangedSubview(btn)
        }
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
            let shortDate = rawDate.count >= 10 ? String(rawDate.prefix(10)) : rawDate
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

    // MARK: - Tags UI

    private func showTags() {
        showPlaceholder(
            availableTags.isEmpty ? "Alle Tags zugewiesen" : "Tag hinzufügen…",
            in: addTagPopup,
            isEnabled: !availableTags.isEmpty
        )
        let resolvedTags = (draft?.tags ?? []).compactMap { state.tag(for: $0) }.map {
            TagChip(id: $0.id, name: $0.name, color: $0.color)
        }
        guard resolvedTags != shownTagChips else { return }
        shownTagChips = resolvedTags
        clearStack(tagsContainer)

        if resolvedTags.isEmpty {
            let empty = NSTextField(labelWithString: "Keine Tags zugewiesen")
            empty.font = NSFont.systemFont(ofSize: 12)
            empty.textColor = RedesignTheme.textTertiary
            tagsContainer.addArrangedSubview(empty)
        } else {
            let maxWidth = detailInspectorWidth - 30
            var currentRow = NSStackView()
            currentRow.orientation = .horizontal
            currentRow.alignment = .centerY
            currentRow.spacing = 5
            var currentRowWidth: CGFloat = 0

            for tag in resolvedTags {
                let color = NSColor.fromHex(tag.color) ?? RedesignTheme.accent
                let chip = DetailChipButton(
                    title: tag.name,
                    dotColor: color,
                    showsRemove: true,
                    onClick: { [weak self] in
                        self?.removeTag(tag.id)
                    }
                )
                let chipWidth = chip.intrinsicContentSize.width
                if currentRowWidth > 0 && currentRowWidth + chipWidth + 5 > maxWidth {
                    tagsContainer.addArrangedSubview(currentRow)
                    currentRow = NSStackView()
                    currentRow.orientation = .horizontal
                    currentRow.alignment = .centerY
                    currentRow.spacing = 5
                    currentRowWidth = 0
                }
                currentRow.addArrangedSubview(chip)
                currentRowWidth += chipWidth + 5
            }
            if !currentRow.arrangedSubviews.isEmpty {
                tagsContainer.addArrangedSubview(currentRow)
            }
        }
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

    // MARK: - Custom Fields UI

    private func showCustomFields() {
        guard let draft = draft else { return }
        showPlaceholder(
            availableCustomFields.isEmpty ? "Keine weiteren Felder verfügbar" : "Feld hinzufügen…",
            in: addCustomFieldPopup,
            isEnabled: !availableCustomFields.isEmpty
        )
        if let shown = shownCustomFields, shown.values == draft.customFields, shown.definitions == state.customFields {
            return
        }
        shownCustomFields = (draft.customFields, state.customFields)
        let focusedField = (view.window?.firstResponder as? NSTextView)?.delegate as? CustomFieldTextField
        let focusedID = focusedField?.customFieldID
        clearStack(customFieldsStack)
        defer {
            if let id = focusedID, let field = customFieldInputs[id] { view.window?.makeFirstResponder(field) }
        }
        customFieldInputs = [:]

        if draft.customFields.isEmpty {
            let empty = NSTextField(labelWithString: "Keine benutzerdefinierten Felder")
            empty.font = NSFont.systemFont(ofSize: 12)
            empty.textColor = RedesignTheme.textTertiary
            customFieldsStack.addArrangedSubview(empty)
        } else {
            let rowWidth = detailInspectorWidth - 28
            for instance in draft.customFields {
                let fieldDef = state.customField(for: instance.field)
                let fieldName = fieldDef?.name ?? "Feld #\(instance.field)"
                let dataType = fieldDef?.dataType ?? .string

                let block = NSStackView()
                block.orientation = .vertical
                block.alignment = .leading
                block.spacing = 4
                block.translatesAutoresizingMaskIntoConstraints = false

                let header = NSStackView()
                header.orientation = .horizontal
                header.alignment = .centerY
                header.spacing = 4
                header.translatesAutoresizingMaskIntoConstraints = false

                let nameLbl = NSTextField(labelWithString: fieldName)
                nameLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
                nameLbl.textColor = RedesignTheme.textPrimary
                nameLbl.lineBreakMode = .byTruncatingTail

                let typeLbl = NSTextField(labelWithString: dataType.displayName)
                typeLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
                typeLbl.textColor = RedesignTheme.textTertiary

                let spacer = NSView()
                spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

                let removeBtn = DetailActionIconButton(icon: .close, size: 10, tint: RedesignTheme.textTertiary, tooltip: "\(fieldName) entfernen") { [weak self] in
                    self?.removeCustomField(fieldID: instance.field)
                }

                header.addArrangedSubview(nameLbl)
                header.addArrangedSubview(typeLbl)
                header.addArrangedSubview(spacer)
                header.addArrangedSubview(removeBtn)
                block.addArrangedSubview(header)
                header.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true

                let control = makeCustomFieldControl(instance: instance, definition: fieldDef, dataType: dataType)
                control.translatesAutoresizingMaskIntoConstraints = false
                block.addArrangedSubview(control)
                if !(control is NSButton) {
                    control.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true
                }

                customFieldsStack.addArrangedSubview(block)
            }
        }
    }

    private func makeCustomFieldControl(
        instance: CustomFieldInstance,
        definition: CustomField?,
        dataType: CustomFieldDataType
    ) -> NSView {
        switch dataType {
        case .boolean:
            let check = CustomFieldCheckButton(
                title: "Aktiviert",
                fieldID: instance.field,
                target: self,
                action: #selector(customFieldCheckboxChanged(_:))
            )
            check.state = (instance.value.boolValue == true) ? .on : .off
            check.font = NSFont.systemFont(ofSize: 12.5)
            return check

        case .select:
            let popup = CustomFieldPopUpButton(fieldID: instance.field)
            let options = definition?.extraData?.selectOptions ?? []
            popup.selectOptionIDs = options.map { $0.id }
            popup.removeAllItems()
            popup.addItem(withTitle: "Keine Auswahl")
            var selectedIdx = 0
            let currentStr = instance.value.stringValue ?? instance.value.intValue.map { String($0) }
            for (idx, opt) in options.enumerated() {
                popup.addItem(withTitle: opt.label)
                if opt.id == currentStr || opt.label == currentStr {
                    selectedIdx = idx + 1
                }
            }
            popup.selectItem(at: selectedIdx)
            popup.target = self
            popup.action = #selector(customFieldSelectChanged(_:))
            return popup

        default:
            let textField = CustomFieldTextField()
            textField.customFieldID = instance.field
            textField.customFieldType = dataType
            customFieldInputs[instance.field] = textField
            textField.font = NSFont.systemFont(ofSize: 12.5)
            textField.delegate = self

            switch dataType {
            case .date:
                textField.placeholderString = "YYYY-MM-DD"
                textField.stringValue = instance.value.isNull ? "" : instance.value.displayString
            case .integer:
                textField.placeholderString = "0"
                textField.stringValue = instance.value.intValue.map { String($0) } ?? (instance.value.stringValue ?? "")
            case .float:
                textField.placeholderString = "0.0"
                textField.stringValue = instance.value.doubleValue.map { String($0) } ?? (instance.value.stringValue ?? "")
            case .monetary:
                let cur = definition?.extraData?.defaultCurrency ?? "EUR"
                textField.placeholderString = "\(cur)0.00"
                textField.stringValue = instance.value.isNull ? "" : instance.value.displayString
            case .url:
                textField.placeholderString = "https://"
                textField.stringValue = instance.value.isNull ? "" : instance.value.displayString
            case .documentlink:
                textField.placeholderString = "Dokument-IDs (z. B. 12, 18)"
                if let arr = instance.value.arrayValue {
                    textField.stringValue = arr.compactMap { $0.intValue.map { String($0) } }.joined(separator: ", ")
                } else {
                    textField.stringValue = ""
                }
            default:
                textField.placeholderString = "Wert eingeben"
                textField.stringValue = instance.value.isNull ? "" : instance.value.displayString
            }
            return textField
        }
    }

    private func removeCustomField(fieldID: Int) {
        draft?.customFields.removeAll { $0.field == fieldID }
        showDraft()
    }

    /// The control shows the value already, so it is not built again.
    private func setCustomFieldValue(fieldID: Int, value: AnyCodableValue) {
        guard var d = draft, let idx = d.customFields.firstIndex(where: { $0.field == fieldID }) else { return }
        d.customFields[idx] = CustomFieldInstance(field: fieldID, value: value)
        draft = d
        shownCustomFields?.values = d.customFields
        updateFooterButtons()
    }

    // MARK: - Studium Slot

    private func showStudiumSection(for document: PaperlessDocument) {
        if let shown = studiumView as? StudiumDocumentEventView {
            shown.update(document: document)
            return
        }
        clearStack(studiumSlotStack)
        guard let builder = studiumSectionBuilder, let customView = builder(document) else {
            studiumSlotStack.isHidden = true
            return
        }
        studiumView = customView
        studiumSlotStack.isHidden = false
        studiumSlotStack.addArrangedSubview(makeInspectorDivider())
        customView.translatesAutoresizingMaskIntoConstraints = false
        studiumSlotStack.addArrangedSubview(customView)
        customView.widthAnchor.constraint(equalTo: studiumSlotStack.widthAnchor).isActive = true
    }

    // MARK: - Notes UI

    private func rebuildNotesListUI() {
        clearStack(notesListStack)

        if isLoadingNotes && notes.isEmpty {
            let lbl = NSTextField(labelWithString: "Notizen werden geladen …")
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = RedesignTheme.textTertiary
            notesListStack.addArrangedSubview(lbl)
            return
        }

        if notes.isEmpty {
            let lbl = NSTextField(labelWithString: "Noch keine Notizen vorhanden.")
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = RedesignTheme.textTertiary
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
            dateLabel.textColor = RedesignTheme.textTertiary

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let deleteBtn = DetailActionIconButton(icon: .trash, size: 12, tint: RedesignTheme.danger, tooltip: "Notiz löschen") { [weak self] in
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
            let loading = NSTextField(labelWithString: "Weitere Metadaten werden geladen …")
            loading.font = NSFont.systemFont(ofSize: 11.5)
            loading.textColor = RedesignTheme.textTertiary
            metadataStack.addArrangedSubview(loading)
        }
    }

    private func rebuildShareLinksUI() {
        clearStack(shareLinksListStack)

        if shareLinks.isEmpty {
            let empty = NSTextField(labelWithString: "Keine aktiven Freigabelinks.")
            empty.font = NSFont.systemFont(ofSize: 12)
            empty.textColor = RedesignTheme.textTertiary
            shareLinksListStack.addArrangedSubview(empty)
            return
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
            urlField.textColor = RedesignTheme.accentText
            urlField.lineBreakMode = .byTruncatingMiddle

            let expText: String
            if let exp = link.expiration, !exp.isEmpty {
                expText = "Ablauf: \(DateFormatting.formatMediumGermanDate(exp))"
            } else {
                expText = "Kein Ablaufdatum"
            }

            let metaLbl = NSTextField(labelWithString: "\(link.fileVersion.displayLabel) · \(expText)")
            metaLbl.font = NSFont.systemFont(ofSize: 11)
            metaLbl.textColor = RedesignTheme.textSecondary

            let actionsRow = NSStackView()
            actionsRow.orientation = .horizontal
            actionsRow.alignment = .centerY
            actionsRow.spacing = 6

            let copyBtn = DetailChipButton(title: "Link kopieren", dotColor: nil, showsRemove: false) { [weak self] in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fullURL, forType: .string)
                self?.state.showToast("Freigabelink in die Zwischenablage kopiert.")
            }

            let delBtn = DetailActionIconButton(icon: .trash, size: 12, tint: RedesignTheme.danger, tooltip: "Freigabelink löschen") { [weak self] in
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
                urlField.widthAnchor.constraint(lessThanOrEqualToConstant: detailInspectorWidth - 52)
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
            lbl.textColor = RedesignTheme.textTertiary
            historyListStack.addArrangedSubview(lbl)
            return
        }

        if historyEntries.isEmpty {
            let lbl = NSTextField(labelWithString: "Keine Verlaufseinträge vorhanden.")
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = RedesignTheme.textTertiary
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
                changesLbl.textColor = RedesignTheme.textSecondary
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
        k.textColor = RedesignTheme.textTertiary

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

    // MARK: - Tab Switching & Footer State

    private func selectInspectorTab(_ tab: InspectorTab) {
        activeTab = tab
        buildTabIfNeeded(tab)
        detailsScroll.isHidden = (tab != .details)
        notesScroll.isHidden = (tab != .notes)
        versionsScroll.isHidden = (tab != .versions)
        ocrContainer.isHidden = (tab != .content)
        infoScroll.isHidden = (tab != .info)
        staleSections.filter { $0.tab == tab }.forEach(update)
        if tab == .info { loadInfoIfNeeded() }
        updateTabAppearance()
    }

    private func updateTabBadges() {
        let titles: [InspectorTab: String] = [
            .notes: notes.isEmpty ? "Notizen" : "Not. (\(notes.count))",
            .versions: documentVersions.count > 1 ? "Vers. (\(documentVersions.count))" : "Versionen"
        ]
        guard titles != tabTitles else { return }
        tabTitles = titles
        updateTabAppearance()
    }

    private func updateFooterButtons() {
        let dirty = hasUnsavedChanges
        setEnabled(discardButton, dirty && !isSavingDocument)
        setEnabled(saveButton, dirty && !isSavingDocument)
        setEnabled(saveNextButton, (dirty || state.canNavigateNextDocument) && !isSavingDocument)
        setEnabled(trashButton, (currentDocument != nil) && !isSavingDocument)

        let text = isSavingDocument ? "Änderungen werden gespeichert …" : (dirty ? "Ungespeicherte Änderungen" : "")
        guard dirtyIndicatorLabel.stringValue != text else { return }
        dirtyIndicatorLabel.stringValue = text
        dirtyIndicatorLabel.textColor = isSavingDocument ? RedesignTheme.accentText : RedesignTheme.warning
    }

    private func setEnabled(_ button: NSButton, _ isEnabled: Bool) {
        let alpha: CGFloat = isEnabled ? 1.0 : 0.45
        if button.isEnabled != isEnabled { button.isEnabled = isEnabled }
        if button.alphaValue != alpha { button.alphaValue = alpha }
    }

    // MARK: - Dynamic Appearance

    private func applyColors() {
        let appearance = view.effectiveAppearance
        viewerStage.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgViewerCanvas, for: appearance)
        viewerStage.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas

        versionBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warningSoft, for: appearance)
        versionBannerBottomLine.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warningBorder, for: appearance)

        passwordOverlayCard.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        passwordOverlayCard.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)

        tabBarContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmented, for: appearance)
        tabBarDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        suggestionsContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.08), for: appearance)
        suggestionsContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.24), for: appearance)

        noteInputScroll.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)
        noteInputView.backgroundColor = RedesignTheme.bgSurface
        ocrScroll.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)
        ocrTextView.backgroundColor = RedesignTheme.bgSurface

        let divCG = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        for div in pillDividers {
            div.layer?.backgroundColor = divCG
        }
        updateTabAppearance()
    }

    private func updateTabAppearance() {
        let appearance = view.effectiveAppearance
        for (tab, btn) in tabButtons {
            let isActive = (tab == activeTab)
            btn.layer?.backgroundColor = isActive
                ? RedesignTheme.resolveCGColor(RedesignTheme.bgSegmentedActive, for: appearance)
                : NSColor.clear.cgColor
            let font = NSFont.systemFont(ofSize: 11, weight: isActive ? .semibold : .medium)
            let color = isActive ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
            btn.attributedTitle = NSAttributedString(
                string: tabTitles[tab] ?? tab.title,
                attributes: [.font: font, .foregroundColor: color]
            )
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
        if trimmedDate != origDate {
            if !trimmedDate.isEmpty {
                patch.created = .value(trimmedDate)
            }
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
                return .failure(PatchValidationError(message: "Ungültige Archiv-Seriennummer (nur positive Ganzzahlen erlaubt)."))
            }
        }

        if cur.tags.sorted() != orig.tags.sorted() {
            patch.tags = .value(cur.tags.sorted())
        }

        if cur.customFields != orig.customFields {
            patch.customFields = .value(cur.customFields)
        }

        if isContentComplete && cur.content != orig.content {
            patch.content = .value(cur.content)
        }

        return .success(patch)
    }

    private func patchField<T>(_ optional: T?) -> PatchField<T> {
        if let val = optional {
            return .value(val)
        }
        return .null
    }

    private func saveCurrentDocument(openNextAfter: Bool) {
        guard let doc = currentDocument, !isSavingDocument else { return }

        if !hasUnsavedChanges {
            if openNextAfter && state.canNavigateNextDocument {
                state.openNextDocument()
            }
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
            if openNextAfter && state.canNavigateNextDocument {
                state.openNextDocument()
            }
            return
        }

        isSavingDocument = true
        updateFooterButtons()
        let sentDraft = draft

        // Saving may drop the document from the current list (e.g. inbox), so remember its neighbour.
        let nextDocument: PaperlessDocument? = {
            guard openNextAfter, let idx = state.currentDocumentIndex, idx + 1 < state.documents.count else { return nil }
            return state.documents[idx + 1]
        }()

        state.patchDocument(
            id: doc.id,
            patch: patch,
            versionId: effectiveVersionParamForAPI()
        ) { [weak self] result in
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
                self.state.showToast("Dokument gespeichert.")
                if let next = nextDocument, self.state.openDocument?.id == updated.id {
                    self.state.openDocumentDetail(next)
                }
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
            self.updateFooterButtons()
        }
    }

    // MARK: - Viewer Controls Actions

    @objc private func pdfPageOrScaleChanged() {
        guard let doc = pdfView.document else { return }
        let total = max(1, doc.pageCount)
        let current = pdfView.currentPage.map { doc.index(for: $0) + 1 } ?? 1
        pageStatusLabel.stringValue = "\(current) / \(total)"
        prevPageBtn.isEnabled = current > 1
        nextPageBtn.isEnabled = current < total

        let pct = Int((pdfView.scaleFactor * 100).rounded())
        zoomLabel.stringValue = "\(pct) %"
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
        pdfPageOrScaleChanged()
    }

    @objc private func variantSegmentChanged() {
        guard let doc = currentDocument else { return }
        let wantOriginal = (variantSegment.selectedSegment == 1)
        guard wantOriginal != showOriginal else { return }
        showOriginal = wantOriginal
        loadViewerFile(for: doc)
    }

    @objc private func switchToLatestVersionClicked() {
        guard let latest = latestVersionId else { return }
        selectVersion(latest)
    }

    @objc private func unlockPDFClicked() {
        guard let pdfDoc = lockedPDFDocument else { return }
        let pw = passwordField.stringValue
        if pdfDoc.unlock(withPassword: pw) {
            displayUnlockedPDF(pdfDoc)
        } else {
            passwordErrorLabel.stringValue = "Falsches Passwort. Bitte erneut versuchen."
            passwordErrorLabel.isHidden = false
            passwordField.selectText(nil)
            NSSound.beep()
        }
    }

    @objc private func printClicked() {
        printCurrentDocument()
    }

    @objc private func editPDFPagesClicked() {
        guard let doc = currentDocument,
              let pdfDoc = pdfView.document,
              !pdfDoc.isLocked,
              let parentWindow = view.window else {
            state.showToast("Kein bearbeitbares PDF geöffnet.", isError: true)
            return
        }

        let editor = PDFPageEditorSheetController(
            document: doc,
            pdfDocument: pdfDoc,
            state: state,
            onSaved: { [weak self] in
                guard let self = self, let current = self.currentDocument else { return }
                DragFileManager.shared.invalidateCache(for: current.id)
                self.fetchRemoteDocumentDetails(for: current)
                self.loadViewerFile(for: current)
                self.reloadInfo()
            }
        )
        activePageEditor = editor
        if let sheetWindow = editor.window {
            parentWindow.beginSheet(sheetWindow) { [weak self] _ in
                self?.activePageEditor = nil
            }
        }
    }

    @objc private func similarDocsClicked() {
        guard let doc = currentDocument else { return }
        state.showSimilarDocuments(to: doc.id)
    }

    @objc private func exportClicked() {
        onExportDocument()
    }

    @objc private func revealInFinderClicked() {
        guard let shown = loadedLocalFileURL, let document = currentDocument else { return }
        if DragFileManager.shared.use(shown) {
            NSWorkspace.shared.activateFileViewerSelecting([shown])
            return
        }
        // The file is gone, for example because the cache was emptied: load it again.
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
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    // MARK: - Inspector Actions

    @objc private func inspectorTabClicked(_ sender: NSButton) {
        if let tab = InspectorTab(rawValue: sender.tag) {
            selectInspectorTab(tab)
        }
    }

    @objc private func correspondentChanged() {
        guard !isPopulatingForm else { return }
        let tag = correspondentPopup.selectedItem?.tag ?? -1
        draft?.correspondent = (tag >= 0) ? tag : nil
        showSuggestions()
        updateFooterButtons()
    }

    @objc private func documentTypeChanged() {
        guard !isPopulatingForm else { return }
        let tag = documentTypePopup.selectedItem?.tag ?? -1
        draft?.documentType = (tag >= 0) ? tag : nil
        showSuggestions()
        updateFooterButtons()
    }

    @objc private func storagePathChanged() {
        guard !isPopulatingForm else { return }
        let tag = storagePathPopup.selectedItem?.tag ?? -1
        draft?.storagePath = (tag >= 0) ? tag : nil
        showSuggestions()
        updateFooterButtons()
    }

    @objc private func fetchNextASNClicked() {
        nextAsnButton.isEnabled = false
        state.fetchNextASN { [weak self] result in
            guard let self = self else { return }
            self.nextAsnButton.isEnabled = true
            switch result {
            case .success(let nextASN):
                let str = String(nextASN)
                self.asnField.stringValue = str
                self.draft?.archiveSerialNumberText = str
                self.updateFooterButtons()
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    @objc private func addTagPopupSelected() {
        let tagID = addTagPopup.selectedItem?.tag ?? -1
        guard tagID >= 0 else { return }
        addTag(tagID)
        showDraft()
    }

    @objc private func addCustomFieldPopupSelected() {
        let fieldID = addCustomFieldPopup.selectedItem?.tag ?? -1
        guard fieldID >= 0, var d = draft else { return }
        guard !d.customFields.contains(where: { $0.field == fieldID }) else { return }

        let def = state.customField(for: fieldID)
        let defaultVal: AnyCodableValue
        switch def?.dataType {
        case .boolean: defaultVal = .bool(false)
        case .documentlink: defaultVal = .array([])
        default: defaultVal = .null
        }
        d.customFields.append(CustomFieldInstance(field: fieldID, value: defaultVal))
        draft = d
        showDraft()
    }

    @objc private func customFieldCheckboxChanged(_ sender: CustomFieldCheckButton) {
        setCustomFieldValue(fieldID: sender.customFieldID, value: .bool(sender.state == .on))
    }

    @objc private func customFieldSelectChanged(_ sender: CustomFieldPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx <= 0 || idx - 1 >= sender.selectOptionIDs.count {
            setCustomFieldValue(fieldID: sender.customFieldID, value: .null)
        } else {
            setCustomFieldValue(fieldID: sender.customFieldID, value: .string(sender.selectOptionIDs[idx - 1]))
        }
    }

    @objc private func addNoteClicked() {
        guard let doc = currentDocument else { return }
        let text = noteInputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        addNoteButton.isEnabled = false
        state.addDocumentNote(documentId: doc.id, note: text) { [weak self] result in
            guard let self = self, self.currentDocument?.id == doc.id else { return }
            self.addNoteButton.isEnabled = true
            switch result {
            case .success(let updatedNotes):
                self.noteInputView.string = ""
                self.showNotes(updatedNotes)
                self.state.showToast("Notiz hinzugefügt.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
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
        let fileVersion: ShareLinkFileVersion = (shareVersionPopup.indexOfSelectedItem == 1) ? .original : .archive
        let expirationDate: Date?
        switch shareExpirationPopup.indexOfSelectedItem {
        case 0: expirationDate = Calendar.current.date(byAdding: .day, value: 1, to: Date())
        case 1: expirationDate = Calendar.current.date(byAdding: .day, value: 7, to: Date())
        case 2: expirationDate = Calendar.current.date(byAdding: .day, value: 30, to: Date())
        default: expirationDate = nil
        }

        createShareLinkBtn.isEnabled = false
        state.createShareLink(documentId: doc.id, fileVersion: fileVersion, expiration: expirationDate) { [weak self] result in
            guard let self = self, self.currentDocument?.id == doc.id else { return }
            self.createShareLinkBtn.isEnabled = true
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

    @objc private func discardChangesClicked() {
        guard let orig = originalDraft else { return }
        draft = orig
        showDraft()
        state.showToast("Änderungen verworfen.")
    }

    @objc private func saveChangesClicked() {
        saveCurrentDocument(openNextAfter: false)
    }

    @objc private func saveAndNextClicked() {
        saveCurrentDocument(openNextAfter: true)
    }

    @objc private func moveToTrashClicked() {
        guard let doc = currentDocument else { return }

        let alert = NSAlert()
        alert.messageText = "In den Papierkorb verschieben?"
        alert.informativeText = "„\(doc.displayTitle)“ wird in den Papierkorb verschoben und kann dort wiederhergestellt werden."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "In Papierkorb")
        alert.addButton(withTitle: "Abbrechen")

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

        if let win = view.window {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn {
                    executeTrash()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            executeTrash()
        }
    }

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

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard !isPopulatingForm, let field = obj.object as? NSTextField else { return }

        if field === ocrSearchField {
            performOCRSearch()
            return
        }
        if field === passwordField {
            passwordErrorLabel.isHidden = true
            return
        }
        if field === titleField {
            draft?.title = field.stringValue
            updateFooterButtons()
            return
        }
        if field === createdDateField {
            draft?.createdDate = field.stringValue
            updateFooterButtons()
            return
        }
        if field === asnField {
            draft?.archiveSerialNumberText = field.stringValue
            updateFooterButtons()
            return
        }
        if let cfField = field as? CustomFieldTextField {
            let raw = cfField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsedValue: AnyCodableValue
            if raw.isEmpty {
                parsedValue = (cfField.customFieldType == .documentlink) ? .array([]) : .null
            } else {
                switch cfField.customFieldType {
                case .integer:
                    if let n = Int(raw) { parsedValue = .int(n) } else { parsedValue = .string(raw) }
                case .float:
                    let normalized = raw.replacingOccurrences(of: ",", with: ".")
                    if let d = Double(normalized) { parsedValue = .double(d) } else { parsedValue = .string(raw) }
                case .documentlink:
                    let ids = raw
                        .split(separator: ",")
                        .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    parsedValue = .array(ids.map { .int($0) })
                default:
                    parsedValue = .string(cfField.stringValue)
                }
            }
            setCustomFieldValue(fieldID: cfField.customFieldID, value: parsedValue)
        }
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard !isPopulatingForm, let textView = notification.object as? NSTextView else { return }
        if textView === ocrTextView {
            draft?.content = textView.string
            updateFooterButtons()
        }
    }
}

// MARK: - Helper Views

private final class FlippedInspectorView: NSView {
    override var isFlipped: Bool { true }
}

private final class DetailAppearanceRootView: NSView {
    var onAppearanceChange: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAppearanceChange?() }
    }
}

private final class InspectorDividerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColor()
    }

    private func applyColor() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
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

private final class DetailChipButton: NSView {
    private let dotColor: NSColor?
    private let onClick: () -> Void
    private let dotView = NSView()
    private let textLabel = NSTextField(labelWithString: "")
    private let removeLabel = NSTextField(labelWithString: "×")
    private let showsRemove: Bool

    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, dotColor: NSColor?, showsRemove: Bool, onClick: @escaping () -> Void) {
        self.dotColor = dotColor
        self.showsRemove = showsRemove
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.borderWidth = 1

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        if let dotColor = dotColor {
            dotView.wantsLayer = true
            dotView.layer?.cornerRadius = 4
            dotView.layer?.backgroundColor = dotColor.cgColor
            dotView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dotView.widthAnchor.constraint(equalToConstant: 8),
                dotView.heightAnchor.constraint(equalToConstant: 8)
            ])
            stack.addArrangedSubview(dotView)
        }

        textLabel.stringValue = title
        textLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        textLabel.textColor = RedesignTheme.textPrimary
        textLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(textLabel)

        if showsRemove {
            removeLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            removeLabel.textColor = RedesignTheme.textTertiary
            stack.addArrangedSubview(removeLabel)
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 23),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let textW = (textLabel.stringValue as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium)
        ]).width
        let dotW: CGFloat = (dotColor != nil) ? 13 : 0
        let remW: CGFloat = showsRemove ? 13 : 0
        return NSSize(width: ceil(textW + dotW + remW + 20), height: 23)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let bg = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill
        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        if let dotColor = dotColor {
            dotView.layer?.backgroundColor = RedesignTheme.resolveCGColor(dotColor, for: appearance)
        }
    }
}

private final class DetailActionIconButton: NSButton {
    private let onClick: () -> Void

    init(icon: VectorIcons.Name, size: CGFloat, tint: NSColor, tooltip: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        isBordered = false
        image = VectorIcons.icon(icon, size: size, template: true)
        contentTintColor = tint
        toolTip = tooltip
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

private final class CustomFieldTextField: NSTextField {
    var customFieldID: Int = 0
    var customFieldType: CustomFieldDataType = .string
}

private final class CustomFieldCheckButton: NSButton {
    let customFieldID: Int

    init(title: String, fieldID: Int, target: AnyObject?, action: Selector?) {
        self.customFieldID = fieldID
        super.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
        self.target = target
        self.action = action
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class CustomFieldPopUpButton: NSPopUpButton {
    let customFieldID: Int
    var selectOptionIDs: [String] = []

    init(fieldID: Int) {
        self.customFieldID = fieldID
        super.init(frame: .zero, pullsDown: false)
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Prominent draggable file chip in the Inspector so users can drag the real local PDF file
/// straight into Finder, Mail, or any browser upload drop zone.
final class DraggableFileChipView: NSView, NSDraggingSource {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")

    private var document: PaperlessDocument?
    private weak var state: AppState?
    private var mouseDownPoint: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1

        iconView.image = VectorIcons.icon(.dragFile, size: 18, template: true)
        iconView.contentTintColor = RedesignTheme.accentText
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        nameLabel.textColor = RedesignTheme.textPrimary
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        hintLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        hintLabel.textColor = RedesignTheme.textSecondary
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hintLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 50),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),

            hintLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            hintLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(document: PaperlessDocument, state: AppState, filename: String, isLocallyReady: Bool) {
        self.document = document
        self.state = state
        nameLabel.stringValue = filename
        hintLabel.stringValue = isLocallyReady
            ? "Bereit zum Ziehen (Finder, Mail, Browser)"
            : "Datei wird für Drag & Drop vorbereitet …"
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.30), for: appearance)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint,
              let document = document,
              let state = state else { return }
        let current = convert(event.locationInWindow, from: nil)
        let dist = hypot(current.x - start.x, current.y - start.y)
        guard dist >= 4 else { return }
        mouseDownPoint = nil

        let writer = DragFileManager.shared.makePasteboardWriter(for: document, state: state)
        let item = NSDraggingItem(pasteboardWriter: writer)
        let dragImage = VectorIcons.icon(.document, size: 32, template: false)
        item.setDraggingFrame(NSRect(x: current.x - 16, y: current.y - 16, width: 32, height: 32), contents: dragImage)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }
}
