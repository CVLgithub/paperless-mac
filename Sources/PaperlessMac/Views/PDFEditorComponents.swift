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
        splitLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .bold)
        splitLabel.textColor = RedesignTheme.warning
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
        splitLabel.place(NSRect(x: 0, y: 1.5, width: splitMarker.bounds.width, height: 12))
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
        pageImageView.image = image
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

final class PDFEditorColorSwatchButton: NSButton {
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
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds).fill() }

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
    let copyMetadata: Bool
    let deleteOriginal: Bool
}

final class PDFEditorSaveSheetController: NSWindowController {
    private let titleField = NSTextField()
    private let copyMetadataCheckbox = NSButton(checkboxWithTitle: "Metadaten übernehmen (Korrespondent, Typ, Tags, Speicherpfad)", target: nil, action: nil)
    private let deleteOriginalCheckbox = NSButton(checkboxWithTitle: "Original löschen", target: nil, action: nil)
    private let warningLabel = NSTextField(wrappingLabelWithString: "Das Original kommt erst in den Papierkorb, wenn der Server alle neuen Dokumente verarbeitet hat.")
    private let cancelButton = PillTextButton(title: "Abbrechen", style: .neutral, height: 32)
    private let confirmButton: PillTextButton

    private let onConfirm: (PDFEditorNewDocumentOptions) -> Void
    private let onCancel: () -> Void

    init(
        defaultTitle: String,
        splitPartCount: Int,
        previous: PDFEditorNewDocumentOptions? = nil,
        onConfirm: @escaping (PDFEditorNewDocumentOptions) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        let confirmTitle = splitPartCount > 1 ? "In \(splitPartCount) Dokumente teilen" : "Als neues Dokument speichern"
        self.confirmButton = PillTextButton(title: confirmTitle, style: .primary, height: 32)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 248),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = splitPartCount > 1 ? "Dokument teilen (\(splitPartCount) Teile)" : "Als neues Dokument speichern"
        super.init(window: panel)

        setupUI(defaultTitle: previous?.baseTitle ?? defaultTitle, splitPartCount: splitPartCount)
        if let previous = previous {
            copyMetadataCheckbox.state = previous.copyMetadata ? .on : .off
            deleteOriginalCheckbox.state = previous.deleteOriginal ? .on : .off
            deleteOriginalToggled()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI(defaultTitle: String, splitPartCount: Int) {
        guard let window = window else { return }
        let root = EditorAppearanceView()
        window.contentView = root

        let heading = NSTextField(labelWithString: splitPartCount > 1
            ? "Dokument in \(splitPartCount) neue Dokumente teilen"
            : "Bearbeitetes PDF als neues Dokument speichern")
        heading.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        heading.textColor = RedesignTheme.textPrimary
        heading.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(heading)

        let titlePrompt = NSTextField(labelWithString: splitPartCount > 1 ? "Basistitel (erhält „— Teil 1…\(splitPartCount)“):" : "Titel:")
        titlePrompt.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titlePrompt.textColor = RedesignTheme.textSecondary
        titlePrompt.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titlePrompt)

        titleField.stringValue = defaultTitle
        titleField.font = NSFont.systemFont(ofSize: 13)
        titleField.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titleField)

        copyMetadataCheckbox.state = .on
        copyMetadataCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        copyMetadataCheckbox.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(copyMetadataCheckbox)

        deleteOriginalCheckbox.state = .off
        deleteOriginalCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        deleteOriginalCheckbox.target = self
        deleteOriginalCheckbox.action = #selector(deleteOriginalToggled)
        deleteOriginalCheckbox.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(deleteOriginalCheckbox)

        warningLabel.font = NSFont.systemFont(ofSize: 11.5)
        warningLabel.textColor = RedesignTheme.danger
        warningLabel.isHidden = true
        warningLabel.preferredMaxLayoutWidth = 416
        warningLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(warningLabel)

        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cancelButton)

        confirmButton.keyEquivalent = "\r"
        confirmButton.target = self
        confirmButton.action = #selector(confirmClicked)
        confirmButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(confirmButton)

        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            titlePrompt.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 14),
            titlePrompt.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            titleField.topAnchor.constraint(equalTo: titlePrompt.bottomAnchor, constant: 6),
            titleField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            titleField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            copyMetadataCheckbox.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 14),
            copyMetadataCheckbox.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            copyMetadataCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),

            deleteOriginalCheckbox.topAnchor.constraint(equalTo: copyMetadataCheckbox.bottomAnchor, constant: 8),
            deleteOriginalCheckbox.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            deleteOriginalCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),

            warningLabel.topAnchor.constraint(equalTo: deleteOriginalCheckbox.bottomAnchor, constant: 6),
            warningLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 38),
            warningLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            confirmButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            confirmButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),

            cancelButton.trailingAnchor.constraint(equalTo: confirmButton.leadingAnchor, constant: -10),
            cancelButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])
    }

    @objc private func deleteOriginalToggled() {
        warningLabel.isHidden = (deleteOriginalCheckbox.state != .on)
    }

    @objc private func cancelClicked() {
        dismiss()
        onCancel()
    }

    @objc private func confirmClicked() {
        let trimmed = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = PDFEditorNewDocumentOptions(
            baseTitle: trimmed.isEmpty ? "Bearbeitetes Dokument" : trimmed,
            copyMetadata: copyMetadataCheckbox.state == .on,
            deleteOriginal: deleteOriginalCheckbox.state == .on
        )
        dismiss()
        onConfirm(options)
    }

    private func dismiss() {
        guard let win = window else { return }
        if let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            win.close()
        }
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
