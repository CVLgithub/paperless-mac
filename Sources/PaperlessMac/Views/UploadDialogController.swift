import AppKit
import PaperlessCore

/// Modal sheet dialog for uploading one or more local files with optional Paperless metadata.
final class UploadDialogController: NSWindowController {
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

    // UI Elements
    private let rootContentView = UploadDialogSurfaceView()
    private let filesHeaderLabel = NSTextField(labelWithString: "Dateien")
    private let addFilesButton = PillIconButton(icon: .plus, title: "Dateien hinzufügen…")
    private let filesContainer = NSView()
    private let filesScrollView = NSScrollView()
    private let filesStack = NSStackView()
    private let emptyFilesLabel = NSTextField(labelWithString: "Keine Dateien ausgewählt. Klicke auf „Dateien hinzufügen…“.")

    private let titleField = NSTextField()
    private let createdField = NSTextField()
    private let asnField = NSTextField()
    private let correspondentPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let documentTypePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let storagePathPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let tagsHeaderLabel = NSTextField(labelWithString: "Tags")
    private let tagsContainer = NSView()
    private let tagsScrollView = NSScrollView()
    private let tagsStack = NSStackView()

    private let errorBanner = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let footerDivider = NSView()
    private let cancelButton = PillTextButton(title: "Abbrechen", primary: false)
    private let uploadButton = UploadPrimaryButton(title: "Hochladen (0)")

    init(
        state: AppState,
        initialURLs: [URL] = [],
        onFinished: (() -> Void)? = nil
    ) {
        self.state = state
        self.onFinished = onFinished

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Dokumente hochladen"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false

        super.init(window: panel)

        panel.contentView = rootContentView
        rootContentView.onAppearanceChanged = { [weak self] in
            self?.applyColors()
        }

        setupUI()
        appendFiles(initialURLs)
        populateTaxonomies()
        refreshFilesList()
        updateUploadButtonState()
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - UI Setup

    private func setupUI() {
        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 10
        rootStack.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 16, right: 22)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootContentView.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: rootContentView.topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: rootContentView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: rootContentView.trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: rootContentView.bottomAnchor)
        ])

        // Header
        let heading = NSTextField(labelWithString: "Dokumente hochladen")
        heading.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        heading.textColor = RedesignTheme.textPrimary
        rootStack.addArrangedSubview(heading)

        let subtitle = NSTextField(labelWithString: "Optionale Metadaten werden auf alle ausgewählten Dateien angewendet.")
        subtitle.font = NSFont.systemFont(ofSize: 12)
        subtitle.textColor = RedesignTheme.textSecondary
        rootStack.addArrangedSubview(subtitle)
        rootStack.setCustomSpacing(12, after: subtitle)

        // Files Header Row
        let filesHeaderRow = NSStackView()
        filesHeaderRow.orientation = .horizontal
        filesHeaderRow.alignment = .centerY
        filesHeaderRow.spacing = 8
        filesHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        filesHeaderLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        filesHeaderLabel.textColor = RedesignTheme.textPrimary
        filesHeaderRow.addArrangedSubview(filesHeaderLabel)

        let filesHeaderSpacer = NSView()
        filesHeaderSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        filesHeaderRow.addArrangedSubview(filesHeaderSpacer)

        addFilesButton.target = self
        addFilesButton.action = #selector(addFilesClicked)
        filesHeaderRow.addArrangedSubview(addFilesButton)

        rootStack.addArrangedSubview(filesHeaderRow)
        filesHeaderRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // Files Scroll Box
        filesContainer.wantsLayer = true
        filesContainer.layer?.cornerRadius = RedesignTheme.radiusSM
        filesContainer.layer?.borderWidth = 1
        filesContainer.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(filesContainer)
        NSLayoutConstraint.activate([
            filesContainer.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44),
            filesContainer.heightAnchor.constraint(equalToConstant: 102)
        ])

        configureVerticalScroll(filesScrollView, stack: filesStack, in: filesContainer, edgeInsets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8), spacing: 4)

        emptyFilesLabel.font = NSFont.systemFont(ofSize: 12)
        emptyFilesLabel.textColor = RedesignTheme.textTertiary
        emptyFilesLabel.alignment = .center
        emptyFilesLabel.translatesAutoresizingMaskIntoConstraints = false
        filesContainer.addSubview(emptyFilesLabel)
        NSLayoutConstraint.activate([
            emptyFilesLabel.centerXAnchor.constraint(equalTo: filesContainer.centerXAnchor),
            emptyFilesLabel.centerYAnchor.constraint(equalTo: filesContainer.centerYAnchor),
            emptyFilesLabel.leadingAnchor.constraint(greaterThanOrEqualTo: filesContainer.leadingAnchor, constant: 12),
            emptyFilesLabel.trailingAnchor.constraint(lessThanOrEqualTo: filesContainer.trailingAnchor, constant: -12)
        ])

        rootStack.setCustomSpacing(12, after: filesContainer)

        // Row 1: Title (full width)
        titleField.placeholderString = "Automatisch aus Dateiname"
        titleField.font = NSFont.systemFont(ofSize: 13)
        let titleGroup = makeLabeledControl(title: "Titel (optional)", control: titleField)
        rootStack.addArrangedSubview(titleGroup)
        titleGroup.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // Row 2: Created Date + ASN
        createdField.placeholderString = "YYYY-MM-DD"
        createdField.font = NSFont.systemFont(ofSize: 13)
        asnField.placeholderString = "z. B. 1042"
        asnField.font = NSFont.systemFont(ofSize: 13)

        let dateAsnRow = makeTwoColumnRow(
            left: makeLabeledControl(title: "Erstellungsdatum (optional)", control: createdField),
            right: makeLabeledControl(title: "ASN (optional)", control: asnField)
        )
        rootStack.addArrangedSubview(dateAsnRow)
        dateAsnRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // Row 3: Correspondent + Document Type
        correspondentPopup.controlSize = .regular
        documentTypePopup.controlSize = .regular
        let corrTypeRow = makeTwoColumnRow(
            left: makeLabeledControl(title: "Korrespondent", control: correspondentPopup),
            right: makeLabeledControl(title: "Dokumenttyp", control: documentTypePopup)
        )
        rootStack.addArrangedSubview(corrTypeRow)
        corrTypeRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // Row 4: Storage Path
        storagePathPopup.controlSize = .regular
        let storageGroup = makeLabeledControl(title: "Speicherpfad", control: storagePathPopup)
        rootStack.addArrangedSubview(storageGroup)
        storageGroup.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // Row 5: Tags Checkbox Scroll List
        tagsHeaderLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        tagsHeaderLabel.textColor = RedesignTheme.textSecondary
        rootStack.addArrangedSubview(tagsHeaderLabel)
        rootStack.setCustomSpacing(4, after: tagsHeaderLabel)

        tagsContainer.wantsLayer = true
        tagsContainer.layer?.cornerRadius = RedesignTheme.radiusSM
        tagsContainer.layer?.borderWidth = 1
        tagsContainer.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(tagsContainer)
        NSLayoutConstraint.activate([
            tagsContainer.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44),
            tagsContainer.heightAnchor.constraint(equalToConstant: 78)
        ])

        configureVerticalScroll(tagsScrollView, stack: tagsStack, in: tagsContainer, edgeInsets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10), spacing: 5)

        // Error Banner (hidden by default)
        errorBanner.wantsLayer = true
        errorBanner.layer?.cornerRadius = RedesignTheme.radiusXS
        errorBanner.layer?.borderWidth = 1
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(errorBanner)
        errorBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        errorLabel.font = NSFont.systemFont(ofSize: 12)
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBanner.addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 6),
            errorLabel.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -6),
            errorLabel.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 10),
            errorLabel.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -10)
        ])

        // Flexible spacer before footer
        let verticalSpacer = NSView()
        verticalSpacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        rootStack.addArrangedSubview(verticalSpacer)

        // Footer Divider
        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(footerDivider)
        NSLayoutConstraint.activate([
            footerDivider.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44),
            footerDivider.heightAnchor.constraint(equalToConstant: 1)
        ])

        // Footer Buttons
        let footerRow = NSStackView()
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 10
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerRow.addArrangedSubview(footerSpacer)

        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.keyEquivalent = "\u{1b}"
        footerRow.addArrangedSubview(cancelButton)

        uploadButton.target = self
        uploadButton.action = #selector(uploadClicked)
        uploadButton.keyEquivalent = "\r"
        footerRow.addArrangedSubview(uploadButton)

        rootStack.addArrangedSubview(footerRow)
        footerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true
    }

    private func configureVerticalScroll(
        _ scrollView: NSScrollView,
        stack: NSStackView,
        in container: NSView,
        edgeInsets: NSEdgeInsets,
        spacing: CGFloat
    ) {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.edgeInsets = edgeInsets
        stack.translatesAutoresizingMaskIntoConstraints = false

        let docView = UploadFlippedClipContentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)

        scrollView.documentView = docView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),

            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: docView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])
    }

    private func makeLabeledControl(title: String, control: NSView) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.textColor = RedesignTheme.textSecondary
        stack.addArrangedSubview(label)

        control.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(control)
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return stack
    }

    private func makeTwoColumnRow(left: NSView, right: NSView) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .top
        row.distribution = .fillEqually
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(left)
        row.addArrangedSubview(right)
        return row
    }

    // MARK: - Data Population

    private func populateTaxonomies() {
        populatePopup(correspondentPopup, items: state.correspondents.map { ($0.id, $0.name) })
        populatePopup(documentTypePopup, items: state.documentTypes.map { ($0.id, $0.name) })
        populatePopup(storagePathPopup, items: state.storagePaths.map { ($0.id, $0.name) })
        populateTagCheckboxes()
    }

    private func populatePopup(_ popup: NSPopUpButton, items: [(id: Int, name: String)]) {
        popup.removeAllItems()
        let menu = NSMenu()

        let autoItem = NSMenuItem(title: "Automatisch", action: nil, keyEquivalent: "")
        autoItem.representedObject = nil
        menu.addItem(autoItem)

        if !items.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for entry in items {
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                item.representedObject = entry.id
                menu.addItem(item)
            }
        }

        popup.menu = menu
        popup.selectItem(at: 0)
    }

    private func populateTagCheckboxes() {
        for sub in tagsStack.arrangedSubviews {
            tagsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if state.tags.isEmpty {
            let emptyLabel = NSTextField(labelWithString: "Keine Tags verfügbar")
            emptyLabel.font = NSFont.systemFont(ofSize: 12)
            emptyLabel.textColor = RedesignTheme.textTertiary
            tagsStack.addArrangedSubview(emptyLabel)
            updateTagsHeader()
            return
        }

        for tag in state.tags {
            let row = UploadTagRowView(tag: tag, isChecked: selectedTagIDs.contains(tag.id)) { [weak self] checked in
                guard let self = self else { return }
                if checked {
                    self.selectedTagIDs.insert(tag.id)
                } else {
                    self.selectedTagIDs.remove(tag.id)
                }
                self.updateTagsHeader()
            }
            tagsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: tagsStack.widthAnchor, constant: -20).isActive = true
        }

        updateTagsHeader()
    }

    private func updateTagsHeader() {
        if selectedTagIDs.isEmpty {
            tagsHeaderLabel.stringValue = "Tags (optional)"
        } else {
            tagsHeaderLabel.stringValue = "Tags (\(selectedTagIDs.count) ausgewählt)"
        }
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
        for sub in filesStack.arrangedSubviews {
            filesStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let count = selectedURLs.count
        filesHeaderLabel.stringValue = count == 0 ? "Dateien" : "Dateien (\(count))"
        emptyFilesLabel.isHidden = (count > 0)

        for (index, url) in selectedURLs.enumerated() {
            let sizeText = formattedFileSize(for: url)
            let row = UploadFileRowView(
                fileName: url.lastPathComponent,
                fileSizeText: sizeText,
                onRemove: { [weak self] in
                    self?.removeFile(at: index)
                }
            )
            filesStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: filesStack.widthAnchor, constant: -16).isActive = true
        }

        updateUploadButtonState()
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

    private func updateUploadButtonState() {
        let count = selectedURLs.count
        uploadButton.isEnabled = count > 0
        uploadButton.updateTitle("Hochladen (\(count))")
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
            self.hideError()
        }

        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handleResult)
        } else {
            let response = panel.runModal()
            handleResult(response)
        }
    }

    @objc private func cancelClicked() {
        closeSheet()
    }

    @objc private func uploadClicked() {
        hideError()
        guard !selectedURLs.isEmpty else {
            showError("Bitte wähle mindestens eine Datei zum Hochladen aus.")
            return
        }

        var fields = PostDocumentFields()

        let trimmedTitle = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            fields.title = trimmedTitle
        }

        let trimmedCreated = createdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCreated.isEmpty {
            guard isValidISODateOnly(trimmedCreated) else {
                showError("Ungültiges Erstellungsdatum. Bitte das Format YYYY-MM-DD verwenden (z. B. 2025-03-14).")
                window?.makeFirstResponder(createdField)
                return
            }
            fields.created = trimmedCreated
        }

        let trimmedASN = asnField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedASN.isEmpty {
            guard let asnValue = Int(trimmedASN), asnValue >= 0 else {
                showError("Ungültige ASN. Bitte eine positive Ganzzahl eingeben.")
                window?.makeFirstResponder(asnField)
                return
            }
            fields.archiveSerialNumber = asnValue
        }

        if let corrId = correspondentPopup.selectedItem?.representedObject as? Int {
            fields.correspondent = corrId
        }
        if let docTypeId = documentTypePopup.selectedItem?.representedObject as? Int {
            fields.documentType = docTypeId
        }
        if let storagePathId = storagePathPopup.selectedItem?.representedObject as? Int {
            fields.storagePath = storagePathId
        }
        if !selectedTagIDs.isEmpty {
            fields.tags = Array(selectedTagIDs).sorted()
        }

        let urlsToUpload = selectedURLs
        state.uploadFiles(urlsToUpload, fields: fields)
        closeSheet()
        onFinished?()
    }

    private func isValidISODateOnly(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        let parts = value.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              year >= 1900 && year <= 2999,
              month >= 1 && month <= 12,
              day >= 1 && day <= 31 else {
            return false
        }
        return DateFormatting.parsePaperlessDate(value) != nil
    }

    private func showError(_ message: String) {
        errorLabel.stringValue = message
        errorBanner.isHidden = false
    }

    private func hideError() {
        errorLabel.stringValue = ""
        errorBanner.isHidden = true
    }

    private func closeSheet() {
        if let win = window, let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            window?.close()
        }
    }

    // MARK: - Appearance

    private func applyColors() {
        let appearance = rootContentView.effectiveAppearance
        filesContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        filesContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        tagsContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        tagsContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        errorBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
        errorBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)

        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }
}

// MARK: - Supporting Views

private final class UploadDialogSurfaceView: NSView {
    var onAppearanceChanged: (() -> Void)?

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

private final class UploadFlippedClipContentView: NSView {
    override var isFlipped: Bool { true }
}

private final class UploadFileRowView: NSView {
    private let onRemove: () -> Void
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let removeButton = NSButton()

    init(fileName: String, fileSizeText: String, onRemove: @escaping () -> Void) {
        self.onRemove = onRemove
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusXS
        translatesAutoresizingMaskIntoConstraints = false

        iconView.image = VectorIcons.icon(.document, size: 15, template: true)
        iconView.contentTintColor = RedesignTheme.accent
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

        removeButton.isBordered = false
        removeButton.image = VectorIcons.icon(.close, size: 11, template: true)
        removeButton.contentTintColor = RedesignTheme.textSecondary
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

private final class UploadTagRowView: NSView {
    let checkbox: NSButton
    private let dotView = NSView()
    private let dotColor: NSColor
    private let onToggle: (Bool) -> Void

    init(tag: Tag, isChecked: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        self.dotColor = NSColor.fromHex(tag.color) ?? RedesignTheme.accent
        self.checkbox = NSButton(checkboxWithTitle: tag.name, target: nil, action: nil)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 4
        dotView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dotView)

        checkbox.state = isChecked ? .on : .off
        checkbox.font = NSFont.systemFont(ofSize: 12.5)
        checkbox.target = self
        checkbox.action = #selector(checkboxChanged)
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkbox)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20),

            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.trailingAnchor.constraint(lessThanOrEqualTo: dotView.leadingAnchor, constant: -8),

            dotView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 8),
            dotView.heightAnchor.constraint(equalToConstant: 8)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        dotView.layer?.backgroundColor = RedesignTheme.resolveCGColor(dotColor, for: effectiveAppearance)
    }

    @objc private func checkboxChanged() {
        onToggle(checkbox.state == .on)
    }
}

private final class UploadPrimaryButton: NSButton {
    private var currentLabel: String
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1.0 : 0.45
            applyColors()
        }
    }

    init(title: String) {
        self.currentLabel = title
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 16
        font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateTitle(_ newTitle: String) {
        currentLabel = newTitle
        title = newTitle
        applyColors()
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: max(120, base.width + 26), height: 32)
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
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        let bg = (isHovered && isEnabled) ? RedesignTheme.accentHover : RedesignTheme.accent
        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        attributedTitle = NSAttributedString(
            string: currentLabel,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
    }
}
