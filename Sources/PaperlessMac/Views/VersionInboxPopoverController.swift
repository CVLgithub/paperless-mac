import AppKit
import PaperlessCore

/// Popover listing documents with newly added versions and those the server has merged, ported from
/// `redesign-version-inbox` for macOS 10.15+ AppKit.
final class VersionInboxPopoverController: NSViewController {
    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void

    private let headerView = NSView()
    private let headerDivider = NSView()
    private let titleLabel = NSTextField(labelWithString: "Inbox")
    private let unreadPill = NSView()
    private let unreadPillLabel = NSTextField(labelWithString: "")
    private let markAllButton = NSButton()
    private let refreshButton = NSButton()

    private let scrollView = OverlayScrollView()
    private let listStack = NSStackView()

    private let stateContainer = NSView()
    private let stateSpinner = NSProgressIndicator()
    private let stateIconCircle = NSView()
    private let stateIconView = NSImageView()
    private let stateTitleLabel = NSTextField(labelWithString: "")
    private let stateSubtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = PillTextButton(title: "Erneut versuchen", primary: false)

    private struct Content: Equatable {
        let items: [VersionInboxItem]
        let isLoading: Bool
        let error: String?
    }

    private var shown: Content?

    init(state: AppState, onOpenDocumentID: @escaping (Int) -> Void) {
        self.state = state
        self.onOpenDocumentID = onOpenDocumentID
        super.init(nibName: nil, bundle: nil)
        self.preferredContentSize = NSSize(width: 340, height: 360)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = PopoverAppearanceRootView()
        root.onAppearanceChange = { [weak self] in
            self?.applyColors()
        }
        root.frame = NSRect(origin: .zero, size: preferredContentSize)
        self.view = root

        setupHeader(in: root)
        setupBody(in: root)
        setupStateOverlay(in: root)

        refresh()
    }

    /// Called by the top bar whenever the inbox may have changed.
    func refresh() {
        guard isViewLoaded else { return }
        let content = Content(
            items: state.versionInboxItems,
            isLoading: state.isLoadingVersionInbox,
            error: state.versionInboxError
        )
        guard content != shown else { return }
        let hasNewRows = content.items != shown?.items
        shown = content

        let items = content.items
        let unreadCount = state.unreadVersionInboxCount
        let isLoading = content.isLoading
        let errorMsg = content.error

        unreadPill.isHidden = (unreadCount == 0)
        unreadPillLabel.stringValue = "\(unreadCount) neu"
        markAllButton.isHidden = (unreadCount == 0)
        refreshButton.isEnabled = !isLoading

        if hasNewRows { showRows(items) }

        if isLoading && items.isEmpty {
            scrollView.isHidden = true
            stateContainer.isHidden = false
            stateIconCircle.isHidden = true
            stateSpinner.isHidden = false
            stateSpinner.startAnimation(nil)
            stateTitleLabel.stringValue = "Inbox wird geladen …"
            stateSubtitleLabel.stringValue = ""
            retryButton.isHidden = true
        } else if let errorMsg = errorMsg, items.isEmpty {
            scrollView.isHidden = true
            stateContainer.isHidden = false
            stateSpinner.stopAnimation(nil)
            stateSpinner.isHidden = true
            stateIconCircle.isHidden = false
            stateIconView.image = VectorIcons.icon(.warning, size: 18, template: true)
            stateIconView.contentTintColor = RedesignTheme.dangerOnGlass
            stateTitleLabel.stringValue = "Fehler beim Laden"
            stateSubtitleLabel.stringValue = errorMsg
            retryButton.isHidden = false
        } else if items.isEmpty {
            scrollView.isHidden = true
            stateContainer.isHidden = false
            stateSpinner.stopAnimation(nil)
            stateSpinner.isHidden = true
            stateIconCircle.isHidden = false
            stateIconView.image = VectorIcons.icon(.bell, size: 18, template: true)
            stateIconView.contentTintColor = RedesignTheme.secondaryOnGlass
            stateTitleLabel.stringValue = "Nichts Neues"
            stateSubtitleLabel.stringValue = "Neue Versionen und in Paperless zusammengeführte Dokumente erscheinen hier automatisch."
            retryButton.isHidden = true
        } else {
            stateSpinner.stopAnimation(nil)
            stateContainer.isHidden = true
            scrollView.isHidden = false
        }
    }

    var demoRows: [String] { listStack.arrangedSubviews.compactMap { $0.accessibilityLabel() } }

    private func showRows(_ items: [VersionInboxItem]) {
        for sub in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for item in items {
            let row = VersionInboxRowView(
                item: item,
                onOpen: { [weak self] in
                    self?.state.markVersionInboxRead(documentId: item.documentId)
                    self?.onOpenDocumentID(item.documentId)
                },
                onMarkRead: { [weak self] in
                    self?.state.markVersionInboxRead(documentId: item.documentId)
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    // MARK: - Setup

    private func setupHeader(in root: NSView) {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerView)

        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)

        unreadPill.wantsLayer = true
        unreadPill.layer?.cornerRadius = 9
        unreadPill.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(unreadPill)

        unreadPillLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        unreadPillLabel.textColor = RedesignTheme.accentOnGlass
        unreadPillLabel.translatesAutoresizingMaskIntoConstraints = false
        unreadPill.addSubview(unreadPillLabel)

        markAllButton.isBordered = false
        markAllButton.wantsLayer = true
        markAllButton.layer?.cornerRadius = 8
        markAllButton.image = VectorIcons.icon(.check, size: 11, template: true)
        markAllButton.imagePosition = .imageLeading
        markAllButton.title = " Alle gelesen"
        markAllButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        markAllButton.contentTintColor = RedesignTheme.accentOnGlass
        markAllButton.toolTip = "Alle als gelesen markieren"
        markAllButton.target = self
        markAllButton.action = #selector(markAllClicked)
        markAllButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(markAllButton)

        refreshButton.isBordered = false
        refreshButton.wantsLayer = true
        refreshButton.layer?.cornerRadius = 8
        refreshButton.image = VectorIcons.icon(.refresh, size: 13, template: true)
        refreshButton.contentTintColor = RedesignTheme.secondaryOnGlass
        refreshButton.toolTip = "Aktualisieren"
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(refreshButton)

        headerDivider.wantsLayer = true
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerDivider)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: root.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 46),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            unreadPill.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 7),
            unreadPill.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            unreadPill.heightAnchor.constraint(equalToConstant: 18),

            unreadPillLabel.leadingAnchor.constraint(equalTo: unreadPill.leadingAnchor, constant: 7),
            unreadPillLabel.trailingAnchor.constraint(equalTo: unreadPill.trailingAnchor, constant: -7),
            unreadPillLabel.centerYAnchor.constraint(equalTo: unreadPill.centerYAnchor),

            refreshButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            refreshButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            refreshButton.widthAnchor.constraint(equalToConstant: 26),
            refreshButton.heightAnchor.constraint(equalToConstant: 26),

            markAllButton.trailingAnchor.constraint(equalTo: refreshButton.leadingAnchor, constant: -4),
            markAllButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            markAllButton.heightAnchor.constraint(equalToConstant: 24),

            headerDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private func setupBody(in root: NSView) {
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 4
        listStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        listStack.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedPopoverView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(listStack)

        scrollView.documentView = docView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),

            listStack.topAnchor.constraint(equalTo: docView.topAnchor),
            listStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            listStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])
    }

    private func setupStateOverlay(in root: NSView) {
        stateContainer.isHidden = true
        stateContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stateContainer)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stateContainer.addSubview(stack)

        stateSpinner.style = .spinning
        stateSpinner.controlSize = .regular
        stack.addArrangedSubview(stateSpinner)

        stateIconCircle.wantsLayer = true
        stateIconCircle.layer?.cornerRadius = 20
        stateIconCircle.translatesAutoresizingMaskIntoConstraints = false
        stateIconView.translatesAutoresizingMaskIntoConstraints = false
        stateIconCircle.addSubview(stateIconView)
        stack.addArrangedSubview(stateIconCircle)

        stateTitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        stateTitleLabel.textColor = RedesignTheme.textPrimary
        stateTitleLabel.alignment = .center
        stack.addArrangedSubview(stateTitleLabel)

        stateSubtitleLabel.font = NSFont.systemFont(ofSize: 12)
        stateSubtitleLabel.textColor = RedesignTheme.secondaryOnGlass
        stateSubtitleLabel.alignment = .center
        stateSubtitleLabel.preferredMaxLayoutWidth = 260
        stack.addArrangedSubview(stateSubtitleLabel)

        retryButton.target = self
        retryButton.action = #selector(refreshClicked)
        retryButton.isHidden = true
        stack.addArrangedSubview(retryButton)

        NSLayoutConstraint.activate([
            stateContainer.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            stateContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stateContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stateContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            stack.centerXAnchor.constraint(equalTo: stateContainer.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: stateContainer.centerYAnchor, constant: -6),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: stateContainer.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: stateContainer.trailingAnchor, constant: -20),

            stateIconCircle.widthAnchor.constraint(equalToConstant: 40),
            stateIconCircle.heightAnchor.constraint(equalToConstant: 40),
            stateIconView.centerXAnchor.constraint(equalTo: stateIconCircle.centerXAnchor),
            stateIconView.centerYAnchor.constraint(equalTo: stateIconCircle.centerYAnchor)
        ])
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        headerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        unreadPill.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.lens, for: appearance)
        stateIconCircle.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
    }

    // MARK: - Actions

    @objc private func markAllClicked() {
        state.markAllVersionInboxRead()
    }

    @objc private func refreshClicked() {
        state.refreshVersionInbox()
    }
}

// MARK: - Row View (No NSVisualEffectView)

private final class VersionInboxRowView: RingView {
    private let item: VersionInboxItem
    private let onOpen: () -> Void
    private let onMarkRead: () -> Void

    private let unreadDot = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let versionPill = NSView()
    private let versionIcon = NSImageView()
    private let versionLabel = NSTextField(labelWithString: "")
    private let labelTextField = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let markReadButton = RingButton()

    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(
        item: VersionInboxItem,
        onOpen: @escaping () -> Void,
        onMarkRead: @escaping () -> Void
    ) {
        self.item = item
        self.onOpen = onOpen
        self.onMarkRead = onMarkRead
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM

        unreadDot.wantsLayer = true
        unreadDot.layer?.cornerRadius = 3.5
        unreadDot.isHidden = !item.unread
        unreadDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(unreadDot)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textStack)

        titleLabel.stringValue = item.title
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: item.unread ? .semibold : .medium)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        textStack.addArrangedSubview(titleLabel)

        let metaRow = NSStackView()
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 6

        versionPill.wantsLayer = true
        versionPill.layer?.cornerRadius = 7
        versionPill.translatesAutoresizingMaskIntoConstraints = false

        versionIcon.image = VectorIcons.icon(item.isMerged ? .merge : .layers, size: 10, template: true)
        versionIcon.contentTintColor = item.unread ? RedesignTheme.accentOnGlass : RedesignTheme.secondaryOnGlass
        versionIcon.translatesAutoresizingMaskIntoConstraints = false
        versionPill.addSubview(versionIcon)

        let label: String?
        switch item.kind {
        case .version(let count):
            versionLabel.stringValue = "v\(count)"
            label = item.latestVersionLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        case .merged(let file):
            versionLabel.stringValue = file.countText
            label = "Zusammengeführt"
        }
        versionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        versionLabel.textColor = item.unread ? RedesignTheme.accentOnGlass : RedesignTheme.secondaryOnGlass
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        versionPill.addSubview(versionLabel)

        NSLayoutConstraint.activate([
            versionPill.heightAnchor.constraint(equalToConstant: 17),
            versionIcon.leadingAnchor.constraint(equalTo: versionPill.leadingAnchor, constant: 5),
            versionIcon.centerYAnchor.constraint(equalTo: versionPill.centerYAnchor),
            versionIcon.widthAnchor.constraint(equalToConstant: 10),
            versionIcon.heightAnchor.constraint(equalToConstant: 10),
            versionLabel.leadingAnchor.constraint(equalTo: versionIcon.trailingAnchor, constant: 3),
            versionLabel.trailingAnchor.constraint(equalTo: versionPill.trailingAnchor, constant: -5),
            versionLabel.centerYAnchor.constraint(equalTo: versionPill.centerYAnchor)
        ])
        metaRow.addArrangedSubview(versionPill)

        if let label = label, !label.isEmpty {
            labelTextField.stringValue = label
            labelTextField.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            labelTextField.textColor = RedesignTheme.secondaryOnGlass
            labelTextField.lineBreakMode = .byTruncatingTail
            labelTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            metaRow.addArrangedSubview(labelTextField)
        }

        if let added = item.latestAdded, !added.isEmpty {
            dateLabel.stringValue = DateFormatting.formatMediumGermanDate(added)
            dateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            dateLabel.textColor = RedesignTheme.secondaryOnGlass
            dateLabel.setContentHuggingPriority(.required, for: .horizontal)
            metaRow.addArrangedSubview(dateLabel)
        }

        textStack.addArrangedSubview(metaRow)

        markReadButton.isBordered = false
        markReadButton.image = VectorIcons.icon(.check, size: 13, template: true)
        markReadButton.contentTintColor = RedesignTheme.secondaryOnGlass
        markReadButton.toolTip = "Als gelesen markieren"
        markReadButton.setAccessibilityLabel("Als gelesen markieren")
        markReadButton.isHidden = !item.unread
        markReadButton.target = self
        markReadButton.action = #selector(markReadClicked)
        markReadButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(markReadButton)

        NSLayoutConstraint.activate([
            unreadDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            unreadDot.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            unreadDot.widthAnchor.constraint(equalToConstant: 7),
            unreadDot.heightAnchor.constraint(equalToConstant: 7),

            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            textStack.leadingAnchor.constraint(equalTo: unreadDot.trailingAnchor, constant: 8),
            textStack.trailingAnchor.constraint(equalTo: markReadButton.leadingAnchor, constant: -6),

            markReadButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            markReadButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            markReadButton.widthAnchor.constraint(equalToConstant: 24),
            markReadButton.heightAnchor.constraint(equalToConstant: 24)
        ])

        applyColors()
    }

    override func clickedWithKeyboard() { onOpen() }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityLabel() -> String? {
        let origin: [String]
        switch item.kind {
        case .version(let count): origin = ["Version \(count)", labelTextField.stringValue]
        case .merged(let file):
            origin = [file.documentCount > 1 ? "aus \(file.countText) Dokumenten zusammengeführt" : "zusammengeführt"]
        }
        let parts = [item.title, item.unread ? "ungelesen" : ""] + origin + [dateLabel.stringValue]
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func accessibilityPerformPress() -> Bool {
        onOpen()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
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
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        if !markReadButton.isHidden && markReadButton.frame.contains(point) { return }
        onOpen()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        unreadDot.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)

        if isHovered {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceHover, for: appearance)
        } else if item.unread {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.08), for: appearance)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }

        versionPill.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            item.unread ? RedesignTheme.lens : RedesignTheme.bgPill,
            for: appearance
        )
    }

    @objc private func markReadClicked() {
        onMarkRead()
    }
}

private final class FlippedPopoverView: NSView {
    override var isFlipped: Bool { true }
}

private final class PopoverAppearanceRootView: NSView {
    var onAppearanceChange: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
