import AppKit
import PaperlessCore

/// Compact popover controller for the top-bar upload & task activity pill.
/// Shows current uploads with determinate progress bars and active server tasks.
final class UploadProgressPopoverController: NSViewController {
    private let state: AppState
    private let onOpenTasks: () -> Void

    private let scrollView = OverlayScrollView()
    private let documentContainer = PopoverFlippedView()
    private let contentStack = NSStackView()

    // Uploads Section
    private let uploadsCountPill = NSView()
    private let uploadsCountLabel = NSTextField(labelWithString: "0")
    private let dismissCompletedButton = NSButton()
    private let uploadsListStack = NSStackView()

    // Divider
    private let sectionDivider = NSView()

    // Active Tasks Section
    private let tasksCountPill = NSView()
    private let tasksCountLabel = NSTextField(labelWithString: "0")
    private let tasksListStack = NSStackView()

    // Footer
    private let footerDivider = NSView()
    private let openTasksButton = PillIconButton(icon: .tasks, title: "Alle Aufgaben anzeigen…")

    private var shownUploads: [UploadQueueItem]?
    private var uploadRows: [PopoverUploadRowView] = []
    private var shownTasks: [PaperlessTask]?

    init(state: AppState, onOpenTasks: @escaping () -> Void) {
        self.state = state
        self.onOpenTasks = onOpenTasks
        super.init(nibName: nil, bundle: nil)
        self.preferredContentSize = NSSize(width: 340, height: 320)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = PopoverRootView(frame: NSRect(x: 0, y: 0, width: 340, height: 320))
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in self?.applyColors() }
        self.view = root
        self.preferredContentSize = NSSize(width: 340, height: 320)

        // Scrollable Body
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        documentContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentContainer

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentContainer.addSubview(contentStack)

        // Footer
        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerDivider)

        let footerBar = NSView()
        footerBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerBar)

        openTasksButton.target = self
        openTasksButton.action = #selector(openTasksClicked)
        openTasksButton.translatesAutoresizingMaskIntoConstraints = false
        footerBar.addSubview(openTasksButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            documentContainer.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentContainer.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentContainer.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentContainer.topAnchor, constant: 14),
            contentStack.leadingAnchor.constraint(equalTo: documentContainer.leadingAnchor, constant: 14),
            contentStack.trailingAnchor.constraint(equalTo: documentContainer.trailingAnchor, constant: -14),
            contentStack.bottomAnchor.constraint(equalTo: documentContainer.bottomAnchor, constant: -14),

            footerDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            footerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footerBar.heightAnchor.constraint(equalToConstant: 46),

            openTasksButton.centerXAnchor.constraint(equalTo: footerBar.centerXAnchor),
            openTasksButton.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            openTasksButton.heightAnchor.constraint(equalToConstant: 30)
        ])

        setupUploadsSection()
        setupDivider()
        setupActiveTasksSection()
        applyColors()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refresh()
    }

    /// The tasks are only loaded where somebody sees them.
    override func viewWillAppear() {
        super.viewWillAppear()
        state.isUploadWindowOpen = true
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        state.isUploadWindowOpen = false
    }

    // MARK: - Section Setup

    private func setupUploadsSection() {
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        let title = NSTextField(labelWithString: "Uploads")
        title.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        title.textColor = RedesignTheme.textPrimary
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)

        uploadsCountPill.wantsLayer = true
        uploadsCountPill.layer?.cornerRadius = 8
        uploadsCountPill.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(uploadsCountPill)

        uploadsCountLabel.font = RedesignTheme.fontMicro
        uploadsCountLabel.textColor = RedesignTheme.secondaryOnGlass
        uploadsCountLabel.translatesAutoresizingMaskIntoConstraints = false
        uploadsCountPill.addSubview(uploadsCountLabel)

        dismissCompletedButton.isBordered = false
        dismissCompletedButton.title = "Abgeschlossene ausblenden"
        dismissCompletedButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        dismissCompletedButton.target = self
        dismissCompletedButton.action = #selector(dismissCompletedClicked)
        dismissCompletedButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(dismissCompletedButton)

        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 22),

            title.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            uploadsCountPill.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            uploadsCountPill.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            uploadsCountPill.heightAnchor.constraint(equalToConstant: 17),
            uploadsCountPill.trailingAnchor.constraint(lessThanOrEqualTo: dismissCompletedButton.leadingAnchor, constant: -8),

            uploadsCountLabel.leadingAnchor.constraint(equalTo: uploadsCountPill.leadingAnchor, constant: 6),
            uploadsCountLabel.trailingAnchor.constraint(equalTo: uploadsCountPill.trailingAnchor, constant: -6),
            uploadsCountLabel.centerYAnchor.constraint(equalTo: uploadsCountPill.centerYAnchor),

            dismissCompletedButton.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            dismissCompletedButton.centerYAnchor.constraint(equalTo: header.centerYAnchor)
        ])

        uploadsListStack.orientation = .vertical
        uploadsListStack.alignment = .leading
        uploadsListStack.spacing = 8
        uploadsListStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(uploadsListStack)
        uploadsListStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func setupDivider() {
        sectionDivider.wantsLayer = true
        sectionDivider.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(sectionDivider)
        NSLayoutConstraint.activate([
            sectionDivider.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            sectionDivider.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    private func setupActiveTasksSection() {
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        let title = NSTextField(labelWithString: "Aktive Server-Aufgaben")
        title.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        title.textColor = RedesignTheme.textPrimary
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)

        tasksCountPill.wantsLayer = true
        tasksCountPill.layer?.cornerRadius = 8
        tasksCountPill.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(tasksCountPill)

        tasksCountLabel.font = RedesignTheme.fontMicro
        tasksCountLabel.textColor = RedesignTheme.secondaryOnGlass
        tasksCountLabel.translatesAutoresizingMaskIntoConstraints = false
        tasksCountPill.addSubview(tasksCountLabel)

        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 22),

            title.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            tasksCountPill.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            tasksCountPill.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            tasksCountPill.heightAnchor.constraint(equalToConstant: 17),

            tasksCountLabel.leadingAnchor.constraint(equalTo: tasksCountPill.leadingAnchor, constant: 6),
            tasksCountLabel.trailingAnchor.constraint(equalTo: tasksCountPill.trailingAnchor, constant: -6),
            tasksCountLabel.centerYAnchor.constraint(equalTo: tasksCountPill.centerYAnchor)
        ])

        tasksListStack.orientation = .vertical
        tasksListStack.alignment = .leading
        tasksListStack.spacing = 7
        tasksListStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(tasksListStack)
        tasksListStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    // MARK: - Refresh

    /// Called by the top bar whenever uploads or tasks may have changed.
    func refresh() {
        guard isViewLoaded else { return }
        if state.activeUploads != shownUploads { showUploads(state.activeUploads) }
        if state.activeTasks != shownTasks { showTasks(state.activeTasks) }
    }

    private func showUploads(_ uploads: [UploadQueueItem]) {
        let isSameList = uploads.map { $0.id } == shownUploads?.map { $0.id }
        shownUploads = uploads
        uploadsCountLabel.setText(String(uploads.count))
        dismissCompletedButton.setIsHidden(!uploads.contains {
            switch $0.status {
            case .succeeded, .failed: return true
            case .uploading, .processing: return false
            }
        })
        if isSameList {
            for (row, item) in zip(uploadRows, uploads) { row.show(item) }
            return
        }

        clearStack(uploadsListStack)
        uploadRows = uploads.map { item in
            let row = PopoverUploadRowView()
            row.show(item)
            row.translatesAutoresizingMaskIntoConstraints = false
            uploadsListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: uploadsListStack.widthAnchor).isActive = true
            return row
        }
        if uploads.isEmpty {
            uploadsListStack.addArrangedSubview(makeMutedEmptyLabel("Keine laufenden Uploads."))
        }
    }

    private func showTasks(_ tasks: [PaperlessTask]) {
        shownTasks = tasks
        tasksCountLabel.setText(String(tasks.count))
        clearStack(tasksListStack)
        if tasks.isEmpty {
            tasksListStack.addArrangedSubview(makeMutedEmptyLabel("Keine aktiven Server-Aufgaben."))
        }
        for task in tasks {
            let row = PopoverTaskRowView(task: task)
            row.translatesAutoresizingMaskIntoConstraints = false
            tasksListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: tasksListStack.widthAnchor).isActive = true
        }
    }

    private func clearStack(_ stack: NSStackView) {
        for sub in stack.arrangedSubviews {
            stack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
    }

    private func makeMutedEmptyLabel(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = RedesignTheme.fontMeta
        lbl.textColor = RedesignTheme.secondaryOnGlass
        lbl.translatesAutoresizingMaskIntoConstraints = false
        return lbl
    }

    private func applyColors() {
        let appearance = view.effectiveAppearance
        uploadsCountPill.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        tasksCountPill.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        sectionDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        footerDivider.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        dismissCompletedButton.attributedTitle = NSAttributedString(
            string: "Abgeschlossene ausblenden",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: RedesignTheme.accentOnGlass
            ]
        )
    }

    // MARK: - Actions

    @objc private func dismissCompletedClicked() {
        state.dismissCompletedUploads()
    }

    @objc private func openTasksClicked() {
        onOpenTasks()
    }
}

// MARK: - Helper Subviews

private final class PopoverRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class PopoverFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class PopoverUploadRowView: NSView {
    private let fileNameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let progressBar = NSProgressIndicator()
    private var status: UploadQueueStatus = .uploading

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1

        fileNameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        fileNameLabel.textColor = RedesignTheme.textPrimary
        fileNameLabel.lineBreakMode = .byTruncatingMiddle
        fileNameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fileNameLabel)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.maximumNumberOfLines = 2
        // Any truncating mode would keep the text on one line; the cell shortens the second one.
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.cell?.truncatesLastVisibleLine = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 100
        progressBar.controlSize = .small
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressBar)

        NSLayoutConstraint.activate([
            fileNameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            fileNameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            fileNameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            progressBar.topAnchor.constraint(equalTo: fileNameLabel.bottomAnchor, constant: 6),
            progressBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            progressBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            statusLabel.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 5),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    func show(_ item: UploadQueueItem) {
        status = item.status
        fileNameLabel.setText(item.fileName)
        progressBar.doubleValue = min(100, max(0, item.progress * 100))
        statusLabel.toolTip = nil

        switch item.status {
        case .uploading:
            let pct = Int((min(1, max(0, item.progress)) * 100).rounded())
            statusLabel.stringValue = "Hochladen · \(pct) %"
            statusLabel.textColor = RedesignTheme.accentOnGlass
        case .processing:
            statusLabel.stringValue = "Verarbeitung …"
            statusLabel.textColor = RedesignTheme.accentOnGlass
        case .succeeded:
            statusLabel.stringValue = "Fertig"
            statusLabel.textColor = RedesignTheme.successOnGlass
            progressBar.doubleValue = 100
        case .failed(let message):
            statusLabel.stringValue = message.isEmpty ? "Upload fehlgeschlagen" : message
            statusLabel.toolTip = message
            statusLabel.textColor = RedesignTheme.dangerOnGlass
            progressBar.doubleValue = 0
        }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let isFailed: Bool
        if case .failed = status { isFailed = true } else { isFailed = false }
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isFailed ? RedesignTheme.dangerLens : RedesignTheme.bgSurface,
            for: appearance
        )
        layer?.borderColor = RedesignTheme.resolveCGColor(
            isFailed ? RedesignTheme.dangerBorder : RedesignTheme.borderSubtle,
            for: appearance
        )
    }
}

private final class PopoverTaskRowView: NSView {
    private static let taskTypeLabels: [String: String] = [
        "consume_file": "Dokument verarbeiten",
        "train_classifier": "Klassifizierer trainieren",
        "sanity_check": "Integritätsprüfung",
        "mail_fetch": "E-Mails abrufen",
        "llm_index": "KI-Index aktualisieren",
        "empty_trash": "Papierkorb leeren",
        "check_workflows": "Workflows prüfen",
        "bulk_update": "Dokumente aktualisieren",
        "reprocess_document": "Dokument neu verarbeiten",
        "build_share_link": "Freigabelink erstellen",
        "bulk_delete": "Dokumente löschen",
        "apply_ai_suggestions": "KI-Vorschläge anwenden"
    ]

    private let statusBadge = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let taskStatus: PaperlessTaskStatus

    init(task: PaperlessTask) {
        self.taskStatus = task.status
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1

        statusBadge.wantsLayer = true
        statusBadge.layer?.cornerRadius = 8
        statusBadge.layer?.borderWidth = 1
        statusBadge.setContentHuggingPriority(.required, for: .horizontal)
        statusBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusBadge)

        statusLabel.stringValue = task.status.displayLabel
        statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBadge.addSubview(statusLabel)

        let fallbackType: String
        if let display = task.taskTypeDisplay?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
            fallbackType = display
        } else {
            fallbackType = task.taskType
        }
        let typeLabel = Self.taskTypeLabels[task.taskType] ?? fallbackType
        let fileName = task.inputData?["filename"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? task.taskFileName?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let fn = fileName, !fn.isEmpty {
            nameLabel.stringValue = fn
            nameLabel.toolTip = "\(fn) (\(typeLabel))"
        } else {
            nameLabel.stringValue = typeLabel
            nameLabel.toolTip = typeLabel
        }
        nameLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        nameLabel.textColor = RedesignTheme.textPrimary
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),

            statusBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            statusBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusBadge.heightAnchor.constraint(equalToConstant: 19),

            statusLabel.leadingAnchor.constraint(equalTo: statusBadge.leadingAnchor, constant: 6),
            statusLabel.trailingAnchor.constraint(equalTo: statusBadge.trailingAnchor, constant: -6),
            statusLabel.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),

            nameLabel.leadingAnchor.constraint(equalTo: statusBadge.trailingAnchor, constant: 8),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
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
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)

        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        switch taskStatus {
        case .started:
            bg = RedesignTheme.lens
            border = RedesignTheme.accent.faded(0.30)
            fg = RedesignTheme.accentOnGlass
        case .pending:
            bg = RedesignTheme.bgSurfaceSubtle
            border = RedesignTheme.borderSubtle
            fg = RedesignTheme.secondaryOnGlass
        case .success:
            bg = RedesignTheme.successSoft
            border = RedesignTheme.successBorder
            fg = RedesignTheme.successOnGlass
        case .failure:
            bg = RedesignTheme.dangerLens
            border = RedesignTheme.dangerBorder
            fg = RedesignTheme.dangerOnGlass
        case .revoked:
            bg = RedesignTheme.warningSoft
            border = RedesignTheme.warningBorder
            fg = RedesignTheme.warningOnGlass
        }

        statusBadge.layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
        statusBadge.layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
        statusLabel.textColor = fg
    }
}
