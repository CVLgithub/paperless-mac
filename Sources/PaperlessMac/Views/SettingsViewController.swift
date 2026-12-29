import AppKit
import PaperlessCore

/// Areas of the web interface that have no native counterpart; opened in the browser.
private enum WebArea: CaseIterable {
    case settings
    case customize
    case workflows
    case mail
    case configuration
    case usersAndGroups
    case logs

    var title: String {
        switch self {
        case .settings: return "Paperless-Einstellungen"
        case .customize: return "Oberfläche anpassen"
        case .workflows: return "Workflows"
        case .mail: return "E-Mail"
        case .configuration: return "Konfiguration"
        case .usersAndGroups: return "Benutzer & Gruppen"
        case .logs: return "Protokolle"
        }
    }

    var subtitle: String {
        switch self {
        case .settings: return "Sprache, Datumsformat, Berechtigungen, Benachrichtigungen"
        case .customize: return "Reihenfolge und Bereiche der Weboberfläche"
        case .workflows: return "Automatische Regeln beim Import und bei Änderungen"
        case .mail: return "E-Mail-Konten und Abrufregeln"
        case .configuration: return "OCR, Archivdateien und Anwendungsname"
        case .usersAndGroups: return "Konten und Rechte"
        case .logs: return "Server- und Verarbeitungsprotokolle"
        }
    }

    var icon: VectorIcons.Name {
        switch self {
        case .settings: return .settings
        case .customize: return .sliders
        case .workflows: return .merge
        case .mail: return .mail
        case .configuration: return .server
        case .usersAndGroups: return .person
        case .logs: return .listBullet
        }
    }

    var path: String {
        switch self {
        case .settings: return "/settings"
        case .customize: return "/settings/customize"
        case .workflows: return "/workflows"
        case .mail: return "/mail"
        case .configuration: return "/config"
        case .usersAndGroups: return "/usersgroups"
        case .logs: return "/logs"
        }
    }

    /// Same rules as the user menu of the web interface.
    func isAllowed(in state: AppState) -> Bool {
        switch self {
        case .settings, .customize: return state.hasPermission("change_uisettings")
        case .workflows: return state.hasPermission("view_workflow")
        case .mail: return state.hasPermission("view_mailaccount")
        case .configuration: return state.hasPermission("change_applicationconfiguration")
        case .usersAndGroups: return state.hasPermission("view_user")
        case .logs: return state.isServerAdmin
        }
    }
}

/// App settings: appearance, account, management, server areas (browser) and local storage.
final class SettingsViewController: NSViewController {
    private let state: AppState
    private let onConnectRequest: () -> Void
    private let onLogoutRequest: () -> Void
    private let onDemoRequest: () -> Void
    let automaticUploadSettings: AutomaticUploadSettings?
    private let updateSettings = UpdateSettings()

    private let scrollView = OverlayScrollView()
    private let sectionsStack = NSStackView()

    private let appearanceControl = PillSegmentedControl<AppearanceMode>(accessibilityLabel: "Erscheinungsbild")
    private let displayModeControl = PillSegmentedControl<DisplayMode>(accessibilityLabel: "Dokumente anzeigen als")
    private let glassSwitch = NSSwitch()
    private let menuBarSwitch = NSSwitch()

    private let accountRow = SettingsRowView(icon: .person, title: "Konto", subtitle: "Nicht verbunden")
    private let connectButton = PillTextButton(title: "Verbinden…", primary: false)
    private let logoutButton = PillTextButton(title: "Abmelden", primary: false)
    private let demoRow = SettingsRowView(
        icon: .demo, title: "Demo-Ansicht", subtitle: "Erfundene Beispieldaten, ohne Server"
    )
    private let webRow = SettingsRowView(
        icon: .server, title: "Weboberfläche öffnen", subtitle: "Dort änderst du auch Profil, Passwort und Zwei-Faktor-Anmeldung"
    )

    private var webAreaRows: [(area: WebArea, row: SettingsRowView)] = []
    private let webHint = NSTextField(wrappingLabelWithString: "")

    private let offlineRetentionControl = PillSegmentedControl<OfflineRetention>(accessibilityLabel: "Automatisch lokal speichern")
    private let offlineStatusRow = SettingsRowView(
        icon: .pin, title: "Lokale Dokumente", subtitle: "Wird berechnet …"
    )
    private let offlineSyncButton = PillTextButton(title: "Abgleichen", primary: false)
    private let clearOfflineButton = PillTextButton(title: "Aufräumen", primary: false)

    private let storageRow = SettingsRowView(icon: .folder, title: "Zwischenspeicher", subtitle: "Wird berechnet …")
    private let clearCacheButton = PillTextButton(title: "Leeren", primary: false)
    private var storageGeneration = 0

    init(
        state: AppState,
        onConnectRequest: @escaping () -> Void,
        onLogoutRequest: @escaping () -> Void,
        onDemoRequest: @escaping () -> Void,
        automaticUploads: AutomaticUploads?
    ) {
        self.state = state
        self.onConnectRequest = onConnectRequest
        self.onLogoutRequest = onLogoutRequest
        self.onDemoRequest = onDemoRequest
        automaticUploadSettings = automaticUploads.map { AutomaticUploadSettings(state: state, uploads: $0) }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        view = NSView()
        setupPage()
        setupControls()

        addSection("Darstellung", rows: [
            SettingsRowView(icon: .eye, title: "Erscheinungsbild", accessories: [appearanceControl]),
            SettingsRowView(icon: .grid, title: "Dokumente anzeigen als", accessories: [displayModeControl]),
            SettingsRowView(
                icon: .layers,
                title: "Glas-Effekte",
                subtitle: "Ausschalten, falls die Oberfläche ruckelt",
                accessories: [glassSwitch]
            ),
            SettingsRowView(
                icon: .inbox,
                title: "Symbol in der Menüleiste",
                subtitle: "Zeigt Posteingang und Termine. Die App läuft weiter, wenn du das Fenster schließt",
                accessories: [menuBarSwitch]
            )
        ])

        accountRow.setAccessories([connectButton, logoutButton])
        demoRow.onClick = { [weak self] in self?.onDemoRequest() }
        webRow.onClick = { [weak self] in self?.openInBrowser(path: "/dashboard") }
        webRow.setIndicator(.openExternal)
        addSection("Konto & Server", rows: [accountRow, webRow, demoRow])

        if let automatic = automaticUploadSettings {
            addSection(AutomaticUploadSettings.title, rows: automatic.rows, footer: automatic.footer)
        }

        var manageRows = ManageSection.allCases.map { section -> SettingsRowView in
            let row = SettingsRowView(icon: Self.icon(for: section), title: section.title)
            row.onClick = { [weak self] in self?.state.selectDestination(.manage(section)) }
            return row
        }
        let studiumRow = SettingsRowView(
            icon: .calendar, title: "Studium", subtitle: "Kalender-Sync, Serien und vorlesungsfreie Zeiten"
        )
        studiumRow.onClick = { [weak self] in self?.state.selectDestination(.studiumSettings) }
        manageRows.append(studiumRow)
        addSection("Verwaltung", rows: manageRows)

        webAreaRows = WebArea.allCases.map { area in
            let row = SettingsRowView(icon: area.icon, title: area.title, subtitle: area.subtitle)
            row.onClick = { [weak self] in self?.openInBrowser(path: area.path) }
            row.setIndicator(.openExternal)
            return (area, row)
        }
        webHint.font = RedesignTheme.fontMeta
        webHint.textColor = RedesignTheme.textSecondary
        addSection("Server-Verwaltung", rows: webAreaRows.map { $0.row }, footer: webHint)

        offlineStatusRow.setAccessories([offlineSyncButton, clearOfflineButton])
        storageRow.setAccessories([clearCacheButton])
        addSection("Speicher auf diesem Mac", rows: [
            SettingsRowView(
                icon: .clock,
                title: "Lokal verfügbar halten",
                subtitle: "Neue Dokumente dieses Zeitraums werden automatisch gespeichert",
                accessories: [offlineRetentionControl]
            ),
            offlineStatusRow,
            storageRow
        ])

        addSection(UpdateSettings.title, rows: updateSettings.rows)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(offlineDidChange),
            name: .paperlessOfflineDidChange,
            object: state
        )

        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let versionLabel = NSTextField(labelWithString: "Paperless für macOS · Version \(version)")
        versionLabel.font = RedesignTheme.fontMeta
        versionLabel.textColor = RedesignTheme.textTertiary
        sectionsStack.addArrangedSubview(versionLabel)

        refresh()
    }

    func refresh() {
        guard isViewLoaded else { return }
        automaticUploadSettings?.refresh()
        updateSettings.refresh()
        appearanceControl.update(
            segments: AppearanceMode.allCases.map { PillSegmentedControl<AppearanceMode>.Segment(value: $0, title: $0.title) },
            selected: state.appearanceMode
        )
        displayModeControl.update(
            segments: [
                PillSegmentedControl<DisplayMode>.Segment(value: .grid, title: "Raster", icon: .grid, isIconLeading: true),
                PillSegmentedControl<DisplayMode>.Segment(value: .list, title: "Liste", icon: .list, isIconLeading: true)
            ],
            selected: state.displayMode
        )
        glassSwitch.state = state.isGlassEnabled ? .on : .off
        menuBarSwitch.state = state.isMenuBarItemShown ? .on : .off
        offlineRetentionControl.update(
            segments: OfflineRetention.allCases.map {
                PillSegmentedControl<OfflineRetention>.Segment(value: $0, title: $0.title)
            },
            selected: state.offlineRetention
        )
        refreshOfflineStatus()

        let session = state.isDemoMode ? nil : state.session
        let connected = session != nil
        if let session = session {
            accountRow.update(title: state.displayUsername, subtitle: session.serverURL)
        } else if state.isDemoMode {
            accountRow.update(title: "Demo-Ansicht", subtitle: "Mit keinem Server verbunden")
        } else {
            accountRow.update(title: "Nicht verbunden", subtitle: "Melde dich an deinem Paperless-Server an")
        }
        connectButton.setTitle(connected ? "Server wechseln…" : "Verbinden…")
        logoutButton.setIsHidden(!connected)
        webRow.setIsHidden(!connected)
        demoRow.setIsHidden(state.isDemoMode)

        var visibleAreas = 0
        for (area, row) in webAreaRows {
            let allowed = area.isAllowed(in: state)
            row.setIsHidden(!allowed)
            row.isEnabled = connected
            if allowed { visibleAreas += 1 }
        }
        if !connected {
            webHint.setText("Verfügbar, sobald du mit einem Server verbunden bist.")
        } else if visibleAreas == 0 {
            webHint.setText("Dein Konto hat keine Rechte für die Server-Verwaltung.")
        } else {
            webHint.setText("Diese Bereiche öffnen sich im Browser.")
        }
    }

    func scrollToEnd() {
        sectionsStack.scrollToVisible(NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    func scrollToTop() {
        sectionsStack.scrollToVisible(NSRect(x: 0, y: sectionsStack.bounds.maxY - 1, width: 1, height: 1))
    }

    // MARK: - Layout

    private func setupPage() {
        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.setPageTitle("Einstellungen")
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(titleLabel)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let container = StudiumFlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = container

        sectionsStack.orientation = .vertical
        sectionsStack.alignment = .leading
        sectionsStack.spacing = 8
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(sectionsStack)

        let fullWidth = sectionsStack.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -40)
        // Below `windowSizeStayPut` (500), otherwise the 720 pt limit would shrink the window.
        fullWidth.priority = NSLayoutConstraint.Priority(rawValue: 490)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            container.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            container.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            container.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            sectionsStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            sectionsStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            sectionsStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -24),
            sectionsStack.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            fullWidth
        ])
    }

    private func setupControls() {
        appearanceControl.onSelect = { [weak self] in self?.state.appearanceMode = $0 }
        displayModeControl.onSelect = { [weak self] in self?.state.displayMode = $0 }
        glassSwitch.target = self
        glassSwitch.action = #selector(glassChanged)
        menuBarSwitch.target = self
        menuBarSwitch.action = #selector(menuBarChanged)
        connectButton.target = self
        connectButton.action = #selector(connectClicked)
        logoutButton.target = self
        logoutButton.action = #selector(logoutClicked)
        clearCacheButton.target = self
        clearCacheButton.action = #selector(clearCacheClicked)
        offlineRetentionControl.onSelect = { [weak self] in self?.state.offlineRetention = $0 }
        offlineSyncButton.target = self
        offlineSyncButton.action = #selector(offlineSyncClicked)
        clearOfflineButton.target = self
        clearOfflineButton.action = #selector(clearOfflineClicked)
    }

    private func addSection(_ title: String, rows: [SettingsRowView], footer: NSView? = nil) {
        let heading = NSTextField(labelWithString: "")
        heading.setSectionTitle(title)
        sectionsStack.addArrangedSubview(heading)

        let card = StudiumCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        let rowStack = NSStackView()
        rowStack.orientation = .vertical
        rowStack.alignment = .leading
        rowStack.spacing = 0
        rowStack.detachesHiddenViews = true
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(rowStack)
        for (index, row) in rows.enumerated() {
            row.showsSeparator = index > 0
            rowStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: card.topAnchor),
            rowStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rowStack.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
        sectionsStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true

        var last: NSView = card
        if let footer = footer {
            sectionsStack.addArrangedSubview(footer)
            footer.widthAnchor.constraint(lessThanOrEqualTo: sectionsStack.widthAnchor).isActive = true
            last = footer
        }
        sectionsStack.setCustomSpacing(22, after: last)
    }

    private static func icon(for section: ManageSection) -> VectorIcons.Name {
        switch section {
        case .tags: return .tag
        case .correspondents: return .person
        case .documentTypes: return .document
        case .storagePaths: return .folder
        case .customFields: return .edit
        case .savedViews: return .bookmark
        case .shareLinks: return .link
        }
    }

    // MARK: - Actions

    private func openInBrowser(path: String) {
        guard !state.isDemoMode, let session = state.session, let url = URL(string: session.serverURL + path) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Called whenever the page is opened.
    func updateStorage() {
        refreshOfflineStatus()
        storageGeneration += 1
        let generation = storageGeneration
        DispatchQueue.global(qos: .utility).async { [weak self, state] in
            let bytes = ThumbnailCache.shared.diskUsage() + DragFileManager.shared.diskUsage()
                + state.snapshotDiskUsage()
            let text = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            DispatchQueue.main.async {
                guard let self = self, generation == self.storageGeneration else { return }
                self.storageRow.update(
                    title: "Zwischenspeicher",
                    subtitle: "\(text) · Vorschaubilder und temporäre Dateien (dauerhafte bleiben)"
                )
            }
        }
    }

    private func refreshOfflineStatus() {
        let info = state.offline.status()
        let connected = state.isDemoMode || state.session != nil
        let sizeText = ByteCountFormatter.string(fromByteCount: info.totalBytes, countStyle: .file)

        if info.isRunning {
            let progressText: String
            if info.total > 0 {
                progressText = "Abgleich läuft: \(info.completed) von \(info.total) Dokumenten · \(sizeText)"
            } else {
                progressText = "Abgleich läuft: Dokumentliste wird geprüft …"
            }
            offlineStatusRow.update(title: "Lokale Dokumente", subtitle: progressText)
            offlineSyncButton.setTitle("Stoppen")
        } else {
            let subtitle: String
            if let error = info.lastError {
                subtitle = "\(sizeText) · \(error)"
            } else if info.storedCount == 0 && info.pinnedCount == 0 {
                subtitle = "Noch keine Dokumente lokal gespeichert"
            } else {
                let docsLabel = info.storedCount == 1 ? "1 Dokument" : "\(info.storedCount) Dokumente"
                if info.pinnedCount > 0 {
                    subtitle = "\(sizeText) · \(docsLabel) lokal, davon \(info.pinnedCount) dauerhaft angeheftet"
                } else {
                    subtitle = "\(sizeText) · \(docsLabel) lokal verfügbar"
                }
            }
            offlineStatusRow.update(title: "Lokale Dokumente", subtitle: subtitle, isProblem: info.lastError != nil)
            offlineSyncButton.setTitle("Abgleichen")
        }

        offlineSyncButton.isEnabled = connected
        clearOfflineButton.isEnabled = info.automaticCount > 0 && !info.isRunning
    }

    @objc private func offlineDidChange() {
        guard isViewLoaded else { return }
        offlineRetentionControl.update(
            segments: OfflineRetention.allCases.map {
                PillSegmentedControl<OfflineRetention>.Segment(value: $0, title: $0.title)
            },
            selected: state.offlineRetention
        )
        refreshOfflineStatus()
    }

    @objc private func offlineSyncClicked() {
        if state.offline.status().isRunning {
            state.offline.cancelSync()
            state.showToast("Lokaler Abgleich angehalten.")
        } else {
            state.offline.syncNow()
            state.showToast("Lokaler Abgleich gestartet.")
        }
    }

    @objc private func clearOfflineClicked() {
        state.offline.clearAutomaticFiles()
        refreshOfflineStatus()
        state.showToast("Automatisch gespeicherte Dokumente entfernt. Dauerhaft angeheftete bleiben.")
    }

    @objc private func glassChanged() { state.isGlassEnabled = (glassSwitch.state == .on) }
    @objc private func menuBarChanged() { state.isMenuBarItemShown = (menuBarSwitch.state == .on) }
    @objc private func connectClicked() { onConnectRequest() }
    @objc private func logoutClicked() { onLogoutRequest() }

    @objc private func clearCacheClicked() {
        ThumbnailCache.shared.clearAll()
        DragFileManager.shared.clearCache()
        state.removeSnapshots()
        updateStorage()
        state.showToast("Zwischenspeicher geleert.")
    }
}

/// One line inside a settings card: icon, title, optional subtitle and either controls or a click action.
final class SettingsRowView: RingView {
    var onClick: (() -> Void)? {
        didSet {
            setIndicator(.chevronRight)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(titleLabel.stringValue)
        }
    }

    var isEnabled = true {
        didSet {
            if isEnabled != oldValue { alphaValue = isEnabled ? 1 : 0.45 }
        }
    }

    var showsSeparator = false {
        didSet { separator.isHidden = !showsSeparator }
    }

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let accessoryStack = NSStackView()
    private let separator = NSView()
    private var isHovered = false

    init(icon: VectorIcons.Name, title: String, subtitle: String = "", accessories: [NSView] = []) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView(image: VectorIcons.icon(icon, size: 16, template: true))
        iconView.contentTintColor = RedesignTheme.textSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        titleLabel.font = RedesignTheme.fontSidebarItem
        titleLabel.textColor = RedesignTheme.textPrimary
        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        for label in [titleLabel, subtitleLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.detachesHiddenViews = true
        textStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textStack)

        accessoryStack.orientation = .horizontal
        accessoryStack.spacing = 8
        accessoryStack.detachesHiddenViews = true
        accessoryStack.setHuggingPriority(.required, for: .horizontal)
        accessoryStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(accessoryStack)

        separator.wantsLayer = true
        separator.isHidden = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: subtitle.isEmpty && accessories.isEmpty ? 42 : 52),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: accessoryStack.leadingAnchor, constant: -12),

            accessoryStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            accessoryStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: textStack.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1)
        ])

        update(title: title, subtitle: subtitle)
        setAccessories(accessories)
        applyColors()
        followMouse()
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(title: String, subtitle: String, isProblem: Bool = false) {
        titleLabel.setText(title)
        subtitleLabel.setText(subtitle)
        subtitleLabel.textColor = isProblem ? RedesignTheme.warningText : RedesignTheme.textSecondary
        subtitleLabel.setIsHidden(subtitle.isEmpty)
    }

    func setAccessories(_ views: [NSView]) {
        accessoryStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach { accessoryStack.addArrangedSubview($0) }
    }

    func setIndicator(_ icon: VectorIcons.Name) {
        let indicator = NSImageView(image: VectorIcons.icon(icon, size: 12, template: true))
        indicator.contentTintColor = RedesignTheme.textTertiary
        setAccessories([indicator])
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// The whole row is the click target, including its labels.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return onClick != nil && hit != nil ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if onClick == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, let onClick = onClick, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick()
    }

    override var takesKeyboard: Bool { isEnabled && onClick != nil }
    override var focusRingRect: NSRect { bounds.insetBy(dx: 5, dy: 4) }
    override var focusRingRadius: CGFloat { 8 }
    override func clickedWithKeyboard() { onClick?() }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let onClick = onClick else { return false }
        onClick()
        return true
    }

    private func applyColors() {
        let highlighted = isHovered && isEnabled && onClick != nil
        layer?.backgroundColor = highlighted
            ? RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceHover, for: effectiveAppearance)
            : NSColor.clear.cgColor
        separator.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}
