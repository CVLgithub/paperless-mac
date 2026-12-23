import AppKit
import PaperlessCore

// F6: what the card with the extended filters is made of.

// MARK: - Search

/// One pill for what to search in and what to search for.
final class FilterSearchBar: NSView, NSTextFieldDelegate {
    var onKind: ((DocumentSearchKind) -> Void)?
    var onComparison: ((ASNComparison) -> Void)?
    /// The text and whether the user is done with it.
    var onText: ((String, Bool) -> Void)?

    private let backdrop = ValueBackdropView(cornerRadius: 18, isAlwaysFilled: true)
    private let kindButton = ChoiceButton(style: .inline, placeholder: "", allowsEmpty: false, accessibilityLabel: "Suchen in")
    private let comparisonButton = ChoiceButton(style: .inline, placeholder: "", allowsEmpty: false, accessibilityLabel: "Vergleich")
    private let dividers = [NSView(), NSView()]
    private let icon = NSImageView()
    private let field = FocusReportingTextField()
    private let clearButton = PlainButton(cornerRadius: 10)
    private var kind = DocumentSearchKind.titleContent
    private var comparison = ASNComparison.equals

    init() {
        super.init(frame: .zero)
        addSubview(backdrop)
        kindButton.onSelect = { [weak self] id in
            if let kind = id.flatMap(DocumentSearchKind.init(rawValue:)) { self?.onKind?(kind) }
        }
        comparisonButton.onSelect = { [weak self] id in
            if let comparison = id.flatMap(ASNComparison.init(rawValue:)) { self?.onComparison?(comparison) }
        }
        for divider in dividers {
            divider.wantsLayer = true
            addSubview(divider)
        }
        icon.image = VectorIcons.icon(.search, size: 14, template: true)
        icon.contentTintColor = RedesignTheme.textTertiary

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 13)
        field.textColor = RedesignTheme.textPrimary
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Suchbegriff")
        field.onFocusChange = { [weak self] _ in self?.backdrop.isFocused = true }

        clearButton.image = VectorIcons.icon(.close, size: 10, template: true)
        clearButton.imagePosition = .imageOnly
        clearButton.contentTintColor = RedesignTheme.textSecondary
        clearButton.toolTip = "Suche leeren"
        clearButton.setAccessibilityLabel("Suche leeren")
        clearButton.target = self
        clearButton.action = #selector(clear)
        clearButton.isHidden = true
        for view in [kindButton, comparisonButton, icon, field, clearButton] as [NSView] { addSubview(view) }
        showChoices()
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var text: String { field.stringValue }

    func focus() {
        if field.isEnabled { window?.makeFirstResponder(field) }
    }

    override func mouseDown(with event: NSEvent) { focus() }

    func show(kind newKind: DocumentSearchKind, comparison newComparison: ASNComparison) {
        guard newKind != kind || newComparison != comparison else { return }
        kind = newKind
        comparison = newComparison
        showChoices()
    }

    func showText(_ text: String) {
        guard field.stringValue != text else { return }
        field.stringValue = text
        updateClearButton()
    }

    private func showChoices() {
        kindButton.show(DocumentSearchKind.allCases.map { ChoiceEntry(id: $0.rawValue, title: $0.title) }, selectedID: kind.rawValue)
        comparisonButton.show(ASNComparison.allCases.map { ChoiceEntry(id: $0.rawValue, title: $0.title) }, selectedID: comparison.rawValue)
        let takesText = kind != .duplicates && (kind != .asn || comparison.needsNumber)
        if !takesText { field.stringValue = "" }
        field.isEnabled = takesText
        field.placeholderAttributedString = NSAttributedString(
            string: kind == .asn && !takesText ? "Keine Nummer nötig" : kind.placeholder,
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: RedesignTheme.textTertiary]
        )
        comparisonButton.isHidden = kind != .asn
        dividers[1].isHidden = kind != .asn
        updateClearButton()
        needsLayout = true
    }

    private func updateClearButton() {
        clearButton.setIsHidden(field.stringValue.isEmpty)
    }

    @objc private func clear() {
        field.stringValue = ""
        updateClearButton()
        onText?("", true)
    }

    // MARK: Layout

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        var x: CGFloat = 13
        let choices = [kindButton] + (comparisonButton.isHidden ? [] : [comparisonButton])
        for (index, button) in choices.enumerated() {
            let width = ceil(button.intrinsicContentSize.width)
            button.frame = roundedToPixels(NSRect(
                x: x - ValueStyle.outset, y: (bounds.height - ValueStyle.rowHeight) / 2, width: width, height: ValueStyle.rowHeight
            ))
            x += width - 2 * ValueStyle.outset + 10
            dividers[index].frame = roundedToPixels(NSRect(x: x, y: 1, width: 1, height: bounds.height - 2))
            x += 11
        }
        icon.frame = roundedToPixels(NSRect(x: x, y: (bounds.height - 14) / 2, width: 14, height: 14))
        x += 14 + 8
        let height = ValueStyle.lineHeight(of: field.font ?? ValueStyle.valueFont)
        field.place(NSRect(x: x, y: (bounds.height - height) / 2, width: max(0, bounds.width - x - 34), height: height))
        clearButton.frame = roundedToPixels(NSRect(x: bounds.width - 29, y: (bounds.height - 20) / 2, width: 20, height: 20))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let color = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
        dividers.forEach { $0.layer?.backgroundColor = color }
    }

    // MARK: Typing

    func controlTextDidChange(_ obj: Notification) {
        updateClearButton()
        onText?(field.stringValue, false)
    }

    func controlTextDidEndEditing(_ obj: Notification) { backdrop.isFocused = false }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            onText?(field.stringValue, true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if field.stringValue.isEmpty { window?.makeFirstResponder(nil) } else { clear() }
            return true
        default:
            return false
        }
    }
}

// MARK: - Pill

/// Opens the choices of one kind. Blue with a number once something is picked.
final class FilterMenuPill: PlainButton {
    static let height: CGFloat = 32
    private static let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)

    var onOpen: (() -> Void)?
    private let name: String
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badge = NSView()
    private let countLabel = NSTextField(labelWithString: "")
    private let arrow = NSImageView()
    private var count = 0

    init(title: String, icon iconName: VectorIcons.Name) {
        name = title
        super.init(cornerRadius: Self.height / 2)
        layer?.borderWidth = 1
        icon.image = VectorIcons.icon(iconName, size: 14, template: true)
        label.font = Self.font
        label.stringValue = title
        countLabel.font = Self.countFont
        countLabel.textColor = .white
        countLabel.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 8
        badge.isHidden = true
        badge.addSubview(countLabel)
        arrow.image = VectorIcons.icon(.chevronDown, size: 9, template: true)
        for view in [icon, label, badge, arrow] as [NSView] { addSubview(view) }
        target = self
        action = #selector(clicked)
        sendAction(on: .leftMouseDown)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(title)
        toolTip = "\(title) filtern"
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onOpen?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 125 { onOpen?() } else { super.keyDown(with: event) }
    }

    func show(count newCount: Int, detail: String?) {
        let tip = detail.map { "\(name): \($0)" } ?? "\(name) filtern"
        if toolTip != tip {
            toolTip = tip
            setAccessibilityValue(detail ?? "")
        }
        guard newCount != count else { return }
        count = newCount
        countLabel.stringValue = String(newCount)
        badge.isHidden = newCount == 0
        updateColors()
        needsLayout = true
    }

    private var labelWidth: CGFloat { ValueStyle.width(of: name, font: Self.font) }
    private var badgeWidth: CGFloat { max(16, ValueStyle.width(of: countLabel.stringValue, font: Self.countFont) + 9) }

    var preferredWidth: CGFloat { 13 + 14 + 8 + labelWidth + (count > 0 ? 7 + badgeWidth : 0) + 8 + 9 + 12 }

    override func layout() {
        super.layout()
        func centered(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
            roundedToPixels(NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height))
        }
        var x: CGFloat = 13
        icon.frame = centered(x, 14, 14)
        x += 22
        label.place(centered(x, labelWidth, ValueStyle.lineHeight(of: Self.font)))
        x += labelWidth
        if count > 0 {
            badge.frame = centered(x + 7, badgeWidth, 16)
            let height = ValueStyle.lineHeight(of: Self.countFont)
            countLabel.place(NSRect(x: 0, y: (16 - height) / 2, width: badgeWidth, height: height))
            x += 7 + badgeWidth
        }
        arrow.frame = centered(x + 8, 9, 9)
    }

    override func updateColors() {
        let appearance = effectiveAppearance
        let isActive = count > 0
        let fill = isActive
            ? (isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft)
            : (isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill)
        let border = isActive ? RedesignTheme.accent.faded(0.28) : RedesignTheme.borderSubtle
        layer?.backgroundColor = RedesignTheme.resolveCGColor(fill, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        badge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        label.textColor = isActive ? RedesignTheme.accentText : RedesignTheme.textPrimary
        let tint = isActive ? RedesignTheme.accentText : RedesignTheme.textSecondary
        icon.contentTintColor = tint
        arrow.contentTintColor = tint
    }
}

// MARK: - Similar Documents

/// Tells that only documents like another one are shown.
final class SimilarDocumentsBanner: NSView {
    var onRemove: (() -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let button = PillIconButton(icon: .close, title: "Entfernen", height: 26, iconSize: 10)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1
        isHidden = true
        icon.image = VectorIcons.icon(.sparkle, size: 14, template: true)
        icon.contentTintColor = RedesignTheme.accentText
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = RedesignTheme.accentText
        label.lineBreakMode = .byTruncatingTail
        button.target = self
        button.action = #selector(removeClicked)
        for view in [icon, label, button] as [NSView] { addSubview(view) }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String) { label.setText(text) }

    @objc private func removeClicked() { onRemove?() }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let width = ceil(button.intrinsicContentSize.width)
        button.frame = roundedToPixels(NSRect(x: bounds.width - width - 6, y: (bounds.height - 26) / 2, width: width, height: 26))
        icon.frame = roundedToPixels(NSRect(x: 12, y: (bounds.height - 14) / 2, width: 14, height: 14))
        let height = ValueStyle.lineHeight(of: label.font ?? ValueStyle.valueFont)
        label.place(NSRect(x: 34, y: (bounds.height - height) / 2, width: max(0, bounds.width - width - 50), height: height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.28), for: effectiveAppearance)
    }
}

// MARK: - Popovers

/// What stays open while the filter changes below it.
protocol FilterPopoverContent: NSViewController {
    func refresh()
}

/// Shows the choices below their pill. One of them serves all pills.
final class FilterPopover: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    private weak var anchor: NSView?
    private var focus: FocusKeeper?

    var window: NSWindow? { popover?.contentViewController?.view.window }

    func toggle(from view: NSView, content: () -> FilterPopoverContent) {
        let wasOpenHere = popover?.isShown == true && anchor === view
        popover?.performClose(nil)
        guard !wasOpenHere else { return }
        let new = GlassPopover()
        new.contentViewController = content()
        new.behavior = .transient
        new.delegate = self
        popover = new
        anchor = view
        focus = FocusKeeper(view.window)
        new.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func refresh() {
        guard let popover = popover, popover.isShown else { return }
        (popover.contentViewController as? FilterPopoverContent)?.refresh()
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        popover = nil
        focus?.restore()
        focus = nil
    }
}

/// A list in which several entries can be picked or left out.
final class FilterListController: NSViewController, FilterPopoverContent, NSTableViewDataSource, NSTableViewDelegate {
    struct Options {
        var entries: [ChoiceEntry]
        var searchPlaceholder: String
        var canExclude: Bool
        /// Whether one of the picked entries is enough. Nothing if there is no such choice.
        var matchesAny: Bool?
        var state: (Int) -> QuickFilter.PillState
        var onToggle: (Int, _ exclude: Bool) -> Void
        var onClear: () -> Void
        var onMatchesAny: (Bool) -> Void
    }

    private static let width: CGFloat = 288
    private static let rowHeight: CGFloat = 30
    private static let cellID = NSUserInterfaceItemIdentifier("filterChoice")

    private var options: Options
    private var rows: [ChoiceEntry] = []
    private var shownStates: [QuickFilter.PillState] = []
    private let mode = PillSegmentedControl<Bool>(height: 30, accessibilityLabel: "Verknüpfung")
    private let search: PillSearchField
    private let table = HoverTableView()
    private let scroll = OverlayScrollView()
    private let emptyLabel = NSTextField(labelWithString: "Keine Treffer")
    private let hint = NSTextField(labelWithString: "")
    private let clearButton = PillTextButton(title: "Aufheben", style: .neutral, height: 24)

    init(options: Options) {
        self.options = options
        search = PillSearchField(placeholder: options.searchPlaceholder, height: 32)
        super.init(nibName: nil, bundle: nil)
        search.onTextChange = { [weak self] in self?.showMatches(for: $0) }
        search.onClear = { [weak self] in self?.showMatches(for: "") }
        search.onMove = { [weak self] in self?.moveHighlight(by: $0) }
        search.onSubmit = { [weak self] _ in
            guard let self = self else { return }
            self.toggle(self.table.selectedRow, exclude: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
        }
        search.onCancel = { [weak self] in self?.view.window?.performClose(nil) }
        mode.onSelect = { [weak self] matchesAny in
            self?.options.matchesAny = matchesAny
            self?.showMode()
            self?.options.onMatchesAny(matchesAny)
        }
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
        table.onRightClick = { [weak self] in self?.toggle($0, exclude: true) }
        table.setAccessibilityLabel(options.searchPlaceholder)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = RedesignTheme.secondaryOnGlass
        hint.stringValue = options.canExclude ? "Rechtsklick schließt aus" : ""
        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.textColor = RedesignTheme.secondaryOnGlass
        clearButton.toolTip = "Auswahl aufheben"
        clearButton.target = self
        clearButton.action = #selector(clearClicked)

        let head: [NSView] = options.matchesAny == nil ? [search] : [mode, search]
        let listHeight = max(60, min(CGFloat(options.entries.count), 8) * Self.rowHeight)
        let headHeight: CGFloat = 32 + (options.matchesAny == nil ? 0 : 38)
        let size = NSSize(width: Self.width, height: 10 + headHeight + 8 + listHeight + 8 + 24 + 10)
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        for view in head + [scroll, emptyLabel, hint, clearButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        if options.matchesAny != nil {
            NSLayoutConstraint.activate([
                mode.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
                mode.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10)
            ])
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: root.topAnchor, constant: 10 + headHeight - 32),
            search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            scroll.heightAnchor.constraint(equalToConstant: listHeight),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 18),
            clearButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            clearButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            hint.centerYAnchor.constraint(equalTo: clearButton.centerYAnchor)
        ])
        view = root
        preferredContentSize = size
        showMode()
        showMatches(for: "")
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        search.focus()
    }

    func refresh() {
        let states = rows.map { options.state($0.id) }
        if states != shownStates {
            shownStates = states
            for index in rows.indices {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? FilterChoiceCell)?.show(rows[index], state: states[index])
            }
        }
        clearButton.isEnabled = options.entries.contains { options.state($0.id) != .normal }
    }

    private func showMode() {
        guard let matchesAny = options.matchesAny else { return }
        mode.update(segments: [
            PillSegmentedControl<Bool>.Segment(value: false, title: "Alle gewählten"),
            PillSegmentedControl<Bool>.Segment(value: true, title: "Mindestens einer")
        ], selected: matchesAny)
    }

    private func showMatches(for query: String) {
        rows = ChoiceFilter.matches(options.entries, query: query)
        shownStates = rows.map { options.state($0.id) }
        table.reloadData()
        emptyLabel.stringValue = options.entries.isEmpty ? "Keine Einträge vorhanden" : "Keine Treffer"
        emptyLabel.isHidden = !rows.isEmpty
        highlight(query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : 0)
        refresh()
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

    @objc private func rowClicked() {
        toggle(table.clickedRow, exclude: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
    }

    private func toggle(_ index: Int, exclude: Bool) {
        guard rows.indices.contains(index) else { return }
        options.onToggle(rows[index].id, exclude && options.canExclude)
        refresh()
    }

    @objc private func clearClicked() {
        options.onClear()
        refresh()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ChoiceRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? FilterChoiceCell ?? FilterChoiceCell(id: Self.cellID)
        cell.show(rows[row], state: options.state(rows[row].id))
        return cell
    }
}

/// Round mark, colour and name. What is left out has a minus in the mark and a line through the name.
private final class FilterChoiceCell: NSView {
    private static let markSize: CGFloat = 16
    private let mark = NSView()
    private let markIcon = NSImageView()
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private var entry: ChoiceEntry?
    private var state = QuickFilter.PillState.normal

    init(id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        mark.wantsLayer = true
        mark.layer?.cornerRadius = Self.markSize / 2
        mark.addSubview(markIcon)
        markIcon.contentTintColor = .white
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        label.lineBreakMode = .byTruncatingTail
        for view in [mark, dot, label] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ entry: ChoiceEntry, state: QuickFilter.PillState) {
        self.entry = entry
        self.state = state
        applyColors()
        needsLayout = true
        let word: String
        switch state {
        case .normal: word = "nicht gewählt"
        case .active: word = "gewählt"
        case .excluded: word = "ausgeschlossen"
        }
        label.setAccessibilityLabel("\(entry.title), \(word)")
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let size = Self.markSize
        mark.frame = roundedToPixels(NSRect(x: 9, y: (bounds.height - size) / 2, width: size, height: size))
        markIcon.frame = NSRect(x: 3.5, y: 3.5, width: 9, height: 9)
        var x: CGFloat = 9 + size + 9
        if entry?.color != nil {
            dot.frame = roundedToPixels(NSRect(x: x, y: (bounds.height - 8) / 2, width: 8, height: 8))
            x += 15
        }
        let height = ValueStyle.lineHeight(of: NSFont.systemFont(ofSize: 12.5, weight: .medium))
        label.place(NSRect(x: x, y: (bounds.height - height) / 2, width: max(0, bounds.width - x - 10), height: height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: effectiveAppearance) }
        let isExcluded = state == .excluded
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: isExcluded ? RedesignTheme.dangerOnGlass : RedesignTheme.textPrimary
        ]
        if isExcluded { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        label.attributedStringValue = NSAttributedString(string: entry?.title ?? "", attributes: attributes)
        mark.layer?.borderWidth = state == .normal ? 1.5 : 0
        mark.layer?.borderColor = color(RedesignTheme.borderStrong)
        switch state {
        case .normal: mark.layer?.backgroundColor = NSColor.clear.cgColor
        case .active: mark.layer?.backgroundColor = color(RedesignTheme.accent)
        case .excluded: mark.layer?.backgroundColor = color(RedesignTheme.dangerFill)
        }
        markIcon.isHidden = state == .normal
        markIcon.image = VectorIcons.icon(isExcluded ? .minus : .check, size: 9, template: true)
        let dotColor = NSColor.fromHex(entry?.color)
        dot.isHidden = dotColor == nil
        dot.layer?.backgroundColor = dotColor.map { color($0) }
    }
}

// MARK: - Dates

/// When documents were created and when they were added.
final class FilterDatesController: NSViewController, FilterPopoverContent {
    private struct Group {
        let from: DateValueView
        let to: DateValueView
        let read: (AdvancedFilterState) -> (String?, String?)
        let write: (inout AdvancedFilterState, String?, String?) -> Void
    }

    /// Room for all four buttons of a group in one line.
    private static let width: CGFloat = 456
    private var filter: AdvancedFilterState
    private let onChange: ((inout AdvancedFilterState) -> Void) -> Void
    private var groups: [Group] = []
    private var actions: [ObjectIdentifier: () -> Void] = [:]

    init(filter: AdvancedFilterState, onChange: @escaping ((inout AdvancedFilterState) -> Void) -> Void) {
        self.filter = filter
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let content = Self.width - 2 * DialogMetrics.wide
        let stack = NSStackView(views: [
            makeGroup("Erstellt", read: { ($0.createdFrom, $0.createdTo) }, write: { $0.createdFrom = $1; $0.createdTo = $2 }),
            makeGroup("Hinzugefügt", read: { ($0.addedFrom, $0.addedTo) }, write: { $0.addedFrom = $1; $0.addedTo = $2 })
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DialogMetrics.wide
        stack.edgeInsets = NSEdgeInsets(top: 14, left: DialogMetrics.wide, bottom: 14, right: DialogMetrics.wide)
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalToConstant: content).isActive = true }
        view = stack
        preferredContentSize = NSSize(width: Self.width, height: stack.fittingSize.height)
        showDates()
    }

    private func makeGroup(
        _ title: String, read: @escaping (AdvancedFilterState) -> (String?, String?),
        write: @escaping (inout AdvancedFilterState, String?, String?) -> Void
    ) -> NSView {
        let from = DateValueView(isOptional: true, accessibilityLabel: "\(title) ab", style: .pill)
        let to = DateValueView(isOptional: true, accessibilityLabel: "\(title) bis", style: .pill)
        let group = Group(from: from, to: to, read: read, write: write)
        let index = groups.count
        groups.append(group)
        for field in [from, to] {
            field.onChange = { [weak self] _ in self?.fieldChanged(index) }
        }
        let dates = DialogView.columns([DialogView.labeled("\(title) ab", from), DialogView.labeled("bis", to)])

        let presets = NSStackView()
        presets.orientation = .horizontal
        presets.spacing = 6
        for preset in DateRangePreset.allCases {
            presets.addArrangedSubview(makeButton(preset.title) { [weak self] in
                let range = preset.range(today: Date())
                self?.apply(index, range.from, range.to)
            })
        }
        let clear = makeButton("Leeren") { [weak self] in self?.apply(index, nil, nil) }
        presets.addArrangedSubview(clear)

        let stack = NSStackView(views: [dates, presets])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        dates.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func makeButton(_ title: String, action: @escaping () -> Void) -> NSButton {
        let button = PillTextButton(title: title, style: .neutral, height: 24)
        button.target = self
        button.action = #selector(buttonClicked(_:))
        actions[ObjectIdentifier(button)] = action
        return button
    }

    @objc private func buttonClicked(_ sender: NSButton) { actions[ObjectIdentifier(sender)]?() }

    /// A date that is not complete yet filters nothing.
    private func fieldChanged(_ index: Int) {
        let group = groups[index]
        func value(_ field: DateValueView, _ known: String?) -> String? {
            let iso = field.isoValue
            if iso.isEmpty { return nil }
            return GermanDateInput.isValid(iso: iso) ? iso : known
        }
        let known = group.read(filter)
        let from = value(group.from, known.0), to = value(group.to, known.1)
        guard from != known.0 || to != known.1 else { return }
        write(group, from, to)
    }

    private func apply(_ index: Int, _ from: String?, _ to: String?) {
        write(groups[index], from, to)
        showDates()
    }

    private func write(_ group: Group, _ from: String?, _ to: String?) {
        group.write(&filter, from, to)
        onChange { group.write(&$0, from, to) }
    }

    private func showDates() {
        for group in groups {
            let dates = group.read(filter)
            group.from.show(iso: dates.0 ?? "")
            group.to.show(iso: dates.1 ?? "")
        }
    }

    func refresh() {}
}
