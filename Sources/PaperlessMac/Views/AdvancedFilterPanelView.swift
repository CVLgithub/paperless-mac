import AppKit
import PaperlessCore

/// Collapsible Redesign advanced filter panel placed beneath `FilterBarView`.
/// Supports date ranges (created/added), tag logic (all/any/none), storage path inclusion/exclusion,
/// ASN comparisons, custom field filters, "More Like This" banner, and saving the current view.
final class AdvancedFilterPanelView: NSView, NSTextFieldDelegate {
    private enum TagFilterMode: Int {
        case all = 0
        case any = 1
        case none = 2

        var shortPrefix: String {
            switch self {
            case .all: return "Alle"
            case .any: return "Oder"
            case .none: return "Ohne"
            }
        }
    }

    private enum StoragePathFilterMode: Int {
        case all = 0
        case include = 1
        case exclude = 2
    }

    private enum ASNMode: Int {
        case any = 0
        case equals = 1
        case greaterThan = 2
        case lessThan = 3
        case isNull = 4
        case isNotNull = 5
    }

    private let state: AppState
    private let onRequestSaveView: () -> Void

    private var draft: AdvancedFilterState = AdvancedFilterState()
    private var lastSyncedFilter: AdvancedFilterState = AdvancedFilterState()

    // What the menus and chips were built from; they are rebuilt only if it differs.
    private var shownTags: [Tag]?
    private var shownStoragePaths: [StoragePath]?
    private var shownCustomFields: [CustomField]?
    private var shownTagChips: [FilterChip]?
    private var shownStoragePathChips: [FilterChip]?
    private var shownCustomFieldChips: [FilterChip]?

    // Outer panel container
    private let panelBox = NSView()
    private let rootStack = NSStackView()

    // More-like banner
    private let moreLikeBanner = NSView()
    private let moreLikeIcon = NSImageView()
    private let moreLikeLabel = NSTextField(labelWithString: "")
    private let moreLikeClearButton = PillIconButton(icon: .close, title: "Entfernen")

    // Filter cards (stored for dynamic appearance updates)
    private var cardViews: [NSView] = []

    // Block 1: Created date
    private let createdFromField = NSTextField()
    private let createdToField = NSTextField()
    private var createdPresetButtons: [MiniPresetButton] = []

    // Block 2: Added date
    private let addedFromField = NSTextField()
    private let addedToField = NSTextField()
    private var addedPresetButtons: [MiniPresetButton] = []

    // Block 3: Tags
    private let tagModeSegment = NSSegmentedControl(labels: ["Alle", "Mindestens eins", "Ohne"], trackingMode: .selectOne, target: nil, action: nil)
    private let tagAddPopup = NSPopUpButton()
    private let tagChipsScroll = OverlayScrollView()
    private let tagChipsStack = NSStackView()
    private let tagEmptyLabel = NSTextField(labelWithString: "Keine Tag-Filter aktiv")

    // Block 4: Storage Paths
    private let storagePathModePopup = NSPopUpButton()
    private let storagePathSelectPopup = NSPopUpButton()
    private let storagePathChipsScroll = OverlayScrollView()
    private let storagePathChipsStack = NSStackView()
    private let storagePathEmptyLabel = NSTextField(labelWithString: "Alle Speicherpfade")

    // Block 5: ASN
    private let asnModePopup = NSPopUpButton()
    private let asnValueField = NSTextField()

    // Block 6: Custom Fields
    private let customFieldAddPopup = NSPopUpButton()
    private let customFieldChipsScroll = OverlayScrollView()
    private let customFieldChipsStack = NSStackView()
    private let customFieldEmptyLabel = NSTextField(labelWithString: "Keine Feld-Filter aktiv")

    // Action Bar
    private let footerHairline = NSView()
    private let activeCountLabel = NSTextField(labelWithString: "")
    private let resetButton = PillTextButton(title: "Zurücksetzen", primary: false)
    private let saveViewButton = PillTextButton(title: "Ansicht speichern…", primary: false)
    private let applyButton = PillTextButton(title: "Filter anwenden", primary: true)

    init(state: AppState, onRequestSaveView: @escaping () -> Void) {
        self.state = state
        self.onRequestSaveView = onRequestSaveView
        super.init(frame: .zero)
        self.draft = state.advancedFilter
        self.lastSyncedFilter = state.advancedFilter
        setup()
        syncControlsFromDraft()
        refresh()
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        if state.advancedFilter != lastSyncedFilter {
            draft = state.advancedFilter
            lastSyncedFilter = state.advancedFilter
            syncControlsFromDraft()
        }

        rebuildTagPopup()
        rebuildTagChips()
        rebuildStoragePathPopup()
        rebuildStoragePathChips()
        rebuildCustomFieldPopup()
        rebuildCustomFieldChips()
        updateMoreLikeBanner()
        updateActiveCountSummary()
    }

    // MARK: - Setup

    private func setup() {
        wantsLayer = true

        panelBox.wantsLayer = true
        panelBox.layer?.cornerRadius = RedesignTheme.radiusLG
        panelBox.layer?.borderWidth = 1
        panelBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panelBox)

        NSLayoutConstraint.activate([
            panelBox.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            panelBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            panelBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            panelBox.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        panelBox.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: panelBox.topAnchor, constant: 14),
            rootStack.leadingAnchor.constraint(equalTo: panelBox.leadingAnchor, constant: 14),
            rootStack.trailingAnchor.constraint(equalTo: panelBox.trailingAnchor, constant: -14),
            rootStack.bottomAnchor.constraint(equalTo: panelBox.bottomAnchor, constant: -14)
        ])

        setupMoreLikeBanner()

        // 2x3 Grid of compact filter cards
        let row1 = makeTwoColumnRow(left: makeCreatedDateCard(), right: makeAddedDateCard())
        let row2 = makeTwoColumnRow(left: makeTagsCard(), right: makeStoragePathCard())
        let row3 = makeTwoColumnRow(left: makeASNCard(), right: makeCustomFieldsCard())

        for row in [row1, row2, row3] {
            rootStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        }

        // Footer divider + Action bar
        footerHairline.wantsLayer = true
        footerHairline.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(footerHairline)
        footerHairline.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        footerHairline.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let actionBar = NSStackView()
        actionBar.orientation = .horizontal
        actionBar.alignment = .centerY
        actionBar.spacing = 8
        actionBar.translatesAutoresizingMaskIntoConstraints = false

        activeCountLabel.font = RedesignTheme.fontMeta
        activeCountLabel.textColor = RedesignTheme.textSecondary
        actionBar.addArrangedSubview(activeCountLabel)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionBar.addArrangedSubview(spacer)

        resetButton.target = self
        resetButton.action = #selector(resetClicked)
        actionBar.addArrangedSubview(resetButton)

        saveViewButton.target = self
        saveViewButton.action = #selector(saveViewClicked)
        actionBar.addArrangedSubview(saveViewButton)

        applyButton.target = self
        applyButton.action = #selector(applyClicked)
        actionBar.addArrangedSubview(applyButton)

        rootStack.addArrangedSubview(actionBar)
        actionBar.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
    }

    private func setupMoreLikeBanner() {
        moreLikeBanner.wantsLayer = true
        moreLikeBanner.layer?.cornerRadius = RedesignTheme.radiusSM
        moreLikeBanner.layer?.borderWidth = 1
        moreLikeBanner.isHidden = true
        moreLikeBanner.translatesAutoresizingMaskIntoConstraints = false

        moreLikeIcon.image = VectorIcons.icon(.sparkle, size: 14, template: true)
        moreLikeIcon.contentTintColor = RedesignTheme.accentText
        moreLikeIcon.translatesAutoresizingMaskIntoConstraints = false
        moreLikeBanner.addSubview(moreLikeIcon)

        moreLikeLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        moreLikeLabel.textColor = RedesignTheme.accentText
        moreLikeLabel.lineBreakMode = .byTruncatingTail
        moreLikeLabel.translatesAutoresizingMaskIntoConstraints = false
        moreLikeBanner.addSubview(moreLikeLabel)

        moreLikeClearButton.target = self
        moreLikeClearButton.action = #selector(clearMoreLikeClicked)
        moreLikeClearButton.translatesAutoresizingMaskIntoConstraints = false
        moreLikeBanner.addSubview(moreLikeClearButton)

        NSLayoutConstraint.activate([
            moreLikeBanner.heightAnchor.constraint(equalToConstant: 38),

            moreLikeIcon.leadingAnchor.constraint(equalTo: moreLikeBanner.leadingAnchor, constant: 12),
            moreLikeIcon.centerYAnchor.constraint(equalTo: moreLikeBanner.centerYAnchor),
            moreLikeIcon.widthAnchor.constraint(equalToConstant: 15),
            moreLikeIcon.heightAnchor.constraint(equalToConstant: 15),

            moreLikeLabel.leadingAnchor.constraint(equalTo: moreLikeIcon.trailingAnchor, constant: 8),
            moreLikeLabel.centerYAnchor.constraint(equalTo: moreLikeBanner.centerYAnchor),
            moreLikeLabel.trailingAnchor.constraint(lessThanOrEqualTo: moreLikeClearButton.leadingAnchor, constant: -10),

            moreLikeClearButton.trailingAnchor.constraint(equalTo: moreLikeBanner.trailingAnchor, constant: -8),
            moreLikeClearButton.centerYAnchor.constraint(equalTo: moreLikeBanner.centerYAnchor),
            moreLikeClearButton.heightAnchor.constraint(equalToConstant: 26)
        ])

        rootStack.addArrangedSubview(moreLikeBanner)
        moreLikeBanner.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
    }

    private func makeTwoColumnRow(left: NSView, right: NSView) -> NSStackView {
        let row = NSStackView(views: [left, right])
        row.orientation = .horizontal
        row.alignment = .top
        row.distribution = .fillEqually
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        left.heightAnchor.constraint(equalTo: right.heightAnchor).isActive = true
        return row
    }

    private func makeCard(title: String, icon: VectorIcons.Name) -> (card: NSView, body: NSStackView) {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = RedesignTheme.radiusMD
        card.layer?.borderWidth = 1
        card.translatesAutoresizingMaskIntoConstraints = false
        cardViews.append(card)

        let body = NSStackView()
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(body)

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        let iconView = NSImageView()
        iconView.image = VectorIcons.icon(icon, size: 13, template: true)
        iconView.contentTintColor = RedesignTheme.textSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13)
        ])
        header.addArrangedSubview(iconView)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textSecondary
        header.addArrangedSubview(titleLabel)

        body.addArrangedSubview(header)

        let compactBottom = body.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
        compactBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            body.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            body.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -10),
            compactBottom
        ])

        return (card, body)
    }

    private func makeCreatedDateCard() -> NSView {
        let (card, body) = makeCard(title: "Erstellungsdatum", icon: .calendar)

        configureDateField(createdFromField, placeholder: "Von (YYYY-MM-DD)")
        configureDateField(createdToField, placeholder: "Bis (YYYY-MM-DD)")

        let fieldsRow = makeDateRangeRow(from: createdFromField, to: createdToField)
        body.addArrangedSubview(fieldsRow)
        fieldsRow.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        let presetsRow = NSStackView()
        presetsRow.orientation = .horizontal
        presetsRow.alignment = .centerY
        presetsRow.spacing = 6

        let p7 = MiniPresetButton(title: "Letzte 7 Tage") { [weak self] in self?.applyCreatedPreset(days: 7) }
        let p30 = MiniPresetButton(title: "Letzte 30 Tage") { [weak self] in self?.applyCreatedPreset(days: 30) }
        let pYear = MiniPresetButton(title: "Dieses Jahr") { [weak self] in self?.applyCreatedThisYearPreset() }
        let pClear = MiniPresetButton(title: "Leeren") { [weak self] in self?.clearCreatedDates() }
        createdPresetButtons = [p7, p30, pYear, pClear]
        for btn in createdPresetButtons {
            presetsRow.addArrangedSubview(btn)
        }
        body.addArrangedSubview(presetsRow)
        return card
    }

    private func makeAddedDateCard() -> NSView {
        let (card, body) = makeCard(title: "Hinzugefügt am", icon: .clock)

        configureDateField(addedFromField, placeholder: "Von (YYYY-MM-DD)")
        configureDateField(addedToField, placeholder: "Bis (YYYY-MM-DD)")

        let fieldsRow = makeDateRangeRow(from: addedFromField, to: addedToField)
        body.addArrangedSubview(fieldsRow)
        fieldsRow.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        let presetsRow = NSStackView()
        presetsRow.orientation = .horizontal
        presetsRow.alignment = .centerY
        presetsRow.spacing = 6

        let p7 = MiniPresetButton(title: "Letzte 7 Tage") { [weak self] in self?.applyAddedPreset(days: 7) }
        let p30 = MiniPresetButton(title: "Letzte 30 Tage") { [weak self] in self?.applyAddedPreset(days: 30) }
        let pClear = MiniPresetButton(title: "Leeren") { [weak self] in self?.clearAddedDates() }
        addedPresetButtons = [p7, p30, pClear]
        for btn in addedPresetButtons {
            presetsRow.addArrangedSubview(btn)
        }
        body.addArrangedSubview(presetsRow)
        return card
    }

    private func makeTagsCard() -> NSView {
        let (card, body) = makeCard(title: "Tags-Filter", icon: .tag)

        let topControls = NSStackView()
        topControls.orientation = .horizontal
        topControls.alignment = .centerY
        topControls.spacing = 8

        tagModeSegment.selectedSegment = TagFilterMode.all.rawValue
        tagModeSegment.controlSize = .small
        tagModeSegment.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        topControls.addArrangedSubview(tagModeSegment)

        tagAddPopup.controlSize = .small
        tagAddPopup.font = NSFont.systemFont(ofSize: 12)
        tagAddPopup.target = self
        tagAddPopup.action = #selector(tagPopupSelected)
        tagAddPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topControls.addArrangedSubview(tagAddPopup)

        body.addArrangedSubview(topControls)
        topControls.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        configureChipsScroll(tagChipsScroll, stack: tagChipsStack)
        body.addArrangedSubview(tagChipsScroll)
        tagChipsScroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        tagChipsScroll.heightAnchor.constraint(equalToConstant: 26).isActive = true

        tagEmptyLabel.font = RedesignTheme.fontMeta
        tagEmptyLabel.textColor = RedesignTheme.textTertiary
        body.addArrangedSubview(tagEmptyLabel)

        return card
    }

    private func makeStoragePathCard() -> NSView {
        let (card, body) = makeCard(title: "Speicherpfad", icon: .folder)

        let topControls = NSStackView()
        topControls.orientation = .horizontal
        topControls.alignment = .centerY
        topControls.spacing = 8

        storagePathModePopup.controlSize = .small
        storagePathModePopup.font = NSFont.systemFont(ofSize: 12)
        storagePathModePopup.addItems(withTitles: ["Alle", "Einbeziehen", "Ausschließen"])
        storagePathModePopup.target = self
        storagePathModePopup.action = #selector(storagePathModeChanged)
        topControls.addArrangedSubview(storagePathModePopup)

        storagePathSelectPopup.controlSize = .small
        storagePathSelectPopup.font = NSFont.systemFont(ofSize: 12)
        storagePathSelectPopup.target = self
        storagePathSelectPopup.action = #selector(storagePathSelected)
        storagePathSelectPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topControls.addArrangedSubview(storagePathSelectPopup)

        body.addArrangedSubview(topControls)
        topControls.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        configureChipsScroll(storagePathChipsScroll, stack: storagePathChipsStack)
        body.addArrangedSubview(storagePathChipsScroll)
        storagePathChipsScroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        storagePathChipsScroll.heightAnchor.constraint(equalToConstant: 26).isActive = true

        storagePathEmptyLabel.font = RedesignTheme.fontMeta
        storagePathEmptyLabel.textColor = RedesignTheme.textTertiary
        body.addArrangedSubview(storagePathEmptyLabel)

        return card
    }

    private func makeASNCard() -> NSView {
        let (card, body) = makeCard(title: "Archiv-Seriennummer (ASN)", icon: .document)

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8

        asnModePopup.controlSize = .small
        asnModePopup.font = NSFont.systemFont(ofSize: 12)
        asnModePopup.addItems(withTitles: ["Beliebig", "=", ">", "<", "Ohne ASN", "Mit ASN"])
        asnModePopup.target = self
        asnModePopup.action = #selector(asnModeChanged)
        row.addArrangedSubview(asnModePopup)

        asnValueField.placeholderString = "Nummer (z. B. 1042)"
        asnValueField.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        asnValueField.controlSize = .small
        asnValueField.delegate = self
        asnValueField.target = self
        asnValueField.action = #selector(applyClicked)
        asnValueField.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(asnValueField)

        body.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true

        let hint = NSTextField(labelWithString: "Vergleicht die Archiv-Seriennummer oder prüft, ob eine ASN vergeben ist.")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = RedesignTheme.textTertiary
        hint.lineBreakMode = .byTruncatingTail
        body.addArrangedSubview(hint)

        return card
    }

    private func makeCustomFieldsCard() -> NSView {
        let (card, body) = makeCard(title: "Benutzerdefinierte Felder", icon: .sliders)

        customFieldAddPopup.controlSize = .small
        customFieldAddPopup.font = NSFont.systemFont(ofSize: 12)
        customFieldAddPopup.target = self
        customFieldAddPopup.action = #selector(customFieldSelected)
        body.addArrangedSubview(customFieldAddPopup)
        customFieldAddPopup.widthAnchor.constraint(lessThanOrEqualTo: body.widthAnchor).isActive = true

        configureChipsScroll(customFieldChipsScroll, stack: customFieldChipsStack)
        body.addArrangedSubview(customFieldChipsScroll)
        customFieldChipsScroll.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        customFieldChipsScroll.heightAnchor.constraint(equalToConstant: 26).isActive = true

        customFieldEmptyLabel.font = RedesignTheme.fontMeta
        customFieldEmptyLabel.textColor = RedesignTheme.textTertiary
        body.addArrangedSubview(customFieldEmptyLabel)

        return card
    }

    private func configureDateField(_ field: NSTextField, placeholder: String) {
        field.placeholderString = placeholder
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        field.controlSize = .small
        field.delegate = self
        field.target = self
        field.action = #selector(applyClicked)
        field.translatesAutoresizingMaskIntoConstraints = false
    }

    private func makeDateRangeRow(from: NSTextField, to: NSTextField) -> NSStackView {
        let sep = NSTextField(labelWithString: "–")
        sep.font = RedesignTheme.fontMeta
        sep.textColor = RedesignTheme.textTertiary
        sep.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [from, sep, to])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        from.widthAnchor.constraint(equalTo: to.widthAnchor).isActive = true
        return row
    }

    private func configureChipsScroll(_ scroll: NSScrollView, stack: NSStackView) {
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let doc = AdvancedFilterFlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            stack.heightAnchor.constraint(equalToConstant: 24)
        ])

        scroll.documentView = doc
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    // MARK: - Sync & Rebuild

    private func syncControlsFromDraft() {
        createdFromField.stringValue = draft.createdFrom ?? ""
        createdToField.stringValue = draft.createdTo ?? ""
        addedFromField.stringValue = draft.addedFrom ?? ""
        addedToField.stringValue = draft.addedTo ?? ""

        // Storage path mode
        if !draft.excludedStoragePathIds.isEmpty && draft.storagePathIds.isEmpty {
            storagePathModePopup.selectItem(at: StoragePathFilterMode.exclude.rawValue)
        } else if !draft.storagePathIds.isEmpty {
            storagePathModePopup.selectItem(at: StoragePathFilterMode.include.rawValue)
        } else {
            storagePathModePopup.selectItem(at: StoragePathFilterMode.all.rawValue)
        }
        updateStoragePathSelectEnabled()

        // ASN mode & value
        if let eq = draft.asnEquals {
            asnModePopup.selectItem(at: ASNMode.equals.rawValue)
            asnValueField.stringValue = String(eq)
        } else if let gt = draft.asnGt {
            asnModePopup.selectItem(at: ASNMode.greaterThan.rawValue)
            asnValueField.stringValue = String(gt)
        } else if let lt = draft.asnLt {
            asnModePopup.selectItem(at: ASNMode.lessThan.rawValue)
            asnValueField.stringValue = String(lt)
        } else if let isNull = draft.asnIsNull {
            asnModePopup.selectItem(at: isNull ? ASNMode.isNull.rawValue : ASNMode.isNotNull.rawValue)
            asnValueField.stringValue = ""
        } else {
            asnModePopup.selectItem(at: ASNMode.any.rawValue)
            asnValueField.stringValue = ""
        }
        updateASNFieldVisibility()
    }

    private func commitTextFieldsIntoDraft() {
        draft.createdFrom = normalizedDateString(createdFromField.stringValue)
        draft.createdTo = normalizedDateString(createdToField.stringValue)
        draft.addedFrom = normalizedDateString(addedFromField.stringValue)
        draft.addedTo = normalizedDateString(addedToField.stringValue)

        draft.asnEquals = nil
        draft.asnGt = nil
        draft.asnLt = nil
        draft.asnIsNull = nil

        let mode = ASNMode(rawValue: asnModePopup.indexOfSelectedItem) ?? .any
        let parsedNumber = Int(asnValueField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        switch mode {
        case .any:
            break
        case .equals:
            draft.asnEquals = parsedNumber
        case .greaterThan:
            draft.asnGt = parsedNumber
        case .lessThan:
            draft.asnLt = parsedNumber
        case .isNull:
            draft.asnIsNull = true
        case .isNotNull:
            draft.asnIsNull = false
        }
    }

    private func normalizedDateString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func rebuildTagPopup() {
        guard state.tags != shownTags else { return }
        shownTags = state.tags
        tagAddPopup.removeAllItems()
        let placeholder = NSMenuItem(title: "Tag hinzufügen…", action: nil, keyEquivalent: "")
        placeholder.tag = -1
        tagAddPopup.menu?.addItem(placeholder)

        let sorted = state.tags.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for tag in sorted {
            let item = NSMenuItem(title: tag.name, action: nil, keyEquivalent: "")
            item.tag = tag.id
            tagAddPopup.menu?.addItem(item)
        }
        tagAddPopup.selectItem(at: 0)
        tagAddPopup.isEnabled = !sorted.isEmpty
    }

    private func rebuildTagChips() {
        var entries: [(id: Int, mode: TagFilterMode)] = []
        for id in draft.tagsAll.sorted() { entries.append((id, .all)) }
        for id in draft.tagsAny.sorted() { entries.append((id, .any)) }
        for id in draft.tagsNone.sorted() { entries.append((id, .none)) }

        let chips = entries.map { entry -> FilterChip in
            let tag = state.tag(for: entry.id)
            let isExcluded = entry.mode == .none
            return FilterChip(
                id: entry.id,
                label: "\(entry.mode.shortPrefix): \(tag?.name ?? "Tag #\(entry.id)")",
                dot: isExcluded ? .none : .tag(hex: tag?.color),
                isExcluded: isExcluded
            )
        }
        guard chips != shownTagChips else { return }
        shownTagChips = chips
        show(chips, in: tagChipsStack, scroll: tagChipsScroll, emptyLabel: tagEmptyLabel) { [weak self] chip in
            self?.draft.tagsAll.remove(chip.id)
            self?.draft.tagsAny.remove(chip.id)
            self?.draft.tagsNone.remove(chip.id)
            self?.rebuildTagChips()
            self?.updateActiveCountSummary()
        }
    }

    private func show(
        _ chips: [FilterChip],
        in stack: NSStackView,
        scroll: NSScrollView,
        emptyLabel: NSTextField,
        onRemove: @escaping (FilterChip) -> Void
    ) {
        clearArrangedSubviews(in: stack)
        scroll.isHidden = chips.isEmpty
        emptyLabel.isHidden = !chips.isEmpty
        for chip in chips {
            stack.addArrangedSubview(RemovableFilterChip(chip) { onRemove(chip) })
        }
    }

    private func rebuildStoragePathPopup() {
        guard state.storagePaths != shownStoragePaths else { return }
        shownStoragePaths = state.storagePaths
        storagePathSelectPopup.removeAllItems()
        let placeholder = NSMenuItem(title: "Speicherpfad wählen…", action: nil, keyEquivalent: "")
        placeholder.tag = -1
        storagePathSelectPopup.menu?.addItem(placeholder)

        let sorted = state.storagePaths.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for sp in sorted {
            let item = NSMenuItem(title: sp.name, action: nil, keyEquivalent: "")
            item.tag = sp.id
            storagePathSelectPopup.menu?.addItem(item)
        }
        storagePathSelectPopup.selectItem(at: 0)
        updateStoragePathSelectEnabled()
    }

    private func updateStoragePathSelectEnabled() {
        let mode = StoragePathFilterMode(rawValue: storagePathModePopup.indexOfSelectedItem) ?? .all
        storagePathSelectPopup.isEnabled = (mode != .all && !state.storagePaths.isEmpty)
    }

    private func rebuildStoragePathChips() {
        func chip(_ id: Int, isExcluded: Bool) -> FilterChip {
            let name = state.storagePath(for: id)?.name ?? "Pfad #\(id)"
            return FilterChip(id: id, label: isExcluded ? "Ohne: \(name)" : name, dot: .none, isExcluded: isExcluded)
        }
        let chips = draft.storagePathIds.sorted().map { chip($0, isExcluded: false) }
            + draft.excludedStoragePathIds.sorted().map { chip($0, isExcluded: true) }
        guard chips != shownStoragePathChips else { return }
        shownStoragePathChips = chips
        show(
            chips, in: storagePathChipsStack, scroll: storagePathChipsScroll, emptyLabel: storagePathEmptyLabel
        ) { [weak self] chip in
            if chip.isExcluded {
                self?.draft.excludedStoragePathIds.remove(chip.id)
            } else {
                self?.draft.storagePathIds.remove(chip.id)
            }
            self?.rebuildStoragePathChips()
            self?.updateActiveCountSummary()
        }
    }

    private func rebuildCustomFieldPopup() {
        guard state.customFields != shownCustomFields else { return }
        shownCustomFields = state.customFields
        customFieldAddPopup.removeAllItems()
        let placeholder = NSMenuItem(title: "Benutzerdefiniertes Feld hinzufügen…", action: nil, keyEquivalent: "")
        placeholder.tag = -1
        customFieldAddPopup.menu?.addItem(placeholder)

        let sorted = state.customFields.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for cf in sorted {
            let item = NSMenuItem(title: "\(cf.name) (\(cf.dataType.displayName))", action: nil, keyEquivalent: "")
            item.tag = cf.id
            customFieldAddPopup.menu?.addItem(item)
        }
        customFieldAddPopup.selectItem(at: 0)
        customFieldAddPopup.isEnabled = !sorted.isEmpty
    }

    private func rebuildCustomFieldChips() {
        let chips = draft.customFieldIds.sorted().map { id in
            FilterChip(
                id: id, label: state.customField(for: id)?.name ?? "Feld #\(id)", dot: .none, isExcluded: false
            )
        }
        guard chips != shownCustomFieldChips else { return }
        shownCustomFieldChips = chips
        show(
            chips, in: customFieldChipsStack, scroll: customFieldChipsScroll, emptyLabel: customFieldEmptyLabel
        ) { [weak self] chip in
            self?.draft.customFieldIds.remove(chip.id)
            self?.rebuildCustomFieldChips()
            self?.updateActiveCountSummary()
        }
    }

    private func updateASNFieldVisibility() {
        let mode = ASNMode(rawValue: asnModePopup.indexOfSelectedItem) ?? .any
        let needsValue = (mode == .equals || mode == .greaterThan || mode == .lessThan)
        asnValueField.isEnabled = needsValue
        asnValueField.alphaValue = needsValue ? 1.0 : 0.45
        if !needsValue {
            asnValueField.stringValue = ""
        }
    }

    private func updateMoreLikeBanner() {
        if let docID = state.moreLikeDocumentID {
            var text = "Ähnliche Dokumente zu #\(docID)"
            if let doc = state.documents.first(where: { $0.id == docID }) {
                text += " · \(doc.displayTitle)"
            }
            moreLikeLabel.setText(text)
        }
        moreLikeBanner.setIsHidden(state.moreLikeDocumentID == nil)
    }

    private func updateActiveCountSummary() {
        commitTextFieldsIntoDraft()
        let count = draft.toFilterRules().count
        switch count {
        case 0: activeCountLabel.setText("Keine erweiterten Filter gewählt")
        case 1: activeCountLabel.setText("1 erweiterte Filterregel aktiv")
        default: activeCountLabel.setText("\(count) erweiterte Filterregeln aktiv")
        }
    }

    private func clearArrangedSubviews(in stack: NSStackView) {
        for sub in stack.arrangedSubviews {
            stack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
    }

    // MARK: - Appearance

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        panelBox.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle.faded(0.55), for: appearance)
        panelBox.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        footerHairline.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        moreLikeBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
        moreLikeBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.28), for: appearance)

        let cardBg = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        let cardBorder = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        for card in cardViews {
            card.layer?.backgroundColor = cardBg
            card.layer?.borderColor = cardBorder
        }
    }

    // MARK: - Presets & Control Actions

    private func applyCreatedPreset(days: Int) {
        let today = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today
        let fromStr = DateFormatting.formatISODateOnly(start)
        let toStr = DateFormatting.formatISODateOnly(today)
        createdFromField.stringValue = fromStr
        createdToField.stringValue = toStr
        draft.createdFrom = fromStr
        draft.createdTo = toStr
        updateActiveCountSummary()
    }

    private func applyCreatedThisYearPreset() {
        let today = Date()
        let year = Calendar.current.component(.year, from: today)
        let fromStr = String(format: "%04d-01-01", year)
        let toStr = DateFormatting.formatISODateOnly(today)
        createdFromField.stringValue = fromStr
        createdToField.stringValue = toStr
        draft.createdFrom = fromStr
        draft.createdTo = toStr
        updateActiveCountSummary()
    }

    private func clearCreatedDates() {
        createdFromField.stringValue = ""
        createdToField.stringValue = ""
        draft.createdFrom = nil
        draft.createdTo = nil
        updateActiveCountSummary()
    }

    private func applyAddedPreset(days: Int) {
        let today = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today
        let fromStr = DateFormatting.formatISODateOnly(start)
        let toStr = DateFormatting.formatISODateOnly(today)
        addedFromField.stringValue = fromStr
        addedToField.stringValue = toStr
        draft.addedFrom = fromStr
        draft.addedTo = toStr
        updateActiveCountSummary()
    }

    private func clearAddedDates() {
        addedFromField.stringValue = ""
        addedToField.stringValue = ""
        draft.addedFrom = nil
        draft.addedTo = nil
        updateActiveCountSummary()
    }

    @objc private func tagPopupSelected() {
        guard let item = tagAddPopup.selectedItem, item.tag >= 0 else { return }
        let id = item.tag
        let mode = TagFilterMode(rawValue: tagModeSegment.selectedSegment) ?? .all

        draft.tagsAll.remove(id)
        draft.tagsAny.remove(id)
        draft.tagsNone.remove(id)
        switch mode {
        case .all: draft.tagsAll.insert(id)
        case .any: draft.tagsAny.insert(id)
        case .none: draft.tagsNone.insert(id)
        }

        tagAddPopup.selectItem(at: 0)
        rebuildTagChips()
        updateActiveCountSummary()
    }

    @objc private func storagePathModeChanged() {
        let mode = StoragePathFilterMode(rawValue: storagePathModePopup.indexOfSelectedItem) ?? .all
        if mode == .all {
            draft.storagePathIds.removeAll()
            draft.excludedStoragePathIds.removeAll()
            rebuildStoragePathChips()
            updateActiveCountSummary()
        }
        updateStoragePathSelectEnabled()
    }

    @objc private func storagePathSelected() {
        guard let item = storagePathSelectPopup.selectedItem, item.tag >= 0 else { return }
        let id = item.tag
        let mode = StoragePathFilterMode(rawValue: storagePathModePopup.indexOfSelectedItem) ?? .include

        draft.storagePathIds.remove(id)
        draft.excludedStoragePathIds.remove(id)
        if mode == .exclude {
            draft.excludedStoragePathIds.insert(id)
        } else {
            draft.storagePathIds.insert(id)
        }

        storagePathSelectPopup.selectItem(at: 0)
        rebuildStoragePathChips()
        updateActiveCountSummary()
    }

    @objc private func asnModeChanged() {
        updateASNFieldVisibility()
        updateActiveCountSummary()
    }

    @objc private func customFieldSelected() {
        guard let item = customFieldAddPopup.selectedItem, item.tag >= 0 else { return }
        draft.customFieldIds.insert(item.tag)
        customFieldAddPopup.selectItem(at: 0)
        rebuildCustomFieldChips()
        updateActiveCountSummary()
    }

    @objc private func clearMoreLikeClicked() {
        state.clearMoreLikeFilter()
    }

    @objc private func applyClicked() {
        commitTextFieldsIntoDraft()
        lastSyncedFilter = draft
        state.updateAdvancedFilter(draft)
    }

    @objc private func resetClicked() {
        draft = AdvancedFilterState()
        lastSyncedFilter = draft
        syncControlsFromDraft()
        rebuildTagChips()
        rebuildStoragePathChips()
        rebuildCustomFieldChips()
        updateActiveCountSummary()
        state.resetFilters()
    }

    @objc private func saveViewClicked() {
        commitTextFieldsIntoDraft()
        if draft != state.advancedFilter {
            lastSyncedFilter = draft
            state.updateAdvancedFilter(draft)
        }
        onRequestSaveView()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        updateActiveCountSummary()
    }
}

// MARK: - Supporting Views

private final class AdvancedFilterFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class MiniPresetButton: NSButton {
    private let labelText: String
    private let onTap: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, onTap: @escaping () -> Void) {
        self.labelText = title
        self.onTap = onTap
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        self.title = title
        target = self
        action = #selector(clicked)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 14, height: 22)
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
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill,
            for: appearance
        )
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        attributedTitle = NSAttributedString(
            string: labelText,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: RedesignTheme.textSecondary
            ]
        )
    }

    @objc private func clicked() {
        onTap()
    }
}

private struct FilterChip: Equatable {
    enum Dot: Equatable {
        case none
        case tag(hex: String?)
    }

    let id: Int
    let label: String
    let dot: Dot
    let isExcluded: Bool
}

private final class RemovableFilterChip: NSView {
    private let dotView = NSView()
    private let textLabel = NSTextField(labelWithString: "")
    private let removeButton = NSButton()
    private let dotColor: NSColor?
    private let isExcluded: Bool
    private let onRemove: () -> Void

    init(_ chip: FilterChip, onRemove: @escaping () -> Void) {
        switch chip.dot {
        case .none: dotColor = nil
        case .tag(let hex): dotColor = NSColor.fromHex(hex) ?? RedesignTheme.accent
        }
        isExcluded = chip.isExcluded
        self.onRemove = onRemove
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.borderWidth = 1

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        if dotColor != nil {
            dotView.wantsLayer = true
            dotView.layer?.cornerRadius = 3.5
            dotView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dotView.widthAnchor.constraint(equalToConstant: 7),
                dotView.heightAnchor.constraint(equalToConstant: 7)
            ])
            stack.addArrangedSubview(dotView)
        }

        textLabel.stringValue = chip.label
        textLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        textLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(textLabel)

        removeButton.isBordered = false
        removeButton.image = VectorIcons.icon(.close, size: 10, template: true)
        removeButton.imagePosition = .imageOnly
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            removeButton.widthAnchor.constraint(equalToConstant: 14),
            removeButton.heightAnchor.constraint(equalToConstant: 14)
        ])
        stack.addArrangedSubview(removeButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        if isExcluded {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
            textLabel.textColor = RedesignTheme.danger
            removeButton.contentTintColor = RedesignTheme.danger
        } else {
            layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accentSoft, for: appearance)
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.24), for: appearance)
            textLabel.textColor = RedesignTheme.accentText
            removeButton.contentTintColor = RedesignTheme.accentText
        }
        if let color = dotColor {
            dotView.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: appearance)
        }
    }

    @objc private func removeClicked() {
        onRemove()
    }
}
