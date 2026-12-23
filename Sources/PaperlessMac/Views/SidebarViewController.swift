import AppKit
import PaperlessCore

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let state: AppState

    /// Everything a row shows. Two equal rows look the same, so only different ones are touched.
    private enum RowItem: Equatable {
        case nav(NavRow)
        case divider(above: String)
        case sectionLabel(String)
        case collapsibleHeader(SectionKind, title: String, expanded: Bool)
        case emptyHint(String)
        case retryHint(String, error: String)

        /// The place in the list, whatever is currently shown there.
        var key: RowKey {
            switch self {
            case .nav(let row): return .nav(row.destination)
            case .divider(let section): return .divider(section)
            case .sectionLabel(let title): return .sectionLabel(title)
            case .collapsibleHeader(let kind, _, _): return .header(kind)
            case .emptyHint(let text): return .hint(text)
            case .retryHint: return .retry
            }
        }
    }

    private enum RowKey: Hashable {
        case nav(SidebarDestination)
        case divider(String)
        case sectionLabel(String)
        case header(SectionKind)
        case hint(String)
        case retry
    }

    private enum SectionKind: Hashable {
        case tags
        case correspondents
        case documentTypes
    }

    private var rows: [RowItem] = []
    private var expandedSections: Set<SectionKind> = [.tags]
    private var isShowingCollapsed: Bool?
    /// The rows of the narrow and the wide list have nothing in common that could glide.
    private var isShowingCollapsedRows = false

    /// The shadow lies behind the glass, which cuts off everything outside its round corners (N6).
    private let surface = FloatingSurfaceView(
        cornerRadius: RedesignTheme.radiusLG,
        shadow: RedesignTheme.Shadow.panel,
        glass: GlassSurfaceView(
            material: .sidebar,
            blendingMode: .withinWindow,
            glassTint: RedesignTheme.bgSidebarGlassTint,
            solidFallback: RedesignTheme.bgSidebarSolid,
            borderColor: RedesignTheme.borderSubtle,
            cornerRadius: RedesignTheme.radiusLG,
            showsBorder: true
        )
    )
    private var glassContainer: GlassSurfaceView { surface.glass }

    private let header = WindowDragView()
    private let windowButtons = WindowButtonsView()
    private var headerHeight: NSLayoutConstraint?
    private var brandLeading: NSLayoutConstraint?
    private var collapseButtonCenterY: NSLayoutConstraint?
    /// False in full screen, where the window buttons leave the sidebar.
    var showsWindowButtons = true {
        didSet {
            isShowingCollapsed = nil
            updateCollapsedChrome()
        }
    }
    private let brandTitleLabel = NSTextField(labelWithString: "Paperless")
    private let collapseButton = NSButton()

    private let scrollView = OverlayScrollView()
    private let tableView = KeyboardRowTableView()

    private let footerDivider = NSView()
    let userButton = SidebarUserButton()

    /// The header needs its own constraints per state: those of the wide layout
    /// cannot be satisfied at 68 pt and would push everything off-centre.
    private var expandedConstraints: [NSLayoutConstraint] = []
    private var collapsedConstraints: [NSLayoutConstraint] = []

    init(state: AppState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = SidebarRootView()
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in self?.applyChromeColors() }
        self.view = root

        surface.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.isGlassEnabled = state.isGlassEnabled
        root.addSubview(surface)

        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            surface.topAnchor.constraint(equalTo: root.topAnchor),
            surface.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        setupHeader()
        setupTable()
        setupFooter()
        applyChromeColors()
        updateCollapsedChrome()
        isShowingCollapsedRows = state.isSidebarCollapsed
        rows = makeRows()
        updateFooter()
    }

    /// For the check of the demo: destinations and initials of the rows on screen.
    var demoRows: [(destination: SidebarDestination, initials: String?)] {
        rows.compactMap { item in
            guard case .nav(let row) = item else { return nil }
            if case .initials(let text) = row.symbol { return (row.destination, text) }
            return (row.destination, nil)
        }
    }

    func refresh() {
        glassContainer.isGlassEnabled = state.isGlassEnabled
        updateCollapsedChrome()
        updateRows()
        updateFooter()
    }

    /// More rows coming or going at once than this are not worth following, unless they were asked for.
    private static let glidingRowLimit = 4

    /// Touches only the rows that show something else now. If rows come or go, those in between
    /// glide to their new place instead of jumping there.
    private func updateRows(isRequested: Bool = false) {
        let old = rows
        let new = makeRows()
        guard new != old else { return }
        rows = new
        let isSameWidth = isShowingCollapsedRows == state.isSidebarCollapsed
        isShowingCollapsedRows = state.isSidebarCollapsed

        guard let difference = RowDifference(from: old.map { $0.key }, to: new.map { $0.key }) else {
            tableView.reloadData()
            return
        }
        if !difference.isEmpty {
            let glides = !Motion.isReduced && view.window != nil && isSameWidth
                && (isRequested || difference.count <= Self.glidingRowLimit)
            guard glides else {
                tableView.reloadData()
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.duration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                tableView.beginUpdates()
                tableView.removeRows(at: difference.removed, withAnimation: [.effectFade, .slideUp])
                tableView.insertRows(at: difference.inserted, withAnimation: [.effectFade, .slideDown])
                tableView.endUpdates()
            }
        }
        // The rows that stay, in the order both lists share.
        let kept = zip(
            old.indices.filter { !difference.removed.contains($0) },
            new.indices.filter { !difference.inserted.contains($0) }
        )
        for (oldIndex, newIndex) in kept where old[oldIndex] != new[newIndex] {
            guard let cell = tableView.view(atColumn: 0, row: newIndex, makeIfNecessary: false) else { continue }
            configure(cell, with: new[newIndex])
        }
    }

    func updateGlass(_ enabled: Bool) {
        glassContainer.isGlassEnabled = enabled
    }

    /// Lets the sidebar glide from its former width to the one it was just given.
    func animateWidth(from oldWidth: CGFloat) {
        surface.animateWidth(from: oldWidth)
    }

    private func setupHeader() {
        header.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.addSubview(header)

        windowButtons.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(windowButtons)

        brandTitleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        brandTitleLabel.textColor = RedesignTheme.textPrimary
        brandTitleLabel.lineBreakMode = .byTruncatingTail
        brandTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(brandTitleLabel)

        collapseButton.isBordered = false
        collapseButton.bezelStyle = .regularSquare
        collapseButton.image = VectorIcons.icon(.sidebarToggle, size: 16, template: true)
        collapseButton.contentTintColor = RedesignTheme.textSecondary
        collapseButton.toolTip = "Seitenleiste ein-/ausblenden"
        collapseButton.setAccessibilityLabel("Seitenleiste ein-/ausblenden")
        collapseButton.target = self
        collapseButton.action = #selector(toggleCollapseClicked)
        collapseButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(collapseButton)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: glassContainer.topAnchor),
            header.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor),
            brandTitleLabel.centerYAnchor.constraint(equalTo: header.topAnchor, constant: RedesignTheme.sidebarHeaderCenter),
            collapseButton.widthAnchor.constraint(equalToConstant: 28),
            collapseButton.heightAnchor.constraint(equalToConstant: 28)
        ])
        NSLayoutConstraint.activate([
            windowButtons.centerYAnchor.constraint(equalTo: header.topAnchor, constant: RedesignTheme.sidebarHeaderCenter),
            windowButtons.widthAnchor.constraint(equalToConstant: WindowButtonsView.size.width),
            windowButtons.heightAnchor.constraint(equalToConstant: WindowButtonsView.size.height)
        ])
        expandedConstraints.append(windowButtons.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16))
        collapsedConstraints.append(windowButtons.centerXAnchor.constraint(equalTo: header.centerXAnchor))
        expandedConstraints += [
            brandTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: collapseButton.leadingAnchor, constant: -6),
            collapseButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -14)
        ]
        collapsedConstraints.append(collapseButton.centerXAnchor.constraint(equalTo: header.centerXAnchor))

        let height = header.heightAnchor.constraint(equalToConstant: 54)
        let leading = brandTitleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16)
        let buttonCenter = collapseButton.centerYAnchor.constraint(
            equalTo: header.topAnchor, constant: RedesignTheme.sidebarHeaderCenter
        )
        NSLayoutConstraint.activate([height, leading, buttonCenter])
        headerHeight = height
        brandLeading = leading
        collapseButtonCenterY = buttonCenter
    }

    private func setupTable() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: SidebarMetrics.rowSpacing)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.ringInset = NSSize(width: SidebarMetrics.cellInset, height: 1)
        tableView.canActivate = { [weak self] in self?.canActivate($0) ?? false }
        tableView.onActivate = { [weak self] row in
            guard let self = self, self.rows.indices.contains(row) else { return }
            self.activate(self.rows[row])
        }
        tableView.firstRow = { [weak self] in
            self?.rows.firstIndex { if case .nav(let row) = $0 { return row.isActive } else { return false } }
        }

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.addSubview(scrollView)

        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.addSubview(footerDivider)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 3),
            scrollView.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -4),

            footerDivider.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: glassContainer.bottomAnchor, constant: -SidebarMetrics.footerHeight),
            footerDivider.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private func setupFooter() {
        userButton.target = self
        userButton.action = #selector(settingsClicked)
        userButton.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.addSubview(userButton)
        // The same distances in both states, so the initials stay where they are.
        NSLayoutConstraint.activate([
            userButton.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor, constant: SidebarMetrics.inset),
            userButton.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor, constant: -SidebarMetrics.inset),
            userButton.heightAnchor.constraint(equalToConstant: SidebarUserButton.height),
            userButton.centerYAnchor.constraint(
                equalTo: glassContainer.bottomAnchor, constant: -SidebarMetrics.footerHeight / 2
            )
        ])
    }

    private func applyChromeColors() {
        let appearance = view.effectiveAppearance
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }

    private func updateCollapsedChrome() {
        let collapsed = state.isSidebarCollapsed
        guard isShowingCollapsed != collapsed else { return }
        isShowingCollapsed = collapsed
        brandTitleLabel.isHidden = collapsed
        // The window buttons sit in the header: next to the title, or above the toggle when collapsed.
        windowButtons.isHidden = !showsWindowButtons
        let stacked = collapsed && showsWindowButtons
        headerHeight?.constant = stacked ? 88 : 54
        collapseButtonCenterY?.constant = stacked ? 66 : RedesignTheme.sidebarHeaderCenter
        brandLeading?.constant = showsWindowButtons ? 16 + WindowButtonsView.size.width + 12 : 16
        // The scroller would cover the icons; scrolling itself keeps working.
        scrollView.hasVerticalScroller = !collapsed

        NSLayoutConstraint.deactivate(collapsed ? expandedConstraints : collapsedConstraints)
        NSLayoutConstraint.activate(collapsed ? collapsedConstraints : expandedConstraints)
    }

    private func updateFooter() {
        // The address of the server is only needed now and then: in the tooltip and in the settings.
        let name: String
        let place: String
        if state.isDemoMode {
            name = state.displayUsername
            place = "Erfundene Beispieldaten, ohne Server"
        } else if let session = state.session {
            name = state.displayUsername
            place = session.serverURL
        } else {
            name = "Nicht verbunden"
            place = "Mit keinem Paperless-Server verbunden"
        }
        let parts = name.split(separator: " ")
        let initials: String
        if !state.isDemoMode, state.session == nil {
            initials = "–"
        } else {
            initials = parts.count >= 2
                ? String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
                : String(name.prefix(2)).uppercased()
        }
        userButton.show(SidebarUserButton.Content(
            initials: initials,
            name: name,
            place: place,
            isActive: state.openDocument == nil && state.destination == .settings,
            isCollapsed: state.isSidebarCollapsed
        ))
    }

    private func makeRows() -> [RowItem] {
        let collapsed = state.isSidebarCollapsed

        func primary(
            _ destination: SidebarDestination,
            _ title: String,
            _ icon: VectorIcons.Name,
            count: Int = 0,
            isWarning: Bool = false
        ) -> RowItem {
            .nav(NavRow(
                destination: destination,
                title: title,
                symbol: .icon(icon, size: 16),
                count: count > 0 ? count : nil,
                isActive: isDestinationActive(destination),
                isCollapsed: collapsed,
                isWarning: isWarning,
                asksForAttention: count > 0
            ))
        }

        func entry(_ destination: SidebarDestination, _ title: String, _ symbol: NavRow.Symbol, count: Int?) -> RowItem {
            .nav(NavRow(
                destination: destination,
                title: title,
                symbol: symbol,
                count: count,
                isActive: state.destination == destination,
                isCollapsed: collapsed,
                isWarning: false,
                asksForAttention: false
            ))
        }

        var items: [RowItem] = [
            primary(.dashboard, "Startseite", .home),
            primary(.inbox, "Posteingang", .inbox, count: state.inboxCount),
            primary(.allDocuments, "Alle Dokumente", .files)
        ]

        // Studium Section (matching redesign-sidebar.component.html)
        items.append(.divider(above: "Studium"))
        if !collapsed {
            items.append(.sectionLabel("Studium"))
        }
        items.append(primary(.studiumCalendar, "Kalender", .calendar))
        items.append(primary(.studiumEvents, "Termine", .listBullet))
        items.append(primary(.studiumProblems, "Probleme", .warning, count: state.studiumProblemCount))

        let views = state.sidebarSavedViews
        let viewsError = collapsed ? nil : state.savedViewsError
        if !views.isEmpty || viewsError != nil {
            items.append(.divider(above: "Favoriten"))
            if !collapsed {
                items.append(.sectionLabel("Favoriten"))
            }
            // Without their names the views need something else to be told apart (N1).
            let initials = collapsed ? SavedViewInitials.labels(for: views.map { $0.name }) : []
            for (index, view) in views.enumerated() {
                let symbol: NavRow.Symbol = collapsed ? .initials(initials[index]) : .icon(.bookmark, size: 16)
                items.append(entry(.savedView(view.id), view.name, symbol, count: state.documentCount(for: view)))
            }
            if let error = viewsError {
                items.append(.retryHint(
                    views.isEmpty ? "Nicht geladen · Erneut versuchen" : "Nicht aktuell · Erneut versuchen",
                    error: error
                ))
            }
        }

        if !collapsed {
            appendSection(.tags, title: "Tags", emptyText: "Keine Tags", to: &items) {
                state.tags.filter { $0.isInboxTag != true }.map {
                    entry(.tag($0.id), $0.name, .dot(hex: $0.color), count: $0.documentCount)
                }
            }
            appendSection(.correspondents, title: "Korrespondenten", emptyText: "Keine Korrespondenten", to: &items) {
                state.correspondents.map {
                    entry(.correspondent($0.id), $0.name, .correspondent($0.id), count: $0.documentCount)
                }
            }
            appendSection(.documentTypes, title: "Dokumenttypen", emptyText: "Keine Dokumenttypen", to: &items) {
                state.documentTypes.map {
                    entry(.documentType($0.id), $0.name, .icon(.document, size: 14), count: $0.documentCount)
                }
            }
        }

        // The narrow sidebar leaves the management to the wide one and to the menu bar (N2).
        guard !collapsed else { return items }
        items.append(.divider(above: "Verwaltung"))
        items.append(.sectionLabel("Verwaltung"))
        items.append(primary(
            .tasks, "Aufgaben", .tasks,
            count: state.taskCounts.needsAttention + state.taskCounts.inProgress,
            isWarning: state.taskCounts.needsAttention > 0
        ))
        items.append(primary(.trash, "Papierkorb", .trash, count: state.trashedTotalCount))
        items.append(primary(.manage(.tags), "Stammdaten", .sliders))
        return items
    }

    private func appendSection(
        _ kind: SectionKind,
        title: String,
        emptyText: String,
        to items: inout [RowItem],
        entries: () -> [RowItem]
    ) {
        let isOpen = expandedSections.contains(kind)
        items.append(.divider(above: title))
        items.append(.collapsibleHeader(kind, title: title, expanded: isOpen))
        guard isOpen else { return }
        let rows = entries()
        items.append(contentsOf: rows.isEmpty ? [.emptyHint(emptyText)] : rows)
    }

    @objc private func toggleCollapseClicked() {
        state.isSidebarCollapsed.toggle()
    }

    @objc private func settingsClicked() {
        state.selectDestination(.settings)
    }

    @objc private func rowClicked() {
        let idx = tableView.clickedRow
        guard idx >= 0 && idx < rows.count else { return }
        activate(rows[idx])
    }

    private func canActivate(_ row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        switch rows[row] {
        case .nav, .collapsibleHeader, .retryHint: return true
        case .divider, .sectionLabel, .emptyHint: return false
        }
    }

    private func activate(_ item: RowItem) {
        switch item {
        case .nav(let row):
            state.selectDestination(row.destination)
        case .collapsibleHeader(let kind, _, _):
            toggleSection(kind)
        case .retryHint:
            state.retrySavedViews()
        case .divider, .sectionLabel, .emptyHint:
            break
        }
    }

    /// For tests and pictures of the demo.
    func toggleAllSections() {
        [SectionKind.tags, .correspondents, .documentTypes].forEach(toggleSection)
    }

    /// Whether the visible cells show what they should, also after rows have come and gone.
    var showsCurrentRows: Bool {
        guard tableView.numberOfRows == rows.count, rows == makeRows() else { return false }
        let visible = tableView.rows(in: tableView.visibleRect)
        guard let range = Range(visible) else { return false }
        return range.allSatisfy { index in
            guard case .nav(let row) = rows[index] else { return true }
            let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? SidebarNavCellView
            return cell?.shows(row) == true
        }
    }

    private func toggleSection(_ kind: SectionKind) {
        if expandedSections.contains(kind) {
            expandedSections.remove(kind)
        } else {
            expandedSections.insert(kind)
        }
        updateRows(isRequested: true)
    }

    private func isDestinationActive(_ dest: SidebarDestination) -> Bool {
        if case .manage = dest, case .manage = state.destination {
            return true
        }
        return state.destination == dest
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .nav(let nav): return nav.isCompact ? SidebarMetrics.compactRowHeight : SidebarMetrics.rowHeight
        case .divider: return SidebarMetrics.dividerRowHeight
        case .sectionLabel: return SidebarMetrics.sectionLabelHeight
        case .collapsibleHeader: return 28
        case .emptyHint: return 24
        case .retryHint: return 26
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let cell: NSView
        switch item {
        case .nav: cell = reusableCell("Nav") { SidebarNavCellView() }
        case .divider: cell = reusableCell("Divider") { SidebarDividerCellView() }
        case .sectionLabel: cell = reusableCell("Section") {
            SidebarTextCellView(
                font: RedesignTheme.fontSidebarSection, centerFromTop: SidebarMetrics.sectionLabelCenter
            )
        }
        case .emptyHint: cell = reusableCell("Hint") {
            SidebarTextCellView(font: RedesignTheme.fontMeta)
        }
        case .collapsibleHeader: cell = reusableCell("Header") { SidebarHeaderCellView() }
        case .retryHint: cell = reusableCell("Retry") {
            SidebarTextCellView(font: RedesignTheme.fontMetaMedium, color: RedesignTheme.accentText)
        }
        }
        configure(cell, with: item)
        return cell
    }

    private func reusableCell(_ name: String, make: () -> NSView) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier(name)
        if let cell = tableView.makeView(withIdentifier: identifier, owner: nil) {
            return cell
        }
        let cell = make()
        cell.identifier = identifier
        return cell
    }

    private func configure(_ cell: NSView, with item: RowItem) {
        switch item {
        case .nav(let row):
            let navCell = cell as? SidebarNavCellView
            navCell?.configure(row)
            navCell?.onPress = { [weak self] in self?.activate(item) }
        case .divider:
            break
        case .sectionLabel(let text), .emptyHint(let text):
            (cell as? SidebarTextCellView)?.configure(text: text)
        case .retryHint(let text, let error):
            let textCell = cell as? SidebarTextCellView
            textCell?.configure(text: text)
            textCell?.toolTip = error
            textCell?.onPress = { [weak self] in self?.activate(item) }
        case .collapsibleHeader(_, let title, let expanded):
            let headerCell = cell as? SidebarHeaderCellView
            headerCell?.configure(title: title, expanded: expanded)
            headerCell?.onPress = { [weak self] in self?.activate(item) }
        }
    }
}

private final class SidebarRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// Distances of the sidebar (N4, N5). Icons, initials and avatar keep their place when it gets narrow.
private enum SidebarMetrics {
    /// Free space beside every row, from the edge of the sidebar.
    static let inset: CGFloat = 11
    /// Part of `inset` inside the cells; the rest lies beside the list.
    static let cellInset: CGFloat = 3
    static let rowHeight: CGFloat = 36
    static let rowSpacing: CGFloat = 2
    /// Together with the spacing a rhythm of 30 pt.
    static let compactRowHeight: CGFloat = 30 - rowSpacing
    /// Square around the 16 pt icon.
    static let iconField: CGFloat = 28
    static let iconFieldX: CGFloat = 9
    /// 68 pt from the edge of the window, like in the web interface.
    static let textX: CGFloat = 45
    static let compactTextX: CGFloat = 34
    /// Centre of the coloured dots and small icons of tags, correspondents and types.
    static let compactIconCenterX: CGFloat = 17
    static let countInset: CGFloat = 10
    /// 14 pt above the line and 10 pt below it, together with the spacing of the rows.
    static let dividerTop: CGFloat = 14 - rowSpacing
    static let dividerRowHeight: CGFloat = dividerTop + 1 + 10 - rowSpacing
    static let sectionLabelHeight: CGFloat = 21
    static let sectionLabelCenter: CGFloat = 8
    static let footerHeight: CGFloat = 60
}

/// Content of a row that leads somewhere.
private struct NavRow: Equatable {
    enum Symbol: Equatable {
        case icon(VectorIcons.Name, size: CGFloat)
        case initials(String)
        case dot(hex: String?)
        case correspondent(Int)
    }

    let destination: SidebarDestination
    let title: String
    let symbol: Symbol
    let count: Int?
    let isActive: Bool
    let isCollapsed: Bool
    let isWarning: Bool
    /// Its number becomes a dot in the narrow sidebar.
    let asksForAttention: Bool

    /// Long lists of tags, correspondents and types have lower rows.
    var isCompact: Bool {
        switch destination {
        case .tag, .correspondent, .documentType: return true
        default: return false
        }
    }
}

private final class SidebarDividerCellView: NSView {
    private let line = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        line.wantsLayer = true
        addSubview(line)
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        line.frame = NSRect(
            x: SidebarMetrics.cellInset, y: SidebarMetrics.dividerTop,
            width: max(0, newSize.width - 2 * SidebarMetrics.cellInset), height: 1
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        line.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}

private final class SidebarTextCellView: NSView {
    private let label = NSTextField(labelWithString: "")

    /// Set only if the text does something.
    var onPress: (() -> Void)?

    /// - Parameter centerFromTop: Centre of the text; the middle of the row if there is none.
    init(font: NSFont, color: NSColor = RedesignTheme.textTertiary, centerFromTop: CGFloat? = nil) {
        super.init(frame: .zero)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(
                equalTo: leadingAnchor, constant: SidebarMetrics.cellInset + SidebarMetrics.countInset
            ),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            centerFromTop.map { label.centerYAnchor.constraint(equalTo: topAnchor, constant: $0) }
                ?? label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String) {
        label.setText(text)
    }

    override func isAccessibilityElement() -> Bool { onPress != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { onPress == nil ? super.accessibilityRole() : .button }
    override func accessibilityLabel() -> String? { onPress == nil ? super.accessibilityLabel() : label.stringValue }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress = onPress else { return false }
        onPress()
        return true
    }
}

private final class SidebarHeaderCellView: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        chevronView.contentTintColor = RedesignTheme.textTertiary
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chevronView)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(
                equalTo: leadingAnchor, constant: SidebarMetrics.cellInset + SidebarMetrics.countInset
            ),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.trailingAnchor.constraint(
                equalTo: trailingAnchor, constant: -SidebarMetrics.cellInset - SidebarMetrics.countInset
            ),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 12),
            chevronView.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    var onPress: (() -> Void)?
    private var isExpanded = false

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .disclosureTriangle }
    override func accessibilityLabel() -> String? { titleLabel.stringValue }
    override func accessibilityValue() -> Any? { isExpanded ? 1 : 0 }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }

    func configure(title: String, expanded: Bool) {
        titleLabel.setText(title)
        isExpanded = expanded
        toolTip = expanded ? "\(title) einklappen" : "\(title) ausklappen"
        chevronView.image = VectorIcons.icon(expanded ? .chevronDown : .chevronRight, size: 12, template: true)
    }
}

/// Placed by hand: with many tags the list has hundreds of rows, and all of them change their width at once.
private final class SidebarNavCellView: NSTableCellView {
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let regularFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let activeFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let badgeSize: CGFloat = 6

    private let bgView = NSView()
    private let iconView = NSImageView()
    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    /// Replaces the icon of views while the sidebar is collapsed (N1); created when it is needed.
    private var initialsView: SidebarInitialsView?
    /// Replaces the number while the sidebar is collapsed.
    private let badgeDot = NSView()
    private var row: NavRow?
    private var isActive = false
    private var isHovered = false
    private var isWarningBadge = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        bgView.wantsLayer = true
        bgView.layer?.cornerRadius = RedesignTheme.radiusSM
        addSubview(bgView)

        bgView.addSubview(iconView)

        dotView.wantsLayer = true
        bgView.addSubview(dotView)

        label.font = Self.regularFont
        label.lineBreakMode = .byTruncatingTail
        label.allowsExpansionToolTips = true
        bgView.addSubview(label)

        countLabel.font = Self.countFont
        countLabel.alignment = .right
        bgView.addSubview(countLabel)

        badgeDot.wantsLayer = true
        badgeDot.layer?.cornerRadius = Self.badgeSize / 2
        bgView.addSubview(badgeDot)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        guard let row = row else { return }
        let ground = bounds.insetBy(dx: SidebarMetrics.cellInset, dy: 0)
        bgView.frame = ground
        let middle = ground.height / 2
        func centered(x: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
            bgView.roundedToPixels(NSRect(x: x - width / 2, y: middle - height / 2, width: width, height: height))
        }

        let iconCenter = row.isCompact
            ? SidebarMetrics.compactIconCenterX
            : SidebarMetrics.iconFieldX + SidebarMetrics.iconField / 2
        if let image = iconView.image {
            iconView.frame = centered(x: iconCenter, width: image.size.width, height: image.size.height)
        }
        dotView.frame = centered(x: iconCenter, width: 8, height: 8)
        initialsView?.frame = centered(
            x: iconCenter, width: SidebarInitialsView.size.width, height: SidebarInitialsView.size.height
        )
        // In the upper right corner of the square around the icon.
        badgeDot.frame = bgView.roundedToPixels(NSRect(
            x: iconCenter + 8 - Self.badgeSize / 2, y: middle + 8 - Self.badgeSize / 2,
            width: Self.badgeSize, height: Self.badgeSize
        ))
        guard !row.isCollapsed else { return }

        var right = ground.width - SidebarMetrics.countInset
        if !countLabel.isHidden {
            let width = ValueStyle.width(of: countLabel.stringValue, font: Self.countFont)
            let height = ValueStyle.lineHeight(of: Self.countFont)
            countLabel.place(NSRect(x: right - width, y: middle - height / 2, width: width, height: height))
            right -= width + 6
        }
        let x = row.isCompact ? SidebarMetrics.compactTextX : SidebarMetrics.textX
        let height = ValueStyle.lineHeight(of: label.font ?? Self.regularFont)
        label.place(NSRect(x: x, y: middle - height / 2, width: max(0, right - x), height: height))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = tracking {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
        // Rows move under the resting mouse, which sends no event for it.
        if isHovered, !isUnderMouse {
            isHovered = false
            updateColors()
        }
    }

    var onPress: (() -> Void)?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func isAccessibilitySelected() -> Bool { isActive }

    override func accessibilityLabel() -> String? {
        guard let row = row else { return nil }
        return row.count.map { "\(row.title), \($0)" } ?? row.title
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
    }

    func shows(_ other: NavRow) -> Bool { row == other }

    func configure(_ new: NavRow) {
        guard new != row else {
            updateColors()
            return
        }
        let old = row
        row = new
        isActive = new.isActive
        isWarningBadge = new.isWarning
        let collapsed = new.isCollapsed

        toolTip = collapsed ? (new.count.map { "\(new.title) (\($0))" } ?? new.title) : nil
        badgeDot.setIsHidden(!collapsed || !new.asksForAttention)
        label.setIsHidden(collapsed)
        if old?.symbol != new.symbol {
            show(new.symbol)
        }
        label.setText(new.title)
        if old?.isActive != isActive {
            label.font = isActive ? Self.activeFont : Self.regularFont
        }
        if let count = new.count, !collapsed {
            countLabel.setText(String(count))
            countLabel.setIsHidden(false)
        } else {
            countLabel.setIsHidden(true)
        }
        needsLayout = true
        updateColors()
    }

    private func show(_ symbol: NavRow.Symbol) {
        var image: NSImage?
        var initials: String?
        var dot: (color: NSColor, cornerRadius: CGFloat)?
        switch symbol {
        case .icon(let name, let size): image = VectorIcons.icon(name, size: size, template: true)
        case .initials(let text): initials = text
        case .dot(let hex): dot = (NSColor.fromHex(hex) ?? RedesignTheme.textSecondary, 4)
        case .correspondent(let id): dot = (RedesignTheme.correspondentColor(for: id), 2.5)
        }
        if let image = image { iconView.image = image }
        iconView.setIsHidden(image == nil)
        dotView.setIsHidden(dot == nil)
        if let dot = dot {
            dotView.layer?.cornerRadius = dot.cornerRadius
            dotView.layer?.backgroundColor = RedesignTheme.resolveCGColor(dot.color, for: effectiveAppearance)
        }
        if let initials = initials {
            let view = initialsView ?? SidebarInitialsView()
            if initialsView == nil {
                initialsView = view
                bgView.addSubview(view, positioned: .below, relativeTo: badgeDot)
            }
            view.show(initials)
        }
        initialsView?.setIsHidden(initials == nil)
    }

    private func updateColors() {
        let appearance = effectiveAppearance
        badgeDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isWarningBadge ? RedesignTheme.warning : RedesignTheme.accent, for: appearance
        )
        initialsView?.isActive = isActive
        if isActive {
            bgView.layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft,
                for: appearance
            )
            label.textColor = RedesignTheme.accentText
            iconView.contentTintColor = RedesignTheme.accentText
            countLabel.textColor = isWarningBadge ? RedesignTheme.warning : RedesignTheme.accentText
        } else {
            bgView.layer?.backgroundColor = isHovered
                ? RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
                : NSColor.clear.cgColor
            label.textColor = RedesignTheme.textPrimary
            iconView.contentTintColor = RedesignTheme.textSecondary
            countLabel.textColor = isWarningBadge ? RedesignTheme.warning : RedesignTheme.textTertiary
        }
    }
}

/// The first letters of a view in a small field.
private final class SidebarInitialsView: NSView {
    static let size = NSSize(width: 24, height: 22)
    private static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private let label = NSTextField(labelWithString: "")

    var isActive = false {
        didSet { if isActive != oldValue { updateColors() } }
    }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusXS
        layer?.borderWidth = 1
        label.font = Self.font
        label.alignment = .center
        addSubview(label)
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(x: 0, y: (Self.size.height - height) / 2, width: Self.size.width, height: height))
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String) { label.setText(text) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: effectiveAppearance) }
        layer?.backgroundColor = isActive ? NSColor.clear.cgColor : color(RedesignTheme.bgSurfaceSubtle)
        layer?.borderColor = color(isActive ? RedesignTheme.accent.faded(0.5) : RedesignTheme.borderSubtle)
        label.textColor = isActive ? RedesignTheme.accentText : RedesignTheme.textSecondary
    }
}
