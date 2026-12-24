import AppKit
import PaperlessCore

/// Saves the selection: asks how, then where, shows how far it is and offers the result in the Finder.
final class SelectionDownloadDialogController: DialogController {
    private enum Form: Int {
        case archive, files
    }

    private let state: AppState
    private let documents: [PaperlessDocument]
    private let form = ChoiceButton(style: .pill, placeholder: "", allowsEmpty: false, accessibilityLabel: "Sichern als")
    private let content = ChoiceButton(style: .pill, placeholder: "", allowsEmpty: false, accessibilityLabel: "Fassung")
    private let hint: NSTextField
    private let bar = NSProgressIndicator()
    private let progressLabel = NSTextField(labelWithString: "")
    private let progress = NSStackView()
    private var download: SelectionDownload?
    /// Set when everything is over.
    private var files: [URL]?

    @discardableResult
    static func open(_ documents: [PaperlessDocument], state: AppState, in host: NSWindow?) -> SelectionDownloadDialogController {
        let dialog = SelectionDownloadDialogController(documents: documents, state: state)
        dialog.present(from: host) { [weak dialog] in dialog?.download?.cancel() }
        return dialog
    }

    private init(documents: [PaperlessDocument], state: AppState) {
        self.state = state
        self.documents = documents
        let width: CGFloat = 440
        hint = DialogView.hint("", width: width - 2 * DialogMetrics.wide)
        super.init(
            title: "\(DocumentText.count(documents.count)) herunterladen", confirmTitle: "Sichern…", width: width, icon: .exportFile
        )
        pick(.archive, .archive)
        form.onSelect = { [weak self] _ in self?.showHint() }
        content.onSelect = { [weak self] _ in self?.showHint() }

        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.setAccessibilityLabel("Fortschritt")
        progressLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        progressLabel.textColor = RedesignTheme.secondaryOnGlass
        progressLabel.lineBreakMode = .byTruncatingMiddle
        progressLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        progress.orientation = .vertical
        progress.alignment = .leading
        progress.spacing = 6
        progress.addArrangedSubview(progressLabel)
        progress.addArrangedSubview(bar)
        for part in [progressLabel, bar] { part.widthAnchor.constraint(equalTo: progress.widthAnchor).isActive = true }
        progress.isHidden = true

        dialog.add(DialogView.columns([DialogView.labeled("Sichern als", form), DialogView.labeled("Fassung", content)]))
        dialog.add(hint)
        dialog.add(progress)
        showHint()
        // Whoever signs out has nothing to save any more.
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionDidChange), name: .paperlessSessionDidChange, object: state
        )
    }

    required init?(coder: NSCoder) { fatalError() }

    private func pick(_ pickedForm: Form, _ pickedContent: DownloadContent) {
        form.show([
            ChoiceEntry(id: Form.archive.rawValue, title: "Eine ZIP-Datei"),
            ChoiceEntry(id: Form.files.rawValue, title: "Einzelne Dateien")
        ], selectedID: pickedForm.rawValue)
        let all = DownloadContent.allCases
        content.show(
            all.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.title) }, selectedID: all.firstIndex(of: pickedContent)
        )
    }

    private var pickedForm: Form { form.selectedID.flatMap { Form(rawValue: $0) } ?? .archive }
    private var pickedContent: DownloadContent {
        let all = DownloadContent.allCases
        return content.selectedID.flatMap { all.indices.contains($0) ? all[$0] : nil } ?? .archive
    }

    private func showHint() {
        var texts: [String] = []
        if pickedForm == .files { texts.append("Du wählst einen Ordner. Dateien, die schon darin liegen, bleiben, wie sie sind.") }
        if pickedContent == .archive { texts.append("Gibt es keine Archivfassung, bekommst du die Originaldatei.") }
        hint.setText(texts.joined(separator: " "))
        hint.setIsHidden(texts.isEmpty)
        fitHeight()
    }

    // MARK: - Where

    override func confirm() {
        if let files = files {
            closeDialog()
            NSWorkspace.shared.activateFileViewerSelecting(files)
            return
        }
        guard download == nil, let window = window, window.attachedSheet == nil else { return }
        showError(nil)
        switch pickedForm {
        case .archive: askForFile(in: window)
        case .files: askForFolder(in: window)
        }
    }

    private func askForFile(in window: NSWindow) {
        let panel = NSSavePanel()
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = SelectionDownloadText.archiveName(day: day.string(from: Date()))
        panel.allowedFileTypes = ["zip"]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let place = panel.url else { return }
            self?.start { $0.saveArchive(to: place) }
        }
    }

    private func askForFolder(in window: NSWindow) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Hier sichern"
        panel.message = "In welchen Ordner sollen \(documents.count == 1 ? "die Datei" : "die Dateien")?"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            self?.start { $0.saveFiles(in: folder) }
        }
    }

    // MARK: - Running

    private func start(_ begin: (SelectionDownload) -> Void) {
        guard isShown, download == nil else { return }
        let download = SelectionDownload(documents: documents, content: pickedContent, state: state)
        self.download = download
        download.onStep = { [weak self] in self?.show($0) }
        download.onEnd = { [weak self] in self?.finish($0, files: $1, problem: $2) }
        for choice in [form, content] { choice.isEnabled = false }
        dialog.confirmButton.isEnabled = false
        hint.setIsHidden(true)
        progress.setIsHidden(false)
        fitHeight()
        begin(download)
    }

    private func show(_ step: SelectionDownload.Step) {
        switch step {
        case .waiting(let text):
            progressLabel.setText(text)
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        case .running(let text, let fraction):
            progressLabel.setText(text)
            bar.stopAnimation(nil)
            bar.isIndeterminate = false
            bar.doubleValue = fraction
        }
    }

    private func finish(_ result: SelectionDownloadResult, files: [URL], problem: String?) {
        download = nil
        guard isShown else { return }
        bar.stopAnimation(nil)
        progress.setIsHidden(true)
        dialog.confirmButton.isEnabled = true
        if files.isEmpty {
            // Nothing is there: another try with other choices is possible.
            for choice in [form, content] { choice.isEnabled = true }
            showHint()
            if let problem = problem { showError(problem) } else if !result.isCancelled { showError(result.message) }
            return
        }
        self.files = files
        dialog.body.setIsHidden(true)
        dialog.showMessage(problem == nil ? result.message : "")
        dialog.confirmButton.setTitle("Im Finder zeigen")
        dialog.cancelButton.setTitle("Fertig")
        showError(problem.map { "\(result.message) \($0)" })
    }

    /// The first time only the download ends, the next time the dialog.
    override func cancel() {
        if let download = download { download.cancel() } else { closeDialog() }
    }

    @objc private func sessionDidChange() {
        if let window = window, let panel = window.attachedSheet { window.endSheet(panel, returnCode: .cancel) }
        closeDialog()
    }

    // MARK: - Demo

    func startForDemo(at place: URL, asFiles: Bool, content picked: DownloadContent) {
        pick(asFiles ? .files : .archive, picked)
        start { asFiles ? $0.saveFiles(in: place) : $0.saveArchive(to: place) }
    }

    var demoFiles: [URL]? { files }
}
