import AppKit
import PaperlessCore

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let state: AppState

    /// Everything a row shows. Two equal rows look the same, so only different ones are touched.
    private enum RowItem: Equatable {
        case nav(NavRow)
        case divider(above: String, isCollapsed: Bool)
        case sectionLabel(String, isCollapsed: Bool)
        case collapsibleHeader(SectionKind, title: String, expanded: Bool)
        case emptyHint(String)
        case retryHint(String, error: String)

        /// The place in the list, whatever is currently shown there.
        var key: RowKey {
            switch self {
            case .nav(let row): return .nav(row.destination)
            case .divider(let section, _): return .divider(section)
            case .sectionLabel(let title, _): return .sectionLabel(title)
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
    private var isShowingCollapsedRows = false
    /// Rows only the wide sidebar has. They stay below the others until they have faded out.
    private var leavingRows: [RowItem] = []
    private var widthTurn = 0
    /// While documents are dragged over the sidebar.
    private var drag: DragVisit?

    /// Nothing of the window lies below the sidebar, so the desktop shines through.
    private let surface = FloatingSurfaceView(
        kind: .panel, shadow: .panel, cornerRadius: GlassRadius.sidebar, blending: .behindWindow
    )
    /// Ground of the open page; the rows themselves have none.
    private let marker = SlidingMarker(cornerRadius: SidebarMetrics.rowRadius)
    /// Always as wide as the open sidebar. The narrow one shows its left part, where all the icons are:
    /// nothing is laid out again, and nothing has to move but the edge.
    private let content = NSView()

    private let header = WindowDragView()
    private let windowButtons = WindowButtonsView()
    private var headerHeight: NSLayoutConstraint?
    private var toggleCenter: NSLayoutConstraint?
    /// False in full screen, where the window buttons leave the sidebar.
    var showsWindowButtons = true {
        didSet { if showsWindowButtons != oldValue { placeHeader() } }
    }
    private let brandTitleLabel = NSTextField(labelWithString: "Paperless")
    private let toggleButton = SidebarToggleButton()

    private let scrollView = OverlayScrollView()
    private let tableView = SidebarTableView()

    private let footerDivider = NSView()
    let userButton = SidebarUserButton(fullWidth: SidebarMetrics.rowWidth(isCollapsed: false))
    private var userButtonWidth: NSLayoutConstraint?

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
        root.addSubview(surface)
        content.wantsLayer = true
        content.translatesAutoresizingMaskIntoConstraints = false
        surface.glass.addSubview(content)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: surface.glass.leadingAnchor),
            content.topAnchor.constraint(equalTo: surface.glass.topAnchor),
            content.bottomAnchor.constraint(equalTo: surface.glass.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: RedesignTheme.sidebarWidth),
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
        updateCollapsedChrome()
        updateRows()
        placeMarker(with: .marker)
        updateFooter()
    }

    /// More rows coming or going at once than this are not worth following, unless they were asked for.
    private static let glidingRowLimit = 4

    /// Touches only the rows that show something else now. If rows come or go, those in between
    /// glide to their new place instead of jumping there.
    private func updateRows(isRequested: Bool = false) {
        let old = rows
        let new = makeRows()
        if isShowingCollapsedRows != state.isSidebarCollapsed {
            showRowsOfOtherWidth(new)
            return
        }
        guard new != old else { return }
        rows = new
        defer { placeMarker(with: .marker) }

        guard let difference = RowDifference(from: old.map { $0.key }, to: new.map { $0.key }) else {
            tableView.reloadData()
            return
        }
        if !difference.isEmpty {
            let glides = !Motion.isReduced && view.window != nil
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

    /// The narrow list is the beginning of the wide one, at the very same places. So only the rest fades
    /// in or out, and it leaves the list when nobody sees it any more.
    private func showRowsOfOtherWidth(_ new: [RowItem]) {
        let isCollapsed = state.isSidebarCollapsed
        let old = rows + leavingRows
        let shared = min(old.count, new.count)
        // Rows both of them have; those on their way out are not among them.
        let lasting = min(rows.count, new.count)
        isShowingCollapsedRows = isCollapsed
        widthTurn += 1
        rows = new
        defer { placeMarker(with: .shell) }

        guard isAnimated, old.prefix(shared).map({ $0.key }) == new.prefix(shared).map({ $0.key }) else {
            leavingRows = []
            tableView.reloadData()
            return
        }
        leavingRows = Array(old.dropFirst(new.count))
        if new.count > old.count {
            tableView.beginUpdates()
            tableView.insertRows(at: IndexSet(old.count..<new.count), withAnimation: [])
            tableView.endUpdates()
        }
        let hasScrolled = isCollapsed && scrollBackToRows()
        tableView.layoutSubtreeIfNeeded()
        for row in 0..<tableView.numberOfRows {
            guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) else { continue }
            if row < new.count { configure(cell, with: new[row]) }
            if row < lasting {
                if hasScrolled { Motion.fadeIn(cell) }
            } else {
                let end = (cell as? SidebarTextCell)?.textEnd ?? RedesignTheme.sidebarWidth
                SidebarText.show(row < new.count, cell, end: SidebarMetrics.listX + end, isAnimated: true)
            }
        }
        guard !leavingRows.isEmpty else { return }
        let turn = widthTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + Spring.shell.settlingTime()) { [weak self] in
            guard let self = self, turn == self.widthTurn else { return }
            let gone = IndexSet(self.rows.count..<self.rows.count + self.leavingRows.count)
            self.leavingRows = []
            self.tableView.beginUpdates()
            self.tableView.removeRows(at: gone, withAnimation: [])
            self.tableView.endUpdates()
        }
    }

    private var isAnimated: Bool { !Motion.isReduced && view.window?.isVisible == true }

    private var visibleRows: Range<Int> { Range(tableView.rows(in: tableView.visibleRect)) ?? 0..<0 }

    /// Below the rows of the narrow list there will soon be nothing. True if the list had to be moved.
    private func scrollBackToRows() -> Bool {
        let clip = scrollView.contentView
        let bottom = rows.isEmpty ? 0 : tableView.rect(ofRow: rows.count - 1).maxY
        let furthest = max(0, bottom - clip.bounds.height)
        guard clip.bounds.minY > furthest else { return false }
        clip.scroll(to: NSPoint(x: 0, y: furthest))
        scrollView.reflectScrolledClipView(clip)
        return true
    }

    /// The marker glides below the row of the open page. Row and text have changed before.
    private func placeMarker(with spring: Spring) {
        let active = rows.firstIndex {
            if case .nav(let row) = $0 { return row.isActive }
            return false
        }
        let frame = active.map { row -> NSRect in
            var frame = tableView.frameOfCell(atColumn: 0, row: row)
            frame.origin.x += SidebarMetrics.cellInset
            frame.size.width = SidebarMetrics.rowWidth(isCollapsed: state.isSidebarCollapsed)
            return frame
        }
        marker.move(to: frame, in: tableView.layer, animated: view.window?.isVisible == true, with: spring)
    }

    /// Lets the sidebar glide from its former width to the one it was just given.
    func animateWidth(from oldWidth: CGFloat) {
        surface.animateWidth(from: oldWidth)
        guard let button = userButton.layer else { return }
        let width = SidebarMetrics.rowWidth(isCollapsed: state.isSidebarCollapsed)
        let former = SidebarMetrics.rowWidth(isCollapsed: !state.isSidebarCollapsed)
        Motion.spring(button, "bounds.size.width", from: former, to: width, with: .shell)
    }

    private func setupHeader() {
        header.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(header)

        windowButtons.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(windowButtons)

        brandTitleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        brandTitleLabel.textColor = RedesignTheme.textPrimary
        brandTitleLabel.lineBreakMode = .byTruncatingTail
        brandTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(brandTitleLabel)

        toggleButton.target = self
        toggleButton.action = #selector(toggleCollapseClicked)
        toggleButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(toggleButton)

        // Window buttons, toggle and all icons below them share one axis, in the middle of the narrow sidebar.
        let axis = RedesignTheme.sidebarCollapsedWidth / 2
        let height = header.heightAnchor.constraint(equalToConstant: 0)
        let center = toggleButton.centerYAnchor.constraint(equalTo: header.topAnchor)
        headerHeight = height
        toggleCenter = center
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            height,

            windowButtons.centerXAnchor.constraint(equalTo: header.leadingAnchor, constant: axis),
            windowButtons.centerYAnchor.constraint(equalTo: header.topAnchor, constant: RedesignTheme.sidebarHeaderCenter),
            windowButtons.widthAnchor.constraint(equalToConstant: WindowButtonsView.size.width),
            windowButtons.heightAnchor.constraint(equalToConstant: WindowButtonsView.size.height),

            toggleButton.centerXAnchor.constraint(equalTo: header.leadingAnchor, constant: axis),
            center,
            toggleButton.widthAnchor.constraint(equalToConstant: RedesignTheme.sidebarToggleWidth),
            toggleButton.heightAnchor.constraint(equalToConstant: SidebarMetrics.rowHeight),

            // In line with the names of the pages.
            brandTitleLabel.leadingAnchor.constraint(
                equalTo: header.leadingAnchor, constant: SidebarMetrics.inset + SidebarMetrics.textX
            ),
            brandTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor, constant: -SidebarMetrics.inset),
            brandTitleLabel.centerYAnchor.constraint(equalTo: toggleButton.centerYAnchor)
        ])
        placeHeader()
    }

    /// The same in the wide and in the narrow sidebar: the toggle stays below the mouse and the list where it is.
    private func placeHeader() {
        windowButtons.isHidden = !showsWindowButtons
        headerHeight?.constant = showsWindowButtons ? 88 : 54
        toggleCenter?.constant = showsWindowButtons ? 66 : RedesignTheme.sidebarHeaderCenter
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
        tableView.wantsLayer = true
        tableView.onWidthChange = { [weak self] in self?.placeMarker(with: .shell) }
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
        content.addSubview(scrollView)

        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(footerDivider)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 3),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: SidebarMetrics.listX),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -SidebarMetrics.listX),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -4),

            footerDivider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -SidebarMetrics.footerHeight),
            footerDivider.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private func setupFooter() {
        userButton.target = self
        userButton.action = #selector(settingsClicked)
        userButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(userButton)
        let width = userButton.widthAnchor.constraint(equalToConstant: SidebarMetrics.rowWidth(isCollapsed: false))
        userButtonWidth = width
        NSLayoutConstraint.activate([
            userButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: SidebarMetrics.inset),
            width,
            userButton.heightAnchor.constraint(equalToConstant: SidebarUserButton.height),
            userButton.centerYAnchor.constraint(
                equalTo: content.bottomAnchor, constant: -SidebarMetrics.footerHeight / 2
            )
        ])
    }

    private func applyChromeColors() {
        let appearance = view.effectiveAppearance
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        marker.layer.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.lens, for: appearance)
    }

    private func updateCollapsedChrome() {
        let collapsed = state.isSidebarCollapsed
        guard isShowingCollapsed != collapsed else { return }
        let isFirst = isShowingCollapsed == nil
        isShowingCollapsed = collapsed
        toggleButton.isOpen = !collapsed
        SidebarText.show(!collapsed, brandTitleLabel, end: brandTitleLabel.frame.maxX, isAnimated: !isFirst && isAnimated)
        brandTitleLabel.setAccessibilityElement(!collapsed)
        // The scroller would cover the icons; scrolling itself keeps working.
        scrollView.hasVerticalScroller = !collapsed
        userButtonWidth?.constant = SidebarMetrics.rowWidth(isCollapsed: collapsed)
        // The rows go on behind the edge of the narrow sidebar.
        tableView.ringWidth = SidebarMetrics.rowWidth(isCollapsed: collapsed)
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
                symbol: .icon(icon, size: SidebarMetrics.iconSize),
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
            primary(.dashboard, "Startseite", .navHome),
            primary(.inbox, "Posteingang", .navInbox, count: state.inboxCount),
            primary(.allDocuments, "Alle Dokumente", .navDocuments)
        ]

        // Studium Section (matching redesign-sidebar.component.html)
        func startSection(_ title: String) {
            items.append(.divider(above: title, isCollapsed: collapsed))
            items.append(.sectionLabel(title, isCollapsed: collapsed))
        }
        startSection("Studium")
        items.append(primary(.studiumCalendar, "Kalender", .navCalendar))
        items.append(primary(.studiumEvents, "Termine", .navEvents))
        items.append(primary(.studiumProblems, "Probleme", .navProblems, count: state.studiumProblemCount))

        let views = state.sidebarSavedViews
        let viewsError = collapsed ? nil : state.savedViewsError
        if !views.isEmpty || viewsError != nil {
            startSection("Favoriten")
            // Without their names the views need something else to be told apart (N1).
            let initials = collapsed ? SavedViewInitials.labels(for: views.map { $0.name }) : []
            for (index, view) in views.enumerated() {
                let symbol: NavRow.Symbol = collapsed ? .initials(initials[index]) : .icon(.navFavorite, size: SidebarMetrics.iconSize)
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
                    entry(.documentType($0.id), $0.name, .icon(.navDocumentType, size: SidebarMetrics.compactIconSize), count: $0.documentCount)
                }
            }
        }

        // The narrow sidebar leaves the management to the wide one and to the menu bar (N2).
        guard !collapsed else { return items }
        startSection("Verwaltung")
        items.append(primary(
            .tasks, "Aufgaben", .navTasks,
            count: state.taskCounts.needsAttention + state.taskCounts.inProgress,
            isWarning: state.taskCounts.needsAttention > 0
        ))
        items.append(primary(.trash, "Papierkorb", .navTrash, count: state.trashedTotalCount))
        items.append(primary(.manage(.tags), "Stammdaten", .navMasterData))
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
        items.append(.divider(above: title, isCollapsed: false))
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
        guard tableView.numberOfRows == rows.count + leavingRows.count, rows == makeRows(), !visibleRows.isEmpty else {
            return false
        }
        return visibleRows.filter { $0 < rows.count }.allSatisfy { index in
            guard case .nav(let row) = rows[index] else { return true }
            let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? SidebarNavCellView
            return cell?.shows(row) == true
        }
    }

    /// For the check of the demo: the toggle in the window, and the icons with the height at which they are.
    var demoToggle: NSButton { toggleButton }
    var demoWindowButtons: NSView { windowButtons }
    var demoIconFrames: [SidebarDestination: NSRect] {
        var frames: [SidebarDestination: NSRect] = [:]
        for index in visibleRows where index < rows.count {
            guard case .nav(let row) = rows[index],
                  let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? SidebarNavCellView else { continue }
            frames[row.destination] = cell.convert(cell.iconFrame, to: nil)
        }
        return frames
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
        rows.count + leavingRows.count
    }

    private func item(at row: Int) -> RowItem { row < rows.count ? rows[row] : leavingRows[row - rows.count] }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch item(at: row) {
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
        let item = self.item(at: row)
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
            SidebarTextCellView(font: RedesignTheme.fontMetaMedium, color: RedesignTheme.accentOnGlass)
        }
        }
        Motion.stop(cell.layer)
        cell.alphaValue = row < rows.count ? 1 : 0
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
        case .divider(_, let isCollapsed):
            (cell as? SidebarDividerCellView)?.isCollapsed = isCollapsed
        case .sectionLabel(let text, let isCollapsed):
            (cell as? SidebarTextCellView)?.configure(text: text, isShown: !isCollapsed)
        case .emptyHint(let text):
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

// MARK: - Documents Dragged onto a Row

/// What a row does with documents that are dropped on it.
enum SidebarDrop: Equatable {
    case assign(DocumentAssignment)
    case trash

    init?(_ destination: SidebarDestination) {
        switch destination {
        case .tag(let id): self = .assign(.addTag(id))
        case .correspondent(let id): self = .assign(.correspondent(id))
        case .documentType(let id): self = .assign(.documentType(id))
        case .trash: self = .trash
        default: return nil
        }
    }
}

extension SidebarViewController {
    private struct DragVisit {
        /// Lit up, because the documents can be dropped there.
        var target: SidebarDestination?
        /// What the mouse rests on, and since when.
        var place: Place?
        var since: TimeInterval = 0
        var lastMove: TimeInterval = 0
        /// The narrow sidebar has no tags. It opens for the drag and closes again.
        var hasOpenedSidebar = false

        enum Place: Equatable {
            case narrowSidebar
            case header(SectionKind)
        }
    }

    /// The mouse has to rest this long before something opens below it.
    private static let openingDelay: TimeInterval = 0.6
    /// Near its upper and lower end the list moves on.
    private static let scrollEdge: CGFloat = 26
    private static let scrollSpeed: CGFloat = 420

    /// Called again and again as long as documents are over the window, also while the mouse rests.
    /// - Parameter point: In the window.
    /// - Returns: What would happen if they were dropped now.
    func dragMoves(to point: NSPoint) -> SidebarDrop? {
        let now = ProcessInfo.processInfo.systemUptime
        var visit = drag ?? DragVisit(lastMove: now)
        let isInside = view.bounds.contains(view.convert(point, from: nil))
        if isInside, !state.isSidebarCollapsed { scrollForDrag(at: point, after: min(0.1, now - visit.lastMove)) }
        visit.lastMove = now

        let row = isInside ? self.row(atWindowPoint: point) : nil
        var place: DragVisit.Place?
        visit.target = nil
        if isInside, state.isSidebarCollapsed {
            place = .narrowSidebar
        } else if case .collapsibleHeader(let kind, _, false)? = row {
            place = .header(kind)
        } else if case .nav(let nav)? = row, SidebarDrop(nav.destination) != nil {
            visit.target = nav.destination
        }
        if place != visit.place { (visit.place, visit.since) = (place, now) }
        if let place = place, now - visit.since >= Self.openingDelay {
            visit.place = nil
            switch place {
            case .narrowSidebar:
                visit.hasOpenedSidebar = true
                state.isSidebarCollapsed = false
            case .header(let kind): toggleSection(kind)
            }
        }
        drag = visit
        showDropTarget(visit.target)
        return visit.target.flatMap { SidebarDrop($0) }
    }

    func dragEnds() {
        guard let visit = drag else { return }
        drag = nil
        showDropTarget(nil)
        if visit.hasOpenedSidebar { state.isSidebarCollapsed = true }
    }

    private func row(atWindowPoint point: NSPoint) -> RowItem? {
        let place = tableView.convert(point, from: nil)
        guard tableView.visibleRect.contains(place) else { return nil }
        let index = tableView.row(at: place)
        return rows.indices.contains(index) ? rows[index] : nil
    }

    private func scrollForDrag(at point: NSPoint, after time: TimeInterval) {
        let clip = scrollView.contentView
        let y = clip.convert(point, from: nil).y - clip.bounds.minY
        let direction: CGFloat = y < Self.scrollEdge ? -1 : y > clip.bounds.height - Self.scrollEdge ? 1 : 0
        guard direction != 0, tableView.frame.height > clip.bounds.height else { return }
        let target = clip.bounds.minY + direction * Self.scrollSpeed * CGFloat(max(0, time))
        let limited = min(max(0, target), tableView.frame.height - clip.bounds.height)
        guard limited != clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: limited))
        scrollView.reflectScrolledClipView(clip)
    }

    private func showDropTarget(_ destination: SidebarDestination?) {
        for index in visibleRows where index < rows.count {
            guard case .nav(let row) = rows[index],
                  let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? SidebarNavCellView else { continue }
            cell.isDropTarget = row.destination == destination
        }
    }

    /// For the check of the demo: the middle of a row in the window, or of the closed section that holds it.
    func demoPlace(of destination: SidebarDestination) -> NSPoint? {
        let section: SectionKind
        switch destination {
        case .correspondent: section = .correspondents
        case .documentType: section = .documentTypes
        default: section = .tags
        }
        guard let index = rows.firstIndex(where: { $0.key == .nav(destination) })
            ?? rows.firstIndex(where: { $0.key == .header(section) }) else { return nil }
        let frame = tableView.rect(ofRow: index)
        // Not at the edge, where the list moves on.
        tableView.scrollToVisible(frame.insetBy(dx: 0, dy: -Self.scrollEdge))
        return tableView.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
    }

    var demoDropTarget: SidebarDestination? { drag?.target }
}

private final class SidebarRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class SidebarTableView: KeyboardRowTableView {
    var onWidthChange: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let formerWidth = frame.width
        super.setFrameSize(newSize)
        if frame.width != formerWidth { onWidthChange?() }
    }
}

/// Distances of the sidebar (N4, N5). Icons, initials and avatar keep their place when it gets narrow.
private enum SidebarMetrics {
    /// Free space beside every row, from the edge of the sidebar.
    static let inset: CGFloat = 11
    /// Where the list begins.
    static let listX: CGFloat = inset - cellInset
    static func rowWidth(isCollapsed: Bool) -> CGFloat {
        (isCollapsed ? RedesignTheme.sidebarCollapsedWidth : RedesignTheme.sidebarWidth) - 2 * inset
    }
    /// Part of `inset` inside the cells; the rest lies beside the list.
    static let cellInset: CGFloat = 3
    /// Shares its centre with the corner of the sidebar.
    static let rowRadius = GlassRadius.inner(of: GlassRadius.sidebar, distance: inset)
    static let rowHeight: CGFloat = 36
    static let rowSpacing: CGFloat = 2
    /// Together with the spacing a rhythm of 30 pt.
    static let compactRowHeight: CGFloat = 30 - rowSpacing
    static let iconSize: CGFloat = 18
    static let compactIconSize: CGFloat = 16
    /// As strong as the letters beside it. On a display without Retina it fills one row of pixels.
    static let iconStroke: CGFloat = 1.35
    /// Square around the icon.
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
    /// Without the title below it the line lies in the middle between the icons.
    static let collapsedDividerTop: CGFloat = dividerRowHeight - 1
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

/// Lets the texts fade before the edge of the sidebar gets to them, and come back behind it.
enum SidebarText {
    /// - Parameter end: Right end of the text in the sidebar.
    static func show(_ isShown: Bool, _ view: NSView, end: CGFloat, isAnimated: Bool) {
        view.alphaValue = isShown ? 1 : 0
        guard isAnimated, let layer = view.layer else {
            Motion.stop(view.layer)
            return
        }
        let narrow = RedesignTheme.sidebarCollapsedWidth, wide = RedesignTheme.sidebarWidth
        let fade = EdgeFade.compute(
            textEnd: Double(end), edgeFrom: Double(isShown ? narrow : wide), to: Double(isShown ? wide : narrow), with: .shell
        )
        Motion.fade(layer, from: isShown ? 0 : 1, to: isShown ? 1 : 0, delay: fade.delay, duration: fade.duration)
    }
}

/// Cells know where their text ends.
private protocol SidebarTextCell {
    var textEnd: CGFloat { get }
}

/// Opens and closes the sidebar.
private final class SidebarToggleButton: PlainButton {
    private let icon = NSImageView()

    var isOpen = true {
        didSet { if isOpen != oldValue { showIcon() } }
    }

    init() {
        super.init(cornerRadius: SidebarMetrics.rowRadius)
        addSubview(icon)
        toolTip = "Seitenleiste ein-/ausblenden (⌥⌘S)"
        setAccessibilityLabel("Seitenleiste ein-/ausblenden")
        showIcon()
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var givesWay: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The column of the open sidebar is filled.
    private func showIcon() {
        icon.image = VectorIcons.icon(
            .navToggle, size: SidebarMetrics.iconSize, stroke: SidebarMetrics.iconStroke, isActive: isOpen
        )
    }

    override func layout() {
        super.layout()
        let size = SidebarMetrics.iconSize
        icon.frame = roundedToPixels(NSRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size))
    }

    override func updateColors() {
        layer?.backgroundColor = isHovered
            ? RedesignTheme.resolveCGColor(RedesignTheme.hoverOnGlass, for: effectiveAppearance)
            : NSColor.clear.cgColor
        icon.contentTintColor = isHovered ? RedesignTheme.textPrimary : RedesignTheme.secondaryOnGlass
    }
}

private final class SidebarDividerCellView: NSView, SidebarTextCell {
    private let line = NSView()

    var isCollapsed = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            let old = line.frame
            placeLine()
            guard window?.isVisible == true, let layer = line.layer else { return }
            Motion.springFrame(layer, from: old, to: line.frame, with: .shell)
        }
    }

    var textEnd: CGFloat { line.frame.maxX }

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
        placeLine()
    }

    private func placeLine() {
        line.frame = NSRect(
            x: SidebarMetrics.cellInset,
            y: isCollapsed ? SidebarMetrics.collapsedDividerTop : SidebarMetrics.dividerTop,
            width: SidebarMetrics.rowWidth(isCollapsed: isCollapsed), height: 1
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

private final class SidebarTextCellView: NSView, SidebarTextCell {
    private let label = NSTextField(labelWithString: "")
    private var isShown = true

    var textEnd: CGFloat { label.frame.maxX }

    /// Set only if the text does something.
    var onPress: (() -> Void)?

    /// - Parameter centerFromTop: Centre of the text; the middle of the row if there is none.
    init(font: NSFont, color: NSColor = RedesignTheme.secondaryOnGlass, centerFromTop: CGFloat? = nil) {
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

    func configure(text: String, isShown: Bool = true) {
        label.setText(text)
        guard isShown != self.isShown else { return }
        self.isShown = isShown
        let isAnimated = window?.isVisible == true && !Motion.isReduced
        SidebarText.show(isShown, label, end: SidebarMetrics.listX + textEnd, isAnimated: isAnimated)
        label.setAccessibilityElement(isShown)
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

private final class SidebarHeaderCellView: NSTableCellView, SidebarTextCell {
    var textEnd: CGFloat { chevronView.frame.maxX }
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        chevronView.contentTintColor = RedesignTheme.secondaryOnGlass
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
        chevronView.image = VectorIcons.icon(
            expanded ? .chevronDown : .chevronRight, size: 12, stroke: SidebarMetrics.iconStroke
        )
    }
}

/// Placed by hand: with many tags the list has hundreds of rows, and all of them change their width at once.
private final class SidebarNavCellView: NSTableCellView, SidebarTextCell {
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let regularFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let activeFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let badgeSize: CGFloat = 6

    /// Ground below the mouse, only as wide as the sidebar shows.
    private let bgView = NSView()
    /// Never changes its width, so nothing in it is cut off or moves.
    private let contentView = NSView()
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
    /// Documents are held over it and can be dropped.
    var isDropTarget = false {
        didSet { if isDropTarget != oldValue { updateColors() } }
    }
    private var isWarningBadge = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        bgView.wantsLayer = true
        bgView.layer?.cornerRadius = SidebarMetrics.rowRadius
        addSubview(bgView)
        contentView.wantsLayer = true
        addSubview(contentView)

        contentView.addSubview(iconView)

        dotView.wantsLayer = true
        contentView.addSubview(dotView)

        label.font = Self.regularFont
        label.lineBreakMode = .byTruncatingTail
        label.allowsExpansionToolTips = true
        contentView.addSubview(label)

        countLabel.font = Self.countFont
        countLabel.alignment = .right
        contentView.addSubview(countLabel)

        badgeDot.wantsLayer = true
        badgeDot.layer?.cornerRadius = Self.badgeSize / 2
        contentView.addSubview(badgeDot)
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
        contentView.frame = ground
        bgView.frame = NSRect(
            x: ground.minX, y: 0, width: SidebarMetrics.rowWidth(isCollapsed: row.isCollapsed), height: ground.height
        )
        let middle = ground.height / 2
        func centered(x: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
            contentView.roundedToPixels(NSRect(x: x - width / 2, y: middle - height / 2, width: width, height: height))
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
        badgeDot.frame = contentView.roundedToPixels(NSRect(
            x: iconCenter + 8 - Self.badgeSize / 2, y: middle + 8 - Self.badgeSize / 2,
            width: Self.badgeSize, height: Self.badgeSize
        ))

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
        isDropTarget = false
    }

    func shows(_ other: NavRow) -> Bool { row == other }
    var iconFrame: NSRect { contentView.convert(iconView.isHidden ? initialsView?.frame ?? .zero : iconView.frame, to: self) }
    var textEnd: CGFloat { contentView.frame.minX + (countLabel.isHidden ? label : countLabel).frame.maxX }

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

        // A row that stays the same but for the width of the sidebar.
        let isSameRow = old?.destination == new.destination && window?.isVisible == true && !Motion.isReduced
        let changesWidth = isSameRow && old?.isCollapsed != collapsed

        toolTip = collapsed ? (new.count.map { "\(new.title) (\($0))" } ?? new.title) : nil
        badgeDot.setIsHidden(!new.asksForAttention)
        if old?.symbol != new.symbol || old?.isActive != isActive {
            show(new.symbol)
            if changesWidth, old?.symbol != new.symbol { Motion.fadeIn(collapsed ? initialsView ?? iconView : iconView) }
        }
        label.setText(new.title)
        if old?.isActive != isActive {
            label.font = isActive ? Self.activeFont : Self.regularFont
        }
        if let count = new.count { countLabel.setText(String(count)) }
        countLabel.setIsHidden(new.count == nil)
        if old?.isCollapsed != collapsed {
            let origin = SidebarMetrics.listX + contentView.frame.minX
            for text in [label, countLabel] {
                SidebarText.show(!collapsed, text, end: origin + text.frame.maxX, isAnimated: changesWidth)
            }
            // It takes the place of the number.
            badgeDot.alphaValue = collapsed ? 1 : 0
            if changesWidth, let dot = badgeDot.layer { Motion.fade(dot, from: collapsed ? 0 : 1, to: collapsed ? 1 : 0) }
        }
        needsLayout = true
        updateColors()
    }

    private func show(_ symbol: NavRow.Symbol) {
        var image: NSImage?
        var initials: String?
        var dot: (color: NSColor, cornerRadius: CGFloat)?
        switch symbol {
        case .icon(let name, let size):
            image = VectorIcons.icon(name, size: size, stroke: SidebarMetrics.iconStroke, isActive: isActive)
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
                contentView.addSubview(view, positioned: .below, relativeTo: badgeDot)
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
        // The ground of the open page is the marker below all rows.
        bgView.layer?.backgroundColor = isDropTarget
            ? RedesignTheme.resolveCGColor(RedesignTheme.accentSoftHover, for: appearance)
            : isHovered ? RedesignTheme.resolveCGColor(RedesignTheme.hoverOnGlass, for: appearance) : NSColor.clear.cgColor
        bgView.layer?.borderWidth = isDropTarget ? 2 : 0
        bgView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        label.textColor = isActive ? RedesignTheme.accentOnGlass : RedesignTheme.textPrimary
        iconView.contentTintColor = isActive ? RedesignTheme.accentOnGlass : RedesignTheme.secondaryOnGlass
        countLabel.textColor = isWarningBadge
            ? RedesignTheme.warningOnGlass
            : (isActive ? RedesignTheme.accentOnGlass : RedesignTheme.secondaryOnGlass)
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
        label.textColor = isActive ? RedesignTheme.accentOnGlass : RedesignTheme.secondaryOnGlass
    }
}
