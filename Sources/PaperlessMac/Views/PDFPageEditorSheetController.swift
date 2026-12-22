import AppKit
import PDFKit
import PaperlessCore

/// Modal sheet for rotating, reordering, and deleting PDF pages via PDFKit,
/// saving the edited result either as a new version or as a new document.
final class PDFPageEditorSheetController: NSWindowController,
    NSCollectionViewDataSource,
    NSCollectionViewDelegate {

    private static let pageItemID = NSUserInterfaceItemIdentifier("PDFEditorPageCell")

    private let sourceDocument: PaperlessDocument
    private let state: AppState
    private let onSaved: () -> Void
    private let workingPDF: PDFDocument

    private var thumbnailCache: [String: NSImage] = [:]
    private var isSaving: Bool = false

    private let headerTitleLabel = NSTextField(labelWithString: "PDF-Seiten bearbeiten")
    private let headerSubtitleLabel = NSTextField(labelWithString: "")

    private let toolbarContainer = NSView()
    private let rotateLeftButton = PillIconButton(icon: .restore, title: "90° links")
    private let rotateRightButton = PillIconButton(icon: .rotateRight, title: "90° rechts")
    private let moveLeftButton = PillIconButton(icon: .chevronLeft, title: "Nach links")
    private let moveRightButton = PillIconButton(icon: .chevronRight, title: "Nach rechts")
    private let deletePageButton = PillIconButton(icon: .trash, title: "Seite löschen")

    private let scrollView = NSScrollView()
    private let collectionView = NSCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()

    private let footerDivider = NSView()
    private let versionLabelPrompt = NSTextField(labelWithString: "Bezeichnung:")
    private let versionLabelField = NSTextField()
    private let savingSpinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let cancelButton = PillTextButton(title: "Abbrechen", primary: false)
    private let saveAsNewDocButton = PillTextButton(title: "Als neues Dokument", primary: false)
    private let saveAsVersionButton = PillTextButton(title: "Als neue Version speichern", primary: true)

    init(
        document: PaperlessDocument,
        pdfDocument: PDFDocument,
        state: AppState,
        onSaved: @escaping () -> Void
    ) {
        self.sourceDocument = document
        self.state = state
        self.onSaved = onSaved

        // Create an isolated working copy so cancelling never mutates the viewer's PDFDocument.
        if let rawData = pdfDocument.dataRepresentation(), let copy = PDFDocument(data: rawData) {
            self.workingPDF = copy
        } else {
            let fallback = PDFDocument()
            for idx in 0..<pdfDocument.pageCount {
                if let page = pdfDocument.page(at: idx), let copied = page.copy() as? PDFPage {
                    fallback.insert(copied, at: fallback.pageCount)
                }
            }
            self.workingPDF = fallback
        }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 580),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "PDF-Seiten bearbeiten — \(document.displayTitle)"
        panel.minSize = NSSize(width: 640, height: 460)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false

        super.init(window: panel)
        setupUI()
        updateToolbarAndHeader()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Setup

    private func setupUI() {
        guard let window = window else { return }
        let root = SheetAppearanceRootView()
        root.onAppearanceChange = { [weak self] in
            self?.applyColors()
        }
        window.contentView = root

        // Header
        headerTitleLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        headerTitleLabel.textColor = RedesignTheme.textPrimary
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerTitleLabel)

        headerSubtitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        headerSubtitleLabel.textColor = RedesignTheme.textSecondary
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail
        headerSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerSubtitleLabel)

        // Toolbar
        toolbarContainer.wantsLayer = true
        toolbarContainer.layer?.cornerRadius = RedesignTheme.radiusSM
        toolbarContainer.layer?.borderWidth = 1
        toolbarContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(toolbarContainer)

        rotateLeftButton.toolTip = "Ausgewählte Seite(n) 90° gegen den Uhrzeigersinn drehen"
        rotateLeftButton.target = self
        rotateLeftButton.action = #selector(rotateLeftClicked)

        rotateRightButton.toolTip = "Ausgewählte Seite(n) 90° im Uhrzeigersinn drehen"
        rotateRightButton.target = self
        rotateRightButton.action = #selector(rotateRightClicked)

        moveLeftButton.toolTip = "Ausgewählte Seite(n) nach links verschieben"
        moveLeftButton.target = self
        moveLeftButton.action = #selector(moveLeftClicked)

        moveRightButton.toolTip = "Ausgewählte Seite(n) nach rechts verschieben"
        moveRightButton.target = self
        moveRightButton.action = #selector(moveRightClicked)

        deletePageButton.toolTip = "Ausgewählte Seite(n) löschen (mindestens eine Seite bleibt erhalten)"
        deletePageButton.contentTintColor = RedesignTheme.danger
        deletePageButton.target = self
        deletePageButton.action = #selector(deleteSelectedPagesClicked)

        let toolbarSpacer = NSView()
        toolbarSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let toolbarStack = NSStackView(views: [
            rotateLeftButton,
            rotateRightButton,
            moveLeftButton,
            moveRightButton,
            toolbarSpacer,
            deletePageButton
        ])
        toolbarStack.orientation = .horizontal
        toolbarStack.alignment = .centerY
        toolbarStack.spacing = 8
        toolbarStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarContainer.addSubview(toolbarStack)

        // Collection view of page thumbnails
        flowLayout.itemSize = NSSize(width: 140, height: 196)
        flowLayout.minimumInteritemSpacing = 14
        flowLayout.minimumLineSpacing = 16
        flowLayout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

        collectionView.collectionViewLayout = flowLayout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(PDFPageThumbnailItem.self, forItemWithIdentifier: Self.pageItemID)

        scrollView.documentView = collectionView
        scrollView.drawsBackground = true
        scrollView.backgroundColor = RedesignTheme.bgViewerCanvas
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = RedesignTheme.radiusMD
        scrollView.layer?.borderWidth = 1
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        // Footer
        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerDivider)

        versionLabelPrompt.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        versionLabelPrompt.textColor = RedesignTheme.textSecondary
        versionLabelPrompt.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(versionLabelPrompt)

        versionLabelField.placeholderString = "Seiten bearbeitet"
        versionLabelField.font = NSFont.systemFont(ofSize: 12.5)
        versionLabelField.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(versionLabelField)

        savingSpinner.style = .spinning
        savingSpinner.controlSize = .small
        savingSpinner.isHidden = true
        savingSpinner.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(savingSpinner)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = RedesignTheme.textSecondary
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusLabel)

        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cancelButton)

        saveAsNewDocButton.target = self
        saveAsNewDocButton.action = #selector(saveAsNewDocumentClicked)
        saveAsNewDocButton.toolTip = "Bearbeitetes PDF als eigenständiges neues Dokument hochladen"
        saveAsNewDocButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(saveAsNewDocButton)

        saveAsVersionButton.target = self
        saveAsVersionButton.action = #selector(saveAsNewVersionClicked)
        saveAsVersionButton.toolTip = "Bearbeitetes PDF als neue Version dieses Dokuments speichern"
        saveAsVersionButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(saveAsVersionButton)

        NSLayoutConstraint.activate([
            headerTitleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            headerTitleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            headerTitleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            headerSubtitleLabel.topAnchor.constraint(equalTo: headerTitleLabel.bottomAnchor, constant: 3),
            headerSubtitleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            headerSubtitleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            toolbarContainer.topAnchor.constraint(equalTo: headerSubtitleLabel.bottomAnchor, constant: 12),
            toolbarContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            toolbarContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            toolbarContainer.heightAnchor.constraint(equalToConstant: 46),

            toolbarStack.leadingAnchor.constraint(equalTo: toolbarContainer.leadingAnchor, constant: 10),
            toolbarStack.trailingAnchor.constraint(equalTo: toolbarContainer.trailingAnchor, constant: -10),
            toolbarStack.centerYAnchor.constraint(equalTo: toolbarContainer.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: toolbarContainer.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -14),

            footerDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -88),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            versionLabelPrompt.topAnchor.constraint(equalTo: footerDivider.bottomAnchor, constant: 12),
            versionLabelPrompt.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            versionLabelField.centerYAnchor.constraint(equalTo: versionLabelPrompt.centerYAnchor),
            versionLabelField.leadingAnchor.constraint(equalTo: versionLabelPrompt.trailingAnchor, constant: 8),
            versionLabelField.widthAnchor.constraint(equalToConstant: 240),

            savingSpinner.centerYAnchor.constraint(equalTo: versionLabelPrompt.centerYAnchor),
            savingSpinner.leadingAnchor.constraint(equalTo: versionLabelField.trailingAnchor, constant: 12),

            statusLabel.centerYAnchor.constraint(equalTo: versionLabelPrompt.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: savingSpinner.trailingAnchor, constant: 6),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),

            cancelButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            cancelButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            cancelButton.heightAnchor.constraint(equalToConstant: 32),

            saveAsVersionButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            saveAsVersionButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            saveAsVersionButton.heightAnchor.constraint(equalToConstant: 32),

            saveAsNewDocButton.trailingAnchor.constraint(equalTo: saveAsVersionButton.leadingAnchor, constant: -10),
            saveAsNewDocButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            saveAsNewDocButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        applyColors()
        collectionView.reloadData()

        if workingPDF.pageCount > 0 {
            let first = Set([IndexPath(item: 0, section: 0)])
            collectionView.selectItems(at: first, scrollPosition: [])
        }
    }

    private func applyColors() {
        guard let root = window?.contentView else { return }
        let appearance = root.effectiveAppearance
        root.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgCanvas, for: appearance)
        toolbarContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        toolbarContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        scrollView.backgroundColor = RedesignTheme.bgViewerCanvas
        scrollView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }

    // MARK: - Selection & State Helpers

    private var selectedPageIndices: [Int] {
        collectionView.selectionIndexPaths
            .map { $0.item }
            .filter { $0 >= 0 && $0 < workingPDF.pageCount }
            .sorted()
    }

    private func updateToolbarAndHeader() {
        let count = workingPDF.pageCount
        let selected = selectedPageIndices
        let hasSelection = !selected.isEmpty

        let pageWord = count == 1 ? "1 Seite" : "\(count) Seiten"
        let selWord = selected.isEmpty ? "Keine ausgewählt" : "\(selected.count) ausgewählt"
        headerSubtitleLabel.stringValue = "\(sourceDocument.displayTitle) · \(pageWord) · \(selWord)"

        rotateLeftButton.isEnabled = !isSaving && hasSelection
        rotateRightButton.isEnabled = !isSaving && hasSelection
        moveLeftButton.isEnabled = !isSaving && hasSelection && (selected.first ?? 0) > 0
        moveRightButton.isEnabled = !isSaving && hasSelection && (selected.last ?? count) < (count - 1)
        deletePageButton.isEnabled = !isSaving && hasSelection && (count - selected.count >= 1)

        cancelButton.isEnabled = !isSaving
        saveAsNewDocButton.isEnabled = !isSaving && count > 0
        saveAsVersionButton.isEnabled = !isSaving && count > 0
        versionLabelField.isEnabled = !isSaving

        for btn in [rotateLeftButton, rotateRightButton, moveLeftButton, moveRightButton, deletePageButton, cancelButton, saveAsNewDocButton, saveAsVersionButton] as [NSButton] {
            btn.alphaValue = btn.isEnabled ? 1.0 : 0.45
        }
    }

    private func thumbnailImage(for page: PDFPage) -> NSImage {
        let key = "\(ObjectIdentifier(page))_\(page.rotation)"
        if let cached = thumbnailCache[key] {
            return cached
        }
        let img = page.thumbnail(of: NSSize(width: 240, height: 320), for: .mediaBox)
        thumbnailCache[key] = img
        return img
    }

    private func reloadPreservingSelection(_ newIndices: [Int]) {
        collectionView.reloadData()
        let valid = newIndices.filter { $0 >= 0 && $0 < workingPDF.pageCount }
        let indexPaths = Set(valid.map { IndexPath(item: $0, section: 0) })
        if !indexPaths.isEmpty {
            collectionView.selectItems(at: indexPaths, scrollPosition: [])
        }
        updateToolbarAndHeader()
    }

    // MARK: - Page Editing Actions

    @objc private func rotateLeftClicked() {
        rotateSelectedPages(by: -90)
    }

    @objc private func rotateRightClicked() {
        rotateSelectedPages(by: 90)
    }

    private func rotateSelectedPages(by delta: Int) {
        let indices = selectedPageIndices
        guard !indices.isEmpty else { return }
        for idx in indices {
            if let page = workingPDF.page(at: idx) {
                page.rotation = ((page.rotation + delta) % 360 + 360) % 360
            }
        }
        reloadPreservingSelection(indices)
    }

    @objc private func moveLeftClicked() {
        let indices = selectedPageIndices
        guard let first = indices.first, first > 0 else { return }

        var newSelection: [Int] = []
        for idx in indices {
            guard let page = workingPDF.page(at: idx) else { continue }
            workingPDF.removePage(at: idx)
            workingPDF.insert(page, at: idx - 1)
            newSelection.append(idx - 1)
        }
        reloadPreservingSelection(newSelection)
    }

    @objc private func moveRightClicked() {
        let indices = selectedPageIndices
        guard let last = indices.last, last < workingPDF.pageCount - 1 else { return }

        var newSelection: [Int] = []
        for idx in indices.reversed() {
            guard let page = workingPDF.page(at: idx) else { continue }
            workingPDF.removePage(at: idx)
            workingPDF.insert(page, at: idx + 1)
            newSelection.append(idx + 1)
        }
        reloadPreservingSelection(newSelection.sorted())
    }

    @objc private func deleteSelectedPagesClicked() {
        let indices = selectedPageIndices
        guard !indices.isEmpty else { return }
        guard workingPDF.pageCount - indices.count >= 1 else {
            NSSound.beep()
            statusLabel.stringValue = "Mindestens eine Seite muss erhalten bleiben."
            statusLabel.textColor = RedesignTheme.danger
            return
        }

        for idx in indices.reversed() {
            workingPDF.removePage(at: idx)
        }
        let nextIndex = min(indices.first ?? 0, max(0, workingPDF.pageCount - 1))
        statusLabel.stringValue = ""
        reloadPreservingSelection([nextIndex])
    }

    // MARK: - Save & Cancel

    @objc private func cancelClicked() {
        dismissSheet()
    }

    @objc private func saveAsNewVersionClicked() {
        guard !isSaving else { return }
        guard let data = workingPDF.dataRepresentation(), !data.isEmpty else {
            statusLabel.stringValue = "PDF-Daten konnten nicht erzeugt werden."
            statusLabel.textColor = RedesignTheme.danger
            return
        }

        setSaving(true, message: "Neue Version wird gespeichert …")
        let trimmedLabel = versionLabelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let labelToSend: String? = trimmedLabel.isEmpty ? "Seiten bearbeitet" : trimmedLabel
        let fileName = FilenameBuilder.suggestedFilename(for: sourceDocument)

        state.uploadDocumentVersion(
            documentId: sourceDocument.id,
            data: data,
            fileName: fileName,
            mimeType: "application/pdf",
            versionLabel: labelToSend
        ) { [weak self] result in
            guard let self = self else { return }
            self.setSaving(false, message: "")
            switch result {
            case .success:
                self.state.showToast("Bearbeitetes PDF als neue Version gespeichert.")
                self.onSaved()
                self.dismissSheet()
            case .failure(let error):
                self.statusLabel.stringValue = error.userMessage
                self.statusLabel.textColor = RedesignTheme.danger
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    @objc private func saveAsNewDocumentClicked() {
        guard !isSaving else { return }
        guard let data = workingPDF.dataRepresentation(), !data.isEmpty else {
            statusLabel.stringValue = "PDF-Daten konnten nicht erzeugt werden."
            statusLabel.textColor = RedesignTheme.danger
            return
        }

        setSaving(true, message: "Neues Dokument wird hochgeladen …")
        let trimmedLabel = versionLabelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = trimmedLabel.isEmpty ? "bearbeitet" : trimmedLabel
        let newTitle = "\(sourceDocument.displayTitle) (\(suffix))"
        let baseName = FilenameBuilder.sanitize(newTitle)
        let fileName = baseName.lowercased().hasSuffix(".pdf") ? baseName : "\(baseName).pdf"

        let fields = PostDocumentFields(
            title: newTitle,
            created: sourceDocument.effectiveCreatedDateString.map { String($0.prefix(10)) },
            correspondent: sourceDocument.correspondent,
            documentType: sourceDocument.documentType,
            storagePath: sourceDocument.storagePath,
            tags: sourceDocument.tags
        )

        state.uploadFileData(
            data: data,
            fileName: fileName,
            mimeType: "application/pdf",
            fields: fields
        ) { [weak self] result in
            guard let self = self else { return }
            self.setSaving(false, message: "")
            switch result {
            case .success:
                self.state.showToast("Bearbeitetes PDF als neues Dokument hochgeladen.")
                self.onSaved()
                self.dismissSheet()
            case .failure(let error):
                self.statusLabel.stringValue = error.userMessage
                self.statusLabel.textColor = RedesignTheme.danger
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    private func setSaving(_ saving: Bool, message: String) {
        isSaving = saving
        if saving {
            savingSpinner.isHidden = false
            savingSpinner.startAnimation(nil)
            statusLabel.textColor = RedesignTheme.textSecondary
        } else {
            savingSpinner.stopAnimation(nil)
            savingSpinner.isHidden = true
        }
        statusLabel.stringValue = message
        updateToolbarAndHeader()
    }

    private func dismissSheet() {
        guard let win = window else { return }
        if let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            win.close()
        }
    }

    // MARK: - NSCollectionViewDataSource

    func numberOfSections(in collectionView: NSCollectionView) -> Int {
        return 1
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return workingPDF.pageCount
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.pageItemID, for: indexPath)
        if let cell = item as? PDFPageThumbnailItem, let page = workingPDF.page(at: indexPath.item) {
            let thumb = thumbnailImage(for: page)
            cell.configure(
                pageNumber: indexPath.item + 1,
                rotation: page.rotation,
                thumbnail: thumb
            )
        }
        return item
    }

    // MARK: - NSCollectionViewDelegate

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        updateToolbarAndHeader()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        updateToolbarAndHeader()
    }
}

// MARK: - Page Thumbnail Cell (No NSVisualEffectView)

private final class PDFPageThumbnailItem: NSCollectionViewItem {
    private let cardView = PageCardView()
    private let thumbContainer = NSView()
    private let thumbImageView = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let rotationBadge = NSTextField(labelWithString: "")

    override func loadView() {
        let root = SheetAppearanceRootView()
        root.frame = NSRect(x: 0, y: 0, width: 140, height: 196)
        root.onAppearanceChange = { [weak self] in
            self?.applyThumbColors()
        }
        self.view = root

        cardView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cardView)

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = RedesignTheme.radiusXS
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(thumbContainer)

        thumbImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(thumbImageView)

        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        pageLabel.textColor = RedesignTheme.textPrimary
        pageLabel.alignment = .center
        pageLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(pageLabel)

        rotationBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        rotationBadge.textColor = RedesignTheme.accent
        rotationBadge.alignment = .right
        rotationBadge.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rotationBadge)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: root.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            thumbContainer.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            thumbContainer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 8),
            thumbContainer.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            thumbContainer.bottomAnchor.constraint(equalTo: pageLabel.topAnchor, constant: -8),

            thumbImageView.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 4),
            thumbImageView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor, constant: 4),
            thumbImageView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -4),
            thumbImageView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -4),

            pageLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 8),
            pageLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            pageLabel.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),

            rotationBadge.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -10),
            rotationBadge.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8)
        ])
    }

    override var isSelected: Bool {
        didSet {
            cardView.isSelectedCard = isSelected
        }
    }

    func configure(pageNumber: Int, rotation: Int, thumbnail: NSImage) {
        thumbImageView.image = thumbnail
        pageLabel.stringValue = "Seite \(pageNumber)"
        let normalizedRot = ((rotation % 360) + 360) % 360
        rotationBadge.stringValue = normalizedRot == 0 ? "" : "\(normalizedRot)°"
        cardView.isSelectedCard = isSelected
        applyThumbColors()
    }

    private func applyThumbColors() {
        thumbContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            RedesignTheme.bgSurfaceSubtle,
            for: view.effectiveAppearance
        )
    }
}

private final class PageCardView: NSView {
    var isSelectedCard: Bool = false {
        didSet { applyColors() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isSelectedCard {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            layer?.borderWidth = 2
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
            layer?.borderWidth = 1
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        }
    }
}

private final class SheetAppearanceRootView: NSView {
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
}
