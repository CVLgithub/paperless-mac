import AppKit
import PDFKit
import PaperlessCore

/// Makes one document out of several. On the left their order and what the new one is called, on the
/// right the file as it will be uploaded.
final class MergeDialogController: DialogController {
    private let state: AppState
    private var merge: DocumentMerge

    private let list: DialogListBox
    private var rows: [Int: MergeRowView] = [:]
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
    private var merged: (file: URL, pageCount: Int)?
    private var isUploading = false
    /// Until then the name follows the list.
    private var isNameTyped = false

    private static let formWidth: CGFloat = 340
    /// Everything in the form but the list.
    private static let formHeight: CGFloat = 236

    @discardableResult
    static func open(_ documents: [PaperlessDocument], state: AppState, in host: NSWindow?) -> MergeDialogController {
        let dialog = MergeDialogController(documents: documents, state: state, room: host?.frame.size ?? .zero)
        dialog.present(from: host) { [weak dialog] in dialog?.cleanUp() }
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
        viewer = DocumentViewerView()
        super.init(
            title: "Dokumente zusammenführen",
            message: "Aus den Dokumenten wird ein neues PDF. Rechts siehst du vorher, was dabei herauskommt.",
            confirmTitle: "Zusammenführen", width: width
        )

        for document in documents {
            let row = MergeRowView(document)
            row.onAction = { [weak self] in self?.perform($0, on: document.id) }
            rows[document.id] = row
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

        let nameRow = DialogView.labeled("Name des neuen Dokuments", nameField)
        let form = NSStackView(views: [
            DialogView.labeled("Reihenfolge", list), nameRow, nameHint,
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
        dialog.add(columns)
        showNames()
        NotificationCenter.default.addObserver(
            self, selector: #selector(fileDidChange(_:)), name: .paperlessDocumentFileDidChange, object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The dialog is gone; what is on its way must not come back to it.
    private func cleanUp() {
        pendingBuild?.cancel()
        worker.cancel()
        viewer.clear()
        discardMerged()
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
        detailsChoice.show(
            merge.documents.map { ChoiceEntry(id: $0.id, title: "\($0.displayTitle) (#\($0.id))") }, selectedID: merge.detailsID
        )
    }

    private func nameTyped(_ text: String) {
        isNameTyped = true
        merge.name = text
    }

    @objc private func deletionToggled() {
        merge.deletesOriginals = deletionCheckbox.isOn
        deletionHint.setIsHidden(!deletionCheckbox.isOn)
    }

    private func perform(_ action: MergeRowView.Action, on id: Int) {
        guard !isUploading, let place = merge.documents.firstIndex(where: { $0.id == id }) else { return }
        let showsRing = rows[id]?.focusedButton?.hasKeyboardFocus
        switch action {
        case .up, .down:
            merge.move(id, up: action == .up)
        case .remove:
            merge.remove(id)
            problems[id] = nil
        }
        listChanged()
        // The keyboard stays with the document, or goes to the one that takes its place.
        guard let hasRing = showsRing else { return }
        let next = action == .remove ? merge.documents[min(place, merge.documents.count - 1)].id : id
        rows[next]?.takeFocus(for: action, showsRing: hasRing)
    }

    /// Brings rows and buttons to what is possible now.
    private func updateControls() {
        for (index, document) in merge.documents.enumerated() {
            rows[document.id]?.show(
                position: index + 1, problem: problems[document.id].map(Self.text(for:)),
                canMoveUp: !isUploading && merge.canMove(document.id, up: true),
                canMoveDown: !isUploading && merge.canMove(document.id, up: false),
                // One document alone is nothing to merge.
                canRemove: !isUploading && merge.documents.count > 2
            )
        }
        nameField.isEnabled = !isUploading
        detailsChoice.isEnabled = !isUploading
        deletionCheckbox.isEnabled = !isUploading
        dialog.cancelButton.isEnabled = !isUploading
        dialog.confirmButton.isEnabled = merged != nil && !isUploading
        dialog.confirmButton.setTitle(isUploading ? "Wird hochgeladen …" : "Zusammenführen")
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
            guard let self = self, self.isShown, !self.isUploading, let file = self.files.removeValue(forKey: id) else { return }
            DragFileManager.shared.releaseFile(file)
            self.problems[id] = nil
            self.prepare()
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
            showMessage("Vorschau wird erstellt …")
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
        worker.merge(parts) { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .merged(let file, let document):
                self.merged = (file, document.pageCount)
                self.viewer.show(.pdf(document), file: file)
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
        viewer.showMessage(text, retry: retry)
        discardMerged()
    }

    private func discardMerged() {
        if let file = merged?.file { try? FileManager.default.removeItem(at: file) }
        merged = nil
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

    // MARK: - Upload

    override func confirm() {
        guard let result = merged, !isUploading else { return }
        showError(nil)
        window?.makeFirstResponder(nil)
        isUploading = true
        updateControls()
        // Stays open until the server has the file, so that nothing has to be entered again.
        state.uploadMerge(merge, file: result.file, pageCount: result.pageCount) { [weak self] answer in
            guard let self = self else { return }
            self.isUploading = false
            switch answer {
            case .success:
                self.closeDialog()
            case .failure(let error):
                self.updateControls()
                self.showError("Hochladen fehlgeschlagen: \(error.userMessage)")
            }
        }
    }

    // MARK: - Check in the Demo

    var demoState: (order: [Int], name: String, pageCount: Int?, isTidy: Bool) {
        let isTidy = rows.values.filter { $0.window != nil }.allSatisfy { $0.isTidy }
            && dialog.bounds.contains(viewer.convert(viewer.bounds, to: dialog))
            && dialog.bounds.contains(deletionCheckbox.convert(deletionCheckbox.bounds, to: dialog))
        return (merge.documents.map { $0.id }, nameField.text, merged?.pageCount, isTidy)
    }

    func moveForDemo(_ id: Int, up: Bool) { perform(up ? .up : .down, on: id) }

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

/// `1  Title  3 S.  ↑ ↓ ×`
private final class MergeRowView: NSView {
    enum Action: CaseIterable { case up, down, remove }

    var onAction: ((Action) -> Void)?

    private let title: String
    private let numberLabel = NSTextField(labelWithString: "")
    private let titleLabel: NSTextField
    private let pagesLabel: NSTextField
    private let buttons: [Action: PillGroupItemButton]
    private let stack: NSStackView

    init(_ document: PaperlessDocument) {
        title = document.displayTitle
        titleLabel = NSTextField(labelWithString: title)
        pagesLabel = NSTextField(labelWithString: document.pageCount.map { "\($0) S." } ?? "")
        let buttons: [Action: PillGroupItemButton] = [
            .up: PillGroupItemButton(icon: .arrowUp, iconSize: 11, size: 24),
            .down: PillGroupItemButton(icon: .arrowDown, iconSize: 11, size: 24),
            .remove: PillGroupItemButton(icon: .close, iconSize: 10, size: 24)
        ]
        self.buttons = buttons
        stack = NSStackView(views: [numberLabel, titleLabel, pagesLabel] + Action.allCases.compactMap { buttons[$0] })
        super.init(frame: .zero)

        numberLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        numberLabel.alignment = .right
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        pagesLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        pagesLabel.textColor = RedesignTheme.textSecondary
        for (action, button) in buttons {
            button.target = self
            button.action = #selector(clicked(_:))
            button.toolTip = Self.name(of: action)
            button.setAccessibilityLabel("„\(title)“: \(Self.name(of: action))")
        }

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        for action in [Action.up, .down] {
            if let button = buttons[action] { stack.setCustomSpacing(0, after: button) }
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            numberLabel.widthAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func name(of action: Action) -> String {
        switch action {
        case .up: return "Nach oben"
        case .down: return "Nach unten"
        case .remove: return "Aus der Liste nehmen"
        }
    }

    func show(position: Int, problem: String?, canMoveUp: Bool, canMoveDown: Bool, canRemove: Bool) {
        numberLabel.setText(String(position))
        numberLabel.textColor = problem == nil ? RedesignTheme.textSecondary : RedesignTheme.danger
        titleLabel.textColor = problem == nil ? RedesignTheme.textPrimary : RedesignTheme.danger
        titleLabel.toolTip = problem.map { "„\(title)“ \($0)." } ?? title
        titleLabel.setAccessibilityLabel(problem.map { "\(title), \($0)" } ?? title)
        for (action, isPossible) in [(Action.up, canMoveUp), (.down, canMoveDown), (.remove, canRemove)] {
            buttons[action]?.isEnabled = isPossible
        }
    }

    @objc private func clicked(_ sender: PillGroupItemButton) {
        if let action = buttons.first(where: { $0.value === sender })?.key { onAction?(action) }
    }

    // MARK: - Keyboard

    /// The button that has the keyboard.
    var focusedButton: RingButton? {
        buttons.values.first { $0 === window?.firstResponder }
    }

    /// To the same button, or another one if that is of no use here.
    func takeFocus(for action: Action, showsRing: Bool) {
        let candidates = [action] + Action.allCases
        candidates.lazy.compactMap { self.buttons[$0] }.first { $0.isEnabled }?.takeOverFocus(showsRing: showsRing)
    }

    /// For the check in the demo.
    var isTidy: Bool {
        let area = bounds.insetBy(dx: -1, dy: -1)
        return titleLabel.frame.width >= 60 && stack.arrangedSubviews.allSatisfy { area.contains(convert($0.bounds, from: $0)) }
    }
}
