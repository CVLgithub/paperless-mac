import AppKit
import Sparkle

/// Looks for new versions on GitHub and puts them in place of this one. Sparkle does the work and shows its own
/// windows; where it looks and which key it trusts is in the Info.plist (see scripts/package_app.sh).
final class AppUpdater: NSObject {
    static let shared = AppUpdater()
    static let didChange = Notification.Name("de.cvl.paperless-mac.updaterDidChange")

    /// There is none when the app runs without its bundle, as in tests and demo pictures.
    private var controller: SPUStandardUpdaterController?

    var isAvailable: Bool { controller != nil }
    var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }

    var checksByItself: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            tellChange()
        }
    }

    var installsByItself: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set {
            controller?.updater.automaticallyDownloadsUpdates = newValue
            tellChange()
        }
    }

    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let new = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        do {
            try new.updater.start()
            controller = new
        } catch {
            NSLog("Updates sind nicht verfügbar: %@", error.localizedDescription)
        }
        tellChange()
    }

    /// Also brings a window about an update back to the front.
    func check() { controller?.updater.checkForUpdates() }

    private func tellChange() { NotificationCenter.default.post(name: Self.didChange, object: self) }
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        tellChange()
    }
}
