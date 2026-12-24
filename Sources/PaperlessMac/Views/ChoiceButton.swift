import AppKit
import PaperlessCore

/// B4: shows the picked entry and lets the user pick another one, in place of `NSPopUpButton`.
/// Short lists open as a menu, long ones as a list with a search field.
final class ChoiceButton: NSButton, ValueControl {
    enum Style {
        /// Value of a row in the inspector (B3): bold text without a border.
        case inline
        /// Grey pill for filters and forms.
        case pill
    }

    /// The new entry, or nothing if the user picked the empty one.
    var onSelect: ((Int?) -> Void)?
    var onWidthChange: (() -> Void)?

    private let style: Style
    private let placeholder: String
    private let allowsEmpty: Bool
    private let name: String
    private let backdrop: ValueBackdropView
    private let label = NSTextField(labelWithString: "")
    private let arrows = NSImageView()
    private var hover: HoverTracker?
    private var entries: [ChoiceEntry] = []
    private(set) var selectedID: Int?
    private lazy var popover = ChoicePopover()

    static let pillHeight: CGFloat = 32
    private static let arrowSize: CGFloat = 10

    /// - Parameters:
    ///   - placeholder: Shown if nothing is picked; also the name of the empty entry.
    ///   - allowsEmpty: Whether the user may pick nothing.
    init(style: Style, placeholder: String, allowsEmpty: Bool = true, accessibilityLabel: String) {
        self.style = style
        self.placeholder = placeholder
        self.allowsEmpty = allowsEmpty
        name = accessibilityLabel
        backdrop = style == .pill
            ? ValueBackdropView(cornerRadius: Self.pillHeight / 2, isAlwaysFilled: true)
            : ValueBackdropView()
        super.init(frame: .zero)
        isBordered = false
        title = ""
        imagePosition = .noImage
        focusRingType = .none
        wantsLayer = true
        backdrop.isWhiteWhenFocused = false
        addSubview(backdrop)

        label.lineBreakMode = .byTruncatingTail
        label.alignment = style == .inline ? .right : .left
        addSubview(label)

        arrows.image = VectorIcons.icon(.chevronUpDown, size: Self.arrowSize, template: true)
        arrows.contentTintColor = RedesignTheme.textTertiary
        addSubview(arrows)

        target = self
        action = #selector(open)
        sendAction(on: .leftMouseDown)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(accessibilityLabel)
        hover = HoverTracker(self) { [weak self] in
            guard let self = self else { return }
            self.backdrop.isHovered = $0 && self.isEnabled
        }
        showSelection()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }

    // MARK: - Contents

    /// Changes only what differs, so it can be called on every update.
    func show(_ newEntries: [ChoiceEntry], selectedID newID: Int?) {
        guard newID != selectedID || newEntries != entries else { return }
        entries = newEntries
        selectedID = newID
        showSelection()
    }

    private func showSelection() {
        let picked = entries.first { $0.id == selectedID }
        let text = picked?.title ?? placeholder
        let isValue = picked != nil || style == .pill
        label.font = isValue ? ValueStyle.valueFont : ValueStyle.labelFont
        label.textColor = isValue ? RedesignTheme.textPrimary : RedesignTheme.textTertiary
        label.setText(text)
        toolTip = "\(name): \(text)"
        setAccessibilityValue(text)
        needsLayout = true
        if style == .pill { invalidateIntrinsicContentSize() }
        onWidthChange?()
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.45 }
    }

    // MARK: - Layout

    private var textWidth: CGFloat {
        ValueStyle.width(of: label.stringValue, font: label.font ?? ValueStyle.valueFont)
    }

    func preferredWidth(maximum: CGFloat) -> CGFloat {
        min(maximum, textWidth + 6 + Self.arrowSize)
    }

    override var intrinsicContentSize: NSSize {
        switch style {
        case .inline:
            return NSSize(width: textWidth + 6 + Self.arrowSize + 2 * ValueStyle.outset, height: ValueStyle.rowHeight)
        case .pill: return NSSize(width: 12 + textWidth + 7 + Self.arrowSize + 11, height: Self.pillHeight)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let left: CGFloat = style == .pill ? 12 : ValueStyle.outset
        let right: CGFloat = style == .pill ? 11 : ValueStyle.outset
        backdrop.frame = bounds
        let size = Self.arrowSize
        arrows.frame = roundedToPixels(NSRect(
            x: bounds.width - right - size, y: (bounds.height - size) / 2, width: size, height: size
        ))
        let height = ValueStyle.lineHeight(of: label.font ?? ValueStyle.valueFont)
        label.place(NSRect(
            x: left, y: (bounds.height - height) / 2,
            width: max(0, bounds.width - left - right - size - (style == .pill ? 7 : 6)), height: height
        ))
    }

    // MARK: - Keyboard

    override func becomeFirstResponder() -> Bool {
        let isFirst = super.becomeFirstResponder()
        // A click opens the list right away; the ring is for people who came with the keyboard.
        if isFirst, FocusRing.isKeyboardInUse { backdrop.isFocused = true }
        return isFirst
    }

    override func resignFirstResponder() -> Bool {
        backdrop.isFocused = false
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        // ↑ and ↓ open the list, as in every other pop-up button.
        if event.keyCode == 125 || event.keyCode == 126 { open() } else { super.keyDown(with: event) }
    }

    // MARK: - Picking

    var opensMenu: Bool { entries.count <= ChoiceFilter.menuLimit }

    @objc private func open() {
        guard isEnabled else { return }
        if opensMenu {
            makeMenu().popUp(
                positioning: nil,
                at: NSPoint(x: 0, y: isFlipped ? bounds.height + 4 : -4),
                in: self
            )
            return
        }
        popover.toggle(from: self, options: ChoicePopover.Options(
            entries: entries, selectedID: selectedID, emptyTitle: allowsEmpty ? placeholder : nil,
            searchPlaceholder: "\(name) suchen"
        ), onPick: { [weak self] in self?.pick($0) })
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if allowsEmpty {
            menu.addItem(makeItem(title: placeholder, id: nil))
            menu.addItem(.separator())
        }
        for entry in entries { menu.addItem(makeItem(title: entry.title, id: entry.id)) }
        return menu
    }

    private func makeItem(title: String, id: Int?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(menuPicked(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = id
        item.state = id == selectedID ? .on : .off
        return item
    }

    @objc private func menuPicked(_ sender: NSMenuItem) {
        pick(sender.representedObject as? Int)
    }

    private func pick(_ id: Int?) {
        guard id != selectedID else { return }
        selectedID = id
        showSelection()
        onSelect?(id)
    }
}

// MARK: - List with Search

/// Opens a list with a search field below a view. One of them serves one button.
final class ChoicePopover: NSObject, NSPopoverDelegate {
    struct Options {
        var entries: [ChoiceEntry]
        var selectedID: Int?
        /// Title of the entry that stands for nothing, if there is one.
        var emptyTitle: String?
        var searchPlaceholder: String
        /// Shown if there is nothing to pick from at all.
        var emptyListText = "Keine Treffer"
    }

    private var popover: NSPopover?
    private var focus: FocusKeeper?
    private(set) var picker: ChoicePickerController?

    /// - Parameter onCreate: Makes a new entry of what was typed. Without it only known ones can be picked.
    func toggle(
        from view: NSView, options: Options, onPick: @escaping (Int?) -> Void, onCreate: ((String) -> Void)? = nil
    ) {
        if let shown = popover, shown.isShown {
            shown.performClose(nil)
            return
        }
        let picker = ChoicePickerController(options: options, onPick: { [weak self] id in
            self?.close()
            onPick(id)
        }, onCreate: onCreate.map { create in
            { [weak self] name in
                self?.close()
                create(name)
            }
        }, onCancel: { [weak self] in self?.close() })
        let popover = GlassPopover()
        popover.contentViewController = picker
        popover.behavior = .transient
        popover.delegate = self
        self.popover = popover
        self.picker = picker
        focus = FocusKeeper(view.window)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func close() {
        popover?.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        picker = nil
        focus?.restore()
        focus = nil
    }
}

final class ChoicePickerController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row: Equatable {
        case empty(String)
        case entry(ChoiceEntry)
        case create(String)
        case hint(String)
    }

    private static let rowHeight: CGFloat = 30
    private static let width: CGFloat = 260
    private static let cellID = NSUserInterfaceItemIdentifier("choice")

    private let options: ChoicePopover.Options
    private let onPick: (Int?) -> Void
    private let onCreate: ((String) -> Void)?
    private let search: PillSearchField
    private let scroll = OverlayScrollView()
    private let table = HoverTableView()
    private var rows: [Row] = []

    init(
        options: ChoicePopover.Options,
        onPick: @escaping (Int?) -> Void,
        onCreate: ((String) -> Void)?,
        onCancel: @escaping () -> Void
    ) {
        self.options = options
        self.onPick = onPick
        self.onCreate = onCreate
        search = PillSearchField(placeholder: options.searchPlaceholder, height: 32)
        super.init(nibName: nil, bundle: nil)
        search.onTextChange = { [weak self] in self?.showMatches(for: $0) }
        search.onClear = { [weak self] in self?.showMatches(for: "") }
        search.onMove = { [weak self] in self?.moveHighlight(by: $0) }
        search.onSubmit = { [weak self] _ in self?.pickHighlighted() }
        search.onCancel = onCancel
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let column = NSTableColumn(identifier: Self.cellID)
        column.width = Self.width - 12
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.allowsEmptySelection = true
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.onHover = { [weak self] in self?.highlight($0) }
        table.setAccessibilityLabel(options.searchPlaceholder)

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        showMatches(for: "")
        let count = max(CGFloat(rows.count) + (onCreate == nil ? 0 : 1), 2)
        let listHeight = min(count * Self.rowHeight, 8 * Self.rowHeight)
        let size = NSSize(width: Self.width, height: 10 + 32 + 8 + listHeight + 6)
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        for view in [search, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -6)
        ])
        view = root
        preferredContentSize = size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        search.focus()
        if let index = rows.firstIndex(where: isPicked) { table.scrollRowToVisible(index) }
    }

    func setQueryForDemo(_ text: String) {
        search.stringValue = text
        showMatches(for: text)
    }

    /// What the list offers now, in words.
    var shownTitles: [String] {
        rows.map {
            switch $0 {
            case .empty(let title), .hint(let title): return title
            case .entry(let entry): return entry.title
            case .create(let name): return "„\(name)“ neu anlegen"
            }
        }
    }

    private func showMatches(for query: String) {
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var next: [Row] = []
        if !isSearching, let title = options.emptyTitle { next.append(.empty(title)) }
        next += ChoiceFilter.matches(options.entries, query: query).map(Row.entry)
        if onCreate != nil, let name = ChoiceFilter.newName(for: query, existing: options.entries) { next.append(.create(name)) }
        if next.isEmpty { next = [.hint(isSearching ? "Keine Treffer" : options.emptyListText)] }
        guard next != rows else { return }
        rows = next
        table.reloadData()
        highlight(isSearching ? 0 : rows.firstIndex(where: isPicked))
    }

    private func isPicked(_ row: Row) -> Bool {
        switch row {
        case .empty: return options.selectedID == nil
        case .entry(let entry): return entry.id == options.selectedID
        case .create, .hint: return false
        }
    }

    private func highlight(_ index: Int?) {
        if let index = index, rows.indices.contains(index) {
            if table.selectedRow != index { table.selectRowIndexes([index], byExtendingSelection: false) }
        } else {
            table.deselectAll(nil)
        }
    }

    private func moveHighlight(by step: Int) {
        let current = table.selectedRow >= 0 ? table.selectedRow : nil
        guard let next = ChoiceFilter.movedHighlight(current, by: step, count: rows.count) else { return }
        highlight(next)
        table.scrollRowToVisible(next)
    }

    @objc private func rowClicked() { pick(table.clickedRow) }

    private func pickHighlighted() { pick(table.selectedRow) }

    private func pick(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        switch rows[index] {
        case .empty: onPick(nil)
        case .entry(let entry): onPick(entry.id)
        case .create(let name): onCreate?(name)
        case .hint: break
        }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .hint = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ChoiceRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? ChoiceCellView ?? ChoiceCellView(id: Self.cellID)
        let content = rows[row]
        switch content {
        case .empty(let title):
            cell.show(title: title, style: .secondary, dot: nil, isPicked: isPicked(content))
        case .entry(let entry):
            cell.show(title: entry.title, style: .normal, dot: NSColor.fromHex(entry.color), isPicked: isPicked(content))
        case .create(let name):
            cell.show(title: "„\(name)“ neu anlegen", style: .action, dot: nil, isPicked: false)
        case .hint(let text):
            cell.show(title: text, style: .secondary, dot: nil, isPicked: false)
        }
        return cell
    }
}

/// Highlights the row below the mouse, like a menu.
final class HoverTableView: NSTableView {
    var onHover: ((Int?) -> Void)?
    var onRightClick: ((Int) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = tracking { removeTrackingArea(old) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        onHover?(index >= 0 ? index : nil)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let onRightClick = onRightClick else { return super.rightMouseDown(with: event) }
        onRightClick(row(at: convert(event.locationInWindow, from: nil)))
    }
}

final class ChoiceRowView: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        RedesignTheme.bgPillHover.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
}

private final class ChoiceCellView: NSView {
    enum Style { case normal, secondary, action }

    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private let mark = NSImageView()
    private var dotColor: NSColor?
    private var hasIcon = false

    init(id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        label.lineBreakMode = .byTruncatingTail
        for view in [dot, label, mark] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(title: String, style: Style, dot color: NSColor?, isPicked: Bool) {
        label.setText(title)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: style == .secondary ? .regular : .medium)
        switch style {
        case .normal: label.textColor = RedesignTheme.textPrimary
        case .secondary: label.textColor = RedesignTheme.secondaryOnGlass
        case .action: label.textColor = RedesignTheme.accentOnGlass
        }
        dotColor = color
        dot.isHidden = color == nil
        hasIcon = style == .action || isPicked
        mark.isHidden = !hasIcon
        mark.image = VectorIcons.icon(style == .action ? .plus : .check, size: 11, template: true)
        mark.contentTintColor = RedesignTheme.accentOnGlass
        applyColors()
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        var left: CGFloat = 10
        if dotColor != nil {
            dot.frame = roundedToPixels(NSRect(x: left, y: (bounds.height - 8) / 2, width: 8, height: 8))
            left += 16
        }
        if hasIcon {
            mark.frame = roundedToPixels(NSRect(x: bounds.width - 21, y: (bounds.height - 11) / 2, width: 11, height: 11))
        }
        let height = ValueStyle.lineHeight(of: label.font ?? ValueStyle.labelFont)
        label.place(NSRect(
            x: left, y: (bounds.height - height) / 2,
            width: max(0, bounds.width - left - (hasIcon ? 28 : 10)), height: height
        ))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        dot.layer?.backgroundColor = dotColor.map { RedesignTheme.resolveCGColor($0, for: effectiveAppearance) }
    }
}
