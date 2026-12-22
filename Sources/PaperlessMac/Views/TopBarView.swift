import AppKit
import PaperlessCore

/// Sticky top header bar backed by a single large `GlassSurfaceView`.
final class TopBarView: NSView, NSSearchFieldDelegate {
    private let state: AppState
    private let onConnectRequest: () -> Void
    private let onExportDocument: () -> Void

    private let glassBackground = GlassSurfaceView(
        material: .headerView,
        blendingMode: .withinWindow,
        glassTint: RedesignTheme.bgCanvas.withAlphaComponent(0.75),
        solidFallback: RedesignTheme.bgCanvas,
        borderColor: RedesignTheme.borderSubtle,
        cornerRadius: 0,
        showsBorder: false
    )
    private let bottomHairline = NSView()

    // Left controls
    private let backButton = PillIconButton(icon: .chevronLeft, title: "Zurück")
    private let breadcrumbParentLabel = NSTextField(labelWithString: "")
    private let breadcrumbSepLabel = NSTextField(labelWithString: "›")
    private let breadcrumbTitleLabel = NSTextField(labelWithString: "")
    private let modeBadge = NSView()
    private let modeBadgeLabel = NSTextField(labelWithString: "")

    // Right controls (list mode)
    private let listRightStack = NSStackView()
    private let searchField = NSSearchField()
    private let viewToggleContainer = NSView()
    private let gridButton = NSButton()
    private let listButton = NSButton()
    private let refreshButton = PillIconButton(icon: .refresh, title: nil)
    private let connectButton = PillTextButton(title: "Verbinden…", primary: true)

    // Right controls (detail mode)
    private let detailRightStack = NSStackView()
    private let prevDocButton = PillIconButton(icon: .chevronLeft, title: nil)
    private let nextDocButton = PillIconButton(icon: .chevronRight, title: nil)
    private let exportButton = PillIconButton(icon: .exportFile, title: "Export")
    private let inspectorButton = PillIconButton(icon: .inspector, title: nil)

    init(
        state: AppState,
        onConnectRequest: @escaping () -> Void,
        onExportDocument: @escaping () -> Void
    ) {
        self.state = state
        self.onConnectRequest = onConnectRequest
        self.onExportDocument = onExportDocument
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    func updateGlass(_ enabled: Bool) {
        glassBackground.isGlassEnabled = enabled
    }

    func refresh() {
        glassBackground.isGlassEnabled = state.isGlassEnabled
        let inDetail = (state.openDocument != nil)

        backButton.isHidden = !inDetail
        breadcrumbParentLabel.isHidden = !inDetail
        breadcrumbSepLabel.isHidden = !inDetail
        breadcrumbTitleLabel.isHidden = !inDetail
        modeBadge.isHidden = inDetail

        listRightStack.isHidden = inDetail
        connectButton.isHidden = (!state.isDemoMode && state.session != nil)

        detailRightStack.isHidden = !inDetail

        if let doc = state.openDocument {
            breadcrumbParentLabel.stringValue = state.pageTitle
            breadcrumbTitleLabel.stringValue = doc.displayTitle
            prevDocButton.isEnabled = state.canNavigatePreviousDocument
            nextDocButton.isEnabled = state.canNavigateNextDocument
            inspectorButton.isActiveState = state.isInspectorOpen
        } else {
            if searchField.stringValue != state.searchText {
                searchField.stringValue = state.searchText
            }
            if state.isDemoMode {
                modeBadgeLabel.stringValue = "Demo-Ansicht · Erfundene Beispieldaten"
            } else if let session = state.session {
                let host = URL(string: session.serverURL)?.host ?? session.serverURL
                modeBadgeLabel.stringValue = "\(host) · Nur lesen"
            } else {
                modeBadgeLabel.stringValue = "Nicht verbunden"
            }
        }

        updateViewToggleAppearance()
        applyColors()
    }

    private func setup() {
        wantsLayer = true

        glassBackground.translatesAutoresizingMaskIntoConstraints = false
        glassBackground.isGlassEnabled = state.isGlassEnabled
        addSubview(glassBackground)

        bottomHairline.wantsLayer = true
        bottomHairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomHairline)

        // Left stack
        backButton.toolTip = "Zurück zur Dokumentliste (Esc)"
        backButton.target = self
        backButton.action = #selector(backClicked)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backButton)

        breadcrumbParentLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        breadcrumbParentLabel.textColor = RedesignTheme.textSecondary
        breadcrumbParentLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbParentLabel)

        breadcrumbSepLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        breadcrumbSepLabel.textColor = RedesignTheme.textTertiary
        breadcrumbSepLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbSepLabel)

        breadcrumbTitleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        breadcrumbTitleLabel.textColor = RedesignTheme.textPrimary
        breadcrumbTitleLabel.lineBreakMode = .byTruncatingTail
        breadcrumbTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(breadcrumbTitleLabel)

        modeBadge.wantsLayer = true
        modeBadge.layer?.cornerRadius = 12
        modeBadge.layer?.borderWidth = 1
        modeBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(modeBadge)

        modeBadgeLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        modeBadgeLabel.textColor = RedesignTheme.textSecondary
        modeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        modeBadge.addSubview(modeBadgeLabel)

        // List right stack (detaches hidden views so connectButton collapses cleanly when live)
        listRightStack.orientation = .horizontal
        listRightStack.alignment = .centerY
        listRightStack.spacing = 8
        listRightStack.detachesHiddenViews = true
        listRightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(listRightStack)

        // Search field
        searchField.placeholderString = "Dokumente suchen …"
        searchField.font = NSFont.systemFont(ofSize: 13)
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(searchField)

        // View toggle pill
        viewToggleContainer.wantsLayer = true
        viewToggleContainer.layer?.cornerRadius = 16
        viewToggleContainer.layer?.borderWidth = 1
        viewToggleContainer.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(viewToggleContainer)

        gridButton.isBordered = false
        gridButton.wantsLayer = true
        gridButton.layer?.cornerRadius = 13
        gridButton.image = VectorIcons.icon(.grid, size: 14, template: true)
        gridButton.toolTip = "Rasteransicht (⌘1)"
        gridButton.target = self
        gridButton.action = #selector(gridClicked)
        gridButton.translatesAutoresizingMaskIntoConstraints = false
        viewToggleContainer.addSubview(gridButton)

        listButton.isBordered = false
        listButton.wantsLayer = true
        listButton.layer?.cornerRadius = 13
        listButton.image = VectorIcons.icon(.list, size: 14, template: true)
        listButton.toolTip = "Listenansicht (⌘2)"
        listButton.target = self
        listButton.action = #selector(listClicked)
        listButton.translatesAutoresizingMaskIntoConstraints = false
        viewToggleContainer.addSubview(listButton)

        refreshButton.toolTip = "Aktualisieren (⌘R)"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(refreshButton)

        connectButton.toolTip = "Mit Paperless-Server verbinden"
        connectButton.target = self
        connectButton.action = #selector(connectClicked)
        connectButton.translatesAutoresizingMaskIntoConstraints = false
        listRightStack.addArrangedSubview(connectButton)

        // Detail right stack
        detailRightStack.orientation = .horizontal
        detailRightStack.alignment = .centerY
        detailRightStack.spacing = 8
        detailRightStack.detachesHiddenViews = true
        detailRightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailRightStack)

        prevDocButton.toolTip = "Vorheriges Dokument"
        prevDocButton.target = self
        prevDocButton.action = #selector(prevDocClicked)
        prevDocButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(prevDocButton)

        nextDocButton.toolTip = "Nächstes Dokument"
        nextDocButton.target = self
        nextDocButton.action = #selector(nextDocClicked)
        nextDocButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(nextDocButton)

        exportButton.toolTip = "PDF exportieren (⌘E)"
        exportButton.target = self
        exportButton.action = #selector(exportClicked)
        exportButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(exportButton)

        inspectorButton.toolTip = "Inspektor ein-/ausblenden (⌥⌘I)"
        inspectorButton.target = self
        inspectorButton.action = #selector(inspectorClicked)
        inspectorButton.translatesAutoresizingMaskIntoConstraints = false
        detailRightStack.addArrangedSubview(inspectorButton)

        NSLayoutConstraint.activate([
            glassBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassBackground.topAnchor.constraint(equalTo: topAnchor),
            glassBackground.bottomAnchor.constraint(equalTo: bottomAnchor),

            bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomHairline.heightAnchor.constraint(equalToConstant: 1),

            // Left: Mode badge (List mode)
            modeBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            modeBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeBadge.heightAnchor.constraint(equalToConstant: 24),

            modeBadgeLabel.leadingAnchor.constraint(equalTo: modeBadge.leadingAnchor, constant: 10),
            modeBadgeLabel.trailingAnchor.constraint(equalTo: modeBadge.trailingAnchor, constant: -10),
            modeBadgeLabel.centerYAnchor.constraint(equalTo: modeBadge.centerYAnchor),

            // Left: Detail breadcrumb
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            backButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            backButton.heightAnchor.constraint(equalToConstant: 30),

            breadcrumbParentLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 10),
            breadcrumbParentLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            breadcrumbSepLabel.leadingAnchor.constraint(equalTo: breadcrumbParentLabel.trailingAnchor, constant: 6),
            breadcrumbSepLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            breadcrumbTitleLabel.leadingAnchor.constraint(equalTo: breadcrumbSepLabel.trailingAnchor, constant: 6),
            breadcrumbTitleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            breadcrumbTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailRightStack.leadingAnchor, constant: -12),

            // Right: List mode stack
            listRightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            listRightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            searchField.widthAnchor.constraint(equalToConstant: 230),
            viewToggleContainer.widthAnchor.constraint(equalToConstant: 64),
            viewToggleContainer.heightAnchor.constraint(equalToConstant: 32),

            gridButton.leadingAnchor.constraint(equalTo: viewToggleContainer.leadingAnchor, constant: 3),
            gridButton.centerYAnchor.constraint(equalTo: viewToggleContainer.centerYAnchor),
            gridButton.widthAnchor.constraint(equalToConstant: 28),
            gridButton.heightAnchor.constraint(equalToConstant: 26),

            listButton.trailingAnchor.constraint(equalTo: viewToggleContainer.trailingAnchor, constant: -3),
            listButton.centerYAnchor.constraint(equalTo: viewToggleContainer.centerYAnchor),
            listButton.widthAnchor.constraint(equalToConstant: 28),
            listButton.heightAnchor.constraint(equalToConstant: 26),

            refreshButton.widthAnchor.constraint(equalToConstant: 32),
            refreshButton.heightAnchor.constraint(equalToConstant: 32),
            connectButton.heightAnchor.constraint(equalToConstant: 32),

            // Right: Detail mode stack
            detailRightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            detailRightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            prevDocButton.widthAnchor.constraint(equalToConstant: 30),
            prevDocButton.heightAnchor.constraint(equalToConstant: 30),
            nextDocButton.widthAnchor.constraint(equalToConstant: 30),
            nextDocButton.heightAnchor.constraint(equalToConstant: 30),
            exportButton.heightAnchor.constraint(equalToConstant: 32),
            inspectorButton.widthAnchor.constraint(equalToConstant: 32),
            inspectorButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        updateViewToggleAppearance()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        bottomHairline.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        viewToggleContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        viewToggleContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        modeBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        modeBadge.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }

    private func updateViewToggleAppearance() {
        let appearance = effectiveAppearance
        let isGrid = (state.displayMode == .grid)

        gridButton.layer?.backgroundColor = isGrid
            ? RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            : NSColor.clear.cgColor
        gridButton.contentTintColor = isGrid ? RedesignTheme.accent : RedesignTheme.textSecondary

        listButton.layer?.backgroundColor = !isGrid
            ? RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            : NSColor.clear.cgColor
        listButton.contentTintColor = !isGrid ? RedesignTheme.accent : RedesignTheme.textSecondary
    }

    // MARK: - Actions

    @objc private func backClicked() { state.closeDocumentDetail() }
    @objc private func gridClicked() { state.displayMode = .grid }
    @objc private func listClicked() { state.displayMode = .list }
    @objc private func refreshClicked() { state.refreshAll() }
    @objc private func connectClicked() { onConnectRequest() }
    @objc private func prevDocClicked() { state.openPreviousDocument() }
    @objc private func nextDocClicked() { state.openNextDocument() }
    @objc private func exportClicked() { onExportDocument() }
    @objc private func inspectorClicked() { state.isInspectorOpen.toggle() }

    // MARK: - NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField else { return }
        state.setSearchText(field.stringValue, immediate: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            state.setSearchText(searchField.stringValue, immediate: true)
            return true
        }
        return false
    }
}

// MARK: - Shared Pill Buttons

final class PillIconButton: NSButton {
    var isActiveState: Bool = false {
        didSet { applyColors() }
    }

    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(icon: VectorIcons.Name, title: String?) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.borderWidth = 1
        image = VectorIcons.icon(icon, size: 14, template: true)
        if let title = title, !title.isEmpty {
            self.title = " \(title) "
            imagePosition = .imageLeading
            font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        } else {
            self.title = ""
            imagePosition = .imageOnly
        }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        if title.isEmpty {
            return NSSize(width: 32, height: 32)
        }
        return NSSize(width: base.width + 16, height: 32)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isActiveState {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.withAlphaComponent(0.28), for: appearance)
            contentTintColor = RedesignTheme.accent
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            contentTintColor = RedesignTheme.textPrimary
        }
    }
}

final class PillTextButton: NSButton {
    private let isPrimary: Bool
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, primary: Bool) {
        self.isPrimary = primary
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.borderWidth = primary ? 0 : 1
        font = NSFont.systemFont(ofSize: 12.5, weight: primary ? .semibold : .medium)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 26, height: 32)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isPrimary {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentHover : RedesignTheme.accent,
                for: appearance
            )
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
            )
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: RedesignTheme.textPrimary
                ]
            )
        }
    }
}
