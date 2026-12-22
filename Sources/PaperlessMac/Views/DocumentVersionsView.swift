import AppKit
import PaperlessCore

/// Inspector section listing all file versions of a document, ported from
/// `redesign-document-versions` for macOS 10.15+ AppKit.
final class DocumentVersionsView: NSView {
    private let state: AppState

    private var document: PaperlessDocument?
    private var versions: [DocumentVersionInfo] = []
    private var selectedVersionId: Int?
    private var isUploadingVersion: Bool = false
    private var uploadErrorMessage: String?

    var onSelectVersion: ((Int) -> Void)?
    var onVersionsChanged: (([DocumentVersionInfo], Int?) -> Void)?

    private let rootStack = NSStackView()
    private let headerRow = NSStackView()
    private let headingLabel = NSTextField(labelWithString: "Versionen")
    private let countBadge = NSView()
    private let countBadgeLabel = NSTextField(labelWithString: "0")
    private let addButton = PillIconButton(icon: .plus, title: "Neue Version…")

    private let listStack = NSStackView()
    private let emptyHintLabel = NSTextField(wrappingLabelWithString: "Nur die Originalversion vorhanden.")

    private let statusBanner = NSView()
    private let statusSpinner = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let statusDismissButton = NSButton()

    private var rowViews: [VersionRowView] = []
    private var shownList: (versions: [DocumentVersionInfo], selectedID: Int?)?

    init(state: AppState) {
        self.state = state
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Sorts versions newest-first so index 0 is the latest version and `versions.count - idx`
    /// numbers versions starting at 1 for the original root version.
    static func sortNewestFirst(_ input: [DocumentVersionInfo]) -> [DocumentVersionInfo] {
        return input.sorted { lhs, rhs in
            let la = lhs.added ?? ""
            let ra = rhs.added ?? ""
            if la != ra {
                return la > ra
            }
            let lRoot = lhs.isRoot ?? false
            let rRoot = rhs.isRoot ?? false
            if lRoot != rRoot {
                return !lRoot
            }
            return lhs.id > rhs.id
        }
    }

    func configure(
        document: PaperlessDocument,
        versions: [DocumentVersionInfo],
        selectedVersionId: Int?
    ) {
        let sameDoc = (self.document?.id == document.id)
        self.document = document
        if !sameDoc {
            self.isUploadingVersion = false
            self.uploadErrorMessage = nil
        }

        let normalized: [DocumentVersionInfo]
        if versions.isEmpty {
            normalized = [
                DocumentVersionInfo(
                    id: document.id,
                    added: document.added,
                    versionLabel: nil,
                    checksum: document.checksum,
                    isRoot: true
                )
            ]
        } else {
            normalized = Self.sortNewestFirst(versions)
        }

        self.versions = normalized
        self.selectedVersionId = selectedVersionId ?? normalized.first?.id
        rebuildList()
        updateStatusBanner()
    }

    private func setupUI() {
        wantsLayer = true

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 10
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        // Header
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        headingLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        headingLabel.textColor = RedesignTheme.textPrimary

        countBadge.wantsLayer = true
        countBadge.layer?.cornerRadius = 9
        countBadge.translatesAutoresizingMaskIntoConstraints = false
        countBadgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        countBadgeLabel.textColor = RedesignTheme.textSecondary
        countBadgeLabel.alignment = .center
        countBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        countBadge.addSubview(countBadgeLabel)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addButton.target = self
        addButton.action = #selector(addVersionClicked)
        addButton.toolTip = "Neue Dateiversion für dieses Dokument hochladen"

        headerRow.addArrangedSubview(headingLabel)
        headerRow.addArrangedSubview(countBadge)
        headerRow.addArrangedSubview(spacer)
        headerRow.addArrangedSubview(addButton)
        rootStack.addArrangedSubview(headerRow)

        // Version rows list
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(listStack)

        emptyHintLabel.font = NSFont.systemFont(ofSize: 12)
        emptyHintLabel.textColor = RedesignTheme.textTertiary
        emptyHintLabel.isHidden = true
        rootStack.addArrangedSubview(emptyHintLabel)

        // Status / Error Banner
        statusBanner.wantsLayer = true
        statusBanner.layer?.cornerRadius = RedesignTheme.radiusSM
        statusBanner.layer?.borderWidth = 1
        statusBanner.isHidden = true
        statusBanner.translatesAutoresizingMaskIntoConstraints = false

        statusSpinner.style = .spinning
        statusSpinner.controlSize = .small
        statusSpinner.translatesAutoresizingMaskIntoConstraints = false
        statusBanner.addSubview(statusSpinner)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = RedesignTheme.textPrimary
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBanner.addSubview(statusLabel)

        statusDismissButton.isBordered = false
        statusDismissButton.image = VectorIcons.icon(.close, size: 11, template: true)
        statusDismissButton.contentTintColor = RedesignTheme.textSecondary
        statusDismissButton.toolTip = "Schließen"
        statusDismissButton.target = self
        statusDismissButton.action = #selector(dismissStatusClicked)
        statusDismissButton.translatesAutoresizingMaskIntoConstraints = false
        statusBanner.addSubview(statusDismissButton)

        rootStack.addArrangedSubview(statusBanner)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            listStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            statusBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor),

            countBadge.heightAnchor.constraint(equalToConstant: 18),
            countBadgeLabel.leadingAnchor.constraint(equalTo: countBadge.leadingAnchor, constant: 6),
            countBadgeLabel.trailingAnchor.constraint(equalTo: countBadge.trailingAnchor, constant: -6),
            countBadgeLabel.centerYAnchor.constraint(equalTo: countBadge.centerYAnchor),

            addButton.heightAnchor.constraint(equalToConstant: 28),

            statusSpinner.leadingAnchor.constraint(equalTo: statusBanner.leadingAnchor, constant: 10),
            statusSpinner.centerYAnchor.constraint(equalTo: statusBanner.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: statusSpinner.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: statusDismissButton.leadingAnchor, constant: -6),
            statusLabel.topAnchor.constraint(equalTo: statusBanner.topAnchor, constant: 8),
            statusLabel.bottomAnchor.constraint(equalTo: statusBanner.bottomAnchor, constant: -8),

            statusDismissButton.trailingAnchor.constraint(equalTo: statusBanner.trailingAnchor, constant: -8),
            statusDismissButton.centerYAnchor.constraint(equalTo: statusBanner.centerYAnchor),
            statusDismissButton.widthAnchor.constraint(equalToConstant: 20),
            statusDismissButton.heightAnchor.constraint(equalToConstant: 20)
        ])

        applyColors()
    }

    private func rebuildList() {
        if let shown = shownList, shown.versions == versions, shown.selectedID == selectedVersionId { return }
        shownList = (versions, selectedVersionId)
        for sub in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        rowViews.removeAll()

        countBadgeLabel.stringValue = "\(versions.count)"
        countBadge.isHidden = versions.isEmpty

        let total = versions.count
        for (idx, version) in versions.enumerated() {
            let versionNumber = total - idx
            let isLatest = (idx == 0)
            let isSelected = (version.id == selectedVersionId)
            let canDelete = (version.isRoot != true) && (total > 1)

            let row = VersionRowView(
                version: version,
                versionNumber: versionNumber,
                isLatest: isLatest,
                isSelected: isSelected,
                canDelete: canDelete,
                onSelect: { [weak self] in
                    self?.handleSelectVersion(version.id)
                },
                onRename: { [weak self] in
                    self?.promptRenameVersion(version, versionNumber: versionNumber)
                },
                onDelete: { [weak self] in
                    self?.confirmDeleteVersion(version, versionNumber: versionNumber)
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            rowViews.append(row)
        }

        emptyHintLabel.isHidden = versions.count > 1
    }

    private func updateStatusBanner() {
        addButton.isEnabled = !isUploadingVersion
        if isUploadingVersion {
            statusBanner.isHidden = false
            statusSpinner.isHidden = false
            statusSpinner.startAnimation(nil)
            statusDismissButton.isHidden = true
            statusLabel.stringValue = "Neue Version wird hochgeladen …"
            statusLabel.textColor = RedesignTheme.textPrimary
        } else if let err = uploadErrorMessage {
            statusBanner.isHidden = false
            statusSpinner.stopAnimation(nil)
            statusSpinner.isHidden = true
            statusDismissButton.isHidden = false
            statusLabel.stringValue = err
            statusLabel.textColor = RedesignTheme.danger
        } else {
            statusSpinner.stopAnimation(nil)
            statusBanner.isHidden = true
        }
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        countBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        if uploadErrorMessage != nil && !isUploadingVersion {
            statusBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
            statusBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
        } else {
            statusBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            statusBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.25), for: appearance)
        }
    }

    // MARK: - Actions

    private func handleSelectVersion(_ versionId: Int) {
        selectedVersionId = versionId
        rebuildList()
        onSelectVersion?(versionId)
    }

    @objc private func dismissStatusClicked() {
        uploadErrorMessage = nil
        updateStatusBanner()
    }

    @objc private func addVersionClicked() {
        guard let doc = document, !isUploadingVersion else { return }

        let alert = NSAlert()
        alert.messageText = "Neue Version hochladen"
        alert.informativeText = "Gib optional eine Bezeichnung für die neue Version an und wähle anschließend die Datei aus."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Datei auswählen…")
        alert.addButton(withTitle: "Abbrechen")

        let labelField = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
        labelField.placeholderString = "Optional, z. B. „unterschrieben“"
        alert.accessoryView = labelField

        let runOpenPanel: (String?) -> Void = { [weak self] label in
            self?.presentVersionFilePicker(for: doc, versionLabel: label)
        }

        if let win = window {
            alert.beginSheetModal(for: win) { response in
                guard response == .alertFirstButtonReturn else { return }
                let trimmed = labelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                runOpenPanel(trimmed.isEmpty ? nil : trimmed)
            }
        } else {
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                let trimmed = labelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                runOpenPanel(trimmed.isEmpty ? nil : trimmed)
            }
        }
    }

    private func presentVersionFilePicker(for doc: PaperlessDocument, versionLabel: String?) {
        let panel = NSOpenPanel()
        panel.title = "Datei für neue Version wählen"
        panel.prompt = "Hochladen"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedFileTypes = ["pdf", "png", "jpg", "jpeg", "tiff", "tif", "txt", "webp"]

        let handleSelection: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self, response == .OK, let fileURL = panel.url else { return }
            self.uploadVersionFile(fileURL, for: doc, versionLabel: versionLabel)
        }

        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handleSelection)
        } else {
            handleSelection(panel.runModal())
        }
    }

    private func uploadVersionFile(_ fileURL: URL, for doc: PaperlessDocument, versionLabel: String?) {
        isUploadingVersion = true
        uploadErrorMessage = nil
        updateStatusBanner()

        let state = self.state
        // A large scan on a network drive would otherwise block the window.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = try? Data(contentsOf: fileURL)
            DispatchQueue.main.async {
                guard let data = data else {
                    guard let self = self, self.document?.id == doc.id else { return }
                    self.isUploadingVersion = false
                    self.uploadErrorMessage = "Datei konnte nicht gelesen werden."
                    self.updateStatusBanner()
                    return
                }
                state.uploadDocumentVersion(
                    documentId: doc.id,
                    data: data,
                    fileName: fileURL.lastPathComponent,
                    mimeType: mimeTypeForFileExtension(fileURL.pathExtension),
                    versionLabel: versionLabel
                ) { [weak self] result in
                    self?.finishVersionUpload(result.map { _ in () }, for: doc)
                }
            }
        }
    }

    private func finishVersionUpload(_ result: Result<Void, PaperlessAPIError>, for doc: PaperlessDocument) {
        guard document?.id == doc.id else { return }
        isUploadingVersion = false
        switch result {
        case .success:
            uploadErrorMessage = nil
            updateStatusBanner()
            state.showToast("Neue Version hochgeladen.")
            reloadVersions(for: doc, selectLatest: true)
        case .failure(let error):
            uploadErrorMessage = error.userMessage
            updateStatusBanner()
            state.showToast(error.userMessage, isError: true)
        }
    }

    private func promptRenameVersion(_ version: DocumentVersionInfo, versionNumber: Int) {
        guard let doc = document else { return }

        let alert = NSAlert()
        alert.messageText = "Version \(versionNumber) umbenennen"
        alert.informativeText = "Gib eine neue Bezeichnung für diese Version ein (leer lassen zum Entfernen)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Speichern")
        alert.addButton(withTitle: "Abbrechen")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
        input.stringValue = version.versionLabel ?? ""
        input.placeholderString = "Bezeichnung"
        alert.accessoryView = input

        let commit: (String) -> Void = { [weak self] raw in
            guard let self = self else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let newLabel: String? = trimmed.isEmpty ? nil : trimmed
            self.state.renameDocumentVersion(
                rootDocumentId: doc.id,
                versionId: version.id,
                versionLabel: newLabel
            ) { [weak self] result in
                guard let self = self, self.document?.id == doc.id else { return }
                switch result {
                case .success(let updatedInfo):
                    self.versions = self.versions.map { $0.id == updatedInfo.id ? updatedInfo : $0 }
                    self.rebuildList()
                    self.state.showToast("Versionsbezeichnung gespeichert.")
                    self.onVersionsChanged?(self.versions, self.selectedVersionId)
                case .failure(let error):
                    self.state.showToast(error.userMessage, isError: true)
                }
            }
        }

        if let win = window {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn {
                    commit(input.stringValue)
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            commit(input.stringValue)
        }
    }

    private func confirmDeleteVersion(_ version: DocumentVersionInfo, versionNumber: Int) {
        guard let doc = document, version.isRoot != true else { return }

        let alert = NSAlert()
        alert.messageText = "Version \(versionNumber) löschen?"
        let labelInfo = version.versionLabel.map { " („\($0)“)" } ?? ""
        alert.informativeText = "Version \(versionNumber)\(labelInfo) wird dauerhaft entfernt. Die übrigen Versionen bleiben erhalten."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Löschen")
        alert.addButton(withTitle: "Abbrechen")

        let executeDelete: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.state.deleteDocumentVersion(rootDocumentId: doc.id, versionId: version.id) { [weak self] result in
                guard let self = self, self.document?.id == doc.id else { return }
                switch result {
                case .success(let deleteResp):
                    self.state.showToast("Version \(versionNumber) gelöscht.")
                    let nextSelection = (self.selectedVersionId == version.id)
                        ? deleteResp.currentVersionId
                        : self.selectedVersionId
                    self.reloadVersions(for: doc, selectLatest: false, preferredVersionId: nextSelection)
                case .failure(let error):
                    self.state.showToast(error.userMessage, isError: true)
                }
            }
        }

        if let win = window {
            alert.beginSheetModal(for: win) { response in
                if response == .alertFirstButtonReturn {
                    executeDelete()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            executeDelete()
        }
    }

    private func reloadVersions(
        for doc: PaperlessDocument,
        selectLatest: Bool,
        preferredVersionId: Int? = nil
    ) {
        state.fetchDocumentVersions(id: doc.id) { [weak self] result in
            guard let self = self, self.document?.id == doc.id else { return }
            if case .success(let fetched) = result {
                let sorted = Self.sortNewestFirst(fetched)
                self.versions = sorted
                let nextId: Int?
                if selectLatest {
                    nextId = sorted.first?.id
                } else if let pref = preferredVersionId, sorted.contains(where: { $0.id == pref }) {
                    nextId = pref
                } else {
                    nextId = sorted.first?.id
                }
                self.selectedVersionId = nextId
                self.rebuildList()
                self.onVersionsChanged?(sorted, nextId)
            }
        }
    }
}

// MARK: - Version Row View (No NSVisualEffectView)

private final class VersionRowView: NSView {
    private let version: DocumentVersionInfo
    private let isLatest: Bool
    private let isSelected: Bool
    private let canDelete: Bool
    private let onSelect: () -> Void
    private let onRename: () -> Void
    private let onDelete: () -> Void

    private let radioOuter = NSView()
    private let radioInner = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let currentBadge = NSView()
    private let currentBadgeLabel = NSTextField(labelWithString: "Aktuell")
    private let rootBadge = NSView()
    private let rootBadgeLabel = NSTextField(labelWithString: "Original")
    private let versionLabelField = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let renameButton = NSButton()
    private let deleteButton = NSButton()

    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(
        version: DocumentVersionInfo,
        versionNumber: Int,
        isLatest: Bool,
        isSelected: Bool,
        canDelete: Bool,
        onSelect: @escaping () -> Void,
        onRename: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.version = version
        self.isLatest = isLatest
        self.isSelected = isSelected
        self.canDelete = canDelete
        self.onSelect = onSelect
        self.onRename = onRename
        self.onDelete = onDelete
        super.init(frame: .zero)
        setup(versionNumber: versionNumber)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup(versionNumber: Int) {
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1

        // Radio indicator
        radioOuter.wantsLayer = true
        radioOuter.layer?.cornerRadius = 7
        radioOuter.layer?.borderWidth = 1.5
        radioOuter.translatesAutoresizingMaskIntoConstraints = false
        addSubview(radioOuter)

        radioInner.wantsLayer = true
        radioInner.layer?.cornerRadius = 3.5
        radioInner.isHidden = !isSelected
        radioInner.translatesAutoresizingMaskIntoConstraints = false
        radioOuter.addSubview(radioInner)

        // Content stack
        let contentStack = NSStackView()
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 3
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        let titleRow = NSStackView()
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 5

        titleLabel.stringValue = "Version \(versionNumber)"
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleRow.addArrangedSubview(titleLabel)

        if isLatest {
            configureBadge(currentBadge, label: currentBadgeLabel, textColor: RedesignTheme.accentText)
            titleRow.addArrangedSubview(currentBadge)
        }

        if version.isRoot == true {
            configureBadge(rootBadge, label: rootBadgeLabel, textColor: RedesignTheme.textSecondary)
            titleRow.addArrangedSubview(rootBadge)
        }
        contentStack.addArrangedSubview(titleRow)

        if let labelText = version.versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !labelText.isEmpty {
            versionLabelField.stringValue = labelText
            versionLabelField.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            versionLabelField.textColor = RedesignTheme.textPrimary
            versionLabelField.lineBreakMode = .byTruncatingTail
            contentStack.addArrangedSubview(versionLabelField)
        }

        var metaParts: [String] = []
        if let added = version.added, !added.isEmpty {
            metaParts.append(DateFormatting.formatMediumGermanDate(added))
        }
        if let checksum = version.checksum, !checksum.isEmpty {
            metaParts.append(String(checksum.prefix(8)))
        }
        metaLabel.stringValue = metaParts.joined(separator: " · ")
        metaLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = RedesignTheme.textTertiary
        contentStack.addArrangedSubview(metaLabel)

        // Inline action buttons
        let actionsStack = NSStackView()
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 2
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionsStack)

        renameButton.isBordered = false
        renameButton.image = VectorIcons.icon(.edit, size: 12, template: true)
        renameButton.contentTintColor = RedesignTheme.textSecondary
        renameButton.toolTip = "Bezeichnung bearbeiten"
        renameButton.target = self
        renameButton.action = #selector(renameClicked)
        renameButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            renameButton.widthAnchor.constraint(equalToConstant: 24),
            renameButton.heightAnchor.constraint(equalToConstant: 24)
        ])
        actionsStack.addArrangedSubview(renameButton)

        if canDelete {
            deleteButton.isBordered = false
            deleteButton.image = VectorIcons.icon(.trash, size: 12, template: true)
            deleteButton.contentTintColor = RedesignTheme.danger
            deleteButton.toolTip = "Version löschen"
            deleteButton.target = self
            deleteButton.action = #selector(deleteClicked)
            deleteButton.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                deleteButton.widthAnchor.constraint(equalToConstant: 24),
                deleteButton.heightAnchor.constraint(equalToConstant: 24)
            ])
            actionsStack.addArrangedSubview(deleteButton)
        }

        NSLayoutConstraint.activate([
            radioOuter.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            radioOuter.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            radioOuter.widthAnchor.constraint(equalToConstant: 14),
            radioOuter.heightAnchor.constraint(equalToConstant: 14),

            radioInner.centerXAnchor.constraint(equalTo: radioOuter.centerXAnchor),
            radioInner.centerYAnchor.constraint(equalTo: radioOuter.centerYAnchor),
            radioInner.widthAnchor.constraint(equalToConstant: 7),
            radioInner.heightAnchor.constraint(equalToConstant: 7),

            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            contentStack.leadingAnchor.constraint(equalTo: radioOuter.trailingAnchor, constant: 9),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -6),

            actionsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actionsStack.topAnchor.constraint(equalTo: topAnchor, constant: 8)
        ])

        applyColors()
    }

    private func configureBadge(_ container: NSView, label: NSTextField, textColor: NSColor) {
        container.wantsLayer = true
        container.layer?.cornerRadius = 7
        container.translatesAutoresizingMaskIntoConstraints = false

        label.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        label.textColor = textColor
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -5),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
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

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        let renamePoint = renameButton.convert(event.locationInWindow, from: nil)
        if renameButton.bounds.contains(renamePoint) { return }
        if canDelete {
            let deletePoint = deleteButton.convert(event.locationInWindow, from: nil)
            if deleteButton.bounds.contains(deletePoint) { return }
        }
        onSelect()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isSelected {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.45), for: appearance)
            radioOuter.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
            radioInner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        } else {
            let bg = isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface
            layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            radioOuter.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderStrong, for: appearance)
            radioInner.layer?.backgroundColor = NSColor.clear.cgColor
        }

        currentBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
        rootBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
    }

    @objc private func renameClicked() { onRename() }
    @objc private func deleteClicked() { onDelete() }
}
