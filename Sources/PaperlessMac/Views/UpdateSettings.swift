import AppKit

/// The section "Updates" of the settings.
final class UpdateSettings: NSObject {
    static let title = "Updates"

    private let updater = AppUpdater.shared
    private let checkButton = PillTextButton(title: "Jetzt suchen", primary: false)
    private let checkSwitch = NSSwitch()
    private let installSwitch = NSSwitch()
    private let stateRow: SettingsRowView
    private let checkRow: SettingsRowView
    private let installRow: SettingsRowView
    var rows: [SettingsRowView] { [stateRow, checkRow, installRow] }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    override init() {
        stateRow = SettingsRowView(icon: .refresh, title: "Neue Version", subtitle: " ", accessories: [checkButton])
        checkRow = SettingsRowView(
            icon: .clock, title: "Automatisch suchen", subtitle: "Einmal am Tag bei GitHub", accessories: [checkSwitch]
        )
        installRow = SettingsRowView(
            icon: .checkCircle, title: "Automatisch installieren",
            subtitle: "Ohne Nachfrage, sobald du Paperless beendest", accessories: [installSwitch]
        )
        super.init()
        connect(checkButton, #selector(checkClicked), "Jetzt nach Updates suchen")
        connect(checkSwitch, #selector(checkSwitched), "Automatisch nach Updates suchen")
        connect(installSwitch, #selector(installSwitched), "Updates automatisch installieren")
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: AppUpdater.didChange, object: updater
        )
        refresh()
    }

    private func connect(_ control: NSControl, _ action: Selector, _ label: String) {
        control.target = self
        control.action = action
        control.setAccessibilityLabel(label)
    }

    @objc func refresh() {
        let isAvailable = updater.isAvailable, checks = updater.checksByItself
        checkSwitch.state = checks ? .on : .off
        installSwitch.state = checks && updater.installsByItself ? .on : .off
        checkButton.isEnabled = isAvailable
        checkSwitch.isEnabled = isAvailable
        installSwitch.isEnabled = checks
        checkRow.isEnabled = isAvailable
        installRow.isEnabled = checks
        stateRow.update(title: "Neue Version", subtitle: stateText)
    }

    private var stateText: String {
        guard updater.isAvailable else { return "Hier nicht verfügbar" }
        guard let date = updater.lastCheck else { return "Noch nicht gesucht" }
        return "Zuletzt gesucht: \(Self.dateFormatter.string(from: date))"
    }

    @objc private func checkClicked() { updater.check() }
    @objc private func checkSwitched() { updater.checksByItself = checkSwitch.state == .on }
    @objc private func installSwitched() { updater.installsByItself = installSwitch.state == .on }
}
