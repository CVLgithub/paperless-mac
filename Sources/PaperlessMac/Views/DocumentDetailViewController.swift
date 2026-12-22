import AppKit
import PDFKit
import PaperlessCore

/// Native PDFKit document viewer with floating frosted-glass zoom/page pill,
/// page thumbnail strip, and collapsible read-only metadata inspector + local file drag chip.
final class DocumentDetailViewController: NSViewController {
    private let state: AppState
    private let onExportDocument: () -> Void

    private var currentDocument: PaperlessDocument?
    private var activeLoadTask: URLSessionDataTask?
    private var loadedLocalFileURL: URL?

    // Stage (Viewer)
    private let viewerStage = NSView()
    private let thumbnailStrip = PDFThumbnailView()
    private var thumbnailStripWidthConstraint: NSLayoutConstraint?
    private let pdfView = PDFView()
    private let fallbackTextView = NSScrollView()
    private let fallbackTextContent = NSTextView()
    private let loadingLabel = NSTextField(labelWithString: "Dokument wird geladen …")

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
    private let pageStatusLabel = NSTextField(labelWithString: "Seite 1 / 1")
    private let nextPageBtn = NSButton()
    private let zoomOutBtn = NSButton()
    private let zoomLabel = NSTextField(labelWithString: "100 %")
    private let zoomInBtn = NSButton()
    private let zoomFitBtn = NSButton()

    // Right Read-Only Inspector (single NSVisualEffectView)
    private let inspectorPanel = GlassSurfaceView(
        material: .sidebar,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgSidebarGlassTint,
        solidFallback: RedesignTheme.bgInspectorSolid,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusLG,
        showsBorder: true
    )
    private var inspectorWidthConstraint: NSLayoutConstraint?
    private var stageTrailingToInspectorConstraint: NSLayoutConstraint?
    private var stageTrailingToEdgeConstraint: NSLayoutConstraint?

    private let inspectorScroll = NSScrollView()
    private let inspectorStack = NSStackView()
    private let dragChip = DraggableFileChipView()

    init(state: AppState, onExportDocument: @escaping () -> Void) {
        self.state = state
        self.onExportDocument = onExportDocument
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        self.view = root

        setupViewerStage(in: root)
        setupInspector(in: root)

        let stageToInspector = viewerStage.trailingAnchor.constraint(equalTo: inspectorPanel.leadingAnchor, constant: -14)
        let stageToEdge = viewerStage.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16)
        stageTrailingToInspectorConstraint = stageToInspector
        stageTrailingToEdgeConstraint = stageToEdge

        let inspWidth = inspectorPanel.widthAnchor.constraint(equalToConstant: RedesignTheme.inspectorWidth)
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
        applyColors()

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
        activeLoadTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    func updateGlass(_ enabled: Bool) {
        viewerPill.isGlassEnabled = enabled
        inspectorPanel.isGlassEnabled = enabled
    }

    func refresh() {
        updateGlass(state.isGlassEnabled)
        updateInspectorVisibility()

        guard let doc = state.openDocument else {
            activeLoadTask?.cancel()
            currentDocument = nil
            pdfView.document = nil
            return
        }

        if currentDocument?.id != doc.id {
            loadDocument(doc)
        }
    }

    private func setupViewerStage(in root: NSView) {
        viewerStage.wantsLayer = true
        viewerStage.layer?.cornerRadius = RedesignTheme.radiusXL
        viewerStage.layer?.masksToBounds = true
        viewerStage.layer?.borderWidth = 1
        viewerStage.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(viewerStage)

        thumbnailStrip.pdfView = pdfView
        thumbnailStrip.thumbnailSize = NSSize(width: 52, height: 70)
        thumbnailStrip.backgroundColor = .clear
        thumbnailStrip.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(thumbnailStrip)

        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = true
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(pdfView)

        fallbackTextContent.isEditable = false
        fallbackTextContent.font = NSFont.userFixedPitchFont(ofSize: 12.5)
        fallbackTextContent.textContainerInset = NSSize(width: 20, height: 20)
        fallbackTextView.documentView = fallbackTextContent
        fallbackTextView.hasVerticalScroller = true
        fallbackTextView.borderType = .noBorder
        fallbackTextView.isHidden = true
        fallbackTextView.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(fallbackTextView)

        loadingLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        loadingLabel.textColor = RedesignTheme.textSecondary
        loadingLabel.alignment = .center
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(loadingLabel)

        // Floating bottom glass pill
        viewerPill.isGlassEnabled = state.isGlassEnabled
        viewerPill.translatesAutoresizingMaskIntoConstraints = false
        viewerStage.addSubview(viewerPill)

        configureSmallPillButton(prevPageBtn, icon: .chevronLeft, tooltip: "Vorherige Seite", action: #selector(prevPage))
        configureSmallPillButton(nextPageBtn, icon: .chevronRight, tooltip: "Nächste Seite", action: #selector(nextPage))
        configureSmallPillButton(zoomOutBtn, icon: .minus, tooltip: "Verkleinern", action: #selector(zoomOut))
        configureSmallPillButton(zoomInBtn, icon: .plus, tooltip: "Vergrößern", action: #selector(zoomIn))
        configureSmallPillButton(zoomFitBtn, icon: .fitPage, tooltip: "An Fenster anpassen", action: #selector(zoomFit))

        pageStatusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        pageStatusLabel.textColor = RedesignTheme.textPrimary

        zoomLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = RedesignTheme.textSecondary

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 16)
        ])

        let pillStack = NSStackView(views: [
            prevPageBtn, pageStatusLabel, nextPageBtn,
            divider,
            zoomOutBtn, zoomLabel, zoomInBtn, zoomFitBtn
        ])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 6
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        viewerPill.addSubview(pillStack)

        let stripW = thumbnailStrip.widthAnchor.constraint(equalToConstant: 80)
        thumbnailStripWidthConstraint = stripW

        NSLayoutConstraint.activate([
            thumbnailStrip.topAnchor.constraint(equalTo: viewerStage.topAnchor, constant: 8),
            thumbnailStrip.leadingAnchor.constraint(equalTo: viewerStage.leadingAnchor, constant: 4),
            thumbnailStrip.bottomAnchor.constraint(equalTo: viewerStage.bottomAnchor, constant: -8),
            stripW,

            pdfView.topAnchor.constraint(equalTo: viewerStage.topAnchor),
            pdfView.leadingAnchor.constraint(equalTo: thumbnailStrip.trailingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: viewerStage.trailingAnchor),
            pdfView.bottomAnchor.constraint(equalTo: viewerStage.bottomAnchor),

            fallbackTextView.topAnchor.constraint(equalTo: viewerStage.topAnchor, constant: 12),
            fallbackTextView.leadingAnchor.constraint(equalTo: viewerStage.leadingAnchor, constant: 12),
            fallbackTextView.trailingAnchor.constraint(equalTo: viewerStage.trailingAnchor, constant: -12),
            fallbackTextView.bottomAnchor.constraint(equalTo: viewerStage.bottomAnchor, constant: -12),

            loadingLabel.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor),
            loadingLabel.centerYAnchor.constraint(equalTo: pdfView.centerYAnchor),

            viewerPill.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor),
            viewerPill.bottomAnchor.constraint(equalTo: viewerStage.bottomAnchor, constant: -16),
            viewerPill.heightAnchor.constraint(equalToConstant: 38),

            pillStack.leadingAnchor.constraint(equalTo: viewerPill.leadingAnchor, constant: 10),
            pillStack.trailingAnchor.constraint(equalTo: viewerPill.trailingAnchor, constant: -10),
            pillStack.centerYAnchor.constraint(equalTo: viewerPill.centerYAnchor)
        ])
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
            button.widthAnchor.constraint(equalToConstant: 26),
            button.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func setupInspector(in root: NSView) {
        inspectorPanel.isGlassEnabled = state.isGlassEnabled
        inspectorPanel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(inspectorPanel)

        inspectorStack.orientation = .vertical
        inspectorStack.alignment = .leading
        inspectorStack.spacing = 14
        inspectorStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        inspectorStack.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedInspectorView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(inspectorStack)

        inspectorScroll.documentView = docView
        inspectorScroll.drawsBackground = false
        inspectorScroll.hasVerticalScroller = true
        inspectorScroll.autohidesScrollers = true
        inspectorScroll.scrollerStyle = .overlay
        inspectorScroll.borderType = .noBorder
        inspectorScroll.translatesAutoresizingMaskIntoConstraints = false
        inspectorPanel.addSubview(inspectorScroll)

        NSLayoutConstraint.activate([
            inspectorScroll.topAnchor.constraint(equalTo: inspectorPanel.topAnchor),
            inspectorScroll.leadingAnchor.constraint(equalTo: inspectorPanel.leadingAnchor),
            inspectorScroll.trailingAnchor.constraint(equalTo: inspectorPanel.trailingAnchor),
            inspectorScroll.bottomAnchor.constraint(equalTo: inspectorPanel.bottomAnchor),

            docView.leadingAnchor.constraint(equalTo: inspectorScroll.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: inspectorScroll.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: inspectorScroll.contentView.topAnchor),

            inspectorStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            inspectorStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            inspectorStack.topAnchor.constraint(equalTo: docView.topAnchor),
            inspectorStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])
    }

    private func updateInspectorVisibility() {
        let open = state.isInspectorOpen
        inspectorPanel.isHidden = !open
        stageTrailingToInspectorConstraint?.isActive = open
        stageTrailingToEdgeConstraint?.isActive = !open
    }

    private func loadDocument(_ document: PaperlessDocument) {
        activeLoadTask?.cancel()
        currentDocument = document
        loadedLocalFileURL = nil

        pdfView.document = nil
        pdfView.isHidden = false
        fallbackTextView.isHidden = true
        viewerPill.isHidden = true
        loadingLabel.isHidden = false
        loadingLabel.stringValue = "Dokument wird geladen …"

        rebuildInspector(for: document, fileReadyURL: nil)

        // Download / generate into DragCache so both PDFView AND local browser drag-out share the exact file.
        DragFileManager.shared.ensureLocalFile(for: document, state: state) { [weak self] result in
            guard let self = self, self.currentDocument?.id == document.id else { return }
            switch result {
            case .success(let fileURL):
                self.loadedLocalFileURL = fileURL
                self.rebuildInspector(for: document, fileReadyURL: fileURL)

                if let pdfDoc = PDFDocument(url: fileURL) {
                    self.loadingLabel.isHidden = true
                    self.pdfView.isHidden = false
                    self.fallbackTextView.isHidden = true
                    self.pdfView.document = pdfDoc
                    self.pdfView.autoScales = true
                    self.viewerPill.isHidden = false
                    self.thumbnailStripWidthConstraint?.constant = (pdfDoc.pageCount > 1) ? 80 : 0
                    self.thumbnailStrip.isHidden = (pdfDoc.pageCount <= 1)
                    self.pdfPageOrScaleChanged()
                } else if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                    self.loadingLabel.isHidden = true
                    self.pdfView.isHidden = true
                    self.fallbackTextView.isHidden = false
                    self.fallbackTextContent.string = text
                    self.thumbnailStripWidthConstraint?.constant = 0
                } else {
                    self.loadingLabel.stringValue = "Vorschau für dieses Dateiformat nicht verfügbar. Datei kann exportiert oder herausgezogen werden."
                    self.thumbnailStripWidthConstraint?.constant = 0
                }

            case .failure(let error):
                self.loadingLabel.stringValue = error.userMessage
                self.thumbnailStripWidthConstraint?.constant = 0
            }
        }
    }

    private func rebuildInspector(for document: PaperlessDocument, fileReadyURL: URL?) {
        for sub in inspectorStack.arrangedSubviews {
            inspectorStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        // Read-only badge + Inspector header
        let headerLabel = NSTextField(labelWithString: "Dokument-Details")
        headerLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        headerLabel.textColor = RedesignTheme.textPrimary
        inspectorStack.addArrangedSubview(headerLabel)

        let readOnlyNote = NSTextField(labelWithString: "Nur-Lesen-Ansicht · Keine Änderungen am Server")
        readOnlyNote.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        readOnlyNote.textColor = RedesignTheme.textTertiary
        inspectorStack.addArrangedSubview(readOnlyNote)

        // Draggable File Chip (real local file for Finder, Mail, Browser Upload!)
        let filename = FilenameBuilder.suggestedFilename(for: document)
        dragChip.configure(
            document: document,
            state: state,
            filename: filename,
            isLocallyReady: fileReadyURL != nil
        )
        inspectorStack.addArrangedSubview(dragChip)
        dragChip.widthAnchor.constraint(equalTo: inspectorStack.widthAnchor, constant: -32).isActive = true

        // Quick action buttons (Im Finder zeigen / Exportieren)
        let actionsRow = NSStackView()
        actionsRow.orientation = .horizontal
        actionsRow.spacing = 8

        let exportBtn = PillTextButton(title: "Exportieren…", primary: false)
        exportBtn.target = self
        exportBtn.action = #selector(exportClicked)
        actionsRow.addArrangedSubview(exportBtn)

        let revealBtn = PillTextButton(title: "Im Finder", primary: false)
        revealBtn.isEnabled = (fileReadyURL != nil)
        revealBtn.target = self
        revealBtn.action = #selector(revealInFinderClicked)
        actionsRow.addArrangedSubview(revealBtn)
        inspectorStack.addArrangedSubview(actionsRow)

        inspectorStack.addArrangedSubview(makeInspectorDivider())

        addMetadataRow(label: "Titel", value: document.displayTitle)
        addMetadataRow(label: "Erstellt am", value: DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString))
        if let corr = state.correspondentName(for: document.correspondent) {
            addMetadataRow(label: "Korrespondent", value: corr)
        }
        if let dt = state.documentTypeName(for: document.documentType) {
            addMetadataRow(label: "Dokumenttyp", value: dt)
        }
        if let asn = document.archiveSerialNumber {
            addMetadataRow(label: "Archiv-Seriennummer", value: "#\(asn)")
        }
        if let pages = document.pageCount {
            addMetadataRow(label: "Seiten", value: "\(pages)")
        }
        addMetadataRow(label: "Dateiname", value: filename)

        // Tags
        let tags = (document.tags ?? []).compactMap { state.tag(for: $0) }
        if !tags.isEmpty {
            let tagHeading = NSTextField(labelWithString: "Tags")
            tagHeading.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            tagHeading.textColor = RedesignTheme.textTertiary
            inspectorStack.addArrangedSubview(tagHeading)

            let tagWrap = NSStackView()
            tagWrap.orientation = .vertical
            tagWrap.alignment = .leading
            tagWrap.spacing = 5
            for tag in tags {
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 6
                row.alignment = .centerY

                let dot = NSView()
                dot.wantsLayer = true
                dot.layer?.cornerRadius = 4
                dot.layer?.backgroundColor = (NSColor.fromHex(tag.color) ?? RedesignTheme.accent).cgColor
                dot.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    dot.widthAnchor.constraint(equalToConstant: 8),
                    dot.heightAnchor.constraint(equalToConstant: 8)
                ])
                row.addArrangedSubview(dot)

                let name = NSTextField(labelWithString: tag.name)
                name.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                name.textColor = RedesignTheme.textPrimary
                row.addArrangedSubview(name)
                tagWrap.addArrangedSubview(row)
            }
            inspectorStack.addArrangedSubview(tagWrap)
        }

        // Notes (read-only)
        if let notes = document.notes, !notes.isEmpty {
            inspectorStack.addArrangedSubview(makeInspectorDivider())
            let notesHeading = NSTextField(labelWithString: "Notizen")
            notesHeading.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            notesHeading.textColor = RedesignTheme.textTertiary
            inspectorStack.addArrangedSubview(notesHeading)

            for note in notes {
                if let text = note.note, !text.isEmpty {
                    let noteField = NSTextField(wrappingLabelWithString: text)
                    noteField.font = NSFont.systemFont(ofSize: 12.5)
                    noteField.textColor = RedesignTheme.textPrimary
                    inspectorStack.addArrangedSubview(noteField)
                }
            }
        }
    }

    private func addMetadataRow(label: String, value: String) {
        let block = NSStackView()
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 2

        let k = NSTextField(labelWithString: label)
        k.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        k.textColor = RedesignTheme.textTertiary

        let v = NSTextField(wrappingLabelWithString: value)
        v.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        v.textColor = RedesignTheme.textPrimary
        v.isSelectable = true

        block.addArrangedSubview(k)
        block.addArrangedSubview(v)
        inspectorStack.addArrangedSubview(block)
    }

    private func makeInspectorDivider() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: view.effectiveAppearance)
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.heightAnchor.constraint(equalToConstant: 1),
            line.widthAnchor.constraint(equalToConstant: RedesignTheme.inspectorWidth - 34)
        ])
        return line
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        applyColors()
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        viewerStage.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgViewerCanvas, for: appearance)
        viewerStage.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
    }

    // MARK: - Viewer Controls

    @objc private func pdfPageOrScaleChanged() {
        guard let doc = pdfView.document else { return }
        let total = max(1, doc.pageCount)
        let current = pdfView.currentPage.map { doc.index(for: $0) + 1 } ?? 1
        pageStatusLabel.stringValue = "Seite \(current) / \(total)"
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

    @objc private func exportClicked() { onExportDocument() }

    @objc private func revealInFinderClicked() {
        if let url = loadedLocalFileURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

private final class FlippedInspectorView: NSView {
    override var isFlipped: Bool { true }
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
        iconView.contentTintColor = RedesignTheme.accent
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
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.withAlphaComponent(0.30), for: appearance)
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
