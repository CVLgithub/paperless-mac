import AppKit
import PaperlessCore

/// Page title, document count, selection mode toggle, advanced filter toggle,
/// save-view button, sort segmented control, quick filter pill rows, and collapsible AdvancedFilterPanelView.
final class FilterBarView: NSView {
    private let state: AppState
    private let onRequestSaveView: () -> Void

    private let rootStack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "Alle Dokumente")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let resetLinkButton = NSButton()

    private let rightControlsStack = NSStackView()
    private let selectModeButton = PillIconButton(icon: .checkCircle, title: "Auswählen")
    private let advancedFilterButton = PillIconButton(icon: .filter, title: "Filter")
    private let saveViewButton = PillIconButton(icon: .bookmark, title: "Speichern")
    private let sortContainer = NSView()
    private var sortButtons: [SortField: SortSegmentButton] = [:]

    private let docTypeScroll = NSScrollView()
    private let docTypeStack = NSStackView()

    private let correspondentScroll = NSScrollView()
    private let correspondentStack = NSStackView()

    private let advancedFilterPanel: AdvancedFilterPanelView

    private let errorBanner = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(state: AppState, onRequestSaveView: @escaping () -> Void) {
        self.state = state
        self.onRequestSaveView = onRequestSaveView
        self.advancedFilterPanel = AdvancedFilterPanelView(state: state, onRequestSaveView: onRequestSaveView)
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 10
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])

        // Header Row (Title + Subtitle left, Actions + Sort right)
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        titleLabel.font = RedesignTheme.fontPageTitle
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(titleLabel)

        subtitleLabel.font = RedesignTheme.fontMeta
        subtitleLabel.textColor = RedesignTheme.textSecondary
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(subtitleLabel)

        resetLinkButton.isBordered = false
        resetLinkButton.title = "Filter zurücksetzen"
        resetLinkButton.font = RedesignTheme.fontMetaMedium
        resetLinkButton.target = self
        resetLinkButton.action = #selector(resetFiltersClicked)
        resetLinkButton.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(resetLinkButton)

        rightControlsStack.orientation = .horizontal
        rightControlsStack.alignment = .centerY
        rightControlsStack.spacing = 8
        rightControlsStack.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(rightControlsStack)

        selectModeButton.toolTip = "Mehrfachauswahl für Bulk-Aktionen umschalten"
        selectModeButton.target = self
        selectModeButton.action = #selector(toggleSelectionModeClicked)
        selectModeButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(selectModeButton)

        advancedFilterButton.toolTip = "Erweiterte Filter ein-/ausblenden"
        advancedFilterButton.target = self
        advancedFilterButton.action = #selector(toggleAdvancedFilterClicked)
        advancedFilterButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(advancedFilterButton)

        saveViewButton.toolTip = "Aktuelle Filter als Gespeicherte Ansicht sichern"
        saveViewButton.target = self
        saveViewButton.action = #selector(saveViewClicked)
        saveViewButton.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(saveViewButton)

        sortContainer.wantsLayer = true
        sortContainer.layer?.cornerRadius = 16
        sortContainer.layer?.borderWidth = 1
        sortContainer.translatesAutoresizingMaskIntoConstraints = false
        rightControlsStack.addArrangedSubview(sortContainer)

        let sortStack = NSStackView()
        sortStack.orientation = .horizontal
        sortStack.spacing = 2
        sortStack.translatesAutoresizingMaskIntoConstraints = false
        sortContainer.addSubview(sortStack)

        for field in SortField.allCases {
            let btn = SortSegmentButton(field: field)
            btn.target = self
            btn.action = #selector(sortButtonClicked(_:))
            sortButtons[field] = btn
            sortStack.addArrangedSubview(btn)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: headerRow.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightControlsStack.leadingAnchor, constant: -14),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),

            resetLinkButton.leadingAnchor.constraint(equalTo: subtitleLabel.trailingAnchor, constant: 10),
            resetLinkButton.centerYAnchor.constraint(equalTo: subtitleLabel.centerYAnchor),

            rightControlsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            rightControlsStack.topAnchor.constraint(equalTo: headerRow.topAnchor, constant: 4),

            selectModeButton.heightAnchor.constraint(equalToConstant: 32),
            advancedFilterButton.heightAnchor.constraint(equalToConstant: 32),
            saveViewButton.heightAnchor.constraint(equalToConstant: 32),
            sortContainer.heightAnchor.constraint(equalToConstant: 32),

            sortStack.leadingAnchor.constraint(equalTo: sortContainer.leadingAnchor, constant: 3),
            sortStack.trailingAnchor.constraint(equalTo: sortContainer.trailingAnchor, constant: -3),
            sortStack.topAnchor.constraint(equalTo: sortContainer.topAnchor, constant: 3),
            sortStack.bottomAnchor.constraint(equalTo: sortContainer.bottomAnchor, constant: -3)
        ])

        // Quick filter pill rows
        configurePillScroll(docTypeScroll, stack: docTypeStack)
        rootStack.addArrangedSubview(docTypeScroll)
        docTypeScroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        docTypeScroll.heightAnchor.constraint(equalToConstant: 30).isActive = true

        configurePillScroll(correspondentScroll, stack: correspondentStack)
        rootStack.addArrangedSubview(correspondentScroll)
        correspondentScroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        correspondentScroll.heightAnchor.constraint(equalToConstant: 30).isActive = true

        // Collapsible Advanced Filter Panel
        advancedFilterPanel.isHidden = true
        advancedFilterPanel.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(advancedFilterPanel)
        advancedFilterPanel.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // Error banner (hidden unless API/TLS error)
        errorBanner.wantsLayer = true
        errorBanner.layer?.cornerRadius = RedesignTheme.radiusSM
        errorBanner.layer?.borderWidth = 1
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(errorBanner)
        errorBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        errorLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBanner.addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 10),
            errorLabel.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -10),
            errorLabel.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 12),
            errorLabel.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -12)
        ])

        applyColors()
    }

    private func configurePillScroll(_ scroll: NSScrollView, stack: NSStackView) {
        stack.orientation = .horizontal
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedContainerView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: docView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            stack.heightAnchor.constraint(equalToConstant: 29)
        ])

        scroll.documentView = docView
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            docView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            docView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            docView.heightAnchor.constraint(equalToConstant: 29)
        ])
    }

    func refresh() {
        titleLabel.stringValue = state.pageTitle

        if state.isLoading {
            subtitleLabel.stringValue = "Dokumente werden geladen …"
        } else {
            let count = state.totalCount
            let countText = count == 1 ? "1 Dokument" : "\(count) Dokumente"
            let extra = state.hasActiveFilters ? " ·" : ""
            subtitleLabel.stringValue = countText + extra
        }

        resetLinkButton.isHidden = !state.hasActiveFilters
        resetLinkButton.attributedTitle = NSAttributedString(
            string: "Filter zurücksetzen",
            attributes: [
                .font: RedesignTheme.fontMetaMedium,
                .foregroundColor: RedesignTheme.accent
            ]
        )

        selectModeButton.title = state.isSelectionMode ? " Fertig " : " Auswählen "
        selectModeButton.isActiveState = state.isSelectionMode
        selectModeButton.invalidateIntrinsicContentSize()

        let hasAdv = !state.advancedFilter.isEmpty || state.moreLikeDocumentID != nil
        advancedFilterButton.isActiveState = state.isAdvancedFilterOpen || hasAdv

        let showPanel = state.isAdvancedFilterOpen || state.moreLikeDocumentID != nil
        advancedFilterPanel.isHidden = !showPanel
        if showPanel {
            advancedFilterPanel.refresh()
        }

        for (field, btn) in sortButtons {
            btn.update(isActive: state.sortField == field, descending: state.sortReverse)
        }

        rebuildDocumentTypePills()
        rebuildCorrespondentPills()

        if let err = state.errorMessage, !err.isEmpty {
            errorBanner.isHidden = false
            errorLabel.stringValue = err
        } else {
            errorBanner.isHidden = true
        }

        applyColors()
    }

    private func rebuildDocumentTypePills() {
        for sub in docTypeStack.arrangedSubviews {
            docTypeStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        docTypeScroll.isHidden = state.documentTypes.isEmpty
        guard !state.documentTypes.isEmpty else { return }

        let allActive = state.selectedDocumentTypeIDs.isEmpty && state.excludedDocumentTypeIDs.isEmpty
        let allPill = FilterPillButton(title: "Alle Typen", dotColor: nil)
        allPill.pillState = allActive ? .active : .normal
        allPill.onClick = { [weak self] _ in self?.state.clearDocumentTypeFilters() }
        docTypeStack.addArrangedSubview(allPill)

        for dt in state.documentTypes {
            let pill = FilterPillButton(title: dt.name, dotColor: nil)
            if state.excludedDocumentTypeIDs.contains(dt.id) {
                pill.pillState = .excluded
            } else if state.selectedDocumentTypeIDs.contains(dt.id) {
                pill.pillState = .active
            } else {
                pill.pillState = .normal
            }
            pill.toolTip = "Klicken zum Filtern · Rechtsklick oder ⌥-Klick zum Ausschließen"
            pill.onClick = { [weak self] exclude in
                self?.state.toggleDocumentType(dt.id, exclude: exclude)
            }
            docTypeStack.addArrangedSubview(pill)
        }
    }

    private func rebuildCorrespondentPills() {
        for sub in correspondentStack.arrangedSubviews {
            correspondentStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        correspondentScroll.isHidden = state.correspondents.isEmpty
        guard !state.correspondents.isEmpty else { return }

        let allActive = state.selectedCorrespondentIDs.isEmpty && state.excludedCorrespondentIDs.isEmpty
        let allPill = FilterPillButton(title: "Alle Korrespondenten", dotColor: nil)
        allPill.pillState = allActive ? .active : .normal
        allPill.onClick = { [weak self] _ in self?.state.clearCorrespondentFilters() }
        correspondentStack.addArrangedSubview(allPill)

        for corr in state.correspondents {
            let pill = FilterPillButton(
                title: corr.name,
                dotColor: RedesignTheme.correspondentColor(for: corr.id)
            )
            if state.excludedCorrespondentIDs.contains(corr.id) {
                pill.pillState = .excluded
            } else if state.selectedCorrespondentIDs.contains(corr.id) {
                pill.pillState = .active
            } else {
                pill.pillState = .normal
            }
            pill.toolTip = "Klicken zum Filtern · Rechtsklick oder ⌥-Klick zum Ausschließen"
            pill.onClick = { [weak self] exclude in
                self?.state.toggleCorrespondent(corr.id, exclude: exclude)
            }
            correspondentStack.addArrangedSubview(pill)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        sortContainer.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmented, for: appearance)
        sortContainer.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        errorBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
        errorBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
    }

    @objc private func resetFiltersClicked() {
        state.resetFilters()
    }

    @objc private func toggleSelectionModeClicked() {
        state.toggleSelectionMode()
    }

    @objc private func toggleAdvancedFilterClicked() {
        state.isAdvancedFilterOpen.toggle()
    }

    @objc private func saveViewClicked() {
        onRequestSaveView()
    }

    @objc private func sortButtonClicked(_ sender: SortSegmentButton) {
        state.selectSort(sender.field)
    }
}

private final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

private final class SortSegmentButton: NSButton {
    let field: SortField
    private var isActive = false
    private var isDescending = true

    init(field: SortField) {
        self.field = field
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 13
        title = field.title
        imagePosition = .imageTrailing
        imageHugsTitle = true
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
        update(isActive: false, descending: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + (isActive ? 26 : 22), height: 26)
    }

    func update(isActive: Bool, descending: Bool) {
        self.isActive = isActive
        self.isDescending = descending
        image = isActive ? VectorIcons.icon(descending ? .arrowDown : .arrowUp, size: 11, template: true) : nil
        contentTintColor = RedesignTheme.accent
        applyColors()
        invalidateIntrinsicContentSize()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isActive {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmentedActive, for: appearance)
            attributedTitle = NSAttributedString(
                string: field.title + " ",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: RedesignTheme.textPrimary
                ]
            )
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            attributedTitle = NSAttributedString(
                string: field.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: RedesignTheme.textSecondary
                ]
            )
        }
    }
}

private final class FilterPillButton: NSView {
    enum PillState {
        case normal
        case active
        case excluded
    }

    var pillState: PillState = .normal {
        didSet { applyColors() }
    }

    var onClick: ((_ exclude: Bool) -> Void)?

    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")
    private let dotColor: NSColor?
    private let rawTitle: String
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, dotColor: NSColor?) {
        self.rawTitle = title
        self.dotColor = dotColor
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14.5
        layer?.borderWidth = 1

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        if let dotColor = dotColor {
            dotView.wantsLayer = true
            dotView.layer?.cornerRadius = 2.5
            dotView.layer?.backgroundColor = dotColor.cgColor
            dotView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dotView.widthAnchor.constraint(equalToConstant: 8),
                dotView.heightAnchor.constraint(equalToConstant: 8)
            ])
            stack.addArrangedSubview(dotView)
        }

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 29),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        let exclude = event.modifierFlags.contains(.option)
        onClick?(exclude)
    }

    override func rightMouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        onClick?(true)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        switch pillState {
        case .normal:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
                for: appearance
            )
            layer?.borderColor = NSColor.clear.cgColor
            dotView.isHidden = (dotColor == nil)
            label.attributedStringValue = NSAttributedString(
                string: rawTitle,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: RedesignTheme.textPrimary
                ]
            )
        case .active:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPillActive, for: appearance)
            layer?.borderColor = NSColor.clear.cgColor
            dotView.isHidden = (dotColor == nil)
            label.attributedStringValue = NSAttributedString(
                string: rawTitle,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: RedesignTheme.textPillActive
                ]
            )
        case .excluded:
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
            dotView.isHidden = true
            label.attributedStringValue = NSAttributedString(
                string: rawTitle,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: RedesignTheme.danger,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue
                ]
            )
        }
    }
}
