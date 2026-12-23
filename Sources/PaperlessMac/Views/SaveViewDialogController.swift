import AppKit
import PaperlessCore

/// Sheet for creating or editing a `SavedView`.
final class SaveViewDialogController: DialogController {
    private let state: AppState
    private let editingView: SavedView?
    private let effectiveFilterRules: [FilterRule]
    private let onSaved: ((SavedView) -> Void)?

    private let nameField = TextValueView(placeholder: "z. B. Steuerbelege 2026", accessibilityLabel: "Name der Ansicht", style: .pill)
    private let showInSidebarCheckbox = RoundCheckbox(title: "In der Seitenleiste als Favorit anzeigen")
    private let showOnDashboardCheckbox = RoundCheckbox(title: "Auf der Startseite anzeigen")
    private let sortButton = ChoiceButton(style: .pill, placeholder: "Datum", allowsEmpty: false, accessibilityLabel: "Sortieren nach")
    private let directionControl = PillSegmentedControl<Bool>(accessibilityLabel: "Reihenfolge")
    private let summary: FilterSummaryView

    private var sortFieldValues: [String] = []
    private var isDescending = true
    private var isSaving = false
    /// A new view is shown nowhere yet. For an existing one the server has to say it first.
    private let arePlacesKnown: Bool

    init(
        state: AppState,
        editingView: SavedView? = nil,
        initialFilterRules: [FilterRule]? = nil,
        onSaved: ((SavedView) -> Void)? = nil
    ) {
        self.state = state
        self.editingView = editingView
        arePlacesKnown = editingView == nil || state.knowsSavedViewPlaces
        effectiveFilterRules = initialFilterRules ?? editingView?.filterRules ?? state.currentFilterRules()
        self.onSaved = onSaved
        let count = effectiveFilterRules.count
        summary = FilterSummaryView(
            title: count == 1 ? "1 aktive Filterregel" : "\(count) aktive Filterregeln",
            detail: count == 0
                ? "Zeigt alle Dokumente ohne zusätzliche Einschränkung."
                : SaveViewDialogController.describe(effectiveFilterRules, state: state),
            width: SaveViewDialogController.width - 2 * DialogMetrics.wide
        )
        super.init(
            title: editingView == nil ? "Aktuelle Ansicht speichern" : "Gespeicherte Ansicht bearbeiten",
            message: editingView == nil
                ? "Speichert die aktuellen Filter und die Sortierung für schnellen Zugriff."
                : "Passe Name, Sichtbarkeit und Sortierung dieser Ansicht an.",
            confirmTitle: "Speichern", width: SaveViewDialogController.width
        )
        setupContents()
        showInitialValues()
        window?.initialFirstResponder = nameField.field
    }

    required init?(coder: NSCoder) { fatalError() }

    private static let width: CGFloat = 460

    // MARK: - Setup

    private func setupContents() {
        dialog.add(DialogView.labeled("Name", nameField), gap: DialogMetrics.wide)
        dialog.add(showInSidebarCheckbox, gap: 8)
        dialog.add(showOnDashboardCheckbox, gap: DialogMetrics.wide)
        directionControl.setContentHuggingPriority(.required, for: .horizontal)
        directionControl.onSelect = { [weak self] in self?.showDirection(descending: $0) }
        let direction = NSStackView(views: [directionControl])
        dialog.add(DialogView.columns([
            DialogView.labeled("Sortieren nach", sortButton), DialogView.labeled("Reihenfolge", direction)
        ]), gap: DialogMetrics.wide)
        dialog.add(summary)
    }

    private func showDirection(descending: Bool) {
        isDescending = descending
        directionControl.update(segments: [
            .init(value: true, title: "Absteigend"), .init(value: false, title: "Aufsteigend")
        ], selected: descending)
    }

    private func showInitialValues() {
        sortFieldValues = SortField.allCases.map { $0.rawValue }
        var titles = SortField.allCases.map { $0.title }
        let sortValue = editingView.map { $0.sortField ?? SortField.created.rawValue } ?? state.sortField.rawValue
        if !sortFieldValues.contains(sortValue) {
            // The server knows more fields than the app; such a view keeps its own.
            sortFieldValues.append(sortValue)
            titles.append(SortField(rawValue: sortValue)?.title ?? sortValue)
        }
        sortButton.show(
            titles.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element) },
            selectedID: sortFieldValues.firstIndex(of: sortValue)
        )

        if let existing = editingView {
            nameField.show(existing.name)
            showInSidebarCheckbox.isOn = state.isShownInSidebar(existing)
            showOnDashboardCheckbox.isOn = state.isShownOnDashboard(existing)
            if !arePlacesKnown {
                for checkbox in [showInSidebarCheckbox, showOnDashboardCheckbox] {
                    checkbox.isEnabled = false
                    checkbox.toolTip = "Der Server hat noch nicht gemeldet, wo die Ansicht angezeigt wird."
                }
            }
            showDirection(descending: existing.sortReverse)
        } else {
            showInSidebarCheckbox.isOn = true
            showDirection(descending: state.sortReverse)
        }
    }

    private static func describe(_ rules: [FilterRule], state: AppState) -> String {
        let descriptions: [String] = rules.compactMap { rule in
            switch rule.ruleType {
            case FilterRuleID.isInInbox:
                return "Posteingang"
            case FilterRuleID.hasTagsAll, FilterRuleID.hasTagsAny:
                if let id = rule.value.flatMap({ Int($0) }), let tag = state.tag(for: id) {
                    return "Tag: \(tag.name)"
                }
                return "Tag"
            case FilterRuleID.doesNotHaveTag:
                if let id = rule.value.flatMap({ Int($0) }), let tag = state.tag(for: id) {
                    return "Ohne Tag: \(tag.name)"
                }
                return "Ohne Tag"
            case FilterRuleID.hasCorrespondentAny, FilterRuleID.correspondent:
                if let id = rule.value.flatMap({ Int($0) }), let name = state.correspondentName(for: id) {
                    return "Korrespondent: \(name)"
                }
                return "Korrespondent"
            case FilterRuleID.doesNotHaveCorrespondent:
                if let id = rule.value.flatMap({ Int($0) }), let name = state.correspondentName(for: id) {
                    return "Ohne Korrespondent: \(name)"
                }
                return "Ohne Korrespondent"
            case FilterRuleID.hasDocumentTypeAny, FilterRuleID.documentType:
                if let id = rule.value.flatMap({ Int($0) }), let name = state.documentTypeName(for: id) {
                    return "Typ: \(name)"
                }
                return "Dokumenttyp"
            case FilterRuleID.doesNotHaveDocumentType:
                if let id = rule.value.flatMap({ Int($0) }), let name = state.documentTypeName(for: id) {
                    return "Ohne Typ: \(name)"
                }
                return "Ohne Dokumenttyp"
            case FilterRuleID.hasStoragePathAny, FilterRuleID.storagePath:
                if let id = rule.value.flatMap({ Int($0) }), let name = state.storagePathName(for: id) {
                    return "Pfad: \(name)"
                }
                return "Speicherpfad"
            case FilterRuleID.doesNotHaveStoragePath:
                if let id = rule.value.flatMap({ Int($0) }), let name = state.storagePathName(for: id) {
                    return "Ohne Pfad: \(name)"
                }
                return "Ohne Speicherpfad"
            case FilterRuleID.createdFrom:
                return "Erstellt ab \(rule.value ?? "")"
            case FilterRuleID.createdTo:
                return "Erstellt bis \(rule.value ?? "")"
            case FilterRuleID.addedFrom:
                return "Hinzugefügt ab \(rule.value ?? "")"
            case FilterRuleID.addedTo:
                return "Hinzugefügt bis \(rule.value ?? "")"
            case FilterRuleID.simpleText, FilterRuleID.titleContent, FilterRuleID.fulltextQuery:
                return "Suche: „\(rule.value ?? "")“"
            case FilterRuleID.asn:
                return "ASN = \(rule.value ?? "")"
            case FilterRuleID.asnGt:
                return "ASN > \(rule.value ?? "")"
            case FilterRuleID.asnLt:
                return "ASN < \(rule.value ?? "")"
            case FilterRuleID.asnIsNull:
                return (rule.value == "true" || rule.value == "1") ? "Ohne ASN" : "Mit ASN"
            case FilterRuleID.hasCustomFieldsAll, FilterRuleID.hasCustomFieldsAny, FilterRuleID.customFieldsQuery:
                return "Benutzerdefiniertes Feld"
            case FilterRuleID.fulltextMoreLike:
                return "Ähnlich zu #\(rule.value ?? "")"
            default:
                return nil
            }
        }

        if descriptions.isEmpty {
            return "Filterregeln werden gemeinsam mit dieser Ansicht gesichert."
        }
        let preview = descriptions.prefix(3).joined(separator: " · ")
        let remaining = descriptions.count - 3
        return remaining > 0 ? "\(preview) (+\(remaining) weitere)" : preview
    }

    // MARK: - Saving

    override func cancel() {
        if !isSaving { closeDialog() }
    }

    override func confirm() {
        guard !isSaving else { return }

        let trimmedName = nameField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            showError("Bitte gib einen Namen für die gespeicherte Ansicht ein.")
            nameField.focus()
            return
        }

        showError(nil)
        setBusy(true)

        let selectedSortField = sortButton.selectedID.map { sortFieldValues[$0] } ?? SortField.created.rawValue

        // Only what was changed here, so nothing changed elsewhere in the meantime is taken back.
        var inSidebar: Bool? = showInSidebarCheckbox.isOn
        var onDashboard: Bool? = showOnDashboardCheckbox.isOn
        if let existing = editingView {
            if !arePlacesKnown || inSidebar == state.isShownInSidebar(existing) { inSidebar = nil }
            if !arePlacesKnown || onDashboard == state.isShownOnDashboard(existing) { onDashboard = nil }
        }
        let payload = SavedViewPayload(
            name: trimmedName,
            showOnDashboard: onDashboard,
            showInSidebar: inSidebar,
            sortField: .value(selectedSortField),
            sortReverse: isDescending,
            filterRules: effectiveFilterRules
        )

        let handleResult: (Result<SavedViewSaveResult, PaperlessAPIError>) -> Void = { [weak self] result in
            guard let self = self else { return }
            self.setBusy(false)
            switch result {
            case .success(let saved):
                let savedView = saved.view
                if let reason = saved.visibilityError {
                    // Closes all the same: saving again would create the view a second time.
                    self.state.showToast(
                        "Ansicht „\(savedView.name)“ gespeichert, aber nicht, wo sie angezeigt wird: \(reason)",
                        isError: true
                    )
                } else {
                    self.state.showToast(self.editingView == nil
                        ? "Ansicht „\(savedView.name)“ gespeichert."
                        : "Ansicht „\(savedView.name)“ aktualisiert.")
                }
                self.closeDialog()
                self.onSaved?(savedView)
            case .failure(let error):
                self.showError(error.userMessage)
                self.state.showToast(error.userMessage, isError: true)
            }
        }

        if let existing = editingView {
            state.updateSavedView(id: existing.id, payload, completion: handleResult)
        } else {
            state.createSavedView(payload, completion: handleResult)
        }
    }

    private func setBusy(_ busy: Bool) {
        isSaving = busy
        nameField.isEnabled = !busy
        showInSidebarCheckbox.isEnabled = !busy && arePlacesKnown
        showOnDashboardCheckbox.isEnabled = !busy && arePlacesKnown
        sortButton.isEnabled = !busy
        directionControl.isEnabled = !busy
        dialog.cancelButton.isEnabled = !busy
        dialog.confirmButton.isEnabled = !busy
    }
}

/// What the view will filter for, in words.
private final class FilterSummaryView: NSView {
    init(title: String, detail: String, width: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusMD
        layer?.borderWidth = 1

        let icon = NSImageView()
        icon.image = VectorIcons.icon(.filter, size: 14, template: true)
        icon.contentTintColor = RedesignTheme.accentText
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = RedesignTheme.textPrimary
        let detailLabel = NSTextField(wrappingLabelWithString: detail)
        detailLabel.font = NSFont.systemFont(ofSize: 11.5)
        detailLabel.textColor = RedesignTheme.textSecondary
        detailLabel.isSelectable = false
        detailLabel.maximumNumberOfLines = 2
        detailLabel.cell?.truncatesLastVisibleLine = true
        detailLabel.preferredMaxLayoutWidth = width - 46
        for view in [icon, titleLabel, detailLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            icon.widthAnchor.constraint(equalToConstant: 14),
            icon.heightAnchor.constraint(equalToConstant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}
