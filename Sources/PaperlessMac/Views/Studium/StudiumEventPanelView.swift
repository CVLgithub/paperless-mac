import AppKit
import PaperlessCore

/// Right-hand detail panel for a selected `StudiumEvent`, shared by the Calendar
/// and Events views. Displays event metadata, pending-number actions, attendance
/// controls, status switches, linked documents, and gap-document candidates.
final class StudiumEventPanelView: NSView {
    private let state: AppState
    private let onOpenDocumentID: (Int) -> Void
    private let onEventUpdated: (StudiumEvent) -> Void
    private let onClose: (() -> Void)?

    private var currentEvent: StudiumEvent?
    private var passedUnassignedCandidates: [StudiumUnassignedDocument] = []
    private var fetchedGapCandidates: [StudiumUnassignedDocument] = []
    private var isSaving: Bool = false
    private var gapFetchGeneration: Int = 0

    private struct LinkedDocuments: Equatable {
        let event: StudiumEvent
        let typeNames: [String?]
    }
    private struct GapDocuments: Equatable {
        let event: StudiumEvent
        let documents: [StudiumUnassignedDocument]
        let isSaving: Bool
    }
    private var shownLinkedDocuments: LinkedDocuments?
    private var shownGapDocuments: GapDocuments?

    private let scrollView = OverlayScrollView()
    private let documentContainer = StudiumFlippedView()
    private let contentStack = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "Wähle einen Termin aus, um Details anzuzeigen.")

    // Header
    private let headerCard = NSView()
    private let colorDot = StudiumColorDotView(diameter: 10)
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let summaryLabel = NSTextField(wrappingLabelWithString: "")
    private let closeButton = NSButton()
    private let chipRow = NSStackView()
    private let statusChip = StudiumChipView()
    private let frozenChip = StudiumChipView(
        text: "Eingefroren",
        tone: .neutral,
        tooltip: "Vergangene Termine werden beim Kalenderabgleich nicht mehr gelöscht."
    )
    private let factsLabel = NSTextField(wrappingLabelWithString: "")

    // Pending index banner
    private let pendingBanner = NSView()
    private let pendingTitleLabel = NSTextField(labelWithString: "Nummer noch offen")
    private let pendingDescLabel = NSTextField(wrappingLabelWithString: "Dieser Termin wurde nachträglich ergänzt. Entscheide, wie er nummeriert werden soll:")
    private let insertIndexButton = StudiumActionPillButton(title: "Chronologisch einfügen", style: .primary)
    private let appendIndexButton = StudiumActionPillButton(title: "Hinten anhängen", style: .neutral)

    // Attendance section
    private let attendanceSection = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusSM)
    private let attendanceEffectiveLabel = NSTextField(wrappingLabelWithString: "")
    private let attendanceOpenBtn = StudiumActionPillButton(title: "Offen", style: .neutral)
    private let attendancePresentBtn = StudiumActionPillButton(title: "Anwesend", style: .neutral)
    private let attendanceAbsentBtn = StudiumActionPillButton(title: "Abwesend", style: .neutral)
    private let attendanceExcusedBtn = StudiumActionPillButton(title: "Entschuldigt", style: .neutral)
    private let attendanceMadeUpBtn = StudiumActionPillButton(title: "Nachgeholt", style: .neutral)

    // Status switches section
    private let statusSection = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusSM)
    private let cancelledCheckbox = NSButton(checkboxWithTitle: "Ausgefallen", target: nil, action: nil)
    private let cancelledHintLabel = NSTextField(wrappingLabelWithString: "Markierung für Kalender und Anwesenheit, die Nummer bleibt erhalten.")
    private let doneActionRow = NSStackView()
    private let doneHintLabel = NSTextField(wrappingLabelWithString: "")
    private let doneButton = StudiumActionPillButton(title: "Als erledigt markieren", style: .neutral, icon: .checkCircle)

    // Linked documents section
    private let docsSection = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusSM)
    private let docsListStack = NSStackView()

    // Gap documents section
    private let gapSection = StudiumCardView(background: RedesignTheme.bgSurface, border: RedesignTheme.borderSubtle, cornerRadius: RedesignTheme.radiusSM)
    private let gapListStack = NSStackView()

    init(
        state: AppState,
        onOpenDocumentID: @escaping (Int) -> Void,
        onEventUpdated: @escaping (StudiumEvent) -> Void,
        onClose: (() -> Void)? = nil
    ) {
        self.state = state
        self.onOpenDocumentID = onOpenDocumentID
        self.onEventUpdated = onEventUpdated
        self.onClose = onClose
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func showEvent(_ event: StudiumEvent?, unassignedCandidates: [StudiumUnassignedDocument] = []) {
        if event?.id != currentEvent?.id { fetchedGapCandidates = [] }
        currentEvent = event
        passedUnassignedCandidates = unassignedCandidates
        gapFetchGeneration += 1

        scrollView.setIsHidden(event == nil)
        emptyLabel.setIsHidden(event != nil)
        guard let event = event else { return }
        renderEvent(event)

        // If no candidates were supplied externally and this is a gap event, fetch a ±3 day window
        if unassignedCandidates.isEmpty && event.status == .gap && event.series != nil {
            fetchGapCandidates(for: event)
        }
    }

    // MARK: - Setup

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusLG
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        emptyLabel.font = RedesignTheme.fontMeta
        emptyLabel.textColor = RedesignTheme.textSecondary
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.isHidden = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        documentContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentContainer

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 12
        contentStack.detachesHiddenViews = true
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentContainer.addSubview(contentStack)

        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            documentContainer.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentContainer.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentContainer.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentContainer.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentContainer.topAnchor, constant: 14),
            contentStack.leadingAnchor.constraint(equalTo: documentContainer.leadingAnchor, constant: 14),
            contentStack.trailingAnchor.constraint(equalTo: documentContainer.trailingAnchor, constant: -14),
            contentStack.bottomAnchor.constraint(equalTo: documentContainer.bottomAnchor, constant: -14)
        ])

        buildHeaderSection()
        buildPendingBanner()
        buildAttendanceSection()
        buildStatusSection()
        buildDocsSection()
        buildGapSection()

        applyAppearance()
    }

    private func buildHeaderSection() {
        headerCard.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(headerCard)
        headerCard.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        headerCard.addSubview(colorDot)

        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.maximumNumberOfLines = 3
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerCard.addSubview(titleLabel)

        summaryLabel.font = RedesignTheme.fontMeta
        summaryLabel.textColor = RedesignTheme.textSecondary
        summaryLabel.maximumNumberOfLines = 3
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        headerCard.addSubview(summaryLabel)

        closeButton.isBordered = false
        closeButton.image = VectorIcons.icon(.close, size: 12, template: true)
        closeButton.contentTintColor = RedesignTheme.textSecondary
        closeButton.toolTip = "Detailpanel schließen"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = (onClose == nil)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        headerCard.addSubview(closeButton)

        chipRow.orientation = .horizontal
        chipRow.alignment = .centerY
        chipRow.spacing = 6
        chipRow.detachesHiddenViews = true
        chipRow.translatesAutoresizingMaskIntoConstraints = false
        chipRow.addArrangedSubview(statusChip)
        chipRow.addArrangedSubview(frozenChip)
        headerCard.addSubview(chipRow)

        factsLabel.font = RedesignTheme.fontMeta
        factsLabel.textColor = RedesignTheme.textSecondary
        factsLabel.maximumNumberOfLines = 4
        factsLabel.translatesAutoresizingMaskIntoConstraints = false
        headerCard.addSubview(factsLabel)

        NSLayoutConstraint.activate([
            colorDot.topAnchor.constraint(equalTo: headerCard.topAnchor, constant: 6),
            colorDot.leadingAnchor.constraint(equalTo: headerCard.leadingAnchor),

            closeButton.topAnchor.constraint(equalTo: headerCard.topAnchor, constant: 2),
            closeButton.trailingAnchor.constraint(equalTo: headerCard.trailingAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            titleLabel.topAnchor.constraint(equalTo: headerCard.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: colorDot.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -6),

            summaryLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            summaryLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            summaryLabel.trailingAnchor.constraint(equalTo: headerCard.trailingAnchor),

            chipRow.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 8),
            chipRow.leadingAnchor.constraint(equalTo: headerCard.leadingAnchor),
            chipRow.trailingAnchor.constraint(lessThanOrEqualTo: headerCard.trailingAnchor),

            factsLabel.topAnchor.constraint(equalTo: chipRow.bottomAnchor, constant: 8),
            factsLabel.leadingAnchor.constraint(equalTo: headerCard.leadingAnchor),
            factsLabel.trailingAnchor.constraint(equalTo: headerCard.trailingAnchor),
            factsLabel.bottomAnchor.constraint(equalTo: headerCard.bottomAnchor)
        ])
    }

    private func buildPendingBanner() {
        pendingBanner.wantsLayer = true
        pendingBanner.layer?.cornerRadius = RedesignTheme.radiusSM
        pendingBanner.layer?.borderWidth = 1
        pendingBanner.isHidden = true
        pendingBanner.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(pendingBanner)
        pendingBanner.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        pendingTitleLabel.font = RedesignTheme.fontCardTitle
        pendingTitleLabel.textColor = RedesignTheme.warning
        pendingTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        pendingDescLabel.font = RedesignTheme.fontMeta
        pendingDescLabel.textColor = RedesignTheme.textPrimary
        pendingDescLabel.maximumNumberOfLines = 3
        pendingDescLabel.translatesAutoresizingMaskIntoConstraints = false

        insertIndexButton.target = self
        insertIndexButton.action = #selector(insertIndexClicked)

        appendIndexButton.target = self
        appendIndexButton.action = #selector(appendIndexClicked)

        let btnRow = NSStackView(views: [insertIndexButton, appendIndexButton])
        btnRow.orientation = .horizontal
        btnRow.spacing = 6
        btnRow.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [pendingTitleLabel, pendingDescLabel, btnRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        pendingBanner.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: pendingBanner.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: pendingBanner.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: pendingBanner.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: pendingBanner.bottomAnchor, constant: -10)
        ])
    }

    private func buildAttendanceSection() {
        attendanceSection.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(attendanceSection)
        attendanceSection.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        let heading = makeSectionHeading("Anwesenheit")
        attendanceEffectiveLabel.font = RedesignTheme.fontMeta
        attendanceEffectiveLabel.textColor = RedesignTheme.textSecondary
        attendanceEffectiveLabel.maximumNumberOfLines = 2

        let buttons: [(StudiumActionPillButton, Int)] = [
            (attendanceOpenBtn, 0),
            (attendancePresentBtn, 1),
            (attendanceAbsentBtn, 2),
            (attendanceExcusedBtn, 3),
            (attendanceMadeUpBtn, 4)
        ]
        for (btn, tag) in buttons {
            btn.tag = tag
            btn.pillHeight = 25
            btn.horizontalPadding = 9
            btn.target = self
            btn.action = #selector(attendanceSegmentClicked(_:))
        }

        let row1 = NSStackView(views: [attendanceOpenBtn, attendancePresentBtn, attendanceAbsentBtn])
        row1.orientation = .horizontal
        row1.spacing = 5
        row1.alignment = .centerY

        let row2 = NSStackView(views: [attendanceExcusedBtn, attendanceMadeUpBtn])
        row2.orientation = .horizontal
        row2.spacing = 5
        row2.alignment = .centerY

        let stack = NSStackView(views: [heading, attendanceEffectiveLabel, row1, row2])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        attendanceSection.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: attendanceSection.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: attendanceSection.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: attendanceSection.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: attendanceSection.bottomAnchor, constant: -10)
        ])
    }

    private func buildStatusSection() {
        statusSection.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(statusSection)
        statusSection.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        let heading = makeSectionHeading("Termin-Status")

        cancelledCheckbox.font = RedesignTheme.fontCardTitle
        cancelledCheckbox.target = self
        cancelledCheckbox.action = #selector(cancelledToggled)

        cancelledHintLabel.font = RedesignTheme.fontMicro
        cancelledHintLabel.textColor = RedesignTheme.textTertiary
        cancelledHintLabel.maximumNumberOfLines = 2

        doneHintLabel.font = RedesignTheme.fontMeta
        doneHintLabel.textColor = RedesignTheme.textSecondary
        doneHintLabel.maximumNumberOfLines = 2

        doneButton.target = self
        doneButton.action = #selector(doneToggled)

        doneActionRow.orientation = .vertical
        doneActionRow.alignment = .leading
        doneActionRow.spacing = 6
        doneActionRow.addArrangedSubview(doneHintLabel)
        doneActionRow.addArrangedSubview(doneButton)

        let stack = NSStackView(views: [heading, cancelledCheckbox, cancelledHintLabel, doneActionRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        statusSection.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: statusSection.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: statusSection.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: statusSection.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: statusSection.bottomAnchor, constant: -10)
        ])
    }

    private func buildDocsSection() {
        docsSection.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(docsSection)
        docsSection.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        let heading = makeSectionHeading("Verknüpfte Dokumente")

        docsListStack.orientation = .vertical
        docsListStack.alignment = .leading
        docsListStack.spacing = 8
        docsListStack.translatesAutoresizingMaskIntoConstraints = false

        let outer = NSStackView(views: [heading, docsListStack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 8
        outer.translatesAutoresizingMaskIntoConstraints = false
        docsSection.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: docsSection.topAnchor, constant: 10),
            outer.leadingAnchor.constraint(equalTo: docsSection.leadingAnchor, constant: 12),
            outer.trailingAnchor.constraint(equalTo: docsSection.trailingAnchor, constant: -12),
            outer.bottomAnchor.constraint(equalTo: docsSection.bottomAnchor, constant: -10),
            docsListStack.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
    }

    private func buildGapSection() {
        gapSection.isHidden = true
        gapSection.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(gapSection)
        gapSection.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        let heading = makeSectionHeading("Passende unzugeordnete Dokumente")

        gapListStack.orientation = .vertical
        gapListStack.alignment = .leading
        gapListStack.spacing = 8
        gapListStack.translatesAutoresizingMaskIntoConstraints = false

        let outer = NSStackView(views: [heading, gapListStack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 8
        outer.translatesAutoresizingMaskIntoConstraints = false
        gapSection.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: gapSection.topAnchor, constant: 10),
            outer.leadingAnchor.constraint(equalTo: gapSection.leadingAnchor, constant: 12),
            outer.trailingAnchor.constraint(equalTo: gapSection.trailingAnchor, constant: -12),
            outer.bottomAnchor.constraint(equalTo: gapSection.bottomAnchor, constant: -10),
            gapListStack.widthAnchor.constraint(equalTo: outer.widthAnchor)
        ])
    }

    private func makeSectionHeading(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: title.uppercased())
        field.font = RedesignTheme.fontSidebarSection
        field.textColor = RedesignTheme.textTertiary
        return field
    }

    // MARK: - Rendering

    private func renderEvent(_ event: StudiumEvent) {
        let colorHex = StudiumLogic.seriesColor(event.series)
        colorDot.dotColor = RedesignTheme.studiumColor(hex: colorHex, fallbackID: event.series?.correspondent ?? event.id)

        let title = StudiumLogic.eventTitle(event)
        titleLabel.setText(title)

        if event.label != nil && !event.summary.isEmpty && event.summary != title {
            summaryLabel.setText(event.summary)
            summaryLabel.setIsHidden(false)
        } else if let series = event.series {
            summaryLabel.setText("\(series.correspondentName) · \(series.name)")
            summaryLabel.setIsHidden(false)
        } else {
            summaryLabel.setText("")
            summaryLabel.setIsHidden(true)
        }

        let statusTone: StudiumChipView.Tone
        let statusIcon: VectorIcons.Name?
        switch event.status {
        case .documented:
            statusTone = .success
            statusIcon = .checkCircle
        case .gap:
            statusTone = .warning
            statusIcon = .warning
        case .cancelled:
            statusTone = .danger
            statusIcon = .close
        case .pending:
            statusTone = .warning
            statusIcon = .clock
        case .done, .optional:
            statusTone = .accent
            statusIcon = .check
        case .upcoming, .neutral:
            statusTone = .neutral
            statusIcon = .calendar
        }
        statusChip.configure(text: event.status.germanLabel, tone: statusTone, icon: statusIcon)
        frozenChip.setIsHidden(!event.frozen)

        var factLines: [String] = []
        let dateStr = StudiumLogic.formatWeekdayDate(StudiumLogic.eventDate(event))
        let timeStr = StudiumLogic.formatTimeRange(event)
        factLines.append("Wann: \(dateStr), \(timeStr)")
        if !event.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            factLines.append("Ort: \(event.location)")
        }
        if let series = event.series, !series.correspondentName.isEmpty {
            factLines.append("Modul: \(series.correspondentName)")
        }
        if let num = event.number {
            factLines.append("Nummer: \(StudiumLogic.pad2(num))")
        }
        factsLabel.setText(factLines.joined(separator: "\n"))

        // Pending number banner
        pendingBanner.setIsHidden(!event.indexPending)
        insertIndexButton.isEnabled = !isSaving
        appendIndexButton.isEnabled = !isSaving

        // Attendance section
        attendanceSection.setIsHidden(event.allDay)
        if !event.allDay {
            let effText: String
            if let eff = event.effectiveAttendance {
                let sourceStr = event.attendanceSource?.germanLabel ?? "Automatisch"
                effText = "Aktuell: \(eff.germanLabel) (\(sourceStr))"
            } else {
                effText = "Aktuell: Offen (nicht erfasst)"
            }
            attendanceEffectiveLabel.setText(effText)

            attendanceOpenBtn.pillStyle = (event.attendance == nil) ? .activePill : .neutral
            attendancePresentBtn.pillStyle = (event.attendance == .present) ? .activePill : .neutral
            attendanceAbsentBtn.pillStyle = (event.attendance == .absent) ? .activePill : .neutral
            attendanceExcusedBtn.pillStyle = (event.attendance == .excused) ? .activePill : .neutral
            attendanceMadeUpBtn.pillStyle = (event.attendance == .madeUp) ? .activePill : .neutral

            for btn in [attendanceOpenBtn, attendancePresentBtn, attendanceAbsentBtn, attendanceExcusedBtn, attendanceMadeUpBtn] {
                btn.isEnabled = !isSaving
            }
        }

        // Status switches
        let cancelledState: NSControl.StateValue = event.cancelled ? .on : .off
        if cancelledCheckbox.state != cancelledState { cancelledCheckbox.state = cancelledState }
        cancelledCheckbox.isEnabled = !isSaving

        if event.status == .gap {
            doneActionRow.setIsHidden(false)
            doneHintLabel.setText(event.documents.isEmpty
                ? "Zu diesem Termin gibt es noch keine Mitschrift."
                : "Material vorhanden, aber noch keine Mitschrift zugeordnet.")
            doneButton.title = "Als erledigt markieren"
            doneButton.pillStyle = .accentSoft
            doneButton.isEnabled = !isSaving
        } else if event.status == .done || event.done {
            doneActionRow.setIsHidden(false)
            doneHintLabel.setText("Als erledigt markiert – für diesen Termin ist kein Dokument erforderlich.")
            doneButton.title = "Erledigt zurücknehmen"
            doneButton.pillStyle = .neutral
            doneButton.isEnabled = !isSaving
        } else if event.status == .optional {
            doneActionRow.setIsHidden(false)
            doneHintLabel.setText("Diese Veranstaltung erfordert kein Dokument.")
            doneButton.setIsHidden(true)
        } else {
            doneActionRow.setIsHidden(true)
        }
        if event.status != .optional {
            doneButton.setIsHidden(false)
        }

        // Linked documents
        renderLinkedDocuments(for: event)

        // Gap / unassigned documents
        renderGapDocuments(for: event)
    }

    private func renderLinkedDocuments(for event: StudiumEvent) {
        let content = LinkedDocuments(
            event: event,
            typeNames: event.documents.map { state.documentTypeName(for: $0.documentType) }
        )
        guard content != shownLinkedDocuments else { return }
        shownLinkedDocuments = content
        clearStack(docsListStack)

        if event.documents.isEmpty {
            let empty = NSTextField(labelWithString: "Keine Dokumente zugeordnet.")
            empty.font = RedesignTheme.fontMeta
            empty.textColor = RedesignTheme.textTertiary
            docsListStack.addArrangedSubview(empty)
            return
        }

        for doc in event.documents {
            let row = makeLinkedDocumentRow(doc: doc, event: event)
            docsListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: docsListStack.widthAnchor).isActive = true
        }
    }

    private func makeLinkedDocumentRow(doc: StudiumEventDocument, event: StudiumEvent) -> NSView {
        let card = StudiumCardView(
            background: RedesignTheme.bgSurfaceSubtle,
            border: RedesignTheme.borderSubtle,
            cornerRadius: RedesignTheme.radiusXS
        )
        card.translatesAutoresizingMaskIntoConstraints = false

        let docBtn = PanelClosureButton(title: doc.title) { [weak self] in
            self?.onOpenDocumentID(doc.id)
        }
        docBtn.isBordered = false
        docBtn.alignment = .left
        docBtn.font = RedesignTheme.fontCardTitle
        docBtn.attributedTitle = NSAttributedString(
            string: doc.title,
            attributes: [
                .font: RedesignTheme.fontCardTitle,
                .foregroundColor: RedesignTheme.accentText
            ]
        )
        docBtn.lineBreakMode = .byTruncatingTail
        docBtn.translatesAutoresizingMaskIntoConstraints = false

        let metaChips = NSStackView()
        metaChips.orientation = .horizontal
        metaChips.alignment = .centerY
        metaChips.spacing = 4
        metaChips.translatesAutoresizingMaskIntoConstraints = false

        if let docTypeName = state.documentTypeName(for: doc.documentType) {
            metaChips.addArrangedSubview(StudiumChipView(
                text: docTypeName,
                tone: doc.isNote ? .accent : .neutral,
                tooltip: doc.isNote ? "Zählt als Mitschrift" : nil
            ))
        }
        if !doc.part.isEmpty {
            metaChips.addArrangedSubview(StudiumChipView(text: "Teil \(doc.part)", tone: .neutral))
        }
        for hint in doc.activeHints {
            metaChips.addArrangedSubview(StudiumChipView(
                text: hint.shortLabel,
                tone: .warning,
                icon: .warning,
                tooltip: hint.explanation
            ))
        }

        let reassignBtn = PanelClosurePillButton(title: "Zuordnung ändern…", style: .neutral) { [weak self] in
            self?.openAssignSheet(for: doc, currentEvent: event)
        }
        reassignBtn.pillHeight = 23
        reassignBtn.horizontalPadding = 9

        let vStack = NSStackView(views: [docBtn, metaChips, reassignBtn])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 5
        vStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            vStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            vStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            vStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            docBtn.widthAnchor.constraint(lessThanOrEqualTo: vStack.widthAnchor)
        ])
        return card
    }

    private func renderGapDocuments(for event: StudiumEvent) {
        let combined = passedUnassignedCandidates.isEmpty ? fetchedGapCandidates : passedUnassignedCandidates
        let eventDay = StudiumLogic.eventDayKey(event)
        let eventCorr = event.series?.correspondent
        let alreadyLinkedIDs = Set(event.documents.map { $0.id })

        let candidates = combined.filter { doc in
            guard !alreadyLinkedIDs.contains(doc.id) else { return false }
            let docDay = String(doc.created.prefix(10))
            let dist = StudiumLogic.dayDistance(from: eventDay, to: docDay)
            guard dist <= StudiumLogic.gapDocumentWindowDays else { return false }
            if let corr = eventCorr, let docCorr = doc.correspondent {
                return corr == docCorr
            }
            return dist == 0
        }.sorted { lhs, rhs in
            let dL = StudiumLogic.dayDistance(from: eventDay, to: String(lhs.created.prefix(10)))
            let dR = StudiumLogic.dayDistance(from: eventDay, to: String(rhs.created.prefix(10)))
            if dL != dR { return dL < dR }
            return lhs.id < rhs.id
        }

        let shouldShow = !candidates.isEmpty || (event.status == .gap && !passedUnassignedCandidates.isEmpty)
        gapSection.setIsHidden(!shouldShow || candidates.isEmpty)

        let content = GapDocuments(event: event, documents: candidates, isSaving: isSaving)
        guard content != shownGapDocuments else { return }
        shownGapDocuments = content
        clearStack(gapListStack)
        for doc in candidates {
            let row = makeGapDocumentRow(doc: doc, event: event)
            gapListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: gapListStack.widthAnchor).isActive = true
        }
    }

    private func makeGapDocumentRow(doc: StudiumUnassignedDocument, event: StudiumEvent) -> NSView {
        let card = StudiumCardView(
            background: RedesignTheme.bgSurfaceSubtle,
            border: RedesignTheme.borderSubtle,
            cornerRadius: RedesignTheme.radiusXS
        )
        card.translatesAutoresizingMaskIntoConstraints = false

        let docBtn = PanelClosureButton(title: doc.title) { [weak self] in
            self?.onOpenDocumentID(doc.id)
        }
        docBtn.isBordered = false
        docBtn.alignment = .left
        docBtn.attributedTitle = NSAttributedString(
            string: doc.title,
            attributes: [
                .font: RedesignTheme.fontCardTitle,
                .foregroundColor: RedesignTheme.accentText
            ]
        )
        docBtn.lineBreakMode = .byTruncatingTail

        var metaParts = [DateFormatting.formatMediumGermanDate(doc.created)]
        if let corr = doc.correspondentName, !corr.isEmpty {
            metaParts.append(corr)
        }
        if let prob = doc.problem {
            metaParts.append(prob.germanLabel)
        }
        let metaLabel = NSTextField(labelWithString: metaParts.joined(separator: " · "))
        metaLabel.font = RedesignTheme.fontMicro
        metaLabel.textColor = RedesignTheme.textSecondary

        let assignBtn = PanelClosurePillButton(title: "Diesem Termin zuordnen", style: .primary) { [weak self] in
            self?.assignGapDocument(doc, to: event)
        }
        assignBtn.pillHeight = 24
        assignBtn.horizontalPadding = 10
        assignBtn.isEnabled = !isSaving

        let vStack = NSStackView(views: [docBtn, metaLabel, assignBtn])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 4
        vStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            vStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            vStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            vStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            docBtn.widthAnchor.constraint(lessThanOrEqualTo: vStack.widthAnchor)
        ])
        return card
    }

    private func fetchGapCandidates(for event: StudiumEvent) {
        let gen = gapFetchGeneration
        let dayKey = StudiumLogic.eventDayKey(event)
        let start = StudiumLogic.shiftDayKey(dayKey, days: -StudiumLogic.gapDocumentWindowDays)
        let end = StudiumLogic.shiftDayKey(dayKey, days: StudiumLogic.gapDocumentWindowDays)
        state.fetchStudiumCalendar(start: start, end: end) { [weak self] result in
            guard let self = self, gen == self.gapFetchGeneration, let current = self.currentEvent, current.id == event.id else {
                return
            }
            if case .success(let response) = result {
                self.fetchedGapCandidates = response.unassignedDocuments
                self.renderGapDocuments(for: current)
            }
        }
    }

    // MARK: - Actions & Mutations

    @objc private func closeClicked() {
        onClose?()
    }

    @objc private func attendanceSegmentClicked(_ sender: NSButton) {
        guard let event = currentEvent, !isSaving else { return }
        let patchAttendance: StudiumAttendancePatch
        switch sender.tag {
        case 0: patchAttendance = .clear
        case 1: patchAttendance = .value(.present)
        case 2: patchAttendance = .value(.absent)
        case 3: patchAttendance = .value(.excused)
        case 4: patchAttendance = .value(.madeUp)
        default: return
        }
        applyPatch(StudiumEventPatch(attendance: patchAttendance), for: event)
    }

    @objc private func cancelledToggled() {
        guard let event = currentEvent, !isSaving else { return }
        let nextCancelled = (cancelledCheckbox.state == .on)
        applyPatch(StudiumEventPatch(cancelled: nextCancelled), for: event)
    }

    @objc private func doneToggled() {
        guard let event = currentEvent, !isSaving else { return }
        let nextDone = (event.status == .gap)
        applyPatch(StudiumEventPatch(done: nextDone), for: event)
    }

    @objc private func insertIndexClicked() {
        guard let event = currentEvent, !isSaving else { return }
        applyPatch(StudiumEventPatch(indexAction: .insert), for: event)
    }

    @objc private func appendIndexClicked() {
        guard let event = currentEvent, !isSaving else { return }
        applyPatch(StudiumEventPatch(indexAction: .append), for: event)
    }

    private func applyPatch(_ patch: StudiumEventPatch, for event: StudiumEvent) {
        isSaving = true
        renderEvent(event)

        state.patchStudiumEvent(id: event.id, patch: patch) { [weak self] result in
            guard let self = self else { return }
            self.isSaving = false
            switch result {
            case .success(let updated):
                self.adopt(updated)
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                if let ev = self.currentEvent {
                    self.renderEvent(ev)
                }
            }
        }
    }

    private func openAssignSheet(for doc: StudiumEventDocument, currentEvent: StudiumEvent) {
        let sheet = StudiumAssignSheetController(
            state: state,
            documentId: doc.id,
            documentTitle: doc.title,
            documentCreated: doc.created,
            correspondentId: currentEvent.series?.correspondent,
            currentEventId: currentEvent.id
        ) { [weak self] _ in
            self?.reloadCurrentEvent()
        }
        sheet.presentSheet(from: window)
    }

    private func assignGapDocument(_ doc: StudiumUnassignedDocument, to event: StudiumEvent) {
        guard !isSaving else { return }
        isSaving = true
        renderEvent(event)

        state.setStudiumDocumentAssignment(
            documentId: doc.id,
            eventId: event.id,
            renameTitle: false
        ) { [weak self] result in
            guard let self = self else { return }
            self.isSaving = false
            switch result {
            case .success:
                self.state.showToast("Dokument dem Termin zugeordnet.")
                self.passedUnassignedCandidates.removeAll { $0.id == doc.id }
                self.fetchedGapCandidates.removeAll { $0.id == doc.id }
                self.reloadCurrentEvent()
            case .failure(let err):
                self.state.showToast(err.userMessage, isError: true)
                if let ev = self.currentEvent {
                    self.renderEvent(ev)
                }
            }
        }
    }

    private func reloadCurrentEvent() {
        guard let event = currentEvent else { return }
        state.fetchStudiumEvent(id: event.id) { [weak self] result in
            guard let self = self else { return }
            if case .success(let updated) = result {
                self.adopt(updated)
            } else if let current = self.currentEvent {
                self.renderEvent(current)
            }
        }
    }

    /// The user may have chosen another event while this one was on its way.
    private func adopt(_ updated: StudiumEvent) {
        if currentEvent?.id == updated.id { currentEvent = updated }
        if let current = currentEvent { renderEvent(current) }
        onEventUpdated(updated)
    }

    private func clearStack(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgInspectorSolid, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        pendingBanner.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warningSoft, for: appearance)
        pendingBanner.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.warningBorder, for: appearance)
    }
}

// MARK: - Private Closure Button Helpers

private final class PanelClosureButton: NSButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(clicked)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    @objc private func clicked() {
        handler()
    }
}

private final class PanelClosurePillButton: NSButton {
    private let style: StudiumActionPillButton.Style
    private let handler: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    var pillHeight: CGFloat = 24
    var horizontalPadding: CGFloat = 10

    init(title: String, style: StudiumActionPillButton.Style, handler: @escaping () -> Void) {
        self.style = style
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        self.isBordered = false
        self.wantsLayer = true
        self.target = self
        self.action = #selector(clicked)
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + horizontalPadding * 2, height: pillHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let appearance = effectiveAppearance
        layer?.cornerRadius = pillHeight / 2.0
        let bg: NSColor
        let border: NSColor
        let fg: NSColor

        switch style {
        case .primary:
            bg = isHovered ? RedesignTheme.accentHover : RedesignTheme.accent
            border = .clear
            fg = .white
        default:
            bg = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.textPrimary
        }

        layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        layer?.borderWidth = (style == .primary) ? 0 : 1
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: style == .primary ? .semibold : .medium),
                .foregroundColor: fg
            ]
        )
    }

    @objc private func clicked() {
        handler()
    }
}
