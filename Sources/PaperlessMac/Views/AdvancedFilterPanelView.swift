import AppKit
import PaperlessCore

/// The extended filters below the pill rows: one card with a search field and a pill for everything
/// that can be picked (F6). Every change filters at once.
/// Placed by hand; the pills wrap, so the height follows from the width.
final class AdvancedFilterPanelView: NSView {
    private enum Kind: CaseIterable {
        case tags, correspondents, documentTypes, storagePaths, customFields, dates, owner

        var title: String {
            switch self {
            case .tags: return "Tags"
            case .correspondents: return "Korrespondent"
            case .documentTypes: return "Dokumenttyp"
            case .storagePaths: return "Speicherpfad"
            case .customFields: return "Zusatzfelder"
            case .dates: return "Datum"
            case .owner: return "Berechtigungen"
            }
        }

        var icon: VectorIcons.Name {
            switch self {
            case .tags: return .tag
            case .correspondents: return .person
            case .documentTypes: return .document
            case .storagePaths: return .folder
            case .customFields: return .sliders
            case .dates: return .calendar
            case .owner: return .lock
            }
        }
    }

    private static let padding: CGFloat = 16
    private static let gap: CGFloat = 12
    private static let barHeight: CGFloat = 36
    private static let bannerHeight: CGFloat = 38

    /// The pills need another number of lines than before.
    var onHeightChanged: (() -> Void)?

    private let state: AppState
    private let shadowView = CardShadowView(cornerRadius: RedesignTheme.radiusLG)
    private let card = NSView()
    private let banner = SimilarDocumentsBanner()
    private let searchBar = FilterSearchBar()
    private let resetButton = PillIconButton(icon: .close, title: "Filter zurücksetzen", style: .surface, height: 34, iconSize: 10)
    private let pills: [(kind: Kind, view: FilterMenuPill)]
    private lazy var popover = FilterPopover()

    /// Whether one of several tags is enough. Only matters once tags are picked, so it is kept here.
    private var tagsMatchAny = false
    /// Comparison of the archive number while the number is still missing.
    private var pendingComparison: ASNComparison?
    private var asnDelay: DispatchWorkItem?
    private var shownSearch: (text: String, kind: DocumentSearchKind)?
    private var reportedHeight: CGFloat = 0

    init(state: AppState) {
        self.state = state
        pills = Kind.allCases.map { ($0, FilterMenuPill(title: $0.title, icon: $0.icon)) }
        super.init(frame: .zero)
        setup()
        refresh()
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // MARK: - Setup

    private func setup() {
        card.wantsLayer = true
        card.layer?.cornerRadius = RedesignTheme.radiusLG
        card.layer?.borderWidth = 1
        addSubview(shadowView)
        addSubview(card)
        for view in [banner, searchBar, resetButton] as [NSView] + pills.map({ $0.view }) { addSubview(view) }

        banner.onRemove = { [weak self] in self?.state.clearMoreLikeFilter() }
        resetButton.toolTip = "Alle aktiven Filter zurücksetzen (⌘0)"
        resetButton.target = self
        resetButton.action = #selector(resetClicked)
        for pill in pills {
            pill.view.onOpen = { [weak self] in self?.open(pill.kind) }
        }

        searchBar.onKind = { [weak self] in self?.pickKind($0) }
        searchBar.onComparison = { [weak self] in self?.pickComparison($0) }
        searchBar.onText = { [weak self] in self?.textChanged($0, isFinal: $1) }
    }

    // MARK: - Showing the State

    /// Changes only what differs from what is shown.
    func refresh() {
        let filter = state.advancedFilter
        if !filter.tagsAny.isEmpty { tagsMatchAny = true } else if !filter.tagsAll.isEmpty { tagsMatchAny = false }

        showSearch(filter)
        for pill in pills {
            pill.view.show(count: count(of: pill.kind), detail: detail(of: pill.kind))
        }
        if resetButton.isEnabled != state.hasActiveFilters { resetButton.isEnabled = state.hasActiveFilters }

        if let id = state.moreLikeDocumentID {
            let title = state.documents.first { $0.id == id }?.displayTitle
            banner.show("Ähnliche Dokumente zu #\(id)" + (title.map { " · \($0)" } ?? ""))
        }
        banner.setIsHidden(state.moreLikeDocumentID == nil)
        popover.refresh()
        needsLayout = true
        let height = preferredHeight(forWidth: bounds.width)
        if bounds.width > 0, height != reportedHeight { onHeightChanged?() }
    }

    private func showSearch(_ filter: AdvancedFilterState) {
        let kind = filter.searchKind
        if filter.asnComparison != nil { pendingComparison = nil }
        searchBar.show(kind: kind, comparison: filter.asnComparison ?? pendingComparison ?? .equals)
        let text = kind == .asn ? (filter.asnNumber.map(String.init) ?? "") : state.searchText
        // What is typed stays until the filter changes from somewhere else.
        guard shownSearch?.text != text || shownSearch?.kind != kind else { return }
        shownSearch = (text, kind)
        searchBar.showText(kind == .duplicates ? "" : text)
    }

    private func count(of kind: Kind) -> Int {
        let filter = state.advancedFilter
        switch kind {
        case .tags: return filter.tagCount
        case .correspondents: return state.correspondentFilter.selected.count + state.correspondentFilter.excluded.count
        case .documentTypes: return state.documentTypeFilter.selected.count + state.documentTypeFilter.excluded.count
        case .storagePaths: return filter.storagePathIds.count + filter.excludedStoragePathIds.count
        case .customFields: return filter.customFieldIds.count
        case .dates: return filter.dateCount
        case .owner: return filter.owner == .everyone ? 0 : 1
        }
    }

    /// What is picked, for the tooltip and VoiceOver.
    private func detail(of kind: Kind) -> String? {
        switch kind {
        case .dates:
            let filter = state.advancedFilter
            func range(_ name: String, _ from: String?, _ to: String?) -> String? {
                guard from != nil || to != nil else { return nil }
                let parts = [from.map { "ab \(GermanDateInput.displayText(for: $0))" }, to.map { "bis \(GermanDateInput.displayText(for: $0))" }]
                return "\(name) " + parts.compactMap { $0 }.joined(separator: " ")
            }
            let texts = [
                range("Erstellt", filter.createdFrom, filter.createdTo), range("Hinzugefügt", filter.addedFrom, filter.addedTo)
            ].compactMap { $0 }
            return texts.isEmpty ? nil : texts.joined(separator: " · ")
        case .owner:
            return state.advancedFilter.owner == .everyone ? nil : state.advancedFilter.owner.title
        default:
            let names = entries(of: kind).compactMap { entry -> String? in
                switch pickState(of: entry.id, in: kind) {
                case .normal: return nil
                case .active: return entry.title
                case .excluded: return "ohne \(entry.title)"
                }
            }
            return names.isEmpty ? nil : names.joined(separator: ", ")
        }
    }

    // MARK: - Layout

    private func pillFrames(forWidth width: CGFloat) -> [CGRect] {
        WrappingRows.frames(
            widths: pills.map { $0.view.preferredWidth }, available: max(0, width - 2 * Self.padding),
            height: FilterMenuPill.height, spacing: 8, lineSpacing: 8
        )
    }

    private var pillsTop: CGFloat {
        Self.padding + (banner.isHidden ? 0 : Self.bannerHeight + Self.gap) + Self.barHeight + Self.gap
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        pillsTop + (pillFrames(forWidth: width).last?.maxY ?? 0) + Self.padding
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        reportedHeight = preferredHeight(forWidth: bounds.width)
        card.frame = bounds
        shadowView.frame = bounds
        let inner = max(0, bounds.width - 2 * Self.padding)
        var y = Self.padding
        if !banner.isHidden {
            banner.frame = NSRect(x: Self.padding, y: y, width: inner, height: Self.bannerHeight)
            y += Self.bannerHeight + Self.gap
        }
        let resetWidth = ceil(resetButton.intrinsicContentSize.width)
        resetButton.frame = roundedToPixels(NSRect(
            x: bounds.width - Self.padding - resetWidth, y: y + (Self.barHeight - 34) / 2, width: resetWidth, height: 34
        ))
        searchBar.frame = NSRect(x: Self.padding, y: y, width: max(0, inner - resetWidth - 10), height: Self.barHeight)
        for (pill, frame) in zip(pills, pillFrames(forWidth: bounds.width)) {
            pill.view.frame = roundedToPixels(frame.offsetBy(dx: Self.padding, dy: pillsTop))
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        card.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: effectiveAppearance)
        card.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }

    // MARK: - Search

    private func pickKind(_ kind: DocumentSearchKind) {
        var filter = state.advancedFilter
        guard kind != filter.searchKind else { return }
        asnDelay?.cancel()
        // A word is no number and the other way round.
        let keepsText = ![filter.searchKind, kind].contains { $0 == .asn || $0 == .duplicates }
        filter.searchKind = kind
        pendingComparison = nil
        filter.setASN(nil, number: nil)
        state.updateAdvancedFilter(filter, searchText: keepsText ? nil : "")
        refresh()
        if kind != .duplicates { searchBar.focus() }
    }

    private func pickComparison(_ comparison: ASNComparison) {
        pendingComparison = comparison
        applyASN(comparison)
        refresh()
        if comparison.needsNumber { searchBar.focus() }
    }

    private func textChanged(_ text: String, isFinal: Bool) {
        let kind = state.advancedFilter.searchKind
        guard kind == .asn else {
            shownSearch = (text, kind)
            state.setSearchText(text, immediate: isFinal)
            return
        }
        asnDelay?.cancel()
        let comparison = state.advancedFilter.asnComparison ?? pendingComparison ?? .equals
        pendingComparison = comparison
        guard !isFinal else {
            applyASN(comparison)
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.applyASN(comparison) }
        asnDelay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    private func applyASN(_ comparison: ASNComparison) {
        var filter = state.advancedFilter
        guard filter.searchKind == .asn else { return }
        let number = Int(searchBar.text.trimmingCharacters(in: .whitespacesAndNewlines))
        filter.setASN(comparison, number: number)
        shownSearch = (comparison.needsNumber ? number.map(String.init) ?? "" : "", .asn)
        state.updateAdvancedFilter(filter)
    }

    @objc private func resetClicked() {
        asnDelay?.cancel()
        pendingComparison = nil
        tagsMatchAny = false
        // What was typed but is no filter yet goes too.
        shownSearch = nil
        state.resetFilters()
        refresh()
    }

    // MARK: - Pills

    private func entries(of kind: Kind) -> [ChoiceEntry] {
        switch kind {
        case .tags: return ChoiceEntry.sorted(state.tags.map { ChoiceEntry(id: $0.id, title: $0.name, color: $0.color) })
        case .correspondents: return ChoiceEntry.sorted(state.correspondents.map { ChoiceEntry(id: $0.id, title: $0.name) })
        case .documentTypes: return ChoiceEntry.sorted(state.documentTypes.map { ChoiceEntry(id: $0.id, title: $0.name) })
        case .storagePaths: return ChoiceEntry.sorted(state.storagePaths.map { ChoiceEntry(id: $0.id, title: $0.name) })
        case .customFields: return ChoiceEntry.sorted(state.customFields.map { ChoiceEntry(id: $0.id, title: $0.name) })
        case .dates, .owner: return []
        }
    }

    private func pickState(of id: Int, in kind: Kind) -> QuickFilter.PillState {
        switch kind {
        case .tags: return state.advancedFilter.tagState(of: id)
        case .correspondents: return state.correspondentFilter.state(of: id)
        case .documentTypes: return state.documentTypeFilter.state(of: id)
        case .storagePaths: return state.advancedFilter.storagePathState(of: id)
        case .customFields: return state.advancedFilter.customFieldState(of: id)
        case .dates, .owner: return .normal
        }
    }

    private func toggle(_ id: Int, exclude: Bool, in kind: Kind) {
        var filter = state.advancedFilter
        switch kind {
        case .correspondents: state.toggleCorrespondent(id, exclude: exclude)
        case .documentTypes: state.toggleDocumentType(id, exclude: exclude)
        case .tags: filter.toggleTag(id, exclude: exclude, matchesAny: tagsMatchAny)
        case .storagePaths: filter.toggleStoragePath(id, exclude: exclude)
        case .customFields: filter.toggleCustomField(id)
        case .dates, .owner: break
        }
        state.updateAdvancedFilter(filter)
        refresh()
    }

    private func clear(_ kind: Kind) {
        var filter = state.advancedFilter
        switch kind {
        case .correspondents: state.clearCorrespondentFilters()
        case .documentTypes: state.clearDocumentTypeFilters()
        case .tags: filter.clearTags()
        case .storagePaths:
            filter.storagePathIds = []
            filter.excludedStoragePathIds = []
        case .customFields: filter.customFieldIds = []
        case .dates, .owner: break
        }
        state.updateAdvancedFilter(filter)
        refresh()
    }

    private func open(_ kind: Kind) {
        guard let pill = pills.first(where: { $0.kind == kind })?.view else { return }
        switch kind {
        case .owner:
            openOwnerMenu(from: pill)
        case .dates:
            popover.toggle(from: pill) {
                FilterDatesController(filter: state.advancedFilter) { [weak self] change in
                    guard let self = self else { return }
                    var filter = self.state.advancedFilter
                    change(&filter)
                    self.state.updateAdvancedFilter(filter)
                    self.refresh()
                }
            }
        default:
            popover.toggle(from: pill) { makeList(of: kind) }
        }
    }

    private func makeList(of kind: Kind) -> FilterListController {
        FilterListController(options: FilterListController.Options(
            entries: entries(of: kind), searchPlaceholder: "\(kind.title) suchen",
            canExclude: kind != .customFields,
            matchesAny: kind == .tags ? tagsMatchAny : nil,
            state: { [weak self] in self?.pickState(of: $0, in: kind) ?? .normal },
            onToggle: { [weak self] in self?.toggle($0, exclude: $1, in: kind) },
            onClear: { [weak self] in self?.clear(kind) },
            onMatchesAny: { [weak self] in self?.pickTagsMatchAny($0) }
        ))
    }

    private func pickTagsMatchAny(_ matchesAny: Bool) {
        tagsMatchAny = matchesAny
        var filter = state.advancedFilter
        filter.setTagsMatchAny(matchesAny)
        state.updateAdvancedFilter(filter)
    }

    // MARK: - Owner

    private var ownerChoices: [OwnerFilter] {
        guard let user = state.uiSettings?.user.id else { return [.everyone, .unowned] }
        return OwnerFilter.all(user: user)
    }

    private func openOwnerMenu(from pill: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, choice) in ownerChoices.enumerated() {
            let item = NSMenuItem(title: choice.title, action: #selector(ownerPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = choice == state.advancedFilter.owner ? .on : .off
            menu.addItem(item)
            if index == 0 { menu.addItem(.separator()) }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: pill.isFlipped ? pill.bounds.height + 4 : -4), in: pill)
    }

    @objc private func ownerPicked(_ sender: NSMenuItem) {
        let choices = ownerChoices
        guard choices.indices.contains(sender.tag) else { return }
        var filter = state.advancedFilter
        filter.owner = choices[sender.tag]
        state.updateAdvancedFilter(filter)
        refresh()
    }

    // MARK: - Demo

    /// Opens the list of tags for pictures, as a click on its pill does.
    func toggleTagsForDemo() { open(.tags) }
    func toggleDatesForDemo() { open(.dates) }
    var openPopoverWindow: NSWindow? { popover.window }

    /// Whether everything lies inside the card and nothing touches.
    var isTidy: Bool {
        layoutSubtreeIfNeeded()
        let parts = [searchBar.frame, resetButton.frame] + pills.map { $0.view.frame }
        let inside = parts.allSatisfy { bounds.insetBy(dx: Self.padding - 1, dy: Self.padding - 1).contains($0) }
        let apart = parts.indices.allSatisfy { index in
            parts.dropFirst(index + 1).allSatisfy { !$0.insetBy(dx: -3, dy: -3).intersects(parts[index]) }
        }
        return inside && apart
    }
}
