import AppKit
import PaperlessCore

/// The table of contents of a PDF: sections with their pages, the current one marked. Only rows in sight
/// have a view.
final class OutlineListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    static let width: CGFloat = 236
    private static let cellID = NSUserInterfaceItemIdentifier("OutlineRow")

    var onSelect: ((Int) -> Void)?
    private(set) var entries: [OutlineEntry] = []
    private(set) var currentRow: Int?

    private let scroll = OverlayScrollView()
    private let table = KeyboardRowTableView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("OutlineColumn"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = .zero
        table.rowHeight = OutlineRowView.height
        table.ringInset = NSSize(width: 6, height: 1)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.canActivate = { [weak self] in self?.leadsSomewhere($0) == true }
        table.onActivate = { [weak self] in self?.select($0) }
        table.firstRow = { [weak self] in self?.currentRow }
        table.setAccessibilityLabel("Inhaltsverzeichnis")

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 10, right: 0)
        scroll.autoresizingMask = [.width, .height]
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ new: [OutlineEntry]) {
        guard new != entries else { return }
        entries = new
        currentRow = nil
        table.reloadData()
        if !new.isEmpty { table.scrollRowToVisible(0) }
    }

    func setCurrentRow(_ row: Int?) {
        guard row != currentRow else { return }
        let changed = [currentRow, row]
        currentRow = row
        for case let index? in changed where index < entries.count {
            (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? OutlineRowView)?.isCurrent = index == row
        }
        if let row = row, row < entries.count { table.scrollRowToVisible(row) }
    }

    private func leadsSomewhere(_ row: Int) -> Bool { entries.indices.contains(row) && entries[row].page != nil }

    private func select(_ row: Int) {
        if leadsSomewhere(row) { onSelect?(row) }
    }

    @objc private func rowClicked() { select(table.clickedRow) }

    // MARK: - Rows

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: Self.cellID, owner: self) as? OutlineRowView) ?? OutlineRowView()
        cell.identifier = Self.cellID
        cell.show(entries[row])
        cell.isCurrent = row == currentRow
        return cell
    }
}

private final class OutlineRowView: NSTableCellView {
    static let height: CGFloat = 28
    private static let side: CGFloat = 8, padding: CGFloat = 9, indent: CGFloat = 12, gap: CGFloat = 8
    private static let chapterFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private static let sectionFont = NSFont.systemFont(ofSize: 12.5)
    private static let pageFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)

    var isCurrent = false {
        didSet { if isCurrent != oldValue { applyColors() } }
    }

    private let ground = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let pageLabel = NSTextField(labelWithString: "")
    private var entry = OutlineEntry(title: "", level: 0, page: nil)
    private var isHovered = false {
        didSet { if isHovered != oldValue { applyColors() } }
    }
    private var hover: HoverTracker?

    init() {
        super.init(frame: .zero)
        ground.wantsLayer = true
        ground.layer?.cornerRadius = RedesignTheme.radiusSM
        addSubview(ground)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)
        pageLabel.font = Self.pageFont
        addSubview(pageLabel)
        hover = HoverTracker(self) { [weak self] in self?.isHovered = $0 }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }

    override var isFlipped: Bool { true }

    func show(_ new: OutlineEntry) {
        entry = new
        isHovered = false
        titleLabel.font = new.level == 0 ? Self.chapterFont : Self.sectionFont
        titleLabel.setText(new.title)
        pageLabel.setText(new.page.map(String.init) ?? "")
        let place = new.page.map { ", Seite \($0)" } ?? ""
        toolTip = new.title + place
        setAccessibilityLabel(new.title + place)
        applyColors()
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        ground.frame = roundedToPixels(bounds.insetBy(dx: Self.side, dy: 1))
        var right = ground.frame.maxX - Self.padding
        if !pageLabel.stringValue.isEmpty {
            let width = ValueStyle.width(of: pageLabel.stringValue, font: Self.pageFont)
            let height = ValueStyle.lineHeight(of: Self.pageFont)
            pageLabel.place(NSRect(x: right - width, y: (bounds.height - height) / 2, width: width, height: height))
            right -= width + Self.gap
        }
        let left = ground.frame.minX + Self.padding + CGFloat(min(entry.level, OutlineRows.deepestIndent)) * Self.indent
        let height = ValueStyle.lineHeight(of: titleLabel.font ?? Self.sectionFont)
        titleLabel.place(NSRect(x: left, y: (bounds.height - height) / 2, width: max(0, right - left), height: height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let isLink = entry.page != nil
        let color = isCurrent ? RedesignTheme.accentSoft : isHovered && isLink ? RedesignTheme.bgPill : NSColor.clear
        ground.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: effectiveAppearance)
        titleLabel.textColor = isCurrent ? RedesignTheme.accentText
            : isLink ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
        pageLabel.textColor = isCurrent ? RedesignTheme.accentText : RedesignTheme.textSecondary
        setAccessibilityValue(isCurrent ? "Aktueller Abschnitt" : nil)
    }
}
