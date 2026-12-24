import AppKit
import PaperlessCore

/// The section "Automatisch hochladen" of the settings: which folder is watched, what happens to its files, how it
/// stands, and whether macOS tells about uploads.
final class AutomaticUploadSettings: NSObject {
    static let title = "Automatisch hochladen"

    private let state: AppState
    private let folder: FolderWatchService
    private let notifier: UploadNotifier

    private let watchSwitch = NSSwitch()
    private let folderButton = PillTextButton(title: "Wählen…", primary: false)
    private let tagsButton = PillTextButton(title: "Auswählen…", primary: false)
    private let afterwardsControl = PillSegmentedControl<WatchSettings.Afterwards>(accessibilityLabel: "Dateien danach")
    private let permissionButton = PillTextButton(title: "Erlauben…", primary: false)
    private let noticeSwitch = NSSwitch()
    private let openButton = PillTextButton(title: "Öffnen", primary: false)

    private let watchRow: SettingsRowView
    private let folderRow: SettingsRowView
    private let tagsRow: SettingsRowView
    private let afterwardsRow: SettingsRowView
    private let noticeRow: SettingsRowView
    private let lastRow: SettingsRowView
    let footer = NSTextField(wrappingLabelWithString: "")
    var rows: [SettingsRowView] { [watchRow, folderRow, tagsRow, afterwardsRow, lastRow, noticeRow] }

    private let tagsPopover = FilterPopover()
    /// A folder is being picked or looked at, or the user is asked about it.
    private var isAsking = false

    init(state: AppState, uploads: AutomaticUploads) {
        self.state = state
        folder = uploads.folder
        notifier = uploads.notifier
        watchRow = SettingsRowView(icon: .upload, title: "Ordner überwachen", subtitle: " ", accessories: [watchSwitch])
        folderRow = SettingsRowView(icon: .folder, title: "Ordner", subtitle: " ", accessories: [folderButton])
        tagsRow = SettingsRowView(icon: .tag, title: "Tags", subtitle: " ", accessories: [tagsButton])
        afterwardsRow = SettingsRowView(icon: .files, title: "Danach", subtitle: " ", accessories: [afterwardsControl])
        lastRow = SettingsRowView(icon: .clock, title: "Zuletzt", subtitle: " ", accessories: [openButton])
        noticeRow = SettingsRowView(icon: .bell, title: "Mitteilungen", subtitle: " ", accessories: [permissionButton, noticeSwitch])
        super.init()

        connect(watchSwitch, #selector(watchClicked), "Ordner überwachen")
        connect(folderButton, #selector(folderClicked), "Ordner wählen")
        connect(tagsButton, #selector(tagsClicked), "Tags für neue Dateien auswählen")
        connect(openButton, #selector(openClicked), "Letztes Dokument öffnen")
        connect(permissionButton, #selector(permissionClicked), "Mitteilungen in den Systemeinstellungen erlauben")
        connect(noticeSwitch, #selector(noticeClicked), "Mitteilungen")
        afterwardsControl.onSelect = { [weak self] in self?.folder.setAfterwards($0) }
        footer.font = RedesignTheme.fontMeta
        footer.textColor = RedesignTheme.textSecondary

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh), name: FolderWatchService.didChange, object: folder)
        center.addObserver(self, selector: #selector(refresh), name: UploadNotifier.didChange, object: notifier)
        refresh()
    }

    private func connect(_ control: NSControl, _ action: Selector, _ label: String) {
        control.target = self
        control.action = action
        control.setAccessibilityLabel(label)
    }

    private var window: NSWindow? { footer.window }

    // MARK: - State

    @objc func refresh() {
        let settings = folder.memory.settings, status = folder.status
        let isReady = status != .noAccount
        let mayUpload = state.hasPermission("add_document")
        watchSwitch.state = settings.isOn ? .on : .off
        watchSwitch.isEnabled = isReady && (settings.isOn || mayUpload) && !isAsking
        let statusText = isReady && !settings.isOn && !mayUpload ? ImportText.notAllowed : WatchText.status(status)
        update(watchRow, "Ordner überwachen", statusText, isProblem: status.isProblem)

        for control in [folderButton, tagsButton] { control.isEnabled = isReady && !isAsking }
        for row in [folderRow, tagsRow, afterwardsRow] { row.isEnabled = isReady }
        update(folderRow, "Ordner", settings.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Noch keiner gewählt")
        folderButton.setTitle(settings.folder == nil ? "Wählen…" : "Ändern…")
        let names = settings.tags.compactMap { id in state.tags.first { $0.id == id }?.name }
        update(tagsRow, "Tags", names.isEmpty ? "Neue Dokumente bekommen keine" : names.joined(separator: ", "))
        afterwardsControl.update(
            segments: [
                .init(value: .move, title: "Verschieben"),
                .init(value: .keep, title: "Liegen lassen")
            ],
            selected: settings.afterwards
        )
        update(
            afterwardsRow, "Danach",
            settings.afterwards == .move
                ? "Fertige Dateien kommen in den Unterordner „\(FolderMove.folderName)“" : "Fertige Dateien bleiben, wo sie sind"
        )

        let last = folder.memory.lastRecord
        lastRow.setIsHidden(last == nil)
        if let last = last {
            update(lastRow, last.file.name, WatchText.last(last), isProblem: WatchText.problem(last) != nil)
            openButton.setIsHidden(lastDocument == nil)
        }

        noticeSwitch.state = notifier.isOn ? .on : .off
        permissionButton.setIsHidden(!(notifier.isOn && notifier.isDenied))
        update(
            noticeRow, "Mitteilungen",
            notifier.isOn && notifier.isDenied
                ? "In den Systemeinstellungen ausgeschaltet" : "Wenn ein Upload fertig ist oder nicht klappt, während du woanders bist",
            isProblem: notifier.isOn && notifier.isDenied
        )
        footer.setText(folder.isDemo
            ? "In der Demo-Ansicht verlässt keine Datei deinen Mac, und alle bleiben, wo sie sind."
            : "Paperless muss dafür laufen. Unterordner und noch laufende Downloads werden ausgelassen. Gelöscht wird nie etwas.")
    }

    private func update(_ row: SettingsRowView, _ title: String, _ subtitle: String, isProblem: Bool = false) {
        row.update(title: title, subtitle: subtitle, isProblem: isProblem)
        // There may be no room for all of it.
        row.toolTip = subtitle
    }

    private var lastDocument: Int? {
        if case .done(let document)? = folder.memory.lastRecord?.state { return document }
        return nil
    }

    // MARK: - Folder

    @objc private func watchClicked() {
        guard watchSwitch.state == .on else { return folder.switchOff() }
        if let path = folder.memory.settings.folder { watch(path) } else { pickFolder(startsWatching: true) }
    }

    @objc private func folderClicked() {
        // Whoever changes the folder while it is watched wants the new one to be watched.
        pickFolder(startsWatching: folder.memory.settings.isOn)
    }

    private func pickFolder(startsWatching: Bool) {
        guard !isAsking, let window = window else { return refresh() }
        isAsking = true
        refresh()
        let panel = NSOpenPanel()
        panel.message = "Welchen Ordner soll Paperless überwachen?"
        panel.prompt = "Auswählen"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if let path = folder.memory.settings.folder { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return }
            self.isAsking = false
            self.refresh()
            guard response == .OK, let path = panel.url?.path else { return }
            // The panel has to be gone before the next question.
            DispatchQueue.main.async { if startsWatching { self.watch(path) } else { self.choose(path) } }
        }
    }

    private func choose(_ path: String) {
        examine(path) { self.folder.choose($0) }
    }

    /// What is in the folder already is only uploaded after asking.
    func watch(_ path: String) {
        examine(path) { offer in
            guard offer.count > 0 else { return self.folder.switchOn(offer, uploadsExisting: false) }
            let text = WatchText.existingFiles(offer.count)
            self.isAsking = true
            self.refresh()
            ConfirmDialog.ask(ConfirmDialog.Question(
                title: text.title, message: text.message, confirmTitle: "Nur neue Dateien",
                sideTitle: text.all, icon: .folder
            ), in: self.window) { answer in
                self.isAsking = false
                switch answer {
                case .confirm: self.folder.switchOn(offer, uploadsExisting: false)
                case .side: self.folder.switchOn(offer, uploadsExisting: true)
                case .cancel: break
                }
                self.refresh()
            }
        }
    }

    private func examine(_ path: String, completion: @escaping (FolderWatchService.Offer) -> Void) {
        guard !isAsking else { return }
        isAsking = true
        refresh()
        folder.examine(path) { result in
            self.isAsking = false
            self.refresh()
            switch result {
            case .ready(let offer)?:
                completion(offer)
            case .missing?:
                ConfirmDialog.tell(
                    "Ordner nicht gefunden", message: "Wähle einen anderen Ordner oder schließe das Laufwerk an.",
                    icon: .warning, in: self.window
                )
            case .closed?:
                ConfirmDialog.tell(
                    "Kein Zugriff auf den Ordner",
                    message: "Erlaube ihn in den Systemeinstellungen beim Datenschutz unter „Dateien und Ordner“ "
                        + "oder wähle einen anderen Ordner.",
                    icon: .warning, in: self.window
                )
            case nil:
                break
            }
        }
    }

    // MARK: - Tags

    @objc private func tagsClicked() {
        tagsPopover.toggle(from: tagsButton) {
            FilterListController(options: FilterListController.Options(
                entries: ChoiceEntry.sorted(state.tags.map { ChoiceEntry(id: $0.id, title: $0.name, color: $0.color) }),
                searchPlaceholder: "Tags suchen", canExclude: false, matchesAny: nil,
                state: { [weak self] in self?.folder.memory.settings.tags.contains($0) == true ? .active : .normal },
                onToggle: { [weak self] id, _ in self?.toggleTag(id) },
                onClear: { [weak self] in self?.folder.setTags([]) },
                onMatchesAny: { _ in }
            ))
        }
    }

    private func toggleTag(_ id: Int) {
        var tags = folder.memory.settings.tags
        if let index = tags.firstIndex(of: id) { tags.remove(at: index) } else { tags.append(id) }
        folder.setTags(tags)
    }

    // MARK: - Notifications

    @objc private func noticeClicked() { notifier.setOn(noticeSwitch.state == .on) }
    @objc private func permissionClicked() { notifier.openSystemSettings() }

    @objc private func openClicked() {
        if let document = lastDocument { state.openDocumentDetail(byID: document) }
    }
}
