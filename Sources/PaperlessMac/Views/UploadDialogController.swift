import AppKit
import PaperlessCore

/// Modal sheet dialog for uploading one or more local files with optional Paperless metadata.
final class UploadDialogController: DialogController {
    private let state: AppState
    private let importer: FileImporter
    /// Tags and all the other choices belong to this account.
    private var account: SessionEpoch.Ticket

    private var files: [ImportFile] = []
    /// Until it is closed, further files can be added.
    private(set) var takesFiles = true
    private var shownMessage: String?
    private var shownTags: [Tag]?
    private var selectedTagIDs: Set<Int> = []
    private let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private let filesHeaderLabel = NSTextField(labelWithString: "Dateien")
    private let scanButton: DeviceScanButton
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

    /// The files come with `add(_:)`.
    init(state: AppState, importer: FileImporter) {
        self.state = state
        self.importer = importer
        account = state.sessionEpoch.current
        scanButton = DeviceScanButton(importer: importer)
        super.init(
            title: "Dokumente hochladen",
            message: "Die Angaben sind freiwillig und gelten für alle ausgewählten Dateien.",
            confirmTitle: "Hochladen", width: 560
        )
        setupContents()
        showTaxonomies()
        refreshFilesList()
        // Files may open the dialog right after the start, when tags and all the others are still on their way.
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateDidChange), name: .paperlessStateDidChange, object: state
        )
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
        let filesHeader = NSStackView(views: [filesHeaderLabel, spacer, scanButton, addFilesButton])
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

    @objc private func stateDidChange(_ notification: Notification) {
        if !notification.stateChange.isDisjoint(with: [.lookups, .session]) { showTaxonomies() }
    }

    /// What is chosen stays, as long as it is still there.
    /// - Parameter former: What was chosen before the files came back.
    private func showTaxonomies(former: PostDocumentFields? = nil) {
        func show(_ entries: [ChoiceEntry], in button: ChoiceButton, _ formerID: Int?) {
            let id = former == nil ? button.selectedID : formerID
            button.show(entries, selectedID: entries.contains { $0.id == id } ? id : nil)
        }
        show(state.correspondents.map { ChoiceEntry(id: $0.id, title: $0.name) }, in: correspondentButton, former?.correspondent)
        show(state.documentTypes.map { ChoiceEntry(id: $0.id, title: $0.name) }, in: documentTypeButton, former?.documentType)
        show(state.storagePaths.map { ChoiceEntry(id: $0.id, title: $0.name) }, in: storagePathButton, former?.storagePath)
        guard shownTags != state.tags else { return }
        shownTags = state.tags
        selectedTagIDs.formIntersection(state.tags.map { $0.id })
        tagsBox.show(state.tags.map { tag in
            DialogTagRow(tag: tag, isOn: selectedTagIDs.contains(tag.id)) { [weak self] isOn in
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

    /// Puts files on the list, each only once, and shows what there is to say about them.
    func add(_ delivery: ImportDelivery) {
        importer.remove(ImportFile.add(delivery.files, to: &files))
        refreshFilesList()
        shownMessage = delivery.message
        showError(shownMessage)
    }

    /// Files that came back, with what was typed for them. To be called for a new dialog.
    func show(_ returned: ReturnedFiles, message: String) {
        // In another account the first click on "Hochladen" only says so.
        account = returned.account
        if state.sessionEpoch.isCurrent(account) {
            let fields = returned.fields
            titleField.show(fields.title ?? "")
            createdField.show(iso: fields.created ?? "")
            asnField.show(fields.archiveSerialNumber.map { String($0) } ?? "")
            selectedTagIDs = Set(fields.tags ?? [])
            shownTags = nil
            showTaxonomies(former: fields)
        }
        add(ImportDelivery(files: returned.files, note: message))
    }

    private func refreshFilesList() {
        let count = files.count
        filesHeaderLabel.setText(count == 0 ? "Dateien" : "Dateien (\(count))")
        filesBox.show(files.map { file in
            UploadFileRowView(
                fileName: file.url.lastPathComponent, fileSizeText: formattedFileSize(for: file.url),
                onRemove: { [weak self] in self?.askBeforeLosing([file]) { self?.drop([file]) } }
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

    private func drop(_ dropped: [ImportFile]) {
        importer.remove(dropped)
        files.removeAll { dropped.contains($0) }
        refreshFilesList()
    }

    /// A scan is nowhere else. It can be saved before it goes.
    private func askBeforeLosing(_ candidates: [ImportFile], then drop: @escaping () -> Void) {
        let lost = candidates.filter { $0.isOnlyCopy }
        guard !lost.isEmpty, let window = window else { return drop() }
        let text = ImportText.discardQuestion(lost.map { $0.url.lastPathComponent })
        let question = ConfirmDialog.Question(
            title: text.title, message: text.message,
            confirmTitle: "Auf dem Mac sichern …", cancelTitle: "Zurück", sideTitle: "Verwerfen", icon: .warning
        )
        ConfirmDialog.ask(question, in: window) { [weak self] answer in
            switch answer {
            case .cancel: break
            case .side: drop()
            case .confirm:
                self?.importer.save(lost, from: window) { result in
                    switch result {
                    case .none: break
                    case .success?: drop()
                    case .failure(let error)?:
                        self?.showError("Sichern hat nicht geklappt: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func addFilesClicked() {
        let panel = NSOpenPanel()
        panel.title = "Dateien zum Hochladen auswählen"
        panel.prompt = "Hinzufügen"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedFileTypes = UploadFileType.extensions

        let handleResult: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let self = self else { return }
            self.add(ImportDelivery(files: panel.urls.map { ImportFile(url: $0) }))
        }

        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handleResult)
        } else {
            handleResult(panel.runModal())
        }
    }

    override func cancel() {
        guard takesFiles else { return }
        let known = files
        askBeforeLosing(known) { [weak self] in
            self?.drop(known)
            // More may have arrived during the question.
            guard let self = self, self.files.isEmpty else { return }
            self.takesFiles = false
            self.closeDialog()
        }
    }

    override func confirm() {
        // Return can be pressed twice before the dialog is gone.
        guard takesFiles else { return }
        showError(nil)
        guard !files.isEmpty else {
            showError("Bitte wähle mindestens eine Datei zum Hochladen aus.")
            return
        }
        guard state.sessionEpoch.isCurrent(account) else {
            account = state.sessionEpoch.current
            showError("Das Konto hat gewechselt. Sollen die Dateien hierher, prüfe die Angaben und klicke noch einmal auf „Hochladen“.")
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
            guard files.count == 1 else {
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

        takesFiles = false
        importer.upload(files, fields: fields)
        closeDialog()
    }

    // MARK: - Check in the Demo

    var demoFields: PostDocumentFields {
        PostDocumentFields(
            title: titleField.text, created: createdField.isoValue, correspondent: correspondentButton.selectedID,
            tags: selectedTagIDs.sorted()
        )
    }

    var demoState: (names: [String], temporary: [URL], message: String?, isTidy: Bool) {
        let isTidy = scanButton.frame.minX >= filesHeaderLabel.frame.maxX
            && scanButton.frame.width >= scanButton.fittingSize.width.rounded(.down)
            && dialog.bounds.contains(addFilesButton.convert(addFilesButton.bounds, to: dialog))
        return (files.map { $0.url.lastPathComponent }, files.filter { $0.isTemporary }.map { $0.url }, shownMessage, isTidy)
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
