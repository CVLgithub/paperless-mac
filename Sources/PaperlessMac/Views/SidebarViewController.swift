import AppKit
import PaperlessCore

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let state: AppState

    /// Everything a row shows. Two equal rows look the same, so only different ones are touched.
    private enum RowItem: Equatable {
        case nav(NavRow)
        case divider(above: String, collapsed: Bool)
        case sectionLabel(String)
        case collapsibleHeader(SectionKind, title: String, expanded: Bool)
        case emptyHint(String)
        case retryHint(String, error: String)

        /// The place in the list, whatever is currently shown there.
        var key: RowKey {
            switch self {
            case .nav(let row): return .nav(row.destination)
            case .divider(let section, _): return .divider(section)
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

    private let glassContainer = GlassSurfaceView(
        material: .sidebar,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgSidebarGlassTint,
        solidFallback: RedesignTheme.bgSidebarSolid,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: RedesignTheme.radiusLG,
        showsBorder: true
    )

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
    private let tableView = FullWidthTableView()

    private let footerDivider = NSView()
    private let avatarView = NSView()
    private let avatarLabel = NSTextField(labelWithString: "PL")
    private let userLabel = NSTextField(labelWithString: "")
    private let settingsButton = NSButton()

    /// Header and footer need their own constraints per state: those of the wide layout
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

        glassContainer.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.isGlassEnabled = state.isGlassEnabled
        root.addSubview(glassContainer)

        NSLayoutConstraint.activate([
            glassContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glassContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            glassContainer.topAnchor.constraint(equalTo: root.topAnchor),
            glassContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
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
        glassContainer.animateWidth(from: oldWidth)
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
        collapseButton.image = VectorIcons.icon(.sidebarToggle, size: 15, template: true)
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
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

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
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -4),

            footerDivider.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: glassContainer.bottomAnchor, constant: -54),
            footerDivider.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private func setupFooter() {
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.addSubview(footer)

        avatarView.wantsLayer = true
        avatarView.layer?.cornerRadius = 14
        avatarView.layer?.borderWidth = 1
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(avatarView)

        avatarLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        avatarLabel.textColor = RedesignTheme.textPrimary
        avatarLabel.alignment = .center
        avatarLabel.translatesAutoresizingMaskIntoConstraints = false
        avatarView.addSubview(avatarLabel)

        userLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        userLabel.textColor = RedesignTheme.textPrimary
        userLabel.lineBreakMode = .byTruncatingTail
        userLabel.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(userLabel)

        settingsButton.isBordered = false
        settingsButton.image = VectorIcons.icon(.settings, size: 16, template: true)
        settingsButton.contentTintColor = RedesignTheme.textSecondary
        settingsButton.toolTip = "Einstellungen (⌘,)"
        settingsButton.setAccessibilityLabel("Einstellungen")
        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(settingsButton)

        NSLayoutConstraint.activate([
            footer.topAnchor.constraint(equalTo: footerDivider.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: glassContainer.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: glassContainer.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: glassContainer.bottomAnchor),

            avatarView.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 28),
            avatarView.heightAnchor.constraint(equalToConstant: 28),

            avatarLabel.centerXAnchor.constraint(equalTo: avatarView.centerXAnchor),
            avatarLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),

            userLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 9),
            userLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),

            settingsButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 28),
            settingsButton.heightAnchor.constraint(equalToConstant: 28)
        ])
        expandedConstraints += [
            userLabel.trailingAnchor.constraint(lessThanOrEqualTo: settingsButton.leadingAnchor, constant: -6),
            settingsButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -12)
        ]
        collapsedConstraints.append(settingsButton.centerXAnchor.constraint(equalTo: footer.centerXAnchor))
    }

    private func applyChromeColors() {
        let appearance = view.effectiveAppearance
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        avatarView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
        avatarView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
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
        userLabel.isHidden = collapsed
        avatarView.isHidden = collapsed
        // The scroller would cover the icons; scrolling itself keeps working.
        scrollView.hasVerticalScroller = !collapsed

        NSLayoutConstraint.deactivate(collapsed ? expandedConstraints : collapsedConstraints)
        NSLayoutConstraint.activate(collapsed ? collapsedConstraints : expandedConstraints)
    }

    private func updateFooter() {
        let tint = state.openDocument == nil && state.destination == .settings
            ? RedesignTheme.accentText
            : RedesignTheme.textSecondary
        if settingsButton.contentTintColor !== tint {
            settingsButton.contentTintColor = tint
        }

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
        userLabel.setText(name)
        if !state.isDemoMode, state.session == nil {
            avatarLabel.setText("–")
        } else {
            avatarLabel.setText(parts.count >= 2
                ? String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
                : String(name.prefix(2)).uppercased())
        }
        let toolTip = "\(name)\n\(place)"
        guard userLabel.toolTip != toolTip else { return }
        userLabel.toolTip = toolTip
        avatarView.toolTip = toolTip
        userLabel.setAccessibilityLabel(name)
        userLabel.setAccessibilityHelp(place)
    }

    private func makeRows() -> [RowItem] {
        let collapsed = state.isSidebarCollapsed

        func divider(above section: String) -> RowItem {
            .divider(above: section, collapsed: collapsed)
        }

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
                symbol: .icon(icon, size: 15),
                count: count > 0 ? count : nil,
                isActive: isDestinationActive(destination),
                isCollapsed: collapsed,
                isWarning: isWarning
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
                isWarning: false
            ))
        }

        var items: [RowItem] = [
            primary(.dashboard, "Startseite", .home),
            primary(.inbox, "Posteingang", .inbox, count: state.inboxCount),
            primary(.allDocuments, "Alle Dokumente", .files)
        ]

        // Studium Section (matching redesign-sidebar.component.html)
        items.append(divider(above: "Studium"))
        if !collapsed {
            items.append(.sectionLabel("Studium"))
        }
        items.append(primary(.studiumCalendar, "Kalender", .calendar))
        items.append(primary(.studiumEvents, "Termine", .listBullet))
        items.append(primary(
            .studiumProblems, "Probleme", .warning,
            count: state.studiumProblemCount,
            isWarning: state.studiumProblemCount > 0
        ))

        let views = state.sidebarSavedViews
        let viewsError = collapsed ? nil : state.savedViewsError
        if !views.isEmpty || viewsError != nil {
            items.append(divider(above: "Favoriten"))
            if !collapsed {
                items.append(.sectionLabel("Favoriten"))
            }
            for view in views {
                items.append(entry(.savedView(view.id), view.name, .icon(.bookmark, size: 14), count: nil))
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
                    entry(.documentType($0.id), $0.name, .icon(.document, size: 13), count: $0.documentCount)
                }
            }
        }

        // System / Management Quick Section
        items.append(divider(above: "Verwaltung"))
        if !collapsed {
            items.append(.sectionLabel("Verwaltung"))
        }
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
        items.append(.divider(above: title, collapsed: false))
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
        case .nav(let nav):
            switch nav.destination {
            case .tag, .correspondent, .documentType: return 30
            default: return 33
            }
        case .divider: return 11
        case .sectionLabel: return 22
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
            SidebarTextCellView(font: RedesignTheme.fontSidebarSection, inset: 10)
        }
        case .emptyHint: cell = reusableCell("Hint") {
            SidebarTextCellView(font: RedesignTheme.fontMeta, inset: 12)
        }
        case .collapsibleHeader: cell = reusableCell("Header") { SidebarHeaderCellView() }
        case .retryHint: cell = reusableCell("Retry") {
            SidebarTextCellView(font: RedesignTheme.fontMetaMedium, inset: 12, color: RedesignTheme.accentText)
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
        case .divider(_, let collapsed):
            (cell as? SidebarDividerCellView)?.configure(collapsed: collapsed)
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

/// Content of a row that leads somewhere.
private struct NavRow: Equatable {
    enum Symbol: Equatable {
        case icon(VectorIcons.Name, size: CGFloat)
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
}

/// The cell always covers its whole row, without side margins of the system.
private final class FullWidthTableView: NSTableView {
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        rect(ofRow: row).insetBy(dx: 0, dy: intercellSpacing.height / 2)
    }
}

private final class SidebarDividerCellView: NSView {
    private let line = NSView()
    private var insets: [NSLayoutConstraint] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        line.wantsLayer = true
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        insets = [
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            trailingAnchor.constraint(equalTo: line.trailingAnchor, constant: 6)
        ]
        NSLayoutConstraint.activate(insets + [
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 1)
        ])
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(collapsed: Bool) {
        insets.forEach { $0.constant = collapsed ? 14 : 6 }
        updateColor()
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

    init(font: NSFont, inset: CGFloat, color: NSColor = RedesignTheme.textTertiary) {
        super.init(frame: .zero)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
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
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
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
        chevronView.image = VectorIcons.icon(expanded ? .chevronDown : .chevronRight, size: 11, template: true)
    }
}

private final class SidebarNavCellView: NSTableCellView {
    private let bgView = NSView()
    private let iconView = NSImageView()
    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    /// Replaces the number while the sidebar is collapsed.
    private let badgeDot = NSView()
    private var expandedConstraints: [NSLayoutConstraint] = []
    private var collapsedConstraints: [NSLayoutConstraint] = []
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
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(iconView)

        dotView.wantsLayer = true
        dotView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(dotView)

        label.font = RedesignTheme.fontSidebarItem
        label.lineBreakMode = .byTruncatingTail
        label.allowsExpansionToolTips = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(label)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(countLabel)

        badgeDot.wantsLayer = true
        badgeDot.layer?.cornerRadius = 3.5
        badgeDot.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(badgeDot)

        expandedConstraints = [
            iconView.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 10),
            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            label.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6),
            countLabel.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -10)
        ]
        collapsedConstraints = [iconView.centerXAnchor.constraint(equalTo: bgView.centerXAnchor)]

        NSLayoutConstraint.activate([
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            bgView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),

            badgeDot.centerXAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 1),
            badgeDot.centerYAnchor.constraint(equalTo: iconView.topAnchor, constant: 1),
            badgeDot.widthAnchor.constraint(equalToConstant: 7),
            badgeDot.heightAnchor.constraint(equalToConstant: 7),

            iconView.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            dotView.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 14),
            dotView.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 8),
            dotView.heightAnchor.constraint(equalToConstant: 8),

            label.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            countLabel.centerYAnchor.constraint(equalTo: bgView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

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
        badgeDot.isHidden = !collapsed || new.count == nil
        if old?.isCollapsed != collapsed {
            NSLayoutConstraint.deactivate(collapsed ? expandedConstraints : collapsedConstraints)
            NSLayoutConstraint.activate(collapsed ? collapsedConstraints : expandedConstraints)
            label.isHidden = collapsed
        }
        if old?.symbol != new.symbol {
            show(new.symbol)
        }
        label.setText(new.title)
        if old?.isActive != isActive {
            label.font = isActive ? SidebarNavCellView.activeFont : SidebarNavCellView.regularFont
        }
        if let count = new.count, !collapsed {
            countLabel.setText(String(count))
            countLabel.isHidden = false
        } else {
            // Also hidden it would take away the width of its last number from the title.
            countLabel.setText("")
            countLabel.isHidden = true
        }
        updateColors()
    }

    private func show(_ symbol: NavRow.Symbol) {
        switch symbol {
        case .icon(let name, let size):
            iconView.isHidden = false
            iconView.image = VectorIcons.icon(name, size: size, template: true)
            dotView.isHidden = true
        case .dot(let hex):
            showDot(NSColor.fromHex(hex) ?? RedesignTheme.textSecondary, cornerRadius: 4)
        case .correspondent(let id):
            showDot(RedesignTheme.correspondentColor(for: id), cornerRadius: 2.5)
        }
    }

    private func showDot(_ color: NSColor, cornerRadius: CGFloat) {
        iconView.isHidden = true
        dotView.isHidden = false
        dotView.layer?.cornerRadius = cornerRadius
        dotView.layer?.backgroundColor = color.cgColor
    }

    private static let regularFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let activeFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

    private func updateColors() {
        let appearance = effectiveAppearance
        badgeDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isWarningBadge ? RedesignTheme.warning : RedesignTheme.accent, for: appearance
        )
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
