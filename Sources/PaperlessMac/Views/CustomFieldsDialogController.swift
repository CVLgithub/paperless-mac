import AppKit
import PaperlessCore

/// Own fields for many documents at once: sets some of them and takes others off.
final class CustomFieldsDialogController: DialogController {
    private struct Entry {
        let field: CustomField
        let row: ValueRowView
        /// Nothing if the field is taken off, and for as long as nothing was picked.
        var value: AnyCodableValue?
        let isRemoved: Bool
    }

    private let state: AppState
    private let targets: DocumentTargets
    private let rows = ScrollingRowsView()
    private let hint: NSTextField
    private let setButton = PillTextButton(title: "Feld setzen", style: .neutral, height: 28)
    private let removeButton = PillTextButton(title: "Feld entfernen", style: .neutral, height: 28)
    private let popover = ChoicePopover()
    private var entries: [Entry] = []
    /// How many of the documents have a field; nothing until the server has said it.
    private var counts: [Int: Int]?
    private var isRunning = false

    @discardableResult
    static func open(_ targets: DocumentTargets, state: AppState, in host: NSWindow?) -> CustomFieldsDialogController {
        let dialog = CustomFieldsDialogController(targets: targets, state: state)
        dialog.present(from: host)
        return dialog
    }

    private init(targets: DocumentTargets, state: AppState) {
        self.state = state
        self.targets = targets
        let width: CGFloat = 480
        hint = DialogView.hint("", width: width - 2 * DialogMetrics.wide)
        let documents = state.documentActions.changeable(targets)
        super.init(
            title: "Eigene Felder ändern",
            message: DocumentText.joined([
                "Das gilt für \(DocumentText.count(documents.count)).",
                DocumentText.leftOut(readOnly: targets.count - documents.count)
            ]),
            confirmTitle: "Übernehmen", width: width, icon: .edit
        )
        setButton.onClick = { [weak self] in self?.pickField(isRemoved: false) }
        removeButton.onClick = { [weak self] in self?.pickField(isRemoved: true) }
        for button in [setButton, removeButton] { button.isOnGlass = true }
        let buttons = NSStackView(views: [setButton, removeButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        dialog.add(rows)
        dialog.add(hint)
        dialog.add(buttons)
        entriesHaveChanged()
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionDidChange), name: .paperlessSessionDidChange, object: state
        )
        state.fetchSelectionData(of: documents.map { $0.id }) { [weak self] result in
            guard let self = self, let data = try? result.get() else { return }
            self.counts = Dictionary(
                data.selectedCustomFields.map { ($0.id, $0.documentCount) }, uniquingKeysWith: { $1 }
            )
            self.showHint()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func sessionDidChange() {
        popover.close()
        closeDialog()
    }

    // MARK: - Fields

    private func pickField(isRemoved: Bool) {
        let used = Set(entries.map { $0.field.id })
        let fields = state.customFields.filter { field in
            !used.contains(field.id) && (!isRemoved || counts.map { ($0[field.id] ?? 0) > 0 } != false)
        }
        let choices = fields.map { field -> ChoiceEntry in
            let count = isRemoved ? counts?[field.id].map { DocumentText.count($0) } : nil
            return ChoiceEntry(id: field.id, title: "\(field.name) (\(count ?? field.dataType.displayName))")
        }
        popover.toggle(
            from: isRemoved ? removeButton : setButton,
            options: ChoicePopover.Options(
                entries: ChoiceEntry.sorted(choices), selectedID: -1, emptyTitle: nil, searchPlaceholder: "Feld suchen",
                emptyListText: isRemoved ? "Hier gibt es keine Felder zum Entfernen" : "Keine weiteren Felder"
            ),
            onPick: { [weak self] id in
                guard let self = self, let field = fields.first(where: { $0.id == id }) else { return }
                self.add(field, isRemoved: isRemoved)
            }
        )
    }

    private func add(_ field: CustomField, isRemoved: Bool) {
        guard !isRunning, !entries.contains(where: { $0.field.id == field.id }) else { return }
        let value: AnyCodableValue? = field.dataType == .boolean && !isRemoved ? .bool(false) : nil
        let control: NSView & ValueControl
        if isRemoved {
            let text = StaticValueView()
            text.show("wird entfernt")
            control = text
        } else {
            control = CustomFieldControls.make(for: field, name: field.name, value: value ?? .null) { [weak self] value in
                guard let self = self, let index = self.entries.firstIndex(where: { $0.field.id == field.id }) else { return }
                self.entries[index].value = value
                self.showError(nil)
            }
        }
        let undo = DetailActionIconButton(
            icon: .close, size: 9, tint: RedesignTheme.secondaryOnGlass, tooltip: "\(field.name) doch nicht ändern"
        ) { [weak self] in
            guard let self = self, !self.isRunning else { return }
            self.entries.removeAll { $0.field.id == field.id }
            self.entriesHaveChanged()
        }
        let row = ValueRowView(label: field.name, control: control, removeButton: undo)
        entries.append(Entry(field: field, row: row, value: value, isRemoved: isRemoved))
        entriesHaveChanged()
    }

    private func entriesHaveChanged() {
        rows.show(entries.map { $0.row })
        rows.setIsHidden(entries.isEmpty)
        dialog.confirmButton.isEnabled = !entries.isEmpty && !isRunning
        showError(nil)
        showHint()
    }

    private func showHint() {
        let planned = CustomFieldChange(
            given: entries.filter { !$0.isRemoved }.map { ($0.field, .null) }, removed: entries.filter { $0.isRemoved }.map { $0.field }
        )
        let warnings = planned.warnings(present: counts)
        hint.setText(entries.isEmpty ? "Wähle, welche Felder du setzen oder entfernen möchtest." : warnings.joined(separator: "\n"))
        hint.setIsHidden(hint.stringValue.isEmpty)
        fitHeight()
    }

    // MARK: - Saving

    private func value(of entry: Entry) -> Result<AnyCodableValue, CustomFieldInput.Problem> {
        if let date = entry.row.control as? DateValueView { return CustomFieldInput.check(date.isoValue, for: entry.field) }
        if let text = entry.row.control as? TextValueView { return CustomFieldInput.check(text.text, for: entry.field) }
        guard let value = entry.value, !value.isNull else { return .failure(CustomFieldInput.missing(entry.field)) }
        return .success(value)
    }

    override func confirm() {
        guard isShown, !isRunning, !entries.isEmpty else { return }
        var change = CustomFieldChange(removed: entries.filter { $0.isRemoved }.map { $0.field })
        for entry in entries where !entry.isRemoved {
            switch value(of: entry) {
            case .success(let value): change.given.append((entry.field, value))
            case .failure(let problem):
                showError(problem.message)
                rows.reveal(entry.row)
                (entry.row.control as? TextValueView)?.focus()
                return
            }
        }
        showError(nil)
        setRunning(true)
        // What was typed stays until the server has taken it.
        state.documentActions.change(change, of: targets) { [weak self, state] problem in
            guard let self = self, self.isShown else {
                if let problem = problem { state.showToast(problem, isError: true) }
                return
            }
            self.setRunning(false)
            if let problem = problem { self.showError(problem) } else { self.closeDialog() }
        }
    }

    private func setRunning(_ isRunning: Bool) {
        self.isRunning = isRunning
        dialog.confirmButton.isEnabled = !isRunning
        dialog.confirmButton.setTitle(isRunning ? "Wird übernommen …" : "Übernehmen")
        for button in [setButton, removeButton] { button.isEnabled = !isRunning }
    }

    // MARK: - Demo

    func addForDemo(_ field: CustomField, text: String? = nil, isRemoved: Bool = false) {
        add(field, isRemoved: isRemoved)
        if let text = text { typeForDemo(text, at: entries.count - 1) }
    }

    func typeForDemo(_ text: String, at index: Int) { (entries[index].row.control as? TextValueView)?.show(text) }

    var demoHint: String { hint.stringValue }
    /// Whether every row is as wide as the dialog and shows its value.
    var demoFits: Bool {
        window?.layoutIfNeeded()
        return entries.allSatisfy { $0.row.frame.width > dialog.contentWidth && $0.row.control.frame.width > 30 }
    }
}

/// Rows with values that scroll as soon as they would make the dialog too high.
private final class ScrollingRowsView: NSView {
    private let scroll = OverlayScrollView()
    private let rows = ValueRowsView()
    private static let highest: CGFloat = 7.5 * (ValueStyle.rowHeight + ValueStyle.rowSpacing)

    init() {
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = rows
        addSubview(scroll)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var alignmentRectInsets: NSEdgeInsets { ValueStyle.groundInsets }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: min(rows.intrinsicContentSize.height, Self.highest))
    }

    func show(_ newRows: [ValueRowView]) {
        rows.show(newRows)
        invalidateIntrinsicContentSize()
        placeRows()
        if let last = newRows.last { reveal(last) }
    }

    func reveal(_ row: ValueRowView) { row.scrollToVisible(row.bounds) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeRows()
    }

    private func placeRows() {
        scroll.frame = bounds
        rows.frame = NSRect(x: 0, y: 0, width: bounds.width, height: rows.intrinsicContentSize.height)
    }
}
