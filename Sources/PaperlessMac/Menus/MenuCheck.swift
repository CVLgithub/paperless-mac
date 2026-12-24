import AppKit
import PaperlessCore

/// The menus in the demo, with invented data only: every command is there once, knows when it can do
/// something, and does it; and the item in the menu bar brings the closed window back.
extension MainWindowController {
    func checkMenus(outputDirectory: URL, completion: @escaping (Bool) -> Void) {
        guard let window = window, let bar = NSApp.mainMenu else {
            print("Menus: WRONG (there are none)")
            return completion(false)
        }
        var failures: [String] = []
        var statusItem: StatusItemController?
        var wantedEvent = "", opened: [PaperlessDocument] = []

        func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
            if !isRight { failures.append("\(name) \(detail())") }
        }
        /// As the menu looks when it opens.
        func open(_ menu: NSMenu) {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
        }
        func item(_ path: String...) -> NSMenuItem? {
            var menu: NSMenu? = bar, found: NSMenuItem?
            for title in path {
                if let menu = menu { open(menu) }
                found = menu?.items.first { ($0.submenu?.title ?? $0.title) == title || $0.title == title }
                menu = found?.submenu
            }
            check("there is no", found != nil, path.joined(separator: " > "))
            return found
        }
        func isOn(_ item: NSMenuItem?) -> Bool { item?.isEnabled == true && item?.state == .on }
        func press(_ item: NSMenuItem?) {
            guard let item = item, let menu = item.menu else { return }
            check("cannot be used:", item.isEnabled, item.title)
            menu.performActionForItem(at: menu.index(of: item))
        }
        /// A menu holds everything up until it closes, so a timer takes the picture meanwhile.
        func photograph(_ menu: NSMenu, _ filename: String, area: NSRect, opening: () -> Void) {
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let rect = [area.minX, top - area.maxY, area.width, area.height].map { String(Int($0)) }.joined(separator: ",")
            let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
                Self.capture(["-R\(rect)"], to: outputDirectory.appendingPathComponent(filename))
                menu.cancelTrackingWithoutAnimation()
            }
            RunLoop.main.add(timer, forMode: .common)
            opening()
        }
        func titles(_ menu: NSMenu?) -> [String] {
            guard let menu = menu else { return [] }
            if menu !== bar { open(menu) }
            return menu.items.filter { !$0.isSeparatorItem }.map { $0.title }
        }

        let steps: [() -> Void] = [
            {
                window.setContentSize(NSSize(width: 1320, height: 840))
                window.appearance = NSAppearance(named: .aqua)
                self.state.setSelectionMode(false)
                self.state.selectDestination(.allDocuments)
                self.state.displayMode = .grid
            },
            {
                check("menus", titles(bar) == [
                    "Paperless", "Ablage", "Bearbeiten", "Ansicht", "Gehe zu", "Dokument", "Studium", "Fenster", "Hilfe"
                ], "\(titles(bar))")
                var keys: [String: String] = [:]
                func walk(_ menu: NSMenu) {
                    open(menu)
                    for item in menu.items where !item.isSeparatorItem {
                        check("does nothing:", item.submenu != nil || item.action != nil || !item.isEnabled, item.title)
                        if !item.keyEquivalent.isEmpty {
                            // A capital letter stands for the shift key.
                            let letter = item.keyEquivalent.lowercased()
                            var modifiers = item.keyEquivalentModifierMask
                            if letter != item.keyEquivalent { modifiers.insert(.shift) }
                            let key = "\(modifiers.rawValue) \(letter)"
                            // AppKit adds some items of its own, and one of them twice.
                            check("same keys:", keys[key] == nil || keys[key] == item.title, "\(item.title) and \(keys[key] ?? "")")
                            keys[key] = item.title
                        }
                        if let submenu = item.submenu, submenu !== NSApp.servicesMenu { walk(submenu) }
                    }
                }
                walk(bar)

                check("grid is on", isOn(item("Ansicht", "Rasteransicht")) && !isOn(item("Ansicht", "Listenansicht")))
                check("list of documents is on", isOn(item("Gehe zu", "Alle Dokumente")))
                check("no document is open", item("Dokument", "Datei-Info anzeigen")?.isEnabled == false)
                check("nothing to move to the trash", item("Dokument", "In den Papierkorb…")?.isEnabled == false)
                check("nothing is selected", titles(item("Dokument", "Ausgewählte Dokumente")?.submenu) == ["Nichts ausgewählt"])
                let views = titles(item("Gehe zu", "Gespeicherte Ansichten")?.submenu)
                check("saved views", views.count == max(1, self.state.savedViews.count) + 1, "\(views)")
                press(item("Ansicht", "Listenansicht"))
                check("list view", self.state.displayMode == .list)
                press(item("Ansicht", "Rasteransicht"))
                self.state.documents.prefix(2).forEach { self.state.toggleDocumentSelection($0.id) }
            },
            {
                let selected = item("Dokument", "Ausgewählte Dokumente")?.submenu
                check("selected documents", titles(selected).first == "2 Dokumente", "\(titles(selected))")
                check("merging", item("Dokument", "Ausgewählte Dokumente", "Zusammenführen…")?.isEnabled == true)
                check("tags for the selection", !titles(item("Dokument", "Ausgewählte Dokumente", "Tags")?.submenu).isEmpty)
                check("selection to the trash", item("Dokument", "In den Papierkorb…")?.isEnabled == true)
                self.state.setSelectionMode(false)
                if let first = self.state.documents.first { self.state.openDocumentDetail(first) }
            },
            {},
            {
                opened = [self.state.openDocument].compactMap { $0 }
                press(item("Dokument", "Datei-Info anzeigen"))
                check("file information", self.shownDetail?.demoPage == .info)
                check("grid while a document is open", item("Ansicht", "Rasteransicht")?.isEnabled == false)
                press(item("Dokument", "Nächstes Dokument"))
                check("next document", self.state.openDocument?.id == self.state.documents.dropFirst().first?.id)
                opened.insert(contentsOf: [self.state.openDocument].compactMap { $0 }, at: 0)
            },
            {},
            {
                let recent = titles(item("Ablage", "Zuletzt geöffnet")?.submenu)
                check("recent documents", opened.count == 2 && Array(recent.prefix(2)) == opened.map {
                    MenuBarContent.shortened($0.displayTitle)
                }, "\(recent)")
                check("recent documents in both places", self.state.recentDocuments.map { $0.id }
                        == Array(self.state.reading.history.recentIDs.prefix(ReadingHistory.recentLimit)))
            },
            {
                let pictures = [("Ablage", "a"), ("Ansicht", "b"), ("Gehe zu", "c"), ("Dokument", "d"), ("Studium", "e")]
                for (title, letter) in pictures {
                    guard let menu = item(title)?.submenu, let content = window.contentView else { continue }
                    let area = NSRect(x: window.frame.minX, y: window.frame.maxY - 840, width: 760, height: 840)
                    photograph(menu, "56\(letter)-menu.png", area: area) {
                        menu.popUp(positioning: nil, at: NSPoint(x: 40, y: content.isFlipped ? 40 : content.bounds.maxY - 40), in: content)
                    }
                }
            },
            {
                press(item("Studium", "Heute"))
                check("calendar", self.shownCalendar != nil)
            },
            {},
            {
                press(item("Studium", "Monatsansicht"))
                check("month", self.shownCalendar?.calendarView == .month && item("Studium", "Nächster Monat") != nil)
                press(item("Studium", "Wochenansicht"))
                self.state.selectDestination(.dashboard)
                statusItem = StatusItemController(state: self.state, window: self)
            },
            {}, {},
            {
                guard let shown = statusItem else { return }
                let lines = shown.demoLines, count = self.state.inboxCount
                check("badge", shown.demoButton?.title == MenuBarContent.badge(inboxCount: count), "\(count)")
                check("icon", shown.demoButton?.image?.isTemplate == true)
                check("files can be dropped", shown.acceptsFiles)
                for line in [
                    "Demo-Ansicht mit erfundenen Daten", MenuBarContent.inboxTitle(count: count), "Dokumente hochladen…",
                    "Suchen…", "Zuletzt geöffnet", "Aktualisieren", "Paperless öffnen", "Paperless beenden"
                ] {
                    check("line is missing:", lines.contains(line), "\(line) in \(lines)")
                }
                let documents = lines.drop { $0 != MenuBarContent.inboxTitle(count: count) }.dropFirst().prefix { $0 != "-" }
                check("documents of the inbox", documents.count == min(count, MenuBarFeed.mostDocuments), "\(lines)")

                if let button = shown.demoButton, let place = button.window?.frame {
                    let area = NSRect(x: place.minX - 80, y: place.maxY - 720, width: 560, height: 720)
                    photograph(shown.demoMenu, "56f-menu-bar-item.png", area: area) { button.performClick(nil) }
                }
                window.close()
            },
            {
                check("window is closed", !self.isShown)
                check("commands without a window", item("Ansicht", "Rasteransicht")?.isEnabled == false && self.shownDetail == nil)
                guard let menu = statusItem?.demoMenu else { return }
                open(menu)
                let events = menu.items.drop {
                    $0.title.range(of: #"^(Heute|Morgen|[A-Z][a-z] \d\d\.\d\d\.)$"#, options: .regularExpression) == nil
                }
                check("events", events.count > 1, "\(menu.items.map { $0.title })")
                wantedEvent = events.dropFirst().first?.title ?? ""
                press(events.dropFirst().first)
                check("window is back", self.isShown && self.shownCalendar != nil)
            },
            {}, {},
            {
                check("event from the menu bar", self.shownCalendar?.demoSelectedEvent != nil, wantedEvent)
                window.close()
                press(item("Fenster", "Hauptfenster zeigen"))
                check("window from its menu", self.isShown)
                statusItem = nil
            }
        ]

        func run(_ index: Int) {
            guard index < steps.count else {
                failures.forEach { print("Menus failed: \($0)") }
                print("Menus: \(failures.isEmpty ? "ok" : "WRONG")")
                completion(failures.isEmpty)
                return
            }
            steps[index]()
            state.flushPendingChanges()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run(index + 1) }
        }
        run(0)
    }
}
