import AppKit
import PaperlessCore

/// Modal sheet dialog for uploading one or more local files with optional Paperless metadata.
final class UploadDialogController: DialogController {
    private static let allowedUploadExtensions: [String] = [
        "pdf", "png", "jpg", "jpeg", "tif", "tiff", "webp", "gif",
        "txt", "md", "docx", "xlsx", "odt"
    ]

    private let state: AppState
    private let onFinished: (() -> Void)?

    private var selectedURLs: [URL] = []
    private var selectedTagIDs: Set<Int> = []
    private let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private let filesHeaderLabel = NSTextField(labelWithString: "Dateien")
    private let addFilesButton = PillIconButton(icon: .plus, title: "Dateien hinzufügen …")
    private let filesBox = DialogListBox(height: 96, spacing: 4, emptyText: "Noch keine Dateien ausgewählt")

    private let titleField = TextValueView(placeholder: "Automatisch aus Dateiname", accessibilityLabel: "Titel", style: .pill)
    private let createdField = DateValueView(isOptional: true, accessibilityLabel: "Erstellungsdatum", style: .pill)
    private let asnField = TextValueView(placeholder: "z. B. 1042", accessibilityLabel: "ASN", style: .pill)
    private let correspondentButton = ChoiceButton(style: .pill, placeholder: "Automatisch", accessibilityLabel: "Korrespondent")
    private let documentTypeButton = ChoiceButton(style: .pill, placeholder: "Automatisch", accessibilityLabel: "Dokumenttyp")
    private let storagePathButton = ChoiceButton(style: .pill, placeholder: "Automatisch", accessibilityLabel: "Speicherpfad")

    private let tagsHeaderLabel = NSTextField(labelWithString: "Tags")
    private let tagsBox = DialogListBox(height: 92, spacing: 5, emptyText: "Keine Tags verfügbar")

    init(state: AppState, initialURLs: [URL] = [], onFinished: (() -> Void)? = nil) {
        self.state = state
        self.onFinished = onFinished
        super.init(
            title: "Dokumente hochladen",
            message: "Die Angaben sind freiwillig und gelten für alle ausgewählten Dateien.",
            confirmTitle: "Hochladen", width: 560
        )
        setupContents()
        appendFiles(initialURLs)
        showTaxonomies()
        refreshFilesList()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - UI Setup

    private func setupContents() {
        for label in [filesHeaderLabel, tagsHeaderLabel] {
            label.font = DialogMetrics.labelFont
            label.textColor = RedesignTheme.textSecondary
        }
        addFilesButton.target = self
        addFilesButton.action = #selector(addFilesClicked)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let filesHeader = NSStackView(views: [filesHeaderLabel, spacer, addFilesButton])
        filesHeader.orientation = .horizontal
        filesHeader.alignment = .centerY
        dialog.add(filesHeader, gap: 6)
        dialog.add(filesBox, gap: DialogMetrics.wide)

        dialog.add(DialogView.labeled("Titel", titleField))
        dialog.add(DialogView.columns([
            DialogView.labeled("Erstellungsdatum", createdField), DialogView.labeled("ASN", asnField)
        ]))
        dialog.add(DialogView.columns([
            DialogView.labeled("Korrespondent", correspondentButton),
            DialogView.labeled("Dokumenttyp", documentTypeButton),
            DialogView.labeled("Speicherpfad", storagePathButton)
        ]))
        dialog.add(tagsHeaderLabel, gap: 5)
        dialog.add(tagsBox)
    }

    // MARK: - Data Population

    private func showTaxonomies() {
        correspondentButton.show(state.correspondents.map { ChoiceEntry(id: $0.id, title: $0.name) }, selectedID: nil)
        documentTypeButton.show(state.documentTypes.map { ChoiceEntry(id: $0.id, title: $0.name) }, selectedID: nil)
        storagePathButton.show(state.storagePaths.map { ChoiceEntry(id: $0.id, title: $0.name) }, selectedID: nil)
        tagsBox.show(state.tags.map { tag in
            DialogTagRow(tag: tag, isOn: false) { [weak self] isOn in
                guard let self = self else { return }
                if isOn { self.selectedTagIDs.insert(tag.id) } else { self.selectedTagIDs.remove(tag.id) }
                self.updateTagsHeader()
            }
        })
        updateTagsHeader()
    }

    private func updateTagsHeader() {
        tagsHeaderLabel.setText(selectedTagIDs.isEmpty ? "Tags" : "Tags (\(selectedTagIDs.count) ausgewählt)")
    }

    private func appendFiles(_ urls: [URL]) {
        let fm = FileManager.default
        var existingPaths = Set(selectedURLs.map { $0.standardizedFileURL.path })

        for url in urls {
            let standardized = url.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }
            if existingPaths.insert(standardized.path).inserted {
                selectedURLs.append(standardized)
            }
        }
    }

    private func refreshFilesList() {
        let count = selectedURLs.count
        filesHeaderLabel.setText(count == 0 ? "Dateien" : "Dateien (\(count))")
        filesBox.show(selectedURLs.enumerated().map { index, url in
            UploadFileRowView(
                fileName: url.lastPathComponent, fileSizeText: formattedFileSize(for: url),
                onRemove: { [weak self] in self?.removeFile(at: index) }
            )
        })
        dialog.confirmButton.isEnabled = count > 0
        dialog.confirmButton.setTitle(count == 0 ? "Hochladen" : "Hochladen (\(count))")
    }

    private func formattedFileSize(for url: URL) -> String {
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let size = values.fileSize {
            return byteFormatter.string(fromByteCount: Int64(size))
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let sizeNumber = attrs[.size] as? NSNumber {
            return byteFormatter.string(fromByteCount: sizeNumber.int64Value)
        }
        return "–"
    }

    private func removeFile(at index: Int) {
        guard index >= 0 && index < selectedURLs.count else { return }
        selectedURLs.remove(at: index)
        refreshFilesList()
    }

    // MARK: - Actions

    @objc private func addFilesClicked() {
        let panel = NSOpenPanel()
        panel.title = "Dateien zum Hochladen auswählen"
        panel.prompt = "Hinzufügen"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedFileTypes = Self.allowedUploadExtensions

        let handleResult: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let self = self else { return }
            self.appendFiles(panel.urls)
            self.refreshFilesList()
            self.showError(nil)
        }

        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handleResult)
        } else {
            handleResult(panel.runModal())
        }
    }

    override func confirm() {
        showError(nil)
        guard !selectedURLs.isEmpty else {
            showError("Bitte wähle mindestens eine Datei zum Hochladen aus.")
            return
        }

        var fields = PostDocumentFields()

        let trimmedTitle = titleField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            fields.title = trimmedTitle
        }

        let created = createdField.isoValue
        if !created.isEmpty {
            guard GermanDateInput.isValid(iso: created) else {
                showError("Das Erstellungsdatum ist kein gültiges Datum. Schreibe es zum Beispiel als 14.03.2025.")
                createdField.focus()
                return
            }
            fields.created = created
        }

        let trimmedASN = asnField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedASN.isEmpty {
            guard let asnValue = Int(trimmedASN), asnValue >= 0 else {
                showError("Ungültige ASN. Bitte eine positive Ganzzahl eingeben.")
                asnField.focus()
                return
            }
            // The server turns down every further file with the same number.
            guard selectedURLs.count == 1 else {
                showError("Eine ASN gehört zu genau einem Dokument. Lade die Dateien einzeln hoch oder lass das Feld leer.")
                asnField.focus()
                return
            }
            fields.archiveSerialNumber = asnValue
        }

        fields.correspondent = correspondentButton.selectedID
        fields.documentType = documentTypeButton.selectedID
        fields.storagePath = storagePathButton.selectedID
        if !selectedTagIDs.isEmpty {
            fields.tags = Array(selectedTagIDs).sorted()
        }

        state.uploadFiles(selectedURLs, fields: fields)
        closeDialog()
        onFinished?()
    }
}

// MARK: - Supporting Views

private final class UploadFileRowView: NSView {
    private let onRemove: () -> Void
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let removeButton = PlainButton(cornerRadius: 11)

    init(fileName: String, fileSizeText: String, onRemove: @escaping () -> Void) {
        self.onRemove = onRemove
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusXS

        iconView.image = VectorIcons.icon(.document, size: 15, template: true)
        iconView.contentTintColor = RedesignTheme.accentText
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        nameLabel.stringValue = fileName
        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.textColor = RedesignTheme.textPrimary
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        sizeLabel.stringValue = fileSizeText
        sizeLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        sizeLabel.textColor = RedesignTheme.textSecondary
        sizeLabel.setContentHuggingPriority(.required, for: .horizontal)
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sizeLabel)

        removeButton.imagePosition = .imageOnly
        removeButton.image = VectorIcons.icon(.close, size: 11, template: true)
        removeButton.contentTintColor = RedesignTheme.textSecondary
        removeButton.setAccessibilityLabel("\(fileName) entfernen")
        removeButton.toolTip = "Datei entfernen"
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(removeButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -8),

            sizeLabel.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -8),
            sizeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 22),
            removeButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: effectiveAppearance)
    }

    @objc private func removeClicked() {
        onRemove()
    }
}
