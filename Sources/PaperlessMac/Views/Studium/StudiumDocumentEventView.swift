import AppKit
import PaperlessCore

/// Study event of the document, a section of the inspector (D1).
/// Displays the document's assigned event or assignment problem, active hints with
/// Level-2 dismiss buttons, title-rename shortcut, and manual/automatic assignment controls.
final class StudiumDocumentEventView: NSView {
    private let state: AppState
    private var document: PaperlessDocument
    private let hostWindowProvider: () -> NSWindow?

    private var assignment: StudiumDocumentAssignment?
    private var isLoading: Bool = false
    private var isBusy: Bool = false
    private var hasUnsavedChanges = false

    private let rootStack = NSStackView()
    private let headerRow = NSStackView()
    private let headingLabel = NSTextField(labelWithString: "Termin")
    private let spinner = NSProgressIndicator()

    private let eventTitleRow = NSStackView()
    private let colorDot = StudiumColorDotView(diameter: 8)
    private let eventTitleLabel = NSTextField(wrappingLabelWithString: "")
    private let eventMetaLabel = NSTextField(wrappingLabelWithString: "")
    private let sourceChip = StudiumChipView()
    private let partChip = StudiumChipView()

    private let problemBox = NSView()
    private let problemLabel = NSTextField(wrappingLabelWithString: "")

    private let hintsStack = NSStackView()

    private let unsavedLabel = NSTextField(
        wrappingLabelWithString: "Ungespeicherte Änderungen: erst speichern oder verwerfen, dann den Termin ändern."
    )

    private let actionsRow = NSStackView()
    private let chooseButton = StudiumActionPillButton(title: "Termin wählen…", style: .accentSoft, icon: .calendar)
    private let autoButton = StudiumActionPillButton(title: "Automatisch", style: .neutral, icon: .restore)
    private let renameButton = StudiumActionPillButton(title: "Titel anpassen", style: .warning, icon: .edit)

    init(
        state: AppState,
        document: PaperlessDocument,
        hostWindowProvider: @escaping () -> NSWindow?
    ) {
        self.state = state
        self.document = document
        self.hostWindowProvider = hostWindowProvider
        super.init(frame: .zero)
        setup()
        showLoading()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows that the event is loading. `reload` loads it, which may wait until the file is there.
    func update(document: PaperlessDocument) {
        if document.id != self.document.id {
            assignment = nil
            isBusy = false
        }
        self.document = document
        showLoading()
    }

    /// The server changes the document along with its event, which must not mix with edits in progress.
    func setHasUnsavedChanges(_ hasChanges: Bool) {
        guard hasChanges != hasUnsavedChanges else { return }
        hasUnsavedChanges = hasChanges
        updateUI()
    }

    private func showLoading() {
        isLoading = true
        spinner.startAnimation(nil)
        updateUI()
    }

    func reload() {
        showLoading()
        let docId = document.id
        state.fetchStudiumDocumentAssignment(documentId: docId) { [weak self] result in
            guard let self = self, self.document.id == docId else { return }
            self.isLoading = false
            self.spinner.stopAnimation(nil)
            switch result {
            case .success(let loaded):
                self.assignment = loaded
            case .failure:
                self.assignment = nil
            }
            self.updateUI()
        }
    }

    // MARK: - Setup

    private func setup() {
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 8
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        // Header
        headingLabel.font = SectionHeadingView.font
        headingLabel.textColor = RedesignTheme.secondaryOnGlass

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6
        headerRow.addArrangedSubview(headingLabel)
        headerRow.addArrangedSubview(spinner)
        rootStack.addArrangedSubview(headerRow)

        // Event title row
        eventTitleLabel.font = ValueStyle.valueFont
        eventTitleLabel.textColor = RedesignTheme.textPrimary
        eventTitleLabel.maximumNumberOfLines = 2

        eventTitleRow.orientation = .horizontal
        eventTitleRow.alignment = .centerY
        eventTitleRow.spacing = 7
        eventTitleRow.detachesHiddenViews = true
        eventTitleRow.addArrangedSubview(colorDot)
        eventTitleRow.addArrangedSubview(eventTitleLabel)
        rootStack.addArrangedSubview(eventTitleRow)

        eventMetaLabel.font = RedesignTheme.fontMeta
        eventMetaLabel.textColor = RedesignTheme.secondaryOnGlass
        eventMetaLabel.maximumNumberOfLines = 3
        rootStack.addArrangedSubview(eventMetaLabel)

        let chipRow = NSStackView(views: [sourceChip, partChip])
        chipRow.orientation = .horizontal
        chipRow.alignment = .centerY
        chipRow.spacing = 5
        chipRow.detachesHiddenViews = true
        rootStack.addArrangedSubview(chipRow)

        // Problem box
        problemBox.wantsLayer = true
        problemBox.layer?.cornerRadius = RedesignTheme.radiusXS
        problemBox.layer?.borderWidth = 1
        problemBox.isHidden = true
        problemBox.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(problemBox)
        problemBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        problemLabel.font = RedesignTheme.fontMeta
        problemLabel.textColor = RedesignTheme.dangerOnGlass
        problemLabel.maximumNumberOfLines = 4
        problemLabel.translatesAutoresizingMaskIntoConstraints = false
        problemBox.addSubview(problemLabel)

        NSLayoutConstraint.activate([
            problemLabel.topAnchor.constraint(equalTo: problemBox.topAnchor, constant: 7),
            problemLabel.leadingAnchor.constraint(equalTo: problemBox.leadingAnchor, constant: 9),
            problemLabel.trailingAnchor.constraint(equalTo: problemBox.trailingAnchor, constant: -9),
            problemLabel.bottomAnchor.constraint(equalTo: problemBox.bottomAnchor, constant: -7)
        ])

        unsavedLabel.font = RedesignTheme.fontMeta
        unsavedLabel.textColor = RedesignTheme.secondaryOnGlass
        unsavedLabel.isHidden = true

        // Action buttons
        chooseButton.pillHeight = 26
        chooseButton.target = self
        chooseButton.action = #selector(chooseEventClicked)

        for button in [chooseButton, autoButton, renameButton] { button.isOnGlass = true }
        autoButton.pillHeight = 26
        autoButton.toolTip = "Manuelle Zuordnung entfernen und Termin wieder automatisch ermitteln"
        autoButton.target = self
        autoButton.action = #selector(resetAutoClicked)
        autoButton.isHidden = true

        renameButton.pillHeight = 26
        renameButton.toolTip = "Dokumenttitel an die Nummer des zugeordneten Termins anpassen"
        renameButton.target = self
        renameButton.action = #selector(renameDocumentClicked)
        renameButton.isHidden = true

        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 6
        actionsRow.detachesHiddenViews = true
        actionsRow.addArrangedSubview(chooseButton)
        actionsRow.addArrangedSubview(autoButton)
        rootStack.addArrangedSubview(actionsRow)
        rootStack.addArrangedSubview(renameButton)
        rootStack.addArrangedSubview(unsavedLabel)

        // Hints stack
        hintsStack.orientation = .vertical
        hintsStack.alignment = .leading
        hintsStack.spacing = 5
        hintsStack.isHidden = true
        hintsStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(hintsStack)
        hintsStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        applyAppearance()
    }

    // MARK: - Rendering

    private func updateUI() {
        let canChange = !isBusy && !hasUnsavedChanges
        for button in [chooseButton, autoButton, renameButton] { button.isEnabled = canChange }
        unsavedLabel.isHidden = !hasUnsavedChanges
        let hasEvent = assignment?.event != nil
        chooseButton.title = hasEvent ? "Ändern" : "Termin wählen…"
        chooseButton.pillStyle = hasEvent ? .neutral : .accentSoft
        chooseButton.imagePosition = hasEvent ? .noImage : .imageLeading

        guard let assignment = assignment else {
            colorDot.isHidden = true
            eventTitleLabel.stringValue = isLoading ? "Lade Termin-Zuordnung …" : "Kein Termin zugeordnet"
            eventTitleLabel.textColor = RedesignTheme.secondaryOnGlass
            eventMetaLabel.isHidden = true
            sourceChip.isHidden = true
            partChip.isHidden = true
            problemBox.isHidden = true
            hintsStack.isHidden = true
            autoButton.isHidden = true
            renameButton.isHidden = true
            return
        }

        if let ev = assignment.event {
            colorDot.isHidden = false
            let colorHex = StudiumLogic.seriesColor(ev.series)
            colorDot.dotColor = RedesignTheme.studiumColor(hex: colorHex, fallbackID: ev.series?.correspondent ?? ev.id)

            let title = StudiumLogic.eventTitle(ev)
            eventTitleLabel.stringValue = title
            eventTitleLabel.textColor = RedesignTheme.textPrimary

            var metaParts: [String] = []
            if ev.label != nil && !ev.summary.isEmpty && ev.summary != title {
                metaParts.append(ev.summary)
            }
            let dateStr = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(ev))
            let timeStr = StudiumLogic.formatTimeRange(ev)
            metaParts.append("\(dateStr), \(timeStr)")
            eventMetaLabel.stringValue = metaParts.joined(separator: "\n")
            eventMetaLabel.isHidden = false
        } else {
            colorDot.isHidden = true
            eventTitleLabel.stringValue = assignment.source == .manual ? "Ohne Termin" : "Kein Termin zugeordnet"
            eventTitleLabel.textColor = RedesignTheme.secondaryOnGlass
            eventMetaLabel.isHidden = true
        }

        if let source = assignment.source {
            sourceChip.isHidden = false
            sourceChip.configure(
                text: source.germanLabel,
                tone: source == .manual ? .accent : .neutral
            )
        } else {
            sourceChip.isHidden = true
        }

        if !assignment.part.isEmpty {
            partChip.isHidden = false
            partChip.configure(text: "Teil \(assignment.part)", tone: .neutral)
        } else {
            partChip.isHidden = true
        }

        if let problem = assignment.problem {
            problemBox.isHidden = false
            problemLabel.stringValue = "\(problem.germanLabel): \(problem.explanation)"
        } else {
            problemBox.isHidden = true
        }

        let activeHints = StudiumLogic.activeHints(hints: assignment.hints, dismissed: assignment.dismissedHints)
        renderHints(activeHints, assignment: assignment)

        autoButton.isHidden = (assignment.source != .manual)
        renameButton.isHidden = !(activeHints.contains(.titleNumber) && assignment.event != nil)

        applyAppearance()
    }

    private func renderHints(_ activeHints: [StudiumHint], assignment: StudiumDocumentAssignment) {
        for view in hintsStack.arrangedSubviews {
            hintsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        hintsStack.isHidden = activeHints.isEmpty
        let canDismiss = state.studiumApiState.isLevel2
        let canChange = !isBusy && !hasUnsavedChanges

        for hint in activeHints {
            let row = NSStackView()
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 1

            let icon = NSImageView()
            icon.image = VectorIcons.icon(.info, size: 13, template: true)
            icon.contentTintColor = RedesignTheme.warningOnGlass
            icon.setContentHuggingPriority(.required, for: .horizontal)
            icon.setContentCompressionResistancePriority(.required, for: .horizontal)
            let text = NSTextField(wrappingLabelWithString: hint.explanation)
            text.font = RedesignTheme.fontMeta
            text.textColor = RedesignTheme.secondaryOnGlass
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let line = NSStackView(views: [icon, text])
            line.orientation = .horizontal
            line.alignment = .top
            line.spacing = 6
            row.addArrangedSubview(line)

            if canDismiss {
                let dismissBtn = DocEventClosureButton(title: "Hinweis ausblenden") { [weak self] in
                    self?.dismissHint(hint, currentAssignment: assignment)
                }
                dismissBtn.isEnabled = canChange
                row.addArrangedSubview(dismissBtn)
            }

            hintsStack.addArrangedSubview(row)
        }
    }

    // MARK: - Actions

    @objc private func chooseEventClicked() {
        let sheet = StudiumAssignSheetController(
            state: state,
            documentId: document.id,
            documentTitle: document.displayTitle,
            documentCreated: document.effectiveCreatedDateString,
            correspondentId: document.correspondent,
            currentEventId: assignment?.event?.id
        ) { [weak self, docId = document.id] updated in
            guard let self = self, self.document.id == docId else { return }
            self.assignment = updated
            self.updateUI()
        }
        sheet.presentSheet(from: hostWindowProvider() ?? window)
    }

    @objc private func resetAutoClicked() {
        guard !isBusy else { return }
        isBusy = true
        updateUI()

        state.resetStudiumDocumentAssignment(documentId: document.id) { [weak self, docId = document.id] result in
            guard let self = self, self.document.id == docId else { return }
            self.isBusy = false
            switch result {
            case .success(let updated):
                self.assignment = updated
                self.state.showToast("Zuordnung wird wieder automatisch ermittelt.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
            }
            self.updateUI()
        }
    }

    @objc private func renameDocumentClicked() {
        guard !isBusy else { return }
        isBusy = true
        updateUI()

        state.renameStudiumDocument(documentId: document.id) { [weak self, docId = document.id] result in
            guard let self = self, self.document.id == docId else { return }
            self.isBusy = false
            switch result {
            case .success(let updated):
                self.assignment = updated
                self.state.showToast("Dokumenttitel angepasst.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
            }
            self.updateUI()
        }
    }

    private func dismissHint(_ hint: StudiumHint, currentAssignment: StudiumDocumentAssignment) {
        guard !isBusy else { return }
        isBusy = true
        updateUI()

        var nextDismissed = currentAssignment.dismissedHints ?? []
        if !nextDismissed.contains(hint) {
            nextDismissed.append(hint)
        }

        state.setStudiumDismissedHints(documentId: document.id, hints: nextDismissed) { [weak self, docId = document.id] result in
            guard let self = self, self.document.id == docId else { return }
            self.isBusy = false
            switch result {
            case .success(let updated):
                self.assignment = updated
                self.state.showToast("Hinweis ausgeblendet.")
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
            }
            self.updateUI()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        problemBox.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerLens, for: appearance)
        problemBox.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: appearance)
    }
}

private final class DocEventClosureButton: RingButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        isBordered = false
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: RedesignTheme.fontMicro,
                .foregroundColor: RedesignTheme.secondaryOnGlass,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
        )
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    @objc private func clicked() {
        handler()
    }
}
