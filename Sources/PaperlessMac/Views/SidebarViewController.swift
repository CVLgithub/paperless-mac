import AppKit
import PaperlessCore

final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let state: AppState

    private enum RowItem {
        case primary(id: SidebarDestination, title: String, icon: VectorIcons.Name, count: Int?, highlightWarning: Bool)
        case divider
        case sectionLabel(String)
        case savedView(SavedView)
        case collapsibleHeader(SectionKind, title: String, expanded: Bool)
        case tag(Tag)
        case correspondent(Correspondent)
        case documentType(DocumentType)
        case emptyHint(String)
    }

    private enum SectionKind: Hashable {
        case tags
        case correspondents
        case documentTypes
    }

    private var rows: [RowItem] = []
    private var expandedSections: Set<SectionKind> = [.tags]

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
    private let windowButtons: WindowButtonsView
    private var headerHeight: NSLayoutConstraint?
    private var brandLeading: NSLayoutConstraint?
    private var collapseButtonCenterY: NSLayoutConstraint?
    /// False in full screen, where the window buttons leave the sidebar.
    var showsWindowButtons = true {
        didSet { updateCollapsedChrome() }
    }
    private let brandTitleLabel = NSTextField(labelWithString: "Paperless")
    private let collapseButton = NSButton()

    private let scrollView = OverlayScrollView()
    private let tableView = NSTableView()

    private let footerDivider = NSView()
    private let avatarView = NSView()
    private let avatarLabel = NSTextField(labelWithString: "PL")
    private let userLabel = NSTextField(labelWithString: "")
    private let serverSubLabel = NSTextField(labelWithString: "")
    private let settingsButton = NSButton()

    /// Header and footer need their own constraints per state: those of the wide layout
    /// cannot be satisfied at 68 pt and would push everything off-centre.
    private var expandedConstraints: [NSLayoutConstraint] = []
    private var collapsedConstraints: [NSLayoutConstraint] = []

    init(state: AppState, windowStyle: NSWindow.StyleMask) {
        self.state = state
        self.windowButtons = WindowButtonsView(styleMask: windowStyle)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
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
        updateCollapsedChrome()
        rebuildRows()
        updateFooter()
    }

    func refresh() {
        glassContainer.isGlassEnabled = state.isGlassEnabled
        updateCollapsedChrome()
        rebuildRows()
        tableView.reloadData()
        updateFooter()
    }

    func updateGlass(_ enabled: Bool) {
        glassContainer.isGlassEnabled = enabled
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

        applyHeaderColors()
    }

    private func setupTable() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        if #available(macOS 11.0, *) {
            tableView.style = .plain // no extra side margins, same as on Catalina
        }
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

        serverSubLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        serverSubLabel.textColor = RedesignTheme.textTertiary
        serverSubLabel.lineBreakMode = .byTruncatingTail
        serverSubLabel.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(serverSubLabel)

        settingsButton.isBordered = false
        settingsButton.image = VectorIcons.icon(.settings, size: 16, template: true)
        settingsButton.contentTintColor = RedesignTheme.textSecondary
        settingsButton.toolTip = "Einstellungen (⌘,)"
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
            userLabel.topAnchor.constraint(equalTo: footer.topAnchor, constant: 11),

            serverSubLabel.leadingAnchor.constraint(equalTo: userLabel.leadingAnchor),
            serverSubLabel.topAnchor.constraint(equalTo: userLabel.bottomAnchor, constant: 1),

            settingsButton.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 28),
            settingsButton.heightAnchor.constraint(equalToConstant: 28)
        ])
        expandedConstraints += [
            userLabel.trailingAnchor.constraint(lessThanOrEqualTo: settingsButton.leadingAnchor, constant: -6),
            serverSubLabel.trailingAnchor.constraint(lessThanOrEqualTo: settingsButton.leadingAnchor, constant: -6),
            settingsButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -12)
        ]
        collapsedConstraints.append(settingsButton.centerXAnchor.constraint(equalTo: footer.centerXAnchor))
    }

    private func applyHeaderColors() {
        let appearance = view.effectiveAppearance
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        avatarView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
        avatarView.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        applyHeaderColors()
    }

    private func updateCollapsedChrome() {
        let collapsed = state.isSidebarCollapsed
        brandTitleLabel.isHidden = collapsed
        // The window buttons sit in the header: next to the title, or above the toggle when collapsed.
        windowButtons.isHidden = !showsWindowButtons
        let stacked = collapsed && showsWindowButtons
        headerHeight?.constant = stacked ? 88 : 54
        collapseButtonCenterY?.constant = stacked ? 66 : RedesignTheme.sidebarHeaderCenter
        brandLeading?.constant = showsWindowButtons ? 16 + WindowButtonsView.size.width + 12 : 16
        userLabel.isHidden = collapsed
        serverSubLabel.isHidden = collapsed
        avatarView.isHidden = collapsed
        // The scroller would cover the icons; scrolling itself keeps working.
        scrollView.hasVerticalScroller = !collapsed

        NSLayoutConstraint.deactivate(collapsed ? expandedConstraints : collapsedConstraints)
        NSLayoutConstraint.activate(collapsed ? collapsedConstraints : expandedConstraints)
    }

    private func updateFooter() {
        settingsButton.contentTintColor = state.openDocument == nil && state.destination == .settings
            ? RedesignTheme.accent
            : RedesignTheme.textSecondary
        userLabel.stringValue = state.displayUsername
        let parts = state.displayUsername.split(separator: " ")
        if parts.count >= 2 {
            avatarLabel.stringValue = String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        } else {
            avatarLabel.stringValue = String(state.displayUsername.prefix(2)).uppercased()
        }

        if state.isDemoMode {
            serverSubLabel.stringValue = "Beispieldaten · Lokal"
        } else if let session = state.session {
            serverSubLabel.stringValue = (URL(string: session.serverURL)?.host ?? session.serverURL) + " · API v10"
        } else {
            serverSubLabel.stringValue = "Nicht verbunden"
        }
    }

    private func rebuildRows() {
        var items: [RowItem] = [
            .primary(id: .dashboard, title: "Startseite", icon: .home, count: nil, highlightWarning: false),
            .primary(id: .inbox, title: "Posteingang", icon: .inbox, count: state.inboxCount > 0 ? state.inboxCount : nil, highlightWarning: false),
            .primary(id: .allDocuments, title: "Alle Dokumente", icon: .files, count: nil, highlightWarning: false)
        ]

        // Studium Section (matching redesign-sidebar.component.html)
        items.append(.divider)
        if !state.isSidebarCollapsed {
            items.append(.sectionLabel("Studium"))
        }
        items.append(.primary(id: .studiumCalendar, title: "Kalender", icon: .calendar, count: nil, highlightWarning: false))
        items.append(.primary(id: .studiumEvents, title: "Termine", icon: .listBullet, count: nil, highlightWarning: false))
        items.append(.primary(
            id: .studiumProblems,
            title: "Probleme",
            icon: .warning,
            count: state.studiumProblemCount > 0 ? state.studiumProblemCount : nil,
            highlightWarning: state.studiumProblemCount > 0
        ))

        let views = state.sidebarSavedViews
        if !views.isEmpty {
            items.append(.divider)
            if !state.isSidebarCollapsed {
                items.append(.sectionLabel("Favoriten"))
            }
            for sv in views {
                items.append(.savedView(sv))
            }
        }

        if !state.isSidebarCollapsed {
            // Tags
            items.append(.divider)
            let tagsOpen = expandedSections.contains(.tags)
            items.append(.collapsibleHeader(.tags, title: "Tags", expanded: tagsOpen))
            if tagsOpen {
                let visibleTags = state.tags.filter { $0.isInboxTag != true }
                if visibleTags.isEmpty {
                    items.append(.emptyHint("Keine Tags"))
                } else {
                    for tag in visibleTags {
                        items.append(.tag(tag))
                    }
                }
            }

            // Correspondents
            items.append(.divider)
            let corrOpen = expandedSections.contains(.correspondents)
            items.append(.collapsibleHeader(.correspondents, title: "Korrespondenten", expanded: corrOpen))
            if corrOpen {
                if state.correspondents.isEmpty {
                    items.append(.emptyHint("Keine Korrespondenten"))
                } else {
                    for corr in state.correspondents {
                        items.append(.correspondent(corr))
                    }
                }
            }

            // Document Types
            items.append(.divider)
            let typesOpen = expandedSections.contains(.documentTypes)
            items.append(.collapsibleHeader(.documentTypes, title: "Dokumenttypen", expanded: typesOpen))
            if typesOpen {
                if state.documentTypes.isEmpty {
                    items.append(.emptyHint("Keine Dokumenttypen"))
                } else {
                    for dt in state.documentTypes {
                        items.append(.documentType(dt))
                    }
                }
            }
        }

        // System / Management Quick Section
        items.append(.divider)
        if !state.isSidebarCollapsed {
            items.append(.sectionLabel("Verwaltung"))
        }
        let taskBadgeCount = state.taskCounts.needsAttention + state.taskCounts.inProgress
        items.append(.primary(
            id: .tasks,
            title: "Aufgaben",
            icon: .tasks,
            count: taskBadgeCount > 0 ? taskBadgeCount : nil,
            highlightWarning: state.taskCounts.needsAttention > 0
        ))
        items.append(.primary(
            id: .trash,
            title: "Papierkorb",
            icon: .trash,
            count: state.trashedTotalCount > 0 ? state.trashedTotalCount : nil,
            highlightWarning: false
        ))
        items.append(.primary(
            id: .manage(.tags),
            title: "Stammdaten",
            icon: .sliders,
            count: nil,
            highlightWarning: false
        ))

        self.rows = items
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

        switch rows[idx] {
        case .primary(let dest, _, _, _, _):
            state.selectDestination(dest)
        case .savedView(let view):
            state.selectDestination(.savedView(view.id))
        case .collapsibleHeader(let kind, _, _):
            if expandedSections.contains(kind) {
                expandedSections.remove(kind)
            } else {
                expandedSections.insert(kind)
            }
            rebuildRows()
            tableView.reloadData()
        case .tag(let tag):
            state.selectDestination(.tag(tag.id))
        case .correspondent(let corr):
            state.selectDestination(.correspondent(corr.id))
        case .documentType(let dt):
            state.selectDestination(.documentType(dt.id))
        case .divider, .sectionLabel, .emptyHint:
            break
        }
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
        case .primary, .savedView: return 33
        case .divider: return 11
        case .sectionLabel: return 22
        case .collapsibleHeader: return 28
        case .tag, .correspondent, .documentType: return 30
        case .emptyHint: return 24
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let collapsed = state.isSidebarCollapsed

        switch item {
        case .divider:
            let v = NSView()
            let line = NSView()
            line.wantsLayer = true
            line.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: view.effectiveAppearance)
            line.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: collapsed ? 14 : 6),
                line.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: collapsed ? -14 : -6),
                line.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                line.heightAnchor.constraint(equalToConstant: 1)
            ])
            return v

        case .sectionLabel(let text):
            let v = NSView()
            let label = NSTextField(labelWithString: text)
            label.font = RedesignTheme.fontSidebarSection
            label.textColor = RedesignTheme.textTertiary
            label.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
                label.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v

        case .emptyHint(let text):
            let v = NSView()
            let label = NSTextField(labelWithString: text)
            label.font = RedesignTheme.fontMeta
            label.textColor = RedesignTheme.textTertiary
            label.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
                label.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v

        case .collapsibleHeader(_, let title, let expanded):
            let cell = SidebarHeaderCellView()
            cell.configure(title: title, expanded: expanded)
            return cell

        case .primary(let dest, let title, let icon, let count, let highlightWarning):
            let cell = SidebarNavCellView()
            cell.configure(
                title: title,
                icon: VectorIcons.icon(icon, size: 15, template: true),
                dotColor: nil,
                count: count,
                isActive: isDestinationActive(dest),
                collapsed: collapsed,
                warningBadge: highlightWarning
            )
            return cell

        case .savedView(let sv):
            let cell = SidebarNavCellView()
            cell.configure(
                title: sv.name,
                icon: VectorIcons.icon(.bookmark, size: 14, template: true),
                dotColor: nil,
                count: nil,
                isActive: state.destination == .savedView(sv.id),
                collapsed: collapsed
            )
            return cell

        case .tag(let tag):
            let cell = SidebarNavCellView()
            let color = NSColor.fromHex(tag.color) ?? RedesignTheme.textSecondary
            cell.configure(
                title: tag.name,
                icon: nil,
                dotColor: color,
                count: tag.documentCount,
                isActive: state.destination == .tag(tag.id),
                collapsed: false
            )
            return cell

        case .correspondent(let corr):
            let cell = SidebarNavCellView()
            cell.configure(
                title: corr.name,
                icon: nil,
                dotColor: RedesignTheme.correspondentColor(for: corr.id),
                count: corr.documentCount,
                isActive: state.destination == .correspondent(corr.id),
                collapsed: false,
                squareDot: true
            )
            return cell

        case .documentType(let dt):
            let cell = SidebarNavCellView()
            cell.configure(
                title: dt.name,
                icon: VectorIcons.icon(.document, size: 13, template: true),
                dotColor: nil,
                count: dt.documentCount,
                isActive: state.destination == .documentType(dt.id),
                collapsed: false
            )
            return cell
        }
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

    func configure(title: String, expanded: Bool) {
        titleLabel.stringValue = title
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

    func configure(
        title: String,
        icon: NSImage?,
        dotColor: NSColor?,
        count: Int?,
        isActive: Bool,
        collapsed: Bool,
        squareDot: Bool = false,
        warningBadge: Bool = false
    ) {
        self.isActive = isActive
        self.isWarningBadge = warningBadge
        toolTip = collapsed ? (count.map { "\(title) (\($0))" } ?? title) : nil
        badgeDot.isHidden = !collapsed || count == nil
        NSLayoutConstraint.deactivate(collapsed ? expandedConstraints : collapsedConstraints)
        NSLayoutConstraint.activate(collapsed ? collapsedConstraints : expandedConstraints)

        if let icon = icon {
            iconView.isHidden = false
            iconView.image = icon
            dotView.isHidden = true
        } else if let dot = dotColor {
            iconView.isHidden = true
            dotView.isHidden = false
            dotView.layer?.cornerRadius = squareDot ? 2.5 : 4
            dotView.layer?.backgroundColor = dot.cgColor
        } else {
            iconView.isHidden = true
            dotView.isHidden = true
        }

        label.stringValue = title
        label.isHidden = collapsed
        label.font = NSFont.systemFont(ofSize: 13, weight: isActive ? .semibold : .medium)

        if let count = count, !collapsed {
            countLabel.stringValue = String(count)
            countLabel.isHidden = false
        } else {
            countLabel.isHidden = true
        }

        updateColors()
    }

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
            label.textColor = RedesignTheme.accent
            iconView.contentTintColor = RedesignTheme.accent
            countLabel.textColor = isWarningBadge ? RedesignTheme.warning : RedesignTheme.accent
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
