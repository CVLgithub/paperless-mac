import AppKit
import PaperlessCore

// MARK: - Sidebar Page Thumbnail Cell (X6)

final class PDFEditorThumbnailItem: NSCollectionViewItem {
    static let itemSize = NSSize(width: 132, height: 186)

    private let cardView = NSView()
    private let imageArea = NSView()
    private let pageImageView = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let rotationLabel = NSTextField(labelWithString: "")
    private let splitMarker = NSView()
    private let splitLabel = NSTextField(labelWithString: "Trennstelle")

    /// What the preview has to show; a finished picture of anything else is not for this cell.
    private(set) var content: PDFPageContent?

    override func loadView() {
        let root = EditorAppearanceView(frame: NSRect(origin: .zero, size: Self.itemSize))
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        root.onLayout = { [weak self] in self?.placeViews() }
        view = root

        for layerView in [cardView, imageArea, splitMarker] { layerView.wantsLayer = true }
        cardView.layer?.cornerRadius = RedesignTheme.radiusSM
        imageArea.layer?.cornerRadius = RedesignTheme.radiusXS
        splitMarker.layer?.cornerRadius = 7.5
        splitMarker.layer?.borderWidth = 1
        root.addSubview(cardView)
        root.addSubview(splitMarker)
        cardView.addSubview(imageArea)
        pageImageView.imageScaling = .scaleProportionallyUpOrDown
        imageArea.addSubview(pageImageView)

        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        pageLabel.textColor = RedesignTheme.textPrimary
        pageLabel.alignment = .center
        cardView.addSubview(pageLabel)
        rotationLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        rotationLabel.textColor = RedesignTheme.accentText
        rotationLabel.alignment = .right
        cardView.addSubview(rotationLabel)
        splitLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        splitLabel.textColor = RedesignTheme.warningText
        splitLabel.alignment = .center
        splitMarker.addSubview(splitLabel)
        splitMarker.isHidden = true

        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.cell)
        applyColors()
    }

    private func placeViews() {
        let bounds = view.bounds
        cardView.frame = NSRect(x: 4, y: 22, width: bounds.width - 8, height: bounds.height - 24)
        let card = cardView.bounds
        imageArea.frame = NSRect(x: 6, y: 24, width: card.width - 12, height: card.height - 30)
        pageImageView.frame = imageArea.bounds.insetBy(dx: 3, dy: 3)
        pageLabel.place(NSRect(x: 30, y: 5, width: card.width - 60, height: 14))
        rotationLabel.place(NSRect(x: card.width - 40, y: 5, width: 32, height: 14))
        splitMarker.frame = NSRect(x: 8, y: 3, width: bounds.width - 16, height: 15)
        splitLabel.place(NSRect(x: 0, y: 0.5, width: splitMarker.bounds.width, height: 14))
    }

    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            applyColors()
            view.setAccessibilitySelected(isSelected)
        }
    }

    /// Without a finished preview the old picture stays until the new one is there, if it shows the same page.
    func configure(_ content: PDFPageContent, number: Int, image: NSImage?) {
        if image != nil || self.content?.page.id != content.page.id { pageImageView.image = image }
        self.content = content
        let page = content.page
        pageLabel.setText("Seite \(number)")
        rotationLabel.setText(page.rotation == 0 ? "" : "\(page.rotation)°")
        splitMarker.setIsHidden(!page.splitAfter)
        var description = "Seite \(number)"
        if page.rotation != 0 { description += ", um \(page.rotation) Grad gedreht" }
        if page.splitAfter { description += ", danach Trennstelle" }
        view.setAccessibilityLabel(description)
    }

    func show(_ image: NSImage) {
        let isFirst = pageImageView.image == nil
        pageImageView.image = image
        if isFirst { Motion.fadeIn(pageImageView) }
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: appearance) }
        cardView.layer?.backgroundColor = color(isSelected ? RedesignTheme.accentSoft : RedesignTheme.bgSurface)
        cardView.layer?.borderWidth = isSelected ? 2 : 1
        cardView.layer?.borderColor = color(isSelected ? RedesignTheme.accent : RedesignTheme.borderSubtle)
        imageArea.layer?.backgroundColor = color(RedesignTheme.bgSurfaceSubtle)
        splitMarker.layer?.backgroundColor = color(RedesignTheme.warningSoft)
        splitMarker.layer?.borderColor = color(RedesignTheme.warningBorder)
    }
}

/// Page previews: ⌫ deletes, ⌥↑ and ⌥↓ move the selected pages.
final class PDFEditorPageCollectionView: NSCollectionView {
    var onDelete: (() -> Void)?
    var onMove: ((_ isUp: Bool) -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, event.keyCode == 51 || event.keyCode == 117 {
            onDelete?()
        } else if modifiers == .option, event.keyCode == 126 || event.keyCode == 125 {
            onMove?(event.keyCode == 126)
        } else {
            super.keyDown(with: event)
        }
    }
}

// MARK: - Color Swatch Button (Catalina-safe)

final class PDFEditorColorSwatchButton: RingButton {
    let annotationColor: PDFAnnotationColor
    private let ringView = NSView()
    private let dotView = NSView()

    var isSelectedSwatch: Bool = false {
        didSet {
            guard isSelectedSwatch != oldValue else { return }
            applyColors()
            setAccessibilityValue(isSelectedSwatch ? "ausgewählt" : "")
        }
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.35 }
    }

    init(color: PDFAnnotationColor) {
        self.annotationColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        isBordered = false
        title = ""
        wantsLayer = true
        toolTip = "Farbe: \(color.germanName)"
        setAccessibilityLabel("Farbe \(color.germanName)")

        ringView.wantsLayer = true
        ringView.layer?.cornerRadius = 11
        ringView.layer?.borderWidth = 2
        addSubview(ringView)

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 7
        dotView.layer?.borderWidth = 1
        addSubview(dotView)

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }
    override var focusRingRadius: CGFloat { bounds.width / 2 }

    override func layout() {
        super.layout()
        ringView.frame = NSRect(x: (bounds.width - 22) / 2, y: (bounds.height - 22) / 2, width: 22, height: 22)
        dotView.frame = NSRect(x: (bounds.width - 14) / 2, y: (bounds.height - 14) / 2, width: 14, height: 14)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        dotView.layer?.backgroundColor = PDFAnnotationBuilder.nsColor(for: annotationColor).cgColor
        dotView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)
        ringView.layer?.borderColor = isSelectedSwatch
            ? RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
            : NSColor.clear.cgColor
    }
}

// MARK: - Save as New Document / Split Sheet (attached only to PreviewWindow)

struct PDFEditorNewDocumentOptions: Equatable {
    let baseTitle: String
    /// Whose details (correspondent, tags, own fields …) the new documents get.
    let detailsID: Int?
    let deleteOriginal: Bool
}

/// Asks for the title and what happens to the original. The parts of a split document share the title.
final class PDFEditorSaveSheetController: DialogController {
    private let titleField = TextValueView(placeholder: "Titel", accessibilityLabel: "Titel", style: .pill)
    private let copyMetadataCheckbox = RoundCheckbox(title: "Metadaten übernehmen (Korrespondent, Tags, eigene Felder …)")
    private let deleteOriginalCheckbox = RoundCheckbox(title: "Original löschen")
    private let deletionHint: NSTextField
    private let documentID: Int
    private let onConfirm: (PDFEditorNewDocumentOptions) -> Void

    init(
        documentID: Int, defaultTitle: String, splitPartCount: Int, previous: PDFEditorNewDocumentOptions? = nil,
        onConfirm: @escaping (PDFEditorNewDocumentOptions) -> Void
    ) {
        self.documentID = documentID
        self.onConfirm = onConfirm
        let isSplit = splitPartCount > 1, width: CGFloat = 460
        deletionHint = DialogView.hint(
            "Das Original kommt erst in den Papierkorb, wenn der Server alle neuen Dokumente verarbeitet hat.",
            width: width - 2 * DialogMetrics.wide
        )
        super.init(
            title: isSplit ? "In \(splitPartCount) Dokumente teilen" : "Als neues Dokument speichern",
            message: isSplit
                ? "Jeder Teil wird ein eigenes Dokument und bekommt „— Teil 1“ bis „— Teil \(splitPartCount)“ an den Titel."
                : "Das bearbeitete PDF kommt als weiteres Dokument ins Archiv.",
            confirmTitle: isSplit ? "Teilen" : "Speichern", width: width
        )
        titleField.show(previous?.baseTitle ?? defaultTitle)
        copyMetadataCheckbox.isOn = previous.map { $0.detailsID != nil } ?? true
        deleteOriginalCheckbox.isOn = previous?.deleteOriginal ?? false
        deleteOriginalCheckbox.target = self
        deleteOriginalCheckbox.action = #selector(deleteOriginalToggled)
        deletionHint.isHidden = !deleteOriginalCheckbox.isOn
        dialog.add(DialogView.labeled("Titel", titleField))
        dialog.add(copyMetadataCheckbox)
        dialog.add(deleteOriginalCheckbox, gap: 5)
        dialog.add(deletionHint)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func present(from host: NSWindow?, onClose: (() -> Void)? = nil) {
        super.present(from: host, onClose: onClose)
        titleField.focus()
    }

    @objc private func deleteOriginalToggled() {
        deletionHint.setIsHidden(!deleteOriginalCheckbox.isOn)
        fitHeight()
    }

    override func confirm() {
        let trimmed = titleField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = PDFEditorNewDocumentOptions(
            baseTitle: trimmed.isEmpty ? "Bearbeitetes Dokument" : trimmed,
            detailsID: copyMetadataCheckbox.isOn ? documentID : nil, deleteOriginal: deleteOriginalCheckbox.isOn
        )
        let onConfirm = self.onConfirm
        closeDialog()
        onConfirm(options)
    }
}

/// The same for a PDF made of several documents: whose details it gets, and whether they go.
final class MergedPDFSaveSheetController: DialogController {
    private var merge: DocumentMerge
    private let titleField = TextValueView(placeholder: "Titel", accessibilityLabel: "Titel", style: .pill)
    private let detailsChoice = ChoiceButton(
        style: .pill, placeholder: "Keine übernehmen", accessibilityLabel: "Metadaten übernehmen von"
    )
    private let deletionCheckbox = RoundCheckbox(title: "Originale löschen")
    private let deletionHint: NSTextField
    private let onConfirm: (DocumentMerge) -> Void

    init(_ merge: DocumentMerge, splitPartCount: Int, onConfirm: @escaping (DocumentMerge) -> Void) {
        self.merge = merge
        self.onConfirm = onConfirm
        let isSplit = splitPartCount > 1, width: CGFloat = 460
        deletionHint = DialogView.hint(
            "Sie kommen erst in den Papierkorb, wenn der Server \(isSplit ? "alle neuen Dokumente" : "das neue Dokument") verarbeitet hat.",
            width: width - 2 * DialogMetrics.wide
        )
        super.init(
            title: isSplit ? "In \(splitPartCount) Dokumente teilen" : "Als Dokument sichern",
            message: (isSplit
                ? "Jeder Teil wird ein eigenes Dokument und bekommt „– Teil 1“ bis „– Teil \(splitPartCount)“ an den Titel."
                : "Das PDF kommt als neues Dokument ins Archiv.") + " Danach schließt sich das Fenster.",
            confirmTitle: isSplit ? "Teilen" : "Sichern", width: width
        )
        titleField.show(merge.title)
        detailsChoice.onSelect = { [weak self] in
            self?.merge.detailsID = $0
            self?.showDetails()
        }
        showDetails()
        deletionCheckbox.isOn = merge.deletesOriginals
        deletionCheckbox.target = self
        deletionCheckbox.action = #selector(deletionToggled)
        deletionHint.isHidden = !merge.deletesOriginals
        dialog.add(DialogView.labeled("Titel", titleField))
        dialog.add(DialogView.labeled("Metadaten übernehmen von", detailsChoice))
        dialog.add(deletionCheckbox, gap: 5)
        dialog.add(deletionHint)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func present(from host: NSWindow?, onClose: (() -> Void)? = nil) {
        super.present(from: host, onClose: onClose)
        titleField.focus()
    }

    private func showDetails() { detailsChoice.show(merge.detailsChoices, selectedID: merge.detailsID) }

    @objc private func deletionToggled() {
        merge.deletesOriginals = deletionCheckbox.isOn
        deletionHint.setIsHidden(!deletionCheckbox.isOn)
        fitHeight()
    }

    override func confirm() {
        merge.name = titleField.text
        let onConfirm = self.onConfirm, merge = self.merge
        closeDialog()
        onConfirm(merge)
    }
}

private final class EditorAppearanceView: NSView {
    var onAppearanceChanged: (() -> Void)?
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}
