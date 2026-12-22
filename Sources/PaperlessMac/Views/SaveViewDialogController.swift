import AppKit
import PaperlessCore

/// Modal sheet dialog (~460x380pt) for creating or editing a `SavedView`.
final class SaveViewDialogController: NSWindowController {
    private let state: AppState
    private let editingView: SavedView?
    private let effectiveFilterRules: [FilterRule]
    private let onSaved: ((SavedView) -> Void)?

    private let contentRoot = SaveViewAppearanceView()
    private let nameField = NSTextField()
    private let showInSidebarCheckbox = NSButton(checkboxWithTitle: "In Seitenleiste als Favorit anzeigen", target: nil, action: nil)
    private let showOnDashboardCheckbox = NSButton(checkboxWithTitle: "Auf der Startseite anzeigen", target: nil, action: nil)
    private let sortPopup = NSPopUpButton()
    private let sortReverseCheckbox = NSButton(checkboxWithTitle: "Absteigend sortieren", target: nil, action: nil)

    private let summaryBox = NSView()
    private let summaryIcon = NSImageView()
    private let summaryTitleLabel = NSTextField(labelWithString: "")
    private let summaryDetailLabel = NSTextField(wrappingLabelWithString: "")

    private let errorBanner = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    private let cancelButton = PillTextButton(title: "Abbrechen", primary: false)
    private let saveButton = PillTextButton(title: "Speichern", primary: true)

    private var sortFieldValues: [String] = []
    private var isSaving: Bool = false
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
        if let explicitRules = initialFilterRules {
            self.effectiveFilterRules = explicitRules
        } else if let existing = editingView {
            self.effectiveFilterRules = existing.filterRules
        } else {
            self.effectiveFilterRules = state.currentFilterRules()
        }
        self.onSaved = onSaved

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = editingView == nil ? "Ansicht speichern" : "Ansicht bearbeiten"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        super.init(window: panel)
        setupUI()
        populateInitialValues()
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Setup

    private func setupUI() {
        guard let window = window else { return }
        contentRoot.wantsLayer = true
        contentRoot.onAppearanceChanged = { [weak self] in
            self?.applyColors()
        }
        window.contentView = contentRoot

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.detachesHiddenViews = true
        root.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentRoot.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentRoot.topAnchor),
            root.leadingAnchor.constraint(equalTo: contentRoot.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentRoot.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: contentRoot.bottomAnchor)
        ])

        // Heading
        let heading = NSTextField(labelWithString: editingView == nil ? "Aktuelle Ansicht speichern" : "Gespeicherte Ansicht bearbeiten")
        heading.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        heading.textColor = RedesignTheme.textPrimary
        root.addArrangedSubview(heading)

        let subtitle = NSTextField(wrappingLabelWithString: editingView == nil
            ? "Speichert die aktuellen Filter und Sortiereinstellungen für schnellen Zugriff."
            : "Passe Name, Sichtbarkeit und Sortierung dieser gespeicherten Ansicht an.")
        subtitle.font = RedesignTheme.fontMeta
        subtitle.textColor = RedesignTheme.textSecondary
        root.addArrangedSubview(subtitle)

        // Name field
        let nameStack = NSStackView()
        nameStack.orientation = .vertical
        nameStack.alignment = .leading
        nameStack.spacing = 4

        let nameLabel = NSTextField(labelWithString: "Name")
        nameLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        nameLabel.textColor = RedesignTheme.textSecondary
        nameStack.addArrangedSubview(nameLabel)

        nameField.placeholderString = "z. B. Steuerbelege 2026"
        nameField.font = NSFont.systemFont(ofSize: 13)
        nameField.target = self
        nameField.action = #selector(saveClicked)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.widthAnchor.constraint(equalToConstant: 412).isActive = true
        nameStack.addArrangedSubview(nameField)
        root.addArrangedSubview(nameStack)

        // Checkboxes
        showInSidebarCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        root.addArrangedSubview(showInSidebarCheckbox)

        showOnDashboardCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        root.addArrangedSubview(showOnDashboardCheckbox)

        // Sort row
        let sortContainer = NSStackView()
        sortContainer.orientation = .vertical
        sortContainer.alignment = .leading
        sortContainer.spacing = 6

        let sortLabel = NSTextField(labelWithString: "Sortierung")
        sortLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        sortLabel.textColor = RedesignTheme.textSecondary
        sortContainer.addArrangedSubview(sortLabel)

        let sortRow = NSStackView()
        sortRow.orientation = .horizontal
        sortRow.alignment = .centerY
        sortRow.spacing = 12

        sortPopup.font = NSFont.systemFont(ofSize: 12.5)
        sortPopup.translatesAutoresizingMaskIntoConstraints = false
        sortPopup.widthAnchor.constraint(equalToConstant: 190).isActive = true
        sortRow.addArrangedSubview(sortPopup)

        sortReverseCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        sortRow.addArrangedSubview(sortReverseCheckbox)

        sortContainer.addArrangedSubview(sortRow)
        root.addArrangedSubview(sortContainer)

        // Filter rules summary card
        summaryBox.wantsLayer = true
        summaryBox.layer?.cornerRadius = RedesignTheme.radiusSM
        summaryBox.layer?.borderWidth = 1
        summaryBox.translatesAutoresizingMaskIntoConstraints = false

        summaryIcon.image = VectorIcons.icon(.filter, size: 14, template: true)
        summaryIcon.contentTintColor = RedesignTheme.accentText
        summaryIcon.translatesAutoresizingMaskIntoConstraints = false
        summaryBox.addSubview(summaryIcon)

        summaryTitleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        summaryTitleLabel.textColor = RedesignTheme.textPrimary
        summaryTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryBox.addSubview(summaryTitleLabel)

        summaryDetailLabel.font = NSFont.systemFont(ofSize: 11.5)
        summaryDetailLabel.textColor = RedesignTheme.textSecondary
        summaryDetailLabel.maximumNumberOfLines = 2
        summaryDetailLabel.lineBreakMode = .byWordWrapping
        summaryDetailLabel.cell?.truncatesLastVisibleLine = true
        summaryDetailLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryBox.addSubview(summaryDetailLabel)

        NSLayoutConstraint.activate([
            summaryIcon.leadingAnchor.constraint(equalTo: summaryBox.leadingAnchor, constant: 12),
            summaryIcon.topAnchor.constraint(equalTo: summaryBox.topAnchor, constant: 11),
            summaryIcon.widthAnchor.constraint(equalToConstant: 14),
            summaryIcon.heightAnchor.constraint(equalToConstant: 14),

            summaryTitleLabel.leadingAnchor.constraint(equalTo: summaryIcon.trailingAnchor, constant: 8),
            summaryTitleLabel.trailingAnchor.constraint(equalTo: summaryBox.trailingAnchor, constant: -12),
            summaryTitleLabel.topAnchor.constraint(equalTo: summaryBox.topAnchor, constant: 9),

            summaryDetailLabel.leadingAnchor.constraint(equalTo: summaryTitleLabel.leadingAnchor),
            summaryDetailLabel.trailingAnchor.constraint(equalTo: summaryBox.trailingAnchor, constant: -12),
            summaryDetailLabel.topAnchor.constraint(equalTo: summaryTitleLabel.bottomAnchor, constant: 3),
            summaryDetailLabel.bottomAnchor.constraint(equalTo: summaryBox.bottomAnchor, constant: -9)
        ])

        root.addArrangedSubview(summaryBox)
        summaryBox.widthAnchor.constraint(equalToConstant: 412).isActive = true

        // Error banner
        errorBanner.wantsLayer = true
        errorBanner.layer?.cornerRadius = RedesignTheme.radiusSM
        errorBanner.layer?.borderWidth = 1
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false

        errorLabel.font = NSFont.systemFont(ofSize: 12)
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBanner.addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 8),
            errorLabel.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -8),
            errorLabel.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 10),
            errorLabel.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -10)
        ])
        root.addArrangedSubview(errorBanner)
        errorBanner.widthAnchor.constraint(equalToConstant: 412).isActive = true

        // Spacer
        let verticalSpacer = NSView()
        verticalSpacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        root.addArrangedSubview(verticalSpacer)

        // Footer button row
        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 8

        let horizontalSpacer = NSView()
        horizontalSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttonRow.addArrangedSubview(horizontalSpacer)

        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.keyEquivalent = "\u{1b}"
        buttonRow.addArrangedSubview(cancelButton)

        saveButton.target = self
        saveButton.action = #selector(saveClicked)
        saveButton.keyEquivalent = "\r"
        buttonRow.addArrangedSubview(saveButton)

        root.addArrangedSubview(buttonRow)
        buttonRow.widthAnchor.constraint(equalToConstant: 412).isActive = true
    }

    private func populateInitialValues() {
        sortPopup.removeAllItems()
        sortFieldValues = []
        for field in SortField.allCases {
            sortPopup.addItem(withTitle: field.title)
            sortFieldValues.append(field.rawValue)
        }

        if let existing = editingView {
            nameField.stringValue = existing.name
            showInSidebarCheckbox.state = state.isShownInSidebar(existing) ? .on : .off
            showOnDashboardCheckbox.state = state.isShownOnDashboard(existing) ? .on : .off
            if !arePlacesKnown {
                for checkbox in [showInSidebarCheckbox, showOnDashboardCheckbox] {
                    checkbox.isEnabled = false
                    checkbox.toolTip = "Der Server hat noch nicht gemeldet, wo die Ansicht angezeigt wird."
                }
            }
            sortReverseCheckbox.state = existing.sortReverse ? .on : .off

            let rawSort = existing.sortField ?? SortField.created.rawValue
            if let idx = sortFieldValues.firstIndex(of: rawSort) {
                sortPopup.selectItem(at: idx)
            } else {
                sortPopup.addItem(withTitle: rawSort)
                sortFieldValues.append(rawSort)
                sortPopup.selectItem(at: sortFieldValues.count - 1)
            }
        } else {
            nameField.stringValue = ""
            showInSidebarCheckbox.state = .on
            showOnDashboardCheckbox.state = .off
            sortReverseCheckbox.state = state.sortReverse ? .on : .off

            if let idx = sortFieldValues.firstIndex(of: state.sortField.rawValue) {
                sortPopup.selectItem(at: idx)
            } else {
                sortPopup.selectItem(at: 0)
            }
        }

        let count = effectiveFilterRules.count
        if count == 0 {
            summaryTitleLabel.stringValue = "0 aktive Filterregeln"
            summaryDetailLabel.stringValue = "Zeigt alle Dokumente ohne zusätzliche Einschränkung."
        } else if count == 1 {
            summaryTitleLabel.stringValue = "1 aktive Filterregel"
            summaryDetailLabel.stringValue = describeFilterRules(effectiveFilterRules)
        } else {
            summaryTitleLabel.stringValue = "\(count) aktive Filterregeln"
            summaryDetailLabel.stringValue = describeFilterRules(effectiveFilterRules)
        }

        window?.initialFirstResponder = nameField
    }

    private func describeFilterRules(_ rules: [FilterRule]) -> String {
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

    // MARK: - Appearance

    private func applyColors() {
        let appearance = contentRoot.effectiveAppearance
        summaryBox.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceSubtle, for: appearance)
        summaryBox.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        errorBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: appearance)
        errorBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
    }

    // MARK: - Actions

    @objc private func cancelClicked() {
        guard !isSaving else { return }
        closeDialog()
    }

    @objc private func saveClicked() {
        guard !isSaving else { return }

        let trimmedName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            showError("Bitte gib einen Namen für die gespeicherte Ansicht ein.")
            window?.makeFirstResponder(nameField)
            return
        }

        hideError()
        setBusy(true)

        let selectedIdx = sortPopup.indexOfSelectedItem
        let selectedSortField: String = (selectedIdx >= 0 && selectedIdx < sortFieldValues.count)
            ? sortFieldValues[selectedIdx]
            : SortField.created.rawValue

        // Only what was changed here, so nothing changed elsewhere in the meantime is taken back.
        var inSidebar: Bool? = showInSidebarCheckbox.state == .on
        var onDashboard: Bool? = showOnDashboardCheckbox.state == .on
        if let existing = editingView {
            if !arePlacesKnown || inSidebar == state.isShownInSidebar(existing) { inSidebar = nil }
            if !arePlacesKnown || onDashboard == state.isShownOnDashboard(existing) { onDashboard = nil }
        }
        let payload = SavedViewPayload(
            name: trimmedName,
            showOnDashboard: onDashboard,
            showInSidebar: inSidebar,
            sortField: .value(selectedSortField),
            sortReverse: sortReverseCheckbox.state == .on,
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
        sortPopup.isEnabled = !busy
        sortReverseCheckbox.isEnabled = !busy
        cancelButton.isEnabled = !busy
        saveButton.isEnabled = !busy
    }

    private func showError(_ message: String) {
        errorBanner.isHidden = false
        errorLabel.stringValue = message
    }

    private func hideError() {
        errorBanner.isHidden = true
        errorLabel.stringValue = ""
    }

    private func closeDialog() {
        if let win = window, let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            window?.close()
        }
    }
}

private final class SaveViewAppearanceView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}
