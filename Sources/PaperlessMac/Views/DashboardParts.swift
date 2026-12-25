import AppKit
import PaperlessCore

// The parts of the dashboard. All of them are placed by hand and know their height for a given width.

// MARK: - Figures (H1)

/// Pills with the numbers of the archive; they wrap like words.
final class DashboardFigureStrip: NSView {
    static let pillHeight: CGFloat = 34
    private static let spacing: CGFloat = 8

    var onSelect: ((DashboardFigure.Kind) -> Void)?
    private var figures: [DashboardFigure] = []
    private var buttons: [DashboardFigure.Kind: DashboardFigureButton] = [:]

    override var isFlipped: Bool { true }

    func show(_ new: [DashboardFigure]) {
        guard new != figures else { return }
        figures = new
        for (kind, button) in buttons where !new.contains(where: { $0.kind == kind }) { button.setIsHidden(true) }
        for figure in new {
            let button = buttons[figure.kind] ?? makeButton(figure.kind)
            button.show(figure)
            button.setIsHidden(false)
        }
        needsLayout = true
    }

    private func makeButton(_ kind: DashboardFigure.Kind) -> DashboardFigureButton {
        let button = DashboardFigureButton(kind: kind)
        button.target = self
        button.action = #selector(pressed(_:))
        buttons[kind] = button
        addSubview(button)
        return button
    }

    @objc private func pressed(_ sender: DashboardFigureButton) { onSelect?(sender.kind) }

    private func frames(width: CGFloat) -> [CGRect] {
        WrappingRows.frames(
            widths: figures.map { buttons[$0.kind]?.fullWidth ?? 0 }, available: width,
            height: Self.pillHeight, spacing: Self.spacing, lineSpacing: Self.spacing
        )
    }

    func height(width: CGFloat) -> CGFloat { frames(width: width).last?.maxY ?? 0 }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        for (figure, frame) in zip(figures, frames(width: bounds.width)) {
            buttons[figure.kind]?.frame = roundedToPixels(frame)
        }
    }

    var shownButtons: [DashboardFigureButton] { figures.compactMap { buttons[$0.kind] } }
}

/// One number with its name. The first six lead somewhere, the others only tell something.
final class DashboardFigureButton: PlainButton {
    private static let labelFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .bold)
    private static let iconSize: CGFloat = 14
    /// The first six fit into one row of a window with 1320 pt, as in the web interface.
    private static let padding: CGFloat = 11
    private static let gap: CGFloat = 6

    let kind: DashboardFigure.Kind
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private var isEmphasized = false
    private let isLink: Bool

    init(kind: DashboardFigure.Kind) {
        self.kind = kind
        isLink = kind != .characters && kind != .archiveNumber
        super.init(cornerRadius: DashboardFigureStrip.pillHeight / 2)
        layer?.masksToBounds = false
        layer?.borderWidth = 1
        if isLink { shadow = NSShadow() }
        refusesFirstResponder = !isLink

        icon.image = VectorIcons.icon(Self.icon(of: kind), size: Self.iconSize, template: true)
        addSubview(icon)
        label.font = Self.labelFont
        label.setText(kind.title)
        addSubview(label)
        valueLabel.font = Self.valueFont
        addSubview(valueLabel)
        toolTip = Self.toolTip(of: kind)
        if !isLink { setAccessibilityRole(.staticText) }
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func icon(of kind: DashboardFigure.Kind) -> VectorIcons.Name {
        switch kind {
        case .inbox: return .inbox
        case .documents: return .files
        case .tags: return .tag
        case .correspondents: return .person
        case .documentTypes: return .document
        case .storagePaths: return .folder
        case .characters: return .characters
        case .archiveNumber: return .barcode
        }
    }

    private static func toolTip(of kind: DashboardFigure.Kind) -> String {
        switch kind {
        case .inbox: return "Posteingang öffnen"
        case .documents: return "Alle Dokumente öffnen"
        case .tags: return "Tags verwalten"
        case .correspondents: return "Korrespondenten verwalten"
        case .documentTypes: return "Dokumenttypen verwalten"
        case .storagePaths: return "Speicherpfade verwalten"
        case .characters: return "Erkannter Text aller Dokumente"
        case .archiveNumber: return "Höchste vergebene Archiv-Seriennummer"
        }
    }

    func show(_ figure: DashboardFigure) {
        valueLabel.setText(figure.value)
        isEmphasized = figure.isHighlighted
        let text = "\(kind.title): \(figure.value)"
        setAccessibilityLabel(text)
        if !isLink { setAccessibilityValue(text) }
        needsLayout = true
        updateColors()
    }

    private var labelWidth: CGFloat { ValueStyle.width(of: label.stringValue, font: Self.labelFont) }
    private var valueWidth: CGFloat { ValueStyle.width(of: valueLabel.stringValue, font: Self.valueFont) }

    var fullWidth: CGFloat { 2 * Self.padding + Self.iconSize + 2 * Self.gap + labelWidth + valueWidth }

    override func layout() {
        super.layout()
        let middle = bounds.height / 2
        icon.frame = roundedToPixels(NSRect(
            x: Self.padding, y: middle - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize
        ))
        var x = Self.padding + Self.iconSize + Self.gap
        for (view, font, width) in [(label, Self.labelFont, labelWidth), (valueLabel, Self.valueFont, valueWidth)] {
            let height = ValueStyle.lineHeight(of: font)
            view.place(NSRect(x: x, y: middle - height / 2, width: width, height: height))
            x += width + Self.gap
        }
        if isLink {
            letOverflow()
            layer?.shadowPath = CGPath(
                roundedRect: bounds, cornerWidth: min(cornerRadius, bounds.width / 2),
                cornerHeight: min(cornerRadius, bounds.height / 2), transform: nil
            )
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isLink { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isLink ? super.hitTest(point) : nil }

    override func updateColors() {
        let appearance = effectiveAppearance
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: appearance) }
        let isHovered = self.isHovered && isLink
        if isEmphasized {
            // Opaque, as the shadow would show through.
            layer?.backgroundColor = RedesignTheme.resolveOpaque(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft, over: RedesignTheme.bgCanvas, for: appearance
            )
            layer?.borderColor = color(RedesignTheme.accent.faded(isHovered ? 0.36 : 0.24))
            label.textColor = RedesignTheme.textPrimary
            valueLabel.textColor = RedesignTheme.accentText
        } else {
            layer?.backgroundColor = color(isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface)
            layer?.borderColor = color(isHovered ? RedesignTheme.borderMedium : RedesignTheme.borderSubtle)
            label.textColor = isHovered ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
            valueLabel.textColor = RedesignTheme.textPrimary
        }
        icon.contentTintColor = isEmphasized || isHovered ? RedesignTheme.accentText : RedesignTheme.textSecondary
        if isLink { RedesignTheme.Shadow.pill.apply(to: layer, appearance: appearance) }
    }
}

// MARK: - Row of Documents (H3, H4)

/// Heading with a link and one row of the same cards as in the grid.
final class DashboardSectionView: NSView {
    struct Actions {
        let open: (PaperlessDocument) -> Void
        let preview: (PaperlessDocument) -> Void
        let export: (PaperlessDocument) -> Void
    }

    enum Content: Equatable {
        case loading
        case message(String)
        /// Offers to try again.
        case failure(String)
        case documents([PaperlessDocument])
    }

    /// More are never shown, not even in the widest window.
    static let documentLimit = 6
    private static let headingHeight: CGFloat = 26
    private static let headingGap: CGFloat = 14
    private static let messageHeight: CGFloat = 36
    private static let chipHeight: CGFloat = 20

    private let state: AppState
    private let actions: Actions
    private let onShowAll: () -> Void
    private let onRetry: () -> Void
    private let mostColumns: Int
    private let linkHint: String?
    /// How far a document was read, for the badge of its card.
    var progress: ((PaperlessDocument) -> String?)?

    private let iconGround = NSView()
    private let iconView = NSImageView()
    private let isAccented: Bool
    private let titleLabel = NSTextField(labelWithString: "")
    private let chip = NSView()
    private let countLabel = NSTextField(labelWithString: "")
    private let showAllButton: PillIconButton
    private let messageLabel = NSTextField(labelWithString: "")
    private let retryButton = PillTextButton(title: "Erneut versuchen", style: .neutral, height: 24)
    /// Empty sheets while the documents are on their way, so nothing below jumps afterwards.
    private var placeholders: [NSView] = []

    private var content = Content.loading
    private var cards: [DocumentCardItem] = []

    /// What there is room for, also before the row has been scrolled into view.
    var documents: [PaperlessDocument] {
        guard bounds.width > 100, case .documents(let all) = content else { return [] }
        return Array(all.prefix(grid(width: bounds.width).columns))
    }

    /// Cards are only made once their row comes near the visible part of the page.
    var isNearby = false {
        didSet {
            guard isNearby, !oldValue else { return }
            updateCards()
        }
    }

    /// - Parameters:
    ///   - linkHint: What the link does, unless it shows all documents of the row.
    ///   - mostColumns: Cards in the widest window.
    init(
        state: AppState, icon: VectorIcons.Name, isAccented: Bool, linkTitle: String, linkHint: String? = nil,
        mostColumns: Int = DashboardSectionView.documentLimit,
        actions: Actions, onShowAll: @escaping () -> Void, onRetry: @escaping () -> Void
    ) {
        self.state = state
        self.isAccented = isAccented
        self.linkHint = linkHint
        self.mostColumns = mostColumns
        self.actions = actions
        self.onShowAll = onShowAll
        self.onRetry = onRetry
        showAllButton = PillIconButton(
            icon: linkHint == nil ? .chevronRight : .close, title: linkTitle, height: 24, iconSize: linkHint == nil ? 10 : 8,
            isIconTrailing: true
        )
        super.init(frame: .zero)
        wantsLayer = true

        iconGround.wantsLayer = true
        iconGround.layer?.cornerRadius = RedesignTheme.radiusXS
        addSubview(iconGround)
        iconView.image = VectorIcons.icon(icon, size: 14, template: true)
        iconView.contentTintColor = isAccented ? RedesignTheme.accentText : RedesignTheme.textSecondary
        iconGround.addSubview(iconView)
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)
        chip.wantsLayer = true
        chip.layer?.cornerRadius = Self.chipHeight / 2
        chip.isHidden = true
        addSubview(chip)
        countLabel.font = RedesignTheme.fontMicro
        countLabel.textColor = RedesignTheme.textSecondary
        chip.addSubview(countLabel)
        showAllButton.target = self
        showAllButton.action = #selector(showAllClicked)
        addSubview(showAllButton)
        messageLabel.font = RedesignTheme.fontMeta
        messageLabel.textColor = RedesignTheme.textSecondary
        messageLabel.isHidden = true
        messageLabel.lineBreakMode = .byTruncatingTail
        addSubview(messageLabel)
        retryButton.isHidden = true
        retryButton.target = self
        retryButton.action = #selector(retryClicked)
        addSubview(retryButton)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// - Parameter count: All documents, not only those on the page.
    func show(title: String, count: Int?, content new: Content) {
        if titleLabel.stringValue != title {
            titleLabel.setSectionTitle(title)
            let hint = linkHint ?? "„\(title)“ vollständig anzeigen"
            showAllButton.toolTip = hint
            showAllButton.setAccessibilityLabel(hint)
            needsLayout = true
        }
        let countText = count.map(DashboardFigure.format) ?? ""
        if countLabel.stringValue != countText {
            countLabel.stringValue = countText
            needsLayout = true
        }
        chip.setIsHidden(count == nil)
        if new != content { needsLayout = true }
        content = new
        switch new {
        case .message(let text), .failure(let text): messageLabel.setText(text)
        case .loading, .documents: break
        }
        messageLabel.setIsHidden(!isMessage)
        if case .failure = new { retryButton.setIsHidden(false) } else { retryButton.setIsHidden(true) }
        updateCards()
    }

    private var isMessage: Bool {
        switch content {
        case .message, .failure: return true
        case .loading, .documents: return false
        }
    }

    func height(width: CGFloat) -> CGFloat {
        Self.headingHeight + Self.headingGap
            + (isMessage ? Self.messageHeight : grid(width: width).cardSize.height)
    }

    private func grid(width: CGFloat) -> CardGridLayout { CardGridLayout(available: width, mostColumns: mostColumns) }

    // MARK: - Cards

    /// Where the card of a document is seen in the window, if it is.
    func cardFrame(ofDocument id: Int) -> NSRect? {
        cards.first { !$0.view.isHidden && $0.shownDocumentID == id }?.sheetFrameInWindow
    }

    /// Known cards only show another document; those without one wait hidden for a wider window.
    private func updateCards() {
        guard isNearby, bounds.width > 100 else { return }
        let documents = self.documents
        while cards.count < documents.count {
            let card = DocumentCardItem()
            card.isOnDashboard = true
            addSubview(card.view)
            cards.append(card)
            needsLayout = true
        }
        for (index, card) in cards.enumerated() {
            card.view.setIsHidden(index >= documents.count)
            guard index < documents.count else {
                card.releaseThumbnail()
                continue
            }
            let document = documents[index]
            card.configure(
                document: document,
                state: state,
                progress: progress?(document),
                onOpen: { [actions] in actions.open(document) },
                onPreview: { [actions] in actions.preview(document) },
                onExport: { [actions] in actions.export(document) },
                onToggleSelect: { [state] in state.toggleDocumentSelection(document.id) }
            )
        }
    }

    func syncHoverWithMouse() { cards.forEach { $0.syncHoverWithMouse() } }

    /// For pictures and checks of the demo.
    func setDemoHover(onCardAt index: Int?) {
        for (position, card) in cards.enumerated() { card.setSimulatedHover(position == index) }
    }

    var shownCards: [DocumentCardItem] { cards.filter { !$0.view.isHidden } }

    // MARK: - Layout

    override func setFrameSize(_ newSize: NSSize) {
        let formerColumns = grid(width: frame.width).columns, wasPlaced = frame.width > 100
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
        if !wasPlaced || formerColumns != grid(width: newSize.width).columns { updateCards() }
    }

    override func layout() {
        super.layout()
        let middle = Self.headingHeight / 2
        iconGround.frame = NSRect(x: 0, y: 0, width: Self.headingHeight, height: Self.headingHeight)
        iconView.frame = NSRect(x: 6, y: 6, width: 14, height: 14)

        let link = showAllButton.intrinsicContentSize
        showAllButton.frame = roundedToPixels(NSRect(
            x: bounds.width - link.width, y: middle - link.height / 2, width: link.width, height: link.height
        ))
        var right = showAllButton.frame.minX - 12
        let countSize = countLabel.intrinsicContentSize
        let chipWidth = max(Self.chipHeight, ceil(countSize.width) + 14)
        if !chip.isHidden { right -= chipWidth + 8 }
        let title = titleLabel.intrinsicContentSize
        let titleX = Self.headingHeight + 8
        let titleWidth = min(ceil(title.width), max(0, right - titleX))
        titleLabel.place(NSRect(x: titleX, y: middle - title.height / 2, width: titleWidth, height: title.height))
        chip.frame = roundedToPixels(NSRect(
            x: titleX + titleWidth + 8, y: middle - Self.chipHeight / 2, width: chipWidth, height: Self.chipHeight
        ))
        countLabel.place(NSRect(
            x: (chipWidth - countSize.width) / 2, y: (Self.chipHeight - countSize.height) / 2,
            width: countSize.width, height: countSize.height
        ))

        let top = Self.headingHeight + Self.headingGap
        let messageSize = messageLabel.intrinsicContentSize
        let retrySize = retryButton.intrinsicContentSize
        let retryWidth = retryButton.isHidden ? 0 : retrySize.width + 12
        let messageWidth = min(messageSize.width, max(0, bounds.width - retryWidth))
        messageLabel.place(NSRect(x: 0, y: top, width: messageWidth, height: messageSize.height))
        retryButton.frame = roundedToPixels(NSRect(
            x: messageWidth + 12, y: top + (messageSize.height - retrySize.height) / 2, width: retrySize.width, height: retrySize.height
        ))

        let grid = self.grid(width: bounds.width)
        func frame(ofCardAt index: Int) -> NSRect {
            NSRect(
                x: CGFloat(index) * (grid.cardSize.width + CardGridLayout.spacing), y: top,
                width: grid.cardSize.width, height: grid.cardSize.height
            )
        }
        for (index, card) in cards.enumerated() { card.view.frame = frame(ofCardAt: index) }

        let count = content == .loading ? grid.columns : 0
        while placeholders.count < count {
            let sheet = NSView()
            sheet.wantsLayer = true
            sheet.layer?.cornerRadius = RedesignTheme.radiusMD
            sheet.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: effectiveAppearance)
            placeholders.append(sheet)
            addSubview(sheet)
        }
        for (index, sheet) in placeholders.enumerated() {
            sheet.setIsHidden(index >= count)
            sheet.frame = frame(ofCardAt: index)
            sheet.frame.size.height -= CardGridLayout.textHeight
        }
    }

    @objc private func showAllClicked() { onShowAll() }

    /// For the check in the demo.
    var demoLinkButton: PillIconButton { showAllButton }
    @objc private func retryClicked() { onRetry() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: effectiveAppearance) }
        iconGround.layer?.backgroundColor = color(isAccented ? RedesignTheme.accentSoft : RedesignTheme.bgSurfaceSubtle)
        chip.layer?.backgroundColor = color(RedesignTheme.bgPill)
        placeholders.forEach { $0.layer?.backgroundColor = color(RedesignTheme.bgSurfaceSubtle) }
    }
}

// MARK: - No Views

final class DashboardEmptyViewsCard: NSView {
    private static let emptyText = "Aktiviere für deine gespeicherten Ansichten die Option „Auf der Startseite anzeigen“, "
        + "um sie hier übersichtlich untereinander anzuheften."

    private let onManageViews: () -> Void
    private let onRetry: () -> Void
    private let onAllDocuments: () -> Void
    private var hasError = false

    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Noch keine Ansichten auf der Startseite")
    private let descLabel = NSTextField(wrappingLabelWithString: DashboardEmptyViewsCard.emptyText)
    private let manageButton = PillTextButton(title: "Gespeicherte Ansichten verwalten", primary: true)
    private let docsButton = PillTextButton(title: "Alle Dokumente", primary: false)

    init(
        onManageViews: @escaping () -> Void,
        onRetry: @escaping () -> Void,
        onAllDocuments: @escaping () -> Void
    ) {
        self.onManageViews = onManageViews
        self.onRetry = onRetry
        self.onAllDocuments = onAllDocuments
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusLG
        layer?.borderWidth = 1

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = RedesignTheme.radiusMD
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconBadge)

        iconView.image = VectorIcons.icon(.layers, size: 22, template: true)
        iconView.contentTintColor = RedesignTheme.accentText
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        descLabel.font = RedesignTheme.fontBody
        descLabel.textColor = RedesignTheme.textSecondary
        descLabel.alignment = .center
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(descLabel)

        let actionsStack = NSStackView()
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 10
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionsStack)

        manageButton.target = self
        manageButton.action = #selector(manageClicked)
        manageButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(manageButton)

        docsButton.target = self
        docsButton.action = #selector(allDocsClicked)
        docsButton.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.addArrangedSubview(docsButton)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: topAnchor, constant: 32),
            iconBadge.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 52),
            iconBadge.heightAnchor.constraint(equalToConstant: 52),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: iconBadge.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),

            descLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            descLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            descLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            descLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            descLabel.centerXAnchor.constraint(equalTo: centerXAnchor),

            actionsStack.topAnchor.constraint(equalTo: descLabel.bottomAnchor, constant: 20),
            actionsStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            actionsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),

            manageButton.heightAnchor.constraint(equalToConstant: 32),
            docsButton.heightAnchor.constraint(equalToConstant: 32)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// "No views" is only true once they are loaded.
    func show(error: String?, isLoading: Bool) {
        hasError = error != nil
        if let error = error {
            titleLabel.setText("Ansichten konnten nicht geladen werden")
            descLabel.setText(error)
            manageButton.setTitle("Erneut versuchen")
        } else {
            titleLabel.setText(isLoading ? "Ansichten werden geladen …" : "Noch keine Ansichten auf der Startseite")
            descLabel.setText(isLoading ? "Einen Moment bitte." : Self.emptyText)
            manageButton.setTitle("Gespeicherte Ansichten verwalten")
        }
        manageButton.setIsHidden(isLoading)
    }

    @objc private func manageClicked() { hasError ? onRetry() : onManageViews() }
    @objc private func allDocsClicked() { onAllDocuments() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        iconBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
    }
}
