import AppKit
import PDFKit
import PaperlessCore

/// Makes one document out of several. On the left their order and what the new one is called, on the
/// right the file as it will be uploaded. It can also be opened only, without a new document.
final class MergeDialogController: DialogController {
    private let state: AppState
    private var merge: DocumentMerge

    private let list: DialogListBox
    private var rows: [Int: MergeRowView] = [:]
    /// The row that the two arrows above the list move. They stay where they are, so that several clicks
    /// move the same document.
    private var selectedID: Int?
    private let upButton = PillGroupItemButton(icon: .arrowUp, iconSize: 11, size: 24)
    private let downButton = PillGroupItemButton(icon: .arrowDown, iconSize: 11, size: 24)
    private let nameField = TextValueView(
        placeholder: "Name des neuen Dokuments", accessibilityLabel: "Name des neuen Dokuments", style: .pill
    )
    private let nameHint = NSTextField(labelWithString: "")
    private let detailsChoice = ChoiceButton(
        style: .pill, placeholder: "Keine übernehmen", accessibilityLabel: "Metadaten übernehmen von"
    )
    private let deletionCheckbox = RoundCheckbox(title: "Originale nach dem Zusammenführen löschen")
    private let deletionHint: NSTextField
    private let viewer: DocumentViewerView

    private let worker = PDFMergeWorker()
    private var pendingBuild: DispatchWorkItem?
    /// They stay in the cache as long as the dialog is open.
    private var files: [Int: URL] = [:]
    private var isLoading = false
    private var problems: [Int: PDFMergeWorker.Problem] = [:]
    /// What the viewer shows and what gets uploaded. Nothing while it does not match the list.
    /// `mark` says how far the files of the documents were.
    private var merged: (file: URL, pageCount: Int, mark: FileChangeLog.Mark)?
    /// What the viewer still shows of the former order, until the new pages are there.
    private var outdatedFile: URL?
    /// While the file is on its way to the server.
    private var upload: UploadCancellation?
    private var isUploading: Bool { upload != nil }
    private var uploadedPercent = 0
    /// Opens in a window of its own once the dialog is gone.
    private var pdfToOpen: MergedPDF?
    /// Until then the name follows the list.
    private var isNameTyped = false

    private static let formWidth: CGFloat = 340
    /// Everything in the form but the list.
    private static let formHeight: CGFloat = 245

    @discardableResult
    static func open(_ documents: [PaperlessDocument], state: AppState, in host: NSWindow?) -> MergeDialogController {
        let dialog = MergeDialogController(documents: documents, state: state, room: host?.frame.size ?? .zero)
        dialog.present(from: host) { [weak dialog] in
            dialog?.cleanUp()
            dialog?.openPDF()
        }
        dialog.nameField.focus()
        dialog.listChanged()
        return dialog
    }

    /// - Parameter room: Size of the window below; the pages use what there is.
    private init(documents: [PaperlessDocument], state: AppState, room: NSSize) {
        self.state = state
        merge = DocumentMerge(documents: documents)
        let width = min(1080, max(860, room.width - 160))
        let height = min(600, max(392, room.height - 230))
        list = DialogListBox(height: height - Self.formHeight, spacing: 2, emptyText: "")
        deletionHint = DialogView.hint(
            "Sie kommen erst in den Papierkorb, wenn der Server das neue Dokument verarbeitet hat.", width: Self.formWidth
        )
        viewer = DocumentViewerView(cornerRadius: RedesignTheme.radiusSM)
        super.init(
            title: "Dokumente zusammenführen",
            message: "Aus den Dokumenten wird ein neues PDF. Rechts siehst du vorher, was dabei herauskommt.",
            confirmTitle: "Zusammenführen", width: width
        )

        let openButton = dialog.addSideButton(title: "Öffnen ohne Sichern", style: .neutral)
        openButton.toolTip = "Im PDF-Fenster ansehen und bearbeiten. Ein Dokument entsteht erst, wenn du es dort sicherst."
        openButton.onClick = { [weak self] in self?.openOnly() }
        for document in documents {
            let row = MergeRowView(document)
            row.onSelect = { [weak self] in self?.select(document.id) }
            row.onKey = { [weak self] in self?.handle($0, on: document.id) }
            row.onRemove = { [weak self] in self?.remove(document.id) }
            rows[document.id] = row
        }
        selectedID = documents.first?.id
        for (button, name) in [(upButton, "Ausgewähltes Dokument nach oben"), (downButton, "Ausgewähltes Dokument nach unten")] {
            button.isOnGlass = true
            button.target = self
            button.action = #selector(moveClicked(_:))
            button.toolTip = name
            button.setAccessibilityLabel(name)
        }
        nameField.onChange = { [weak self] in self?.nameTyped($0) }
        nameHint.font = NSFont.systemFont(ofSize: 11.5)
        nameHint.textColor = deletionHint.textColor
        nameHint.lineBreakMode = .byTruncatingTail
        nameHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailsChoice.onSelect = { [weak self] in
            self?.merge.detailsID = $0
            self?.showNames()
        }
        deletionCheckbox.target = self
        deletionCheckbox.action = #selector(deletionToggled)
        deletionHint.isHidden = true
        viewer.canGoFullScreen = false
        viewer.isInDialog = true

        let nameRow = DialogView.labeled("Name des neuen Dokuments", nameField)
        let form = NSStackView(views: [
            makeOrderGroup(), nameRow, nameHint,
            DialogView.labeled("Metadaten übernehmen von", detailsChoice), deletionCheckbox, deletionHint
        ])
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = DialogMetrics.narrow
        form.setCustomSpacing(5, after: nameRow)
        form.setCustomSpacing(5, after: deletionCheckbox)
        for part in form.arrangedSubviews { part.widthAnchor.constraint(equalToConstant: Self.formWidth).isActive = true }

        let columns = NSStackView(views: [form, viewer])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.spacing = DialogMetrics.wide
        viewer.heightAnchor.constraint(equalToConstant: height).isActive = true
        viewer.widthAnchor.constraint(
            equalToConstant: dialog.contentWidth - Self.formWidth - DialogMetrics.wide
        ).isActive = true
        dialog.add(columns)
        showNames()
        NotificationCenter.default.addObserver(
            self, selector: #selector(fileDidChange(_:)), name: .paperlessDocumentFileDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The list with its name on the left and the arrows on the right above it.
    private func makeOrderGroup() -> NSView {
        let label = NSTextField(labelWithString: "Reihenfolge")
        label.font = DialogMetrics.labelFont
        label.textColor = RedesignTheme.secondaryOnGlass
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let head = NSStackView(views: [label, space, upButton, downButton])
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 0
        let group = NSStackView(views: [head, list])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 5
        for part in [head, list] { part.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true }
        return group
    }

    /// The dialog is gone; what is on its way must not come back to it.
    private func cleanUp() {
        pendingBuild?.cancel()
        worker.cancel()
        viewer.clear()
        discardMerged()
        discardOutdated()
        files.values.forEach { DragFileManager.shared.releaseFile($0) }
        files = [:]
    }

    // MARK: - Form

    /// The list is another one: names and pages follow.
    private func listChanged() {
        list.show(merge.documents.compactMap { rows[$0.id] })
        showNames()
        prepare()
    }

    private func showNames() {
        if !isNameTyped { nameField.show(merge.suggestedName) }
        nameHint.setText("Ohne Namen heißt es „\(merge.suggestedName)“.")
        nameHint.toolTip = nameHint.stringValue
        detailsChoice.show(merge.detailsChoices, selectedID: merge.detailsID)
    }

    private func nameTyped(_ text: String) {
        isNameTyped = true
        merge.name = text
    }

    @objc private func deletionToggled() {
        merge.deletesOriginals = deletionCheckbox.isOn
        deletionHint.setIsHidden(!deletionCheckbox.isOn)
    }

    // MARK: - Order

    private func select(_ id: Int) {
        guard selectedID != id else { return }
        selectedID = id
        updateControls()
        showSelectedRow()
    }

    /// Below or above the visible part of a long list.
    private func showSelectedRow() {
        guard let id = selectedID, let row = rows[id], row.window != nil else { return }
        list.layoutSubtreeIfNeeded()
        row.scrollToVisible(row.bounds)
    }

    @objc private func moveClicked(_ sender: NSButton) {
        if let id = selectedID { move(id, up: sender === upButton) }
    }

    private func move(_ id: Int, up: Bool) {
        guard !isUploading, merge.canMove(id, up: up) else { return NSSound.beep() }
        selectedID = id
        let places = rowPlaces
        merge.move(id, up: up)
        showNewOrder(from: places)
    }

    private func remove(_ id: Int) {
        guard !isUploading, merge.documents.count > 2, let place = merge.documents.firstIndex(where: { $0.id == id }) else { return }
        let places = rowPlaces
        merge.remove(id)
        problems[id] = nil
        // The one that takes its place is next.
        if selectedID == id { selectedID = merge.documents[min(place, merge.documents.count - 1)].id }
        showNewOrder(from: places)
    }

    private func handle(_ key: MergeRowView.Key, on id: Int) {
        switch key {
        case .previous, .next:
            guard let place = merge.documents.firstIndex(where: { $0.id == id }) else { return }
            let next = key == .previous ? place - 1 : place + 1
            guard merge.documents.indices.contains(next) else { return }
            select(merge.documents[next].id)
            rows[merge.documents[next].id].map { _ = window?.makeFirstResponder($0) }
        case .moveUp, .moveDown: move(id, up: key == .moveUp)
        case .remove: remove(id)
        }
    }

    private var rowPlaces: [Int: CGFloat] {
        list.layoutSubtreeIfNeeded()
        return rows.filter { $0.value.window != nil }.mapValues { Self.place(of: $0) }
    }

    /// Points from the top of the list.
    private static func place(of row: NSView) -> CGFloat {
        row.convert(row.bounds, to: row.superview?.superview).minY
    }

    /// The rows glide to their new places; the keyboard stays in the list if it was there.
    private func showNewOrder(from places: [Int: CGFloat]) {
        let hadKeyboard = (window?.firstResponder as? NSView)?.isDescendant(of: list) == true
        listChanged()
        if hadKeyboard, let id = selectedID, let row = rows[id] { window?.makeFirstResponder(row) }
        showSelectedRow()
        guard !Motion.isReduced else { return }
        for document in merge.documents {
            guard let row = rows[document.id], let former = places[document.id] else { continue }
            let place = Self.place(of: row)
            if former != place { Motion.slide(row, fromY: Motion.upwards(place - former, for: row), with: .marker) }
        }
    }

    /// Brings rows and buttons to what is possible now.
    private func updateControls() {
        for (index, document) in merge.documents.enumerated() {
            rows[document.id]?.show(
                position: index + 1, problem: problems[document.id].map(Self.text(for:)), isSelected: document.id == selectedID,
                // One document alone is nothing to merge.
                canRemove: !isUploading && merge.documents.count > 2
            )
        }
        upButton.isEnabled = !isUploading && selectedID.map { merge.canMove($0, up: true) } == true
        downButton.isEnabled = !isUploading && selectedID.map { merge.canMove($0, up: false) } == true
        nameField.isEnabled = !isUploading
        detailsChoice.isEnabled = !isUploading
        deletionCheckbox.isEnabled = !isUploading
        // With the last bytes on the server the new document can no longer be stopped.
        dialog.cancelButton.isEnabled = upload.map { !$0.isCancelled && uploadedPercent < 99 } ?? true
        dialog.confirmButton.isEnabled = merged != nil && !isUploading
        dialog.sideButton?.isEnabled = dialog.confirmButton.isEnabled
        dialog.confirmButton.setTitle(uploadText ?? "Zusammenführen")
    }

    private var uploadText: String? {
        guard let upload = upload else { return nil }
        if upload.isCancelled { return "Wird abgebrochen …" }
        if uploadedPercent >= 99 { return "Wird übernommen …" }
        return uploadedPercent == 0 ? "Wird hochgeladen …" : "Wird hochgeladen … \(uploadedPercent) %"
    }

    private static func text(for problem: PDFMergeWorker.Problem) -> String {
        switch problem {
        case .locked: return "ist mit einem Passwort geschützt"
        case .unreadable: return "ist kein lesbares PDF oder Bild"
        }
    }

    // MARK: - Pages

    /// One of the documents has a new version or was turned: its pages here are the former ones.
    @objc private func fileDidChange(_ notification: Notification) {
        guard let id = notification.userInfo?["documentId"] as? Int, files[id] != nil else { return }
        // Everybody else has to know about the change first: the old file is taken out of the cache.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isShown, let file = self.files.removeValue(forKey: id) else { return }
            DragFileManager.shared.releaseFile(file)
            self.problems[id] = nil
            // An upload goes on with the former pages; the originals stay then. Should it fail, they are loaded anew.
            if !self.isUploading { self.prepare() }
        }
    }

    /// Loads the files that are missing, one after the other, and then puts the pages together.
    private func prepare() {
        pendingBuild?.cancel()
        worker.cancel()
        defer { updateControls() }
        // The cache may have been emptied in the settings.
        for (id, file) in files where !DragFileManager.shared.use(file) {
            files[id] = nil
            DragFileManager.shared.releaseFile(file)
        }
        if let missing = merge.documents.firstIndex(where: { files[$0.id] == nil }) {
            showMessage("Dokument \(missing + 1) von \(merge.documents.count) wird geladen …")
            load(merge.documents[missing])
        } else if let problem = problemText {
            showMessage(problem)
        } else {
            keepOutdatedPages()
            // Whoever moves a document moves it several times.
            let build = DispatchWorkItem { [weak self] in self?.build() }
            pendingBuild = build
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: build)
        }
    }

    private func load(_ document: PaperlessDocument) {
        guard !isLoading else { return }
        isLoading = true
        DragFileManager.shared.ensureLocalFile(for: document, state: state) { [weak self] result in
            guard let self = self, self.isShown else { return }
            self.isLoading = false
            switch result {
            case .success(let file):
                DragFileManager.shared.holdFile(file)
                self.files[document.id] = file
            case .failure(let error):
                // If it is no longer in the list, nobody needs it.
                guard self.merge.documents.contains(where: { $0.id == document.id }) else { break }
                self.showMessage("„\(document.displayTitle)“ konnte nicht geladen werden: \(error.userMessage)") { [weak self] in
                    self?.prepare()
                }
                return
            }
            self.prepare()
        }
    }

    private func build() {
        let parts = merge.documents.compactMap { document in
            files[document.id].map { PDFMergeWorker.Part(documentID: document.id, file: $0) }
        }
        let mark = state.fileMark(of: merge.documents.map { $0.id })
        worker.merge(parts) { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .merged(let file, let document):
                self.merged = (file, document.pageCount, mark)
                self.viewer.alphaValue = 1
                self.viewer.show(.pdf(document, outline: []), file: file)
                self.discardOutdated()
            case .unsuitable(let found):
                self.problems = found
                self.showMessage(self.problemText ?? "")
            case .failed:
                self.showMessage("Die Dokumente ließen sich nicht zusammenfügen.") { [weak self] in self?.prepare() }
            }
            self.updateControls()
        }
    }

    /// In place of the pages.
    private func showMessage(_ text: String, retry: (() -> Void)? = nil) {
        viewer.alphaValue = 1
        viewer.showMessage(text, retry: retry)
        discardMerged()
        discardOutdated()
    }

    /// The pages in the former order stay, paler, until the new ones are there. They cannot be uploaded any more.
    private func keepOutdatedPages() {
        if let shown = merged?.file {
            merged = nil
            discardOutdated()
            outdatedFile = shown
        }
        if outdatedFile == nil {
            showMessage("Vorschau wird erstellt …")
        } else {
            viewer.alphaValue = 0.5
        }
    }

    private func discardMerged() {
        if let file = merged?.file { try? FileManager.default.removeItem(at: file) }
        merged = nil
    }

    private func discardOutdated() {
        if let file = outdatedFile { try? FileManager.default.removeItem(at: file) }
        outdatedFile = nil
    }

    private var problemText: String? {
        let affected = merge.documents.filter { problems[$0.id] != nil }
        guard let first = affected.first, let problem = problems[first.id] else { return nil }
        let isOne = affected.count == 1
        let what = isOne
            ? "„\(first.displayTitle)“ \(Self.text(for: problem))."
            : "\(affected.count) Dokumente lassen sich nicht zusammenführen. Sie sind in der Liste markiert."
        guard merge.documents.count - affected.count >= 2 else { return what }
        return what + " Nimm \(isOne ? "es" : "sie") aus der Liste, um den Rest zusammenzuführen."
    }

    // MARK: - Opening Only

    /// The way without a new document. What was entered here is suggested again should it be saved after all.
    private func openOnly() {
        guard let result = merged, !isUploading, pdfToOpen == nil else { return }
        // Once mapped it stays readable, also when the dialog has deleted the file.
        guard let data = try? Data(contentsOf: result.file, options: .mappedIfSafe) else {
            return showError("Das zusammengefügte PDF ließ sich nicht öffnen.")
        }
        pdfToOpen = MergedPDF(merge: merge, data: data, mark: result.mark)
        closeDialog()
    }

    private func openPDF() {
        guard let pdf = pdfToOpen else { return }
        pdfToOpen = nil
        let state = self.state, epoch = state.sessionEpoch.current
        // The window below gets the keyboard back first.
        DispatchQueue.main.async {
            if state.sessionEpoch.isCurrent(epoch) { PreviewWindowManager.shared.open(pdf, state: state) }
        }
    }

    // MARK: - Upload

    override func confirm() {
        guard let result = merged, !isUploading else { return }
        showError(nil)
        window?.makeFirstResponder(nil)
        let upload = UploadCancellation()
        self.upload = upload
        uploadedPercent = 0
        updateControls()
        // Stays open until the server has the file, so that nothing has to be entered again.
        state.uploadMerge(
            merge, file: result.file, mark: result.mark, pageCount: result.pageCount, cancellation: upload,
            onProgress: { [weak self] in self?.show(progress: $0) }
        ) { [weak self] answer in
            guard let self = self else { return }
            self.upload = nil
            switch answer {
            case .success:
                // Also if the file was faster than the wish to stop.
                self.closeDialog()
            case .failure(let error):
                if self.merge.documents.contains(where: { self.files[$0.id] == nil }) {
                    self.prepare()
                } else {
                    self.updateControls()
                }
                self.nameField.focus()
                if !upload.isCancelled { self.showError("Hochladen fehlgeschlagen: \(error.userMessage)") }
            }
        }
    }

    private func show(progress: Double) {
        let percent = Int(progress * 100)
        guard isUploading, percent != uploadedPercent else { return }
        uploadedPercent = percent
        updateControls()
    }

    /// The first time it ends the upload, then the dialog.
    override func cancel() {
        guard let upload = upload else { return super.cancel() }
        upload.cancel()
        // Whatever waited for a free place is over at once.
        if isUploading { updateControls() }
    }

    // MARK: - Check in the Demo

    var demoState: (order: [Int], name: String, pageCount: Int?, isTidy: Bool) {
        let isTidy = rows.values.filter { $0.window != nil }.allSatisfy { $0.isTidy }
            && dialog.bounds.contains(viewer.convert(viewer.bounds, to: dialog))
            && dialog.bounds.contains(deletionCheckbox.convert(deletionCheckbox.bounds, to: dialog))
        return (merge.documents.map { $0.id }, nameField.text, merged?.pageCount, isTidy)
    }

    func moveForDemo(_ id: Int, up: Bool) { move(id, up: up) }
    func openForDemo() { dialog.sideButton?.performClick(nil) }

    func fillForDemo(name: String, detailsID: Int?, deletesOriginals: Bool) {
        nameField.show(name)
        nameTyped(name)
        merge.detailsID = detailsID
        showNames()
        deletionCheckbox.isOn = deletesOriginals
        deletionToggled()
    }
}

// MARK: - Row

/// `1  Title  3 S.  ×`. The selected one can be moved, with the arrows above the list or with ⌥↑ and ⌥↓.
private final class MergeRowView: NSView {
    enum Key { case previous, next, moveUp, moveDown, remove }

    var onSelect: (() -> Void)?
    var onKey: ((Key) -> Void)?
    var onRemove: (() -> Void)?

    private let title: String
    private let numberLabel = NSTextField(labelWithString: "")
    private let titleLabel: NSTextField
    private let pagesLabel: NSTextField
    private let removeButton = PillGroupItemButton(icon: .close, iconSize: 10, size: 24)
    private let stack: NSStackView
    private let ring = FocusRing()
    private var isSelected = false

    init(_ document: PaperlessDocument) {
        title = document.displayTitle
        titleLabel = NSTextField(labelWithString: title)
        pagesLabel = NSTextField(labelWithString: document.pageCount.map { "\($0) S." } ?? "")
        stack = NSStackView(views: [numberLabel, titleLabel, pagesLabel, removeButton])
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        numberLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        numberLabel.alignment = .right
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        pagesLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        pagesLabel.textColor = RedesignTheme.textSecondary
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        removeButton.toolTip = "Aus der Liste nehmen"
        removeButton.setAccessibilityLabel("„\(title)“ aus der Liste nehmen")

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            numberLabel.widthAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let actions: [(String, Key)] = [
            ("Nach oben", .moveUp), ("Nach unten", .moveDown), ("Aus der Liste nehmen", .remove)
        ]
        setAccessibilityCustomActions(actions.map { name, key in
            NSAccessibilityCustomAction(name: name) { [weak self] in
                self?.onKey?(key)
                return true
            }
        })
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(position: Int, problem: String?, isSelected: Bool, canRemove: Bool) {
        numberLabel.setText(String(position))
        numberLabel.textColor = problem == nil ? RedesignTheme.textSecondary : RedesignTheme.danger
        titleLabel.textColor = problem == nil ? RedesignTheme.textPrimary : RedesignTheme.danger
        titleLabel.toolTip = problem.map { "„\(title)“ \($0)." } ?? title
        setAccessibilityLabel("\(position), \(title)" + (problem.map { ", \($0)" } ?? ""))
        setAccessibilityValue(isSelected ? "ausgewählt" : "")
        removeButton.isEnabled = canRemove
        self.isSelected = isSelected
        applyColors()
    }

    @objc private func removeClicked() { onRemove?() }

    // MARK: - Selection

    /// The labels take no clicks of their own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === removeButton ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onSelect?()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = isSelected
            ? RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: effectiveAppearance) : NSColor.clear.cgColor
    }

    // MARK: - Keyboard

    /// Tab gets to the selected row only; from there the arrows go on.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { isSelected && super.canBecomeKeyView }

    override func becomeFirstResponder() -> Bool {
        if FocusRing.isKeyboardInUse {
            ring.show(on: layer, around: bounds.insetBy(dx: 2, dy: 2), cornerRadius: 6, appearance: effectiveAppearance)
        }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        ring.hide()
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let moves = event.modifierFlags.contains(.option)
        switch event.keyCode {
        case 126: onKey?(moves ? .moveUp : .previous)
        case 125: onKey?(moves ? .moveDown : .next)
        case 51, 117: onKey?(.remove)
        default: super.keyDown(with: event)
        }
    }

    /// For the check in the demo.
    var isTidy: Bool {
        let area = bounds.insetBy(dx: -1, dy: -1)
        return titleLabel.frame.width >= 60 && stack.arrangedSubviews.allSatisfy { area.contains(convert($0.bounds, from: $0)) }
    }
}
