import AppKit
import QuartzCore
import PaperlessCore

/// Floating frosted-glass bulk action bar anchored at the bottom of the document list,
/// closely matching `bulk-editor.component.html` from the Paperless redesign.
final class BulkActionBarView: PresentableView {
    private let state: AppState
    private let hostWindowProvider: () -> NSWindow?

    private static let height: CGFloat = 52
    private let surface = FloatingSurfaceView(kind: .bar, shadow: .floating, cornerRadius: BulkActionBarView.height / 2)

    private let contentStack = NSStackView()
    private let countLabel = NSTextField(labelWithString: "0 ausgewählt")
    private let selectAllButton = NSButton()
    private let leftDivider = NSView()
    private let rightDivider = NSView()

    private let tagsButton = BulkActionButton(style: .ghost, icon: .tag, title: "Tags")
    private let correspondentButton = BulkActionButton(style: .ghost, icon: .person, title: "Korrespondent")
    private let documentTypeButton = BulkActionButton(style: .ghost, icon: .document, title: "Dokumenttyp")
    private let mergeButton = BulkActionButton(style: .primary, icon: .merge, title: "Zusammenführen")
    private let downloadButton = BulkActionButton(style: .ghost, icon: .exportFile, title: "Herunterladen")
    private let trashButton = BulkActionButton(style: .danger, icon: .trash, title: "Papierkorb")
    private let moreButton = BulkActionButton(style: .iconCircle, icon: .more, title: nil)
    private let closeButton = BulkActionButton(style: .iconCircle, icon: .close, title: nil)

    private var isBusy: Bool = false

    init(state: AppState, hostWindowProvider: @escaping () -> NSWindow?) {
        self.state = state
        self.hostWindowProvider = hostWindowProvider
        super.init(frame: .zero)
        setup()
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Public API

    /// Narrow windows show the taxonomy actions as icons (their tooltips keep the names).
    func updateCompactMode(availableWidth: CGFloat) {
        let compact = availableWidth < 960
        for button in [tagsButton, correspondentButton, documentTypeButton] {
            button.showsIconOnly = compact
        }
    }

    func refresh() {
        let count = state.selectedDocumentIDs.count
        countLabel.setText("\(count) ausgewählt")

        let hasSelection = count > 0 && !isBusy
        for button in [
            tagsButton, correspondentButton, documentTypeButton, moreButton, downloadButton, trashButton
        ] {
            setEnabled(button, hasSelection)
        }
        setEnabled(mergeButton, count >= 2 && !isBusy)
        setEnabled(closeButton, !isBusy)
        setEnabled(selectAllButton, !isBusy && !state.documents.isEmpty)
    }

    private func setEnabled(_ button: NSButton, _ isEnabled: Bool) {
        if button.isEnabled != isEnabled { button.isEnabled = isEnabled }
    }

    // MARK: - Setup & Appearance

    private func setup() {
        wantsLayer = true
        layer?.masksToBounds = false

        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 6
        contentStack.edgeInsets = NSEdgeInsets(top: 6, left: 20, bottom: 6, right: 11)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        surface.glass.addSubview(contentStack)

        // Left summary stack (count + select all link)
        let summaryStack = NSStackView()
        summaryStack.orientation = .vertical
        summaryStack.alignment = .leading
        summaryStack.spacing = 1
        summaryStack.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .bold)
        countLabel.textColor = RedesignTheme.textPrimary
        summaryStack.addArrangedSubview(countLabel)

        selectAllButton.isBordered = false
        selectAllButton.attributedTitle = NSAttributedString(
            string: "Alle auswählen",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: RedesignTheme.accentOnGlass
            ]
        )
        selectAllButton.target = self
        selectAllButton.action = #selector(selectAllClicked)
        selectAllButton.setAccessibilityLabel("Alle auswählen")
        summaryStack.addArrangedSubview(selectAllButton)

        contentStack.addArrangedSubview(summaryStack)
        contentStack.setCustomSpacing(8, after: summaryStack)

        // Left divider
        configureDivider(leftDivider)
        contentStack.addArrangedSubview(leftDivider)

        // Action buttons (L8: Speicherpfad moved to `…` menu; `…` sits behind Papierkorb)
        tagsButton.toolTip = "Tags hinzufügen oder entfernen"
        tagsButton.target = self
        tagsButton.action = #selector(tagsClicked(_:))
        contentStack.addArrangedSubview(tagsButton)

        correspondentButton.toolTip = "Korrespondent zuweisen"
        correspondentButton.target = self
        correspondentButton.action = #selector(correspondentClicked(_:))
        contentStack.addArrangedSubview(correspondentButton)

        documentTypeButton.toolTip = "Dokumenttyp zuweisen"
        documentTypeButton.target = self
        documentTypeButton.action = #selector(documentTypeClicked(_:))
        contentStack.addArrangedSubview(documentTypeButton)

        mergeButton.toolTip = "Ausgewählte Dokumente zusammenführen"
        mergeButton.target = self
        mergeButton.action = #selector(mergeClicked)
        contentStack.addArrangedSubview(mergeButton)

        downloadButton.showsIconOnly = true
        downloadButton.toolTip = "Herunterladen…"
        downloadButton.target = self
        downloadButton.action = #selector(downloadClicked)
        contentStack.addArrangedSubview(downloadButton)

        trashButton.toolTip = "In den Papierkorb verschieben"
        trashButton.target = self
        trashButton.action = #selector(trashClicked)
        contentStack.addArrangedSubview(trashButton)

        moreButton.toolTip = "Weitere Aktionen (Eigene Felder, Posteingang, Speicherpfad, Drehen, OCR, Versionen)"
        moreButton.setAccessibilityLabel("Weitere Aktionen")
        moreButton.target = self
        moreButton.action = #selector(moreClicked(_:))
        contentStack.addArrangedSubview(moreButton)

        // Right divider
        configureDivider(rightDivider)
        contentStack.addArrangedSubview(rightDivider)

        closeButton.toolTip = "Auswahl aufheben"
        closeButton.setAccessibilityLabel("Auswahl aufheben")
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        contentStack.addArrangedSubview(closeButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),

            // The buttons give the bar its width; the glass only follows.
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        applyColors()
    }

    private func configureDivider(_ divider: NSView) {
        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let dividerColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        leftDivider.layer?.backgroundColor = dividerColor
        rightDivider.layer?.backgroundColor = dividerColor
    }

    // MARK: - Actions

    @objc private func selectAllClicked() {
        state.selectAllLoadedDocuments()
    }

    @objc private func closeClicked() {
        state.setSelectionMode(false)
    }

    @objc private func tagsClicked(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let addRoot = NSMenuItem(title: "Tag hinzufügen", action: nil, keyEquivalent: "")
        let addSubmenu = NSMenu()
        addSubmenu.autoenablesItems = false

        let removeRoot = NSMenuItem(title: "Tag entfernen", action: nil, keyEquivalent: "")
        let removeSubmenu = NSMenu()
        removeSubmenu.autoenablesItems = false

        if state.tags.isEmpty {
            let emptyAdd = NSMenuItem(title: "Keine Tags vorhanden", action: nil, keyEquivalent: "")
            emptyAdd.isEnabled = false
            addSubmenu.addItem(emptyAdd)

            let emptyRemove = NSMenuItem(title: "Keine Tags vorhanden", action: nil, keyEquivalent: "")
            emptyRemove.isEnabled = false
            removeSubmenu.addItem(emptyRemove)
        } else {
            for tag in state.tags {
                let swatch = colorDotImage(NSColor.fromHex(tag.color) ?? RedesignTheme.accent)

                let addItem = makeActionMenuItem(title: tag.name, image: swatch) { [weak self] in
                    self?.runBulkEdit(
                        method: .addTag,
                        parameters: ["tag": .int(tag.id)],
                        successMessage: "Tag „\(tag.name)“ hinzugefügt."
                    )
                }
                addSubmenu.addItem(addItem)

                let removeItem = makeActionMenuItem(title: tag.name, image: swatch) { [weak self] in
                    self?.runBulkEdit(
                        method: .removeTag,
                        parameters: ["tag": .int(tag.id)],
                        successMessage: "Tag „\(tag.name)“ entfernt."
                    )
                }
                removeSubmenu.addItem(removeItem)
            }
        }

        addRoot.submenu = addSubmenu
        removeRoot.submenu = removeSubmenu
        menu.addItem(addRoot)
        menu.addItem(removeRoot)

        popupMenu(menu, relativeTo: sender)
    }

    @objc private func correspondentClicked(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let clearItem = makeActionMenuItem(title: "Kein Korrespondent") { [weak self] in
            self?.runBulkEdit(
                method: .setCorrespondent,
                parameters: ["correspondent": .null],
                successMessage: "Korrespondent entfernt."
            )
        }
        menu.addItem(clearItem)

        if !state.correspondents.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for corr in state.correspondents {
                let dot = colorDotImage(RedesignTheme.correspondentColor(for: corr.id))
                let item = makeActionMenuItem(title: corr.name, image: dot) { [weak self] in
                    self?.runBulkEdit(
                        method: .setCorrespondent,
                        parameters: ["correspondent": .int(corr.id)],
                        successMessage: "Korrespondent „\(corr.name)“ gesetzt."
                    )
                }
                menu.addItem(item)
            }
        }

        popupMenu(menu, relativeTo: sender)
    }

    @objc private func documentTypeClicked(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let clearItem = makeActionMenuItem(title: "Kein Dokumenttyp") { [weak self] in
            self?.runBulkEdit(
                method: .setDocumentType,
                parameters: ["document_type": .null],
                successMessage: "Dokumenttyp entfernt."
            )
        }
        menu.addItem(clearItem)

        if !state.documentTypes.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for docType in state.documentTypes {
                let item = makeActionMenuItem(title: docType.name) { [weak self] in
                    self?.runBulkEdit(
                        method: .setDocumentType,
                        parameters: ["document_type": .int(docType.id)],
                        successMessage: "Dokumenttyp „\(docType.name)“ gesetzt."
                    )
                }
                menu.addItem(item)
            }
        }

        popupMenu(menu, relativeTo: sender)
    }

    private func buildStoragePathSubmenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let clearItem = makeActionMenuItem(title: "Kein Speicherpfad") { [weak self] in
            self?.runBulkEdit(
                method: .setStoragePath,
                parameters: ["storage_path": .null],
                successMessage: "Speicherpfad entfernt."
            )
        }
        menu.addItem(clearItem)

        if !state.storagePaths.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for path in state.storagePaths {
                let item = makeActionMenuItem(title: path.name) { [weak self] in
                    self?.runBulkEdit(
                        method: .setStoragePath,
                        parameters: ["storage_path": .int(path.id)],
                        successMessage: "Speicherpfad „\(path.name)“ gesetzt."
                    )
                }
                menu.addItem(item)
            }
        }

        return menu
    }

    @objc private func mergeClicked() { openMergeDialog() }

    @discardableResult
    func openMergeDialog() -> MergeDialogController? {
        let documents = state.selectedDocumentsInListOrder
        guard documents.count >= 2 else { return nil }
        return MergeDialogController.open(documents, state: state, in: hostWindowProvider() ?? window)
    }

    private var documentActions: DocumentActions { state.documentActions }

    @objc private func downloadClicked() {
        documentActions.download(documentActions.selection, in: hostWindowProvider() ?? window)
    }

    private func editCustomFields() {
        documentActions.editCustomFields(of: documentActions.selection, in: hostWindowProvider() ?? window)
    }

    @objc private func moreClicked(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let count = state.selectedDocumentIDs.count

        if hasInboxDocuments {
            let inboxIcon = VectorIcons.icon(.inbox, size: 13, template: true)
            menu.addItem(makeActionMenuItem(title: "Aus dem Posteingang nehmen", image: inboxIcon) { [weak self] in
                self?.takeOutOfInbox()
            })
            menu.addItem(NSMenuItem.separator())
        }

        let fieldsIcon = VectorIcons.icon(.edit, size: 13, template: true)
        menu.addItem(makeActionMenuItem(title: "Eigene Felder…", image: fieldsIcon) { [weak self] in self?.editCustomFields() })

        // L8: Storage Path moved into the overflow menu.
        let storageRoot = NSMenuItem(title: "Speicherpfad", action: nil, keyEquivalent: "")
        storageRoot.image = VectorIcons.icon(.folder, size: 13, template: true)
        storageRoot.submenu = buildStoragePathSubmenu()
        menu.addItem(storageRoot)

        menu.addItem(NSMenuItem.separator())

        let downloadIcon = VectorIcons.icon(.exportFile, size: 13, template: true)
        menu.addItem(makeActionMenuItem(title: "Herunterladen…", image: downloadIcon) { [weak self] in self?.downloadClicked() })

        menu.addItem(NSMenuItem.separator())

        let rotateIcon = VectorIcons.icon(.rotateRight, size: 13, template: true)
        menu.addItem(makeActionMenuItem(title: "Um 90° im Uhrzeigersinn drehen", image: rotateIcon) { [weak self] in
            self?.runBulkRotate(degrees: 90, label: "90° im Uhrzeigersinn")
        })
        menu.addItem(makeActionMenuItem(title: "Um 180° drehen", image: rotateIcon) { [weak self] in
            self?.runBulkRotate(degrees: 180, label: "180°")
        })
        menu.addItem(makeActionMenuItem(title: "Um 90° gegen Uhrzeigersinn drehen", image: rotateIcon) { [weak self] in
            self?.runBulkRotate(degrees: 270, label: "90° gegen Uhrzeigersinn")
        })

        menu.addItem(NSMenuItem.separator())

        let ocrIcon = VectorIcons.icon(.refresh, size: 13, template: true)
        menu.addItem(makeActionMenuItem(title: "Neu verarbeiten (OCR)", image: ocrIcon) { [weak self] in
            self?.runBulkReprocess()
        })

        menu.addItem(NSMenuItem.separator())

        let versionsIcon = VectorIcons.icon(.layers, size: 13, template: true)
        let versionsItem = makeActionMenuItem(title: "Als Versionen zusammenführen…", image: versionsIcon) { [weak self] in
            self?.showMergeAsVersionsDialog()
        }
        versionsItem.isEnabled = (count >= 2 && !isBusy)
        menu.addItem(versionsItem)

        popupMenu(menu, relativeTo: sender)
    }

    private var hasInboxDocuments: Bool { state.selectedDocumentsInListOrder.contains(where: state.inboxTags.contain) }

    func takeOutOfInbox() {
        let documents = state.selectedDocumentsInListOrder
        guard hasInboxDocuments else { return }
        // The server turns down the whole selection because of a single one.
        if let locked = documents.first(where: { $0.isReadOnly }) {
            state.showToast("„\(locked.displayTitle)“ darfst du nur ansehen. Nimm es aus der Auswahl.", isError: true)
            return
        }
        let count = documents.filter(state.inboxTags.contain).count
        runBulkEdit(
            method: .modifyTags, parameters: state.inboxTags.bulkRemoval,
            successMessage: count == 1 ? "1 Dokument aus dem Posteingang genommen." : "\(count) Dokumente aus dem Posteingang genommen."
        )
    }

    @objc private func trashClicked() {
        let count = state.selectedDocumentIDs.count
        guard count > 0 else { return }

        let plural = count == 1 ? "1 Dokument" : "\(count) Dokumente"
        ask(ConfirmDialog.Question(
            title: "In den Papierkorb verschieben?",
            message: "Möchtest du \(plural) in den Papierkorb verschieben? Du kannst sie dort wiederherstellen.",
            confirmTitle: "In den Papierkorb", isDestructive: true
        )) { [weak self] in
            guard let self = self else { return }
            self.setBusy(true)
            let done = "\(plural) in den Papierkorb verschoben."
            self.state.performBulkDelete(done: done) { [weak self] result in
                guard let self = self else { return }
                self.setBusy(false)
                switch result {
                case .success:
                    self.tellAccepted("\(plural) \(count == 1 ? "wird" : "werden") in den Papierkorb verschoben …", done: done)
                case .failure(let error):
                    self.state.showToast(error.userMessage, isError: true)
                }
            }
        }
    }

    // MARK: - Bulk Execution Helpers

    private func runBulkEdit(
        method: DocumentBulkEditMethod,
        parameters: [String: AnyCodableValue],
        successMessage: String
    ) {
        guard !state.selectedDocumentIDs.isEmpty else { return }
        setBusy(true)
        state.performBulkEdit(method: method, parameters: parameters, done: successMessage) { [weak self] result in
            guard let self = self else { return }
            self.setBusy(false)
            switch result {
            case .success:
                self.tellAccepted("Die Änderung wird übernommen …", done: successMessage)
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    private func runBulkRotate(degrees: Int, label: String) {
        let count = state.selectedDocumentIDs.count
        guard count > 0 else { return }
        let plural = count == 1 ? "1 Dokument wird" : "\(count) Dokumente werden"
        setBusy(true)
        state.performBulkRotate(degrees: degrees) { [weak self] result in
            guard let self = self else { return }
            self.setBusy(false)
            switch result {
            case .success:
                self.state.showToast("\(plural) um \(label) gedreht.")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    private func runBulkReprocess() {
        let count = state.selectedDocumentIDs.count
        guard count > 0 else { return }
        let plural = count == 1 ? "1 Dokument wird" : "\(count) Dokumente werden"
        setBusy(true)
        state.performBulkReprocess { [weak self] result in
            guard let self = self else { return }
            self.setBusy(false)
            switch result {
            case .success:
                self.state.showToast("\(plural) neu verarbeitet (OCR).")
            case .failure(let error):
                self.state.showToast(error.userMessage, isError: true)
            }
        }
    }

    private func showMergeAsVersionsDialog() {
        let docs = selectedDocumentsOrdered()
        guard docs.count >= 2 else { return }

        let root = ChoiceButton(style: .pill, placeholder: "Dokument wählen", allowsEmpty: false, accessibilityLabel: "Hauptdokument")
        root.show(docs.map { ChoiceEntry(id: $0.id, title: "\($0.title) (#\($0.id))") }, selectedID: docs[0].id)
        let name = TextValueView(
            placeholder: "Optional, z. B. „unterschriebene Fassung“", accessibilityLabel: "Bezeichnung der Version", style: .pill
        )
        ask(
            ConfirmDialog.Question(
                title: "Als Versionen zusammenführen",
                message: "Wähle das Hauptdokument. Die übrigen \(docs.count - 1) Dokumente werden als Versionen angehängt.",
                confirmTitle: "Zusammenführen"
            ),
            contents: ConfirmContents(rows: [
                DialogView.labeled("Hauptdokument", root), DialogView.labeled("Bezeichnung der Version", name)
            ])
        ) { [weak self] in
            guard let self = self, let rootId = root.selectedID else { return }
            let rawLabel = name.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let versionLabel = rawLabel.isEmpty ? nil : String(rawLabel.prefix(64))

            self.setBusy(true)
            let done = "Dokumente als Versionen zusammengeführt."
            self.state.performBulkMergeAsVersions(rootDocumentId: rootId, versionLabel: versionLabel, done: done) { [weak self] result in
                guard let self = self else { return }
                self.setBusy(false)
                switch result {
                case .success:
                    self.tellAccepted("Dokumente werden als Versionen zusammengeführt …", done: done)
                case .failure(let error):
                    self.state.showToast(error.userMessage, isError: true)
                }
            }
        }
    }

    // MARK: - Helpers

    /// The server has only accepted the action so far; `AppState` tells when it is done.
    private func tellAccepted(_ running: String, done: String) {
        state.showToast(state.isDemoMode ? done : running)
    }

    private func setBusy(_ busy: Bool) {
        isBusy = busy
        refresh()
    }

    /// Oldest first, which is the order of versions.
    private func selectedDocumentsOrdered() -> [(id: Int, title: String)] {
        selectedDocuments(state.selectedDocumentIDs.sorted())
    }

    private func selectedDocuments(_ ids: [Int]) -> [(id: Int, title: String)] {
        var docByID: [Int: PaperlessDocument] = [:]
        for doc in state.documents {
            docByID[doc.id] = doc
        }
        return ids.map { id in
            (id: id, title: docByID[id]?.displayTitle ?? "Dokument #\(id)")
        }
    }

    private func ask(_ question: ConfirmDialog.Question, contents: ConfirmContents? = nil, onConfirm: @escaping () -> Void) {
        let selection = state.selectedDocumentIDs
        ConfirmDialog.ask(question, contents: contents, in: hostWindowProvider() ?? window) { [state] answer in
            guard answer == .confirm else { return }
            // The list may have been loaded again: what is no longer in it is no longer selected either.
            guard state.selectedDocumentIDs == selection else {
                state.showToast("Die Auswahl hat sich inzwischen geändert. Bitte sieh sie dir noch einmal an.", isError: true)
                return
            }
            onConfirm()
        }
    }

    private func popupMenu(_ menu: NSMenu, relativeTo button: NSButton) {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 6), in: button)
        if let bulkBtn = button as? BulkActionButton {
            bulkBtn.clearHover()
        }
    }

    private func makeActionMenuItem(
        title: String,
        image: NSImage? = nil,
        handler: @escaping () -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuClosureItem(_:)), keyEquivalent: "")
        item.target = self
        item.image = image
        item.representedObject = BulkMenuActionBox(handler)
        return item
    }

    @objc private func handleMenuClosureItem(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? BulkMenuActionBox else { return }
        box.handler()
    }

    private func colorDotImage(_ color: NSColor) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            path.fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

// MARK: - Internal Helpers

private final class BulkMenuActionBox: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }
}

private final class BulkActionButton: RingButton {
    enum Style {
        case ghost
        case primary
        case danger
        case iconCircle
    }

    private let style: Style
    private let rawTitle: String?
    private var isHovered = false
    private var tracking: NSTrackingArea?

    var showsIconOnly = false {
        didSet {
            guard showsIconOnly != oldValue else { return }
            applyColors()
            invalidateIntrinsicContentSize()
        }
    }

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1.0 : 0.45
            applyColors()
        }
    }

    init(style: Style, icon: VectorIcons.Name, title: String?) {
        self.style = style
        self.rawTitle = title
        super.init(frame: .zero)

        isBordered = false
        wantsLayer = true
        imageHugsTitle = true

        switch style {
        case .ghost:
            layer?.cornerRadius = 16
        case .primary:
            layer?.cornerRadius = 17
        case .danger:
            layer?.cornerRadius = 17
        case .iconCircle:
            layer?.cornerRadius = 15
        }

        let iconSize: CGFloat = (style == .iconCircle) ? 14 : 13
        image = VectorIcons.icon(icon, size: iconSize, template: true)

        if let title = title, !title.isEmpty {
            self.title = " \(title)"
            setAccessibilityLabel(title)
            imagePosition = .imageLeading
            font = NSFont.systemFont(
                ofSize: 12.5,
                weight: (style == .primary || style == .danger) ? .semibold : .medium
            )
        } else {
            self.title = ""
            imagePosition = .imageOnly
        }

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        switch style {
        case .iconCircle:
            return NSSize(width: 30, height: 30)
        case .ghost where showsIconOnly:
            return NSSize(width: 32, height: 32)
        case .ghost:
            return NSSize(width: base.width + 16, height: 32)
        case .primary, .danger:
            return NSSize(width: base.width + 24, height: 34)
        }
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

    func clearHover() {
        isHovered = false
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let activeHover = isHovered && isEnabled

        switch style {
        case .ghost:
            layer?.backgroundColor = activeHover
                ? RedesignTheme.resolveCGColor(RedesignTheme.hoverOnGlass, for: appearance)
                : NSColor.clear.cgColor
            contentTintColor = RedesignTheme.textPrimary
            if let t = rawTitle {
                attributedTitle = NSAttributedString(
                    string: showsIconOnly ? "" : " \(t)",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                        .foregroundColor: RedesignTheme.textPrimary
                    ]
                )
                // AppKit turns .imageOnly into .imageOverlaps whenever a title is assigned,
                // so the position has to be set after the title.
                imagePosition = showsIconOnly ? .imageOnly : .imageLeading
            }

        case .primary:
            let bg = activeHover ? RedesignTheme.accentHover : RedesignTheme.accent
            layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
            contentTintColor = .white
            if let t = rawTitle {
                attributedTitle = NSAttributedString(
                    string: " \(t)",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                        .foregroundColor: NSColor.white
                    ]
                )
            }

        case .danger:
            let bg = activeHover ? RedesignTheme.dangerLensHover : RedesignTheme.dangerLens
            layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
            contentTintColor = RedesignTheme.dangerOnGlass
            if let t = rawTitle {
                attributedTitle = NSAttributedString(
                    string: " \(t)",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                        .foregroundColor: RedesignTheme.dangerOnGlass
                    ]
                )
            }

        case .iconCircle:
            layer?.backgroundColor = activeHover
                ? RedesignTheme.resolveCGColor(RedesignTheme.hoverOnGlass, for: appearance)
                : NSColor.clear.cgColor
            contentTintColor = activeHover ? RedesignTheme.textPrimary : RedesignTheme.secondaryOnGlass
        }
    }
}
