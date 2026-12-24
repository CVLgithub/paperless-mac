import AppKit
import PaperlessCore
import UserNotifications

/// Tells with notifications of macOS what has become of uploads while another app is in front.
/// Used on the main thread only.
final class UploadNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let didChange = Notification.Name("de.cvl.paperless-mac.uploadNotifierDidChange")
    private static let isOnKey = "de.cvl.paperless-mac.uploadNotifications"

    private let state: AppState
    private let follower: UploadFollower
    private let center: UNUserNotificationCenter?
    private let open: (_ document: Int?) -> Void
    /// Uploads that are told by somebody else.
    private let isOther: (UUID) -> Bool
    /// The account the news belong to.
    private let account: () -> String?

    private(set) var isOn: Bool
    private(set) var permission = NoticePermission.unknown
    /// They are switched on, but nothing would ever be shown.
    var isBlocked: Bool { isOn && permission.isProblem }
    private var isAsking = false
    private var box = UploadNewsBox()
    private var delivery: DispatchWorkItem?
    /// Uploads that are followed or told already.
    private var seen: Set<UUID> = []

    /// - Parameters:
    ///   - isQuiet: For runs that make pictures. They neither ask the user nor keep a setting.
    ///   - open: Brings the app to the front, with a document if there is one.
    init(
        state: AppState, follower: UploadFollower, isQuiet: Bool, isOther: @escaping (UUID) -> Bool,
        account: @escaping () -> String?, open: @escaping (_ document: Int?) -> Void
    ) {
        self.state = state
        self.follower = follower
        self.isOther = isOther
        self.account = account
        self.open = open
        // Asking for it ends an app that is only a program without a bundle.
        let hasBundle = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
        center = hasBundle && !isQuiet ? .current() : nil
        isOn = center != nil && UserDefaults.standard.bool(forKey: Self.isOnKey)
        super.init()
        // Before the start of the app has ended, or the click that started it is lost.
        center?.delegate = self
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(stateDidChange), name: .paperlessStateDidChange, object: state)
        notifications.addObserver(self, selector: #selector(accountDidChange), name: .paperlessSessionDidChange, object: state)
        notifications.addObserver(self, selector: #selector(cameToFront), name: NSApplication.didBecomeActiveNotification, object: nil)
        updatePermission()
    }

    // MARK: - Setting

    /// macOS asks the user the first time it is switched on, and never before.
    func setOn(_ new: Bool) {
        isOn = new
        if center != nil { UserDefaults.standard.set(new, forKey: Self.isOnKey) }
        if new {
            // Only what comes from now on.
            seen.formUnion(state.activeUploads.map { $0.id })
            askForPermission()
        } else {
            forgetAll()
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// For the button next to the problem.
    func allow() {
        // Once turned off, macOS does not ask any more.
        guard permission != .denied else { return openSystemSettings() }
        askForPermission { [weak self] in
            if self?.permission == .missing { self?.openSystemSettings() }
        }
    }

    /// - Parameter completion: Runs if the answer comes while the user is still waiting for it.
    private func askForPermission(then completion: @escaping () -> Void = {}) {
        guard let center = center else { return }
        isAsking = true
        if permission != .allowed, permission != .denied { show(.asking) }
        center.requestAuthorization(options: [.alert]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let isWaiting = self.isAsking
                self.isAsking = false
                // Without a permission there may be an error or just a no. What counts is what macOS says afterwards.
                self.updatePermission { if isWaiting { completion() } }
            }
        }
        // The question of macOS goes away without an answer if nobody clicks it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self, self.isAsking else { return }
            self.isAsking = false
            self.updatePermission()
        }
    }

    private func updatePermission(then completion: @escaping () -> Void = {}) {
        center?.getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.show(NoticePermission(
                    isAllowed: status == .authorized || status == .provisional, isDenied: status == .denied,
                    isAsking: self.isAsking
                ))
                completion()
            }
        }
    }

    private func show(_ new: NoticePermission) {
        guard new != permission else { return }
        permission = new
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - News

    @objc private func stateDidChange() {
        guard isOn else { return }
        for upload in state.activeUploads where !seen.contains(upload.id) && !isOther(upload.id) {
            switch upload.status {
            case .failed(let reason):
                seen.insert(upload.id)
                add(.problem(name: upload.fileName, reason: reason))
            case .succeeded:
                // It has arrived, but there is no document yet.
                guard let task = upload.taskId else { continue }
                seen.insert(upload.id)
                let name = upload.fileName
                guard !task.isEmpty else { continue }
                follower.follow(task) { [weak self] outcome in
                    switch outcome {
                    case .done(let document): self?.add(.ready(name: name, document: document))
                    case .rejected(let reason): self?.add(.problem(name: name, reason: reason))
                    case .accountLeft, .unknown: break
                    }
                }
            case .uploading, .processing:
                break
            }
        }
    }

    /// Whoever is in the app sees it there.
    func add(_ news: UploadNews) {
        guard isOn, !NSApp.isActive else { return }
        box.add(news, at: ProcessInfo.processInfo.systemUptime)
        deliverSoon()
    }

    private func deliverSoon() {
        delivery?.cancel()
        delivery = nil
        guard let pause = box.pause(at: ProcessInfo.processInfo.systemUptime) else { return }
        let job = DispatchWorkItem { [weak self] in self?.deliver() }
        delivery = job
        DispatchQueue.main.asyncAfter(deadline: .now() + pause, execute: job)
    }

    private func deliver() {
        for notice in box.notices(at: ProcessInfo.processInfo.systemUptime) {
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            var info: [String: Any] = [:]
            info["account"] = account()
            info["document"] = notice.document
            content.userInfo = info
            // Takes the place of the one before.
            center?.add(UNNotificationRequest(identifier: Self.identifier(notice.kind), content: content, trigger: nil))
        }
        deliverSoon()
    }

    private static func identifier(_ kind: UploadNotice.Kind) -> String { "de.cvl.paperless-mac.upload.\(kind.rawValue)" }

    private func forgetAll() {
        delivery?.cancel()
        delivery = nil
        box.clear()
        center?.removeDeliveredNotifications(withIdentifiers: UploadNotice.Kind.allCases.map(Self.identifier))
    }

    @objc private func cameToFront() {
        forgetAll()
        updatePermission()
    }

    /// They name documents of the account that was left.
    @objc private func accountDidChange() {
        forgetAll()
        seen = []
    }

    // MARK: - Clicks

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let document = info["document"] as? Int, account = info["account"] as? String
        DispatchQueue.main.async {
            // The same number is another document in another account.
            self.open(account != nil && account == self.account() ? document : nil)
            completionHandler()
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // The user has just come back.
        completionHandler([])
    }
}
