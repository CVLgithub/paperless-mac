import AppKit
import PaperlessCore

/// The item at the right of the menu bar: how many documents wait in the inbox, what is next today, and
/// a place to drop files on. It is there without the window too.
final class StatusItemController: NSObject, NSMenuDelegate, NSWindowDelegate, NSDraggingDestination {
    private enum Action: Equatable {
        case page(SidebarDestination)
        case document(Int)
        case event(StudiumEvent)
        case upload, search, refresh, window, login, quit
    }

    /// One line of the menu. The menu is only built again if one of them has changed.
    private struct Row: Equatable {
        var title: String
        /// Without one the line only tells something.
        var action: Action?
        var icon: VectorIcons.Name?
        var isIndented = false
        var children: [Row] = []
    }

    private let state: AppState
    private unowned let window: MainWindowController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu(title: "Paperless")
    private var feed: MenuBarFeed!
    private var shownGroups: [[Row]]?
    private var isMenuOpen = false
    /// Read once per drag, as in the window.
    private var draggedFiles: [URL] = []

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    init(state: AppState, window: MainWindowController) {
        self.state = state
        self.window = window
        super.init()

        statusItem.autosaveName = "de.cvl.paperless-mac.menubar"
        menu.delegate = self
        statusItem.menu = menu
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            // The window of the button hands everything about drags on to its delegate.
            button.window?.registerForDraggedTypes([.fileURL])
            button.window?.delegate = self
        }
        feed = MenuBarFeed(state: state) { [weak self] in self?.update() }
        update()
    }

    deinit {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    // MARK: - Icon

    private var uploadProgress: [Double] {
        state.activeUploads.compactMap { upload in
            switch upload.status {
            case .uploading, .processing: return upload.progress
            case .succeeded, .failed: return nil
            }
        }
    }

    private func update() {
        updateButton()
        if isMenuOpen { showCurrentRows() }
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let count = state.isSessionExpired ? 0 : state.inboxCount
        let badge = MenuBarContent.badge(inboxCount: count)
        if button.title != badge { button.title = badge }

        let share = MenuBarContent.uploadShare(progress: uploadProgress)
        let image = share.map(Self.ring) ?? VectorIcons.icon(state.isSessionExpired ? .warning : .document, size: 17, template: true)
        if button.image !== image { button.image = image }

        var words = ["Paperless", MenuBarContent.inboxTitle(count: count)]
        if state.isSessionExpired { words = ["Paperless", "Anmeldung abgelaufen"] }
        if let upload = MenuBarContent.uploadTitle(progress: uploadProgress) { words.append(upload) }
        let text = words.joined(separator: ", ")
        if button.toolTip != text {
            button.toolTip = text
            button.setAccessibilityLabel(text)
        }
    }

    private static var rings: [Int: NSImage] = [:]

    /// A circle that fills up, in steps nobody can tell apart.
    private static func ring(_ share: Double) -> NSImage {
        let step = Int((share * 24).rounded())
        if let known = rings[step] { return known }
        let image = NSImage(size: NSSize(width: 17, height: 17), flipped: false) { bounds in
            let center = NSPoint(x: bounds.midX, y: bounds.midY), radius = bounds.width / 2 - 2
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2
            NSColor.black.withAlphaComponent(0.25).setStroke()
            track.stroke()
            let done = NSBezierPath()
            done.appendArc(
                withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * CGFloat(step) / 24, clockwise: true
            )
            done.lineWidth = 2
            done.lineCapStyle = .round
            NSColor.black.setStroke()
            if step > 0 { done.stroke() }
            return true
        }
        image.isTemplate = true
        rings[step] = image
        return image
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) { showCurrentRows() }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        feed.refresh(.menuOpened)
    }

    func menuDidClose(_ menu: NSMenu) { isMenuOpen = false }

    private func showCurrentRows() {
        let groups = makeGroups(now: Date())
        guard groups != shownGroups else { return }
        shownGroups = groups
        menu.removeAllItems()
        menu.add(groups.map { $0.map(makeItem) })
    }

    private func makeItem(_ row: Row) -> NSMenuItem {
        let item: NSMenuItem
        if !row.children.isEmpty {
            item = NSMenuItem(submenu: NSMenu(title: row.title, groups: [row.children.map(makeItem)]))
        } else if let action = row.action {
            item = CommandItem(row.title, when: { [weak self] in self?.canPerform(action) == true }, run: { [weak self] in
                self?.perform(action)
            })
        } else {
            item = .note(row.title)
        }
        if let icon = row.icon { item.image = VectorIcons.icon(icon, size: 15, template: true) }
        if row.isIndented { item.indentationLevel = 1 }
        return item
    }

    private func makeGroups(now: Date) -> [[Row]] {
        let app = [
            Row(title: "Paperless öffnen", action: .window, icon: .home),
            Row(title: "Einstellungen…", action: .page(.settings), icon: .settings),
            Row(title: "Paperless beenden", action: .quit)
        ]
        guard state.isDemoMode || state.session != nil else {
            return [[Row(title: "Mit Server verbinden…", action: .login, icon: .server)], app]
        }
        guard !state.isSessionExpired else {
            return [[Row(title: "Anmeldung abgelaufen. Neu anmelden…", action: .login, icon: .lock)], app]
        }
        return [
            state.isDemoMode ? [Row(title: "Demo-Ansicht mit erfundenen Daten", icon: .demo)] : [],
            makeUploadRows(), makeInboxRows(), makeEventRows(now: now), makeOpenPointRows(), makeActionRows(),
            makeRefreshRows(), app
        ]
    }

    private func makeUploadRows() -> [Row] {
        let failed = state.activeUploads.filter { upload in
            if case .failed = upload.status { return true }
            return false
        }.count
        return [
            MenuBarContent.uploadTitle(progress: uploadProgress).map { Row(title: $0, icon: .upload) },
            MenuBarContent.failedUploadTitle(count: failed).map { Row(title: $0, action: .window, icon: .warning) }
        ].compactMap { $0 }
    }

    private func makeInboxRows() -> [Row] {
        let count = state.inboxCount
        let documents = count > 0 ? feed.inbox : []
        return [Row(title: MenuBarContent.inboxTitle(count: count), action: .page(.inbox), icon: .inbox)] + documents.map {
            Row(title: MenuBarContent.shortened($0.displayTitle), action: .document($0.id), isIndented: true)
        }
    }

    private func makeEventRows(now: Date) -> [Row] {
        guard let schedule = MenuBarContent.schedule(events: feed.events, now: now) else { return [] }
        var rows = [Row(title: schedule.heading, icon: .calendar)] + schedule.events.map {
            Row(title: MenuBarContent.eventTitle($0, now: now), action: .event($0), isIndented: true)
        }
        if schedule.more > 0 {
            rows.append(Row(title: "\(schedule.more) weitere…", action: .page(.studiumCalendar), isIndented: true))
        }
        return rows
    }

    private func makeOpenPointRows() -> [Row] {
        MenuBarContent.openPoints(
            failedTasks: state.taskCounts.needsAttention, problems: state.studiumDocumentProblemCount,
            pendingEvents: state.studiumPendingEventCount
        ).map { point in
            switch point {
            case .tasks: return Row(title: point.title, action: .page(.tasks), icon: .warning)
            case .problems, .pendingEvents: return Row(title: point.title, action: .page(.studiumProblems), icon: .info)
            }
        }
    }

    private func makeActionRows() -> [Row] {
        let recent = state.recentDocuments.map {
            Row(title: MenuBarContent.shortened($0.title), action: .document($0.id))
        }
        return [
            Row(title: "Dokumente hochladen…", action: .upload, icon: .upload),
            Row(title: "Suchen…", action: .search, icon: .search)
        ] + (recent.isEmpty ? [] : [Row(title: "Zuletzt geöffnet", icon: .clock, children: recent)])
    }

    private func makeRefreshRows() -> [Row] {
        let time = feed.lastAnswer.map { " (Stand \(Self.time.string(from: $0)))" } ?? ""
        let refresh = Row(title: "Aktualisieren\(state.isDemoMode ? "" : time)", action: .refresh, icon: .refresh)
        return feed.isReachable ? [refresh] : [Row(title: "Server nicht erreichbar", icon: .warning), refresh]
    }

    // MARK: - Actions

    /// While a dialog in the window waits for an answer, nothing else may be opened there.
    private func canPerform(_ action: Action) -> Bool {
        switch action {
        case .refresh, .window, .quit: return true
        case .page, .document, .event, .upload, .search, .login: return !window.isBlocked
        }
    }

    private func perform(_ action: Action) {
        switch action {
        case .page(let destination):
            window.go(to: destination)
        case .document(let id):
            window.openDocument(id: id)
        case .event(let event):
            window.showCalendar(on: StudiumLogic.eventDate(event), selecting: event.id)
        case .upload:
            window.bringToFront()
            window.presentUploadDialog()
        case .search:
            window.bringToFront()
            window.focusSearchField()
        case .refresh:
            feed.refresh(.demanded)
        case .window:
            window.bringToFront()
        case .login:
            window.bringToFront()
            if !window.isBlocked { window.presentLoginSheet(showsCancel: true) }
        case .quit:
            // There may be a question to answer before.
            NSApp.activate(ignoringOtherApps: true)
            NSApp.terminate(nil)
        }
    }

    // MARK: - Dropping Files

    /// Also while a dialog is open: then they wait, or go into the one for uploads.
    private var mayDropFiles: Bool { (state.isDemoMode || state.session != nil) && !state.isSessionExpired }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedFiles = mayDropFiles ? FileDropOverlayView.extractDroppableFileURLs(from: sender) : []
        statusItem.button?.highlight(!draggedFiles.isEmpty)
        return draggedFiles.isEmpty ? [] : .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggedFiles.isEmpty ? [] : .copy }

    func draggingExited(_ sender: NSDraggingInfo?) { endDrag() }
    func draggingEnded(_ sender: NSDraggingInfo) { endDrag() }

    private func endDrag() {
        draggedFiles = []
        statusItem.button?.highlight(false)
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = draggedFiles
        endDrag()
        guard !files.isEmpty, mayDropFiles else { return false }
        // The drag has to be over before a dialog opens.
        DispatchQueue.main.async { [weak self] in
            self?.window.bringToFront()
            self?.window.importer.receive(files)
        }
        return true
    }

    // MARK: - Checks in the Demo

    /// The lines as they would be shown now, with a "-" between the groups.
    var demoLines: [String] {
        menuNeedsUpdate(menu)
        return menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
    }

    var demoMenu: NSMenu { menu }
    var demoButton: NSStatusBarButton? { statusItem.button }
    var acceptsFiles: Bool { statusItem.button?.window?.delegate === self }
}
