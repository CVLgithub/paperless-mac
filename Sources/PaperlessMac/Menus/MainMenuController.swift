import AppKit
import PaperlessCore

enum ZoomStep { case closer, farther, fit }

/// The menus at the left of the menu bar. What concerns a document goes to the PDF window if one is in
/// front, otherwise to the open document or the selected ones.
final class MainMenuController {
    private enum Key {
        static let up = "\u{F700}", down = "\u{F701}", left = "\u{F702}", right = "\u{F703}"
        static let backspace = "\u{8}"
    }

    private let state: AppState
    private let window: () -> MainWindowController?
    /// Menus do not keep their delegates.
    private var fillers: [MenuFiller] = []
    private let savedViewsMenu = NSMenu(title: "Gespeicherte Ansichten")
    private var listedViews: [SavedView]?

    /// - Parameter window: The main window; there is none while the app measures itself.
    init(state: AppState, window: @escaping () -> MainWindowController?) {
        self.state = state
        self.window = window
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateDidChange), name: .paperlessStateDidChange, object: state
        )
    }

    func install() {
        let windowMenu = makeWindowMenu(), helpMenu = makeHelpMenu()
        let menus = [
            makeAppMenu(), makeFileMenu(), makeEditMenu(), makeViewMenu(), makeGoMenu(), makeDocumentMenu(),
            makeStudyMenu(), windowMenu, helpMenu
        ]
        let bar = NSMenu()
        menus.forEach { bar.addItem(NSMenuItem(submenu: $0)) }
        listSavedViews()
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windowMenu
        // Brings the field that finds every command by its name.
        NSApp.helpMenu = helpMenu
    }

    // MARK: - What the Commands Work On

    /// Also while a dialog of the PDF window is open.
    private var pdfWindow: PreviewWindowController? {
        let window = NSApp.keyWindow
        return (window?.sheetParent ?? window)?.windowController as? PreviewWindowController
    }

    /// The open document, unless a PDF window is in front or a dialog waits for an answer.
    private var detail: DocumentDetailViewController? {
        pdfWindow == nil && isFree ? window()?.shownDetail : nil
    }

    private var isFree: Bool { window()?.isBlocked != true }
    private var isConnected: Bool { state.isDemoMode || state.session != nil }
    private var isListShown: Bool {
        isFree && window()?.isShown == true && state.openDocument == nil && state.destination.isDocumentListDestination
    }
    private var selection: BulkActionBarView? { pdfWindow == nil && isFree ? window()?.selectionActions : nil }
    private var calendar: StudiumCalendarViewController? { isFree ? window()?.shownCalendar : nil }

    /// The server of the current login; the demo has none.
    private var server: String? { state.isDemoMode ? nil : state.session?.serverURL }

    private func openInBrowser(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Building Blocks

    /// Selects something in the main window, which comes to the front for it.
    private func page(
        _ title: String, _ destination: SidebarDestination, key: String = "", modifiers: NSEvent.ModifierFlags = [.command, .shift],
        count: (() -> Int)? = nil
    ) -> NSMenuItem {
        CommandItem(title, key: key, modifiers: modifiers, when: { [unowned self] in self.isFree }, update: { [unowned self] item in
            if let count = count?() { item.title = count > 0 ? "\(title) (\(count))" : title }
            item.setChecked(self.state.destination == destination && self.state.openDocument == nil)
        }, run: { [unowned self] in self.window()?.go(to: destination) })
    }

    private func detailCommand(
        _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
        when isAvailable: @escaping (DocumentDetailViewController) -> Bool = { _ in true },
        isChecked: ((DocumentDetailViewController) -> Bool)? = nil,
        run: @escaping (DocumentDetailViewController) -> Void
    ) -> NSMenuItem {
        CommandItem(title, key: key, modifiers: modifiers, when: { [unowned self] in
            self.detail.map(isAvailable) ?? false
        }, update: { [unowned self] item in
            if let isChecked = isChecked { item.setChecked(self.detail.map(isChecked) ?? false) }
        }, run: { [unowned self] in
            if let detail = self.detail { run(detail) }
        })
    }

    private func filled(_ title: String, by fill: @escaping (NSMenu) -> Void) -> NSMenuItem {
        let menu = NSMenu(title: title), filler = MenuFiller(fill)
        fillers.append(filler)
        menu.delegate = filler
        return NSMenuItem(submenu: menu)
    }

    // MARK: - Paperless

    private func makeAppMenu() -> NSMenu {
        let services = NSMenu(title: "Dienste")
        NSApp.servicesMenu = services
        let hideOthers = NSMenuItem(
            title: "Andere ausblenden", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]

        return NSMenu(title: "Paperless", groups: [
            [
                CommandItem("Über Paperless für macOS") { [unowned self] in self.showAbout() },
                CommandItem("Nach Updates suchen…", when: { AppUpdater.shared.isAvailable }, run: {
                    AppUpdater.shared.check()
                })
            ],
            [
                CommandItem("Einstellungen…", key: ",", when: { [unowned self] in self.isFree }, run: { [unowned self] in
                    self.window()?.go(to: .settings)
                }),
                NSMenuItem(submenu: services)
            ],
            [
                CommandItem("Mit Server verbinden…", key: "l", when: { [unowned self] in self.isFree }, run: { [unowned self] in
                    self.window()?.bringToFront()
                    self.window()?.presentLoginSheet(showsCancel: true)
                }),
                CommandItem(
                    "Demo-Ansicht öffnen", key: "D", modifiers: [.command, .shift],
                    when: { [unowned self] in self.isFree && !self.state.isDemoMode },
                    run: { [unowned self] in
                        self.window()?.bringToFront()
                        self.window()?.openDemo()
                    }
                ),
                CommandItem("Abmelden & Token löschen", when: { [unowned self] in
                    self.isFree && self.state.session != nil
                }, run: { [unowned self] in
                    self.window()?.bringToFront()
                    self.window()?.handleLogout()
                })
            ],
            [
                NSMenuItem(title: "Paperless ausblenden", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
                hideOthers,
                NSMenuItem(title: "Alle einblenden", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
            ],
            [NSMenuItem(title: "Paperless beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")]
        ])
    }

    private func showAbout() {
        ConfirmDialog.tell(
            "Paperless für macOS",
            message: "Native App für macOS 10.15 Catalina und neuer.\n\nDokumente lesen, bearbeiten, hochladen und verwalten, PDF-Seiten ordnen und beschriften, Termine im Studium zuordnen.",
            in: window()?.isShown == true && isFree ? window()?.window : nil
        )
    }

    // MARK: - Ablage

    private func makeFileMenu() -> NSMenu {
        NSMenu(title: "Ablage", groups: [
            [
                CommandItem("Dokumente hochladen…", key: "u", when: { [unowned self] in
                    self.isConnected && self.isFree
                }, run: { [unowned self] in
                    self.window()?.bringToFront()
                    self.window()?.presentUploadDialog()
                }),
                makeScanItem(),
                filled("Zuletzt geöffnet") { [unowned self] in self.listRecentDocuments(in: $0) }
            ],
            [
                CommandItem("Sichern", key: "s", when: { [unowned self] in
                    self.pdfWindow?.canSave ?? self.detail?.canSaveCurrentDocument ?? false
                }, run: { [unowned self] in
                    if let pdf = self.pdfWindow { pdf.saveDocumentAction() } else { self.window()?.saveCurrentDocument() }
                }),
                detailCommand("Sichern und nächstes öffnen", key: "S", modifiers: [.command, .shift], when: { [unowned self] in
                    $0.canSaveCurrentDocument && self.state.canNavigateNextDocument
                }, run: { $0.saveCurrentDocument(openNextAfter: true) }),
                detailCommand("Änderungen verwerfen", when: { $0.canDiscardChanges }, run: { [unowned self] _ in
                    self.window()?.perform(.discard)
                })
            ],
            [
                CommandItem("PDF exportieren…", key: "e", when: { [unowned self] in
                    self.pdfWindow?.canExport ?? (self.detail != nil)
                }, run: { [unowned self] in self.exportDocument() }),
                detailCommand("Teilen…", run: { [unowned self] _ in self.window()?.perform(.share) }),
                detailCommand(
                    "Im Finder zeigen", key: "R", modifiers: [.command, .shift],
                    when: { $0.canRevealInFinder }, run: { $0.revealInFinder() }
                ),
                CommandItem("Drucken…", key: "p", when: { [unowned self] in
                    self.pdfWindow?.canPrint ?? (self.detail != nil)
                }, run: { [unowned self] in
                    if let pdf = self.pdfWindow { pdf.printDocument() } else { self.window()?.printCurrentDocument() }
                })
            ],
            [
                CommandItem("Aktualisieren", key: "r", when: { [unowned self] in self.isConnected }, run: { [unowned self] in
                    self.state.refreshAll()
                })
            ],
            [NSMenuItem(title: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")]
        ])
    }

    /// AppKit gives it its title and the devices nearby.
    private func makeScanItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Vom iPhone oder iPad scannen", action: nil, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        return item
    }

    private func listRecentDocuments(in menu: NSMenu) {
        let recent = state.recentDocuments
        guard !recent.isEmpty else { return menu.addItem(.note("Noch keine Dokumente")) }
        menu.add([
            recent.map { entry in
                CommandItem(
                    MenuBarContent.shortened(entry.title), when: { [unowned self] in self.isFree },
                    run: { [unowned self] in self.window()?.openDocument(id: entry.id) }
                )
            },
            [CommandItem("Liste leeren") { [unowned self] in self.state.reading.clearList() }]
        ])
    }

    private func exportDocument() {
        if let pdf = pdfWindow {
            // Only that window has it, so what was changed there goes along.
            guard let document = pdf.paperlessDocument else { return pdf.exportPDF() }
            let message = pdf.hasUnsavedChanges
                ? "Dokument exportiert, ohne die ungesicherten Änderungen."
                : "Dokument exportiert."
            window()?.exportDocument(document, from: pdf.window, message: message)
        } else if let document = state.openDocument {
            window()?.exportDocument(document)
        }
    }

    // MARK: - Bearbeiten

    private func makeEditMenu() -> NSMenu {
        func findCommand(_ title: String, _ key: String, _ modifiers: NSEvent.ModifierFlags, forward: Bool) -> NSMenuItem {
            CommandItem(title, key: key, modifiers: modifiers, when: { [unowned self] in
                self.pdfWindow?.canStepThroughMatches == true
            }, run: { [unowned self] in self.pdfWindow?.stepThroughMatches(forward: forward) })
        }
        return NSMenu(title: "Bearbeiten", groups: [
            [
                NSMenuItem(title: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z"),
                NSMenuItem(title: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
            ],
            [
                NSMenuItem(title: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
                NSMenuItem(title: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
                NSMenuItem(title: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
                NSMenuItem(title: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            ],
            [
                CommandItem("Suchen…", key: "f", when: { [unowned self] in
                    self.pdfWindow != nil || self.isFree
                }, run: { [unowned self] in
                    if let pdf = self.pdfWindow { return pdf.focusSearchField() }
                    self.window()?.bringToFront()
                    self.window()?.focusSearchField()
                }),
                findCommand("Nächste Fundstelle", "g", .command, forward: true),
                findCommand("Vorherige Fundstelle", "G", [.command, .shift], forward: false)
            ]
        ])
    }

    // MARK: - Ansicht

    private func makeViewMenu() -> NSMenu {
        func mode(_ title: String, _ key: String, _ mode: DisplayMode) -> NSMenuItem {
            CommandItem(title, key: key, when: { [unowned self] in self.isListShown }, update: { [unowned self] in
                $0.setChecked(self.state.displayMode == mode)
            }, run: { [unowned self] in self.state.displayMode = mode })
        }
        func zoom(_ title: String, _ key: String, _ step: ZoomStep) -> NSMenuItem {
            CommandItem(title, key: key, when: { [unowned self] in
                self.pdfWindow?.showsPages ?? self.detail?.showsPages ?? false
            }, run: { [unowned self] in
                if let pdf = self.pdfWindow { pdf.zoom(step) } else { self.detail?.zoom(step) }
            })
        }
        let fullScreen = NSMenuItem(title: "Vollbild", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]

        return NSMenu(title: "Ansicht", groups: [
            [mode("Rasteransicht", "1", .grid), mode("Listenansicht", "2", .list), NSMenuItem(submenu: makeSortMenu())],
            [
                CommandItem("Erweiterte Filter", key: "f", modifiers: [.command, .option], when: { [unowned self] in
                    self.isListShown
                }, update: { [unowned self] in
                    $0.setChecked(self.state.isAdvancedFilterOpen)
                }, run: { [unowned self] in self.state.isAdvancedFilterOpen.toggle() }),
                CommandItem("Filter zurücksetzen", key: "0", when: { [unowned self] in
                    self.isListShown && self.state.hasActiveFilters
                }, run: { [unowned self] in self.state.resetFilters() }),
                CommandItem("Als Ansicht speichern…", when: { [unowned self] in self.isListShown }, run: { [unowned self] in
                    self.window()?.presentSaveViewDialog()
                })
            ],
            [
                zoom("Vergrößern", "+", .closer), zoom("Verkleinern", "-", .farther), zoom("Passend zoomen", "9", .fit),
                CommandItem("Zwei Seiten nebeneinander", when: { [unowned self] in
                    self.pdfWindow?.canBeTwoUp ?? self.detail?.canShowTwoPages ?? false
                }, update: { [unowned self] in
                    $0.setChecked(self.state.showsTwoPages)
                }, run: { [unowned self] in self.state.showsTwoPages.toggle() })
            ],
            [
                CommandItem("Seitenleiste ausblenden", key: "s", modifiers: [.command, .option], when: { [unowned self] in
                    self.window()?.isShown == true
                }, update: { [unowned self] in
                    $0.title = self.state.isSidebarCollapsed ? "Seitenleiste einblenden" : "Seitenleiste ausblenden"
                }, run: { [unowned self] in self.state.isSidebarCollapsed.toggle() }),
                CommandItem("Inspektor einblenden", key: "i", modifiers: [.command, .option], when: { [unowned self] in
                    self.window()?.shownDetail != nil
                }, update: { [unowned self] in
                    let isOpen = self.state.isInspectorOpen && self.window()?.shownDetail != nil
                    $0.title = isOpen ? "Inspektor ausblenden" : "Inspektor einblenden"
                }, run: { [unowned self] in self.state.isInspectorOpen.toggle() }),
                fullScreen
            ],
            [
                NSMenuItem(submenu: makeAppearanceMenu()),
                CommandItem("Glas-Effekte", key: "g", modifiers: [.command, .option], update: { [unowned self] in
                    $0.setChecked(self.state.isGlassEnabled)
                }, run: { [unowned self] in self.state.isGlassEnabled.toggle() }),
                CommandItem("Symbol in der Menüleiste", update: { [unowned self] in
                    $0.setChecked(self.state.isMenuBarItemShown)
                }, run: { [unowned self] in self.state.isMenuBarItemShown.toggle() })
            ]
        ])
    }

    private func makeSortMenu() -> NSMenu {
        func direction(_ title: String, descending: Bool) -> NSMenuItem {
            CommandItem(title, when: { [unowned self] in self.isListShown }, update: { [unowned self] in
                $0.setChecked(self.state.sortReverse == descending)
            }, run: { [unowned self] in self.state.sort(by: self.state.sortField, descending: descending) })
        }
        let fields = SortField.allCases.map { field in
            CommandItem(field.title, when: { [unowned self] in self.isListShown }, update: { [unowned self] in
                $0.setChecked(self.state.sortField == field)
            }, run: { [unowned self] in
                // The field that is chosen already keeps its direction.
                if self.state.sortField != field { self.state.selectSort(field) }
            })
        }
        return NSMenu(title: "Sortieren nach", groups: [
            fields, [direction("Aufsteigend", descending: false), direction("Absteigend", descending: true)]
        ])
    }

    private func makeAppearanceMenu() -> NSMenu {
        NSMenu(title: "Erscheinungsbild", groups: [AppearanceMode.allCases.map { mode in
            CommandItem(mode.title, update: { [unowned self] in
                $0.setChecked(self.state.appearanceMode == mode)
            }, run: { [unowned self] in self.state.appearanceMode = mode })
        }])
    }

    // MARK: - Gehe zu

    private func makeGoMenu() -> NSMenu {
        let sections = NSMenu(title: "Stammdaten & Verwaltung", groups: [ManageSection.allCases.map { page($0.title, .manage($0)) }])
        return NSMenu(title: "Gehe zu", groups: [
            [
                CommandItem("Zurück", key: "[", when: { [unowned self] in
                    self.isFree && self.window()?.isShown == true && self.state.canGoBack
                }, run: { [unowned self] in self.state.goBack() }),
                CommandItem("Vorwärts", key: "]", when: { [unowned self] in
                    self.isFree && self.window()?.isShown == true && self.state.canGoForward
                }, run: { [unowned self] in self.state.goForward() })
            ],
            [
                page("Startseite", .dashboard, key: "H"),
                page("Posteingang", .inbox, key: "I", count: { [unowned self] in self.state.inboxCount }),
                page("Alle Dokumente", .allDocuments, key: "A"),
                NSMenuItem(submenu: savedViewsMenu)
            ],
            [
                page("Aufgaben", .tasks, count: { [unowned self] in
                    self.state.taskCounts.needsAttention + self.state.taskCounts.inProgress
                }),
                page("Papierkorb", .trash),
                NSMenuItem(submenu: sections)
            ]
        ])
    }

    /// The first nine have keys, so this menu has to be right before it opens.
    private func listSavedViews() {
        guard listedViews != state.savedViews else { return }
        listedViews = state.savedViews
        savedViewsMenu.removeAllItems()
        let views = state.savedViews.enumerated().map { index, view in
            page(
                MenuBarContent.shortened(view.name), .savedView(view.id),
                key: index < 9 ? "\(index + 1)" : "", modifiers: [.command, .option]
            )
        }
        savedViewsMenu.add([
            views.isEmpty ? [.note("Noch keine Ansichten")] : views,
            [page("Ansichten verwalten…", .manage(.savedViews))]
        ])
    }

    @objc private func stateDidChange() { listSavedViews() }

    // MARK: - Dokument

    private func makeDocumentMenu() -> NSMenu {
        NSMenu(title: "Dokument", groups: [
            [
                CommandItem("Vorschau", key: "y", when: { [unowned self] in
                    self.isListShown && self.window()?.canPreview == true
                }, run: { [unowned self] in self.window()?.togglePreview() }),
                detailCommand("In eigenem Fenster öffnen", key: "O", modifiers: [.command, .shift], run: { [unowned self] _ in
                    self.window()?.perform(.preview)
                }),
                detailCommand("Vorheriges Dokument", key: Key.up, modifiers: [.command, .option], when: { [unowned self] _ in
                    self.state.canNavigatePreviousDocument
                }, run: { [unowned self] _ in self.state.openPreviousDocument() }),
                detailCommand("Nächstes Dokument", key: Key.down, modifiers: [.command, .option], when: { [unowned self] _ in
                    self.state.canNavigateNextDocument
                }, run: { [unowned self] _ in self.state.openNextDocument() })
            ],
            makeInboxItems(),
            [
                detailCommand("Archivversion anzeigen", when: { $0.hasArchiveVersion }, isChecked: { !$0.isShowingOriginal }, run: {
                    $0.showVariant(original: false)
                }),
                detailCommand("Original anzeigen", isChecked: { $0.isShowingOriginal }, run: { $0.showVariant(original: true) }),
                detailCommand(
                    "Dauerhaft lokal behalten",
                    isChecked: { $0.isCurrentDocumentPinnedOffline },
                    run: { $0.togglePinOffline() }
                ),
                detailCommand("Erkannten Text anzeigen", run: { $0.openSubpage(.content) }),
                detailCommand("Datei-Info anzeigen", key: "i", run: { $0.openSubpage(.info) }),
                detailCommand("Ähnliche Dokumente", run: { $0.showSimilarDocuments() }),
                CommandItem("In der Weboberfläche öffnen", when: { [unowned self] in
                    self.server != nil && self.shownDocumentID != nil
                }, run: { [unowned self] in
                    guard let server = self.server, let id = self.shownDocumentID else { return }
                    self.openInBrowser("\(server)/documents/\(id)")
                })
            ],
            makePDFItems(),
            [
                CommandItem("Auswählen", key: "M", modifiers: [.command, .shift], when: { [unowned self] in
                    self.isListShown
                }, update: { [unowned self] in
                    $0.setChecked(self.state.isSelectionMode)
                }, run: { [unowned self] in self.state.toggleSelectionMode() }),
                CommandItem("Alle geladenen auswählen", key: "a", modifiers: [.command, .option], when: { [unowned self] in
                    self.isListShown && !self.state.documents.isEmpty
                }, run: { [unowned self] in self.state.selectAllLoadedDocuments() }),
                filled("Ausgewählte Dokumente") { [unowned self] in self.listSelectionActions(in: $0) }
            ],
            [
                CommandItem("In den Papierkorb…", key: Key.backspace, when: { [unowned self] in
                    self.detail != nil || self.selection?.canAct == true || self.editedText != nil
                }, run: { [unowned self] in self.moveToTrash() })
            ]
        ])
    }

    /// Works through the inbox document by document.
    private func makeInboxItems() -> [NSMenuItem] {
        func command(
            _ title: String, _ modifiers: NSEvent.ModifierFlags, run: @escaping (DocumentDetailViewController) -> Void
        ) -> NSMenuItem {
            CommandItem(title, key: "\r", modifiers: modifiers, when: { [unowned self] in
                self.isFree && self.window()?.pageForKeys?.canGoOnInInbox == true
            }, run: { [unowned self] in
                if let page = self.window()?.pageForKeys { run(page) }
            })
        }
        return [
            CommandItem("Posteingang abarbeiten", when: { [unowned self] in
                self.isFree && self.state.inboxCount > 0
            }, run: { [unowned self] in
                self.window()?.bringToFront()
                self.state.inbox.start()
            }),
            command("Erledigt und nächstes öffnen", .command) { $0.finishInboxDocument() },
            command("Überspringen", [.command, .shift]) { $0.skipInboxDocument() }
        ]
    }

    private var shownDocumentID: Int? {
        pdfWindow?.paperlessDocument?.id ?? (detail == nil ? nil : state.openDocument?.id)
    }

    /// The text that is being typed, if the command came from the keyboard.
    private var editedText: NSText? {
        NSApp.currentEvent?.type == .keyDown ? NSApp.keyWindow?.firstResponder as? NSText : nil
    }

    /// In a text field the same keys delete what stands before the cursor. Menus get them first.
    private func moveToTrash() {
        if let text = editedText {
            text.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
        } else if detail != nil {
            window()?.perform(.trash)
        } else {
            selection?.moveToTrash()
        }
    }

    private func listSelectionActions(in menu: NSMenu) {
        menu.autoenablesItems = false
        guard let actions = selection else { return menu.addItem(.note("Nichts ausgewählt")) }
        guard actions.canAct else { return menu.addItem(.note("Wird gerade geändert…")) }

        func submenu(_ title: String, _ contents: NSMenu) -> NSMenuItem {
            contents.title = title
            return NSMenuItem(submenu: contents)
        }
        let merge = CommandItem("Zusammenführen…") { [unowned self] in self.selection?.openMergeDialog() }
        merge.isEnabled = actions.canMerge
        let count = state.selectedDocumentIDs.count
        menu.add([
            [.note(count == 1 ? "1 Dokument" : "\(count) Dokumente")],
            [
                submenu("Tags", actions.makeTagsMenu()),
                submenu("Korrespondent", actions.makeCorrespondentMenu()),
                submenu("Dokumenttyp", actions.makeDocumentTypeMenu())
            ],
            [merge]
        ])
        menu.addItem(.separator())
        menu.takeItems(of: actions.makeMoreMenu())
    }

    // MARK: - PDF

    /// The tools of the PDF editor, with the keys of Preview.
    private func makePDFItems() -> [NSMenuItem] {
        let keys: NSEvent.ModifierFlags = [.command, .control]
        let tools = PDFEditorTool.allCases.map { tool in
            CommandItem(tool.germanTitle, key: tool.key, modifiers: keys, when: { [unowned self] in
                self.pdfWindow?.canUseTools == true
            }, update: { [unowned self] in
                $0.setChecked(self.pdfWindow?.activeTool == tool)
            }, run: { [unowned self] in self.pdfWindow?.chooseTool(tool) })
        }
        func textSize(_ title: String, _ key: String, larger: Bool) -> NSMenuItem {
            CommandItem(title, key: key, modifiers: keys, when: { [unowned self] in
                self.pdfWindow?.canChangeTextSize == true
            }, run: { [unowned self] in self.pdfWindow?.changeTextSize(larger: larger) })
        }
        func pages(_ title: String, _ command: PreviewWindowController.PageCommand, key: String = "") -> NSMenuItem {
            CommandItem(title, key: key, modifiers: keys, when: { [unowned self] in
                self.pdfWindow?.canPerform(command) == true
            }, update: { [unowned self] in
                if command == .split { $0.setChecked(self.pdfWindow?.isSplitAfterSelection == true) }
            }, run: { [unowned self] in self.pdfWindow?.perform(command) })
        }
        return [
            CommandItem("PDF bearbeiten", key: "e", modifiers: keys, when: { [unowned self] in
                self.pdfWindow?.canToggleEditing == true
            }, update: { [unowned self] in
                $0.title = self.pdfWindow?.isInEditMode == true ? "Bearbeiten des PDFs beenden" : "PDF bearbeiten"
            }, run: { [unowned self] in self.pdfWindow?.toggleEditing() }),
            NSMenuItem(submenu: NSMenu(title: "PDF-Werkzeuge", groups: [
                tools, [textSize("Text größer", "+", larger: true), textSize("Text kleiner", "-", larger: false)]
            ])),
            NSMenuItem(submenu: NSMenu(title: "PDF-Seiten", groups: [
                [pages("Alle Seiten auswählen", .selectAll)],
                [
                    pages("Nach links drehen", .rotateLeft, key: Key.left),
                    pages("Nach rechts drehen", .rotateRight, key: Key.right)
                ],
                [
                    pages("Nach vorn verschieben", .moveUp, key: Key.up),
                    pages("Nach hinten verschieben", .moveDown, key: Key.down)
                ],
                [pages("Danach teilen", .split), pages("Seiten löschen", .delete)]
            ]))
        ]
    }

    // MARK: - Studium

    private func makeStudyMenu() -> NSMenu {
        func step(_ direction: Int, _ week: String, _ month: String, _ key: String) -> NSMenuItem {
            CommandItem(week, key: key, modifiers: [.command, .option], when: { [unowned self] in
                self.calendar != nil
            }, update: { [unowned self] in
                $0.title = self.calendar?.calendarView == .month ? month : week
            }, run: { [unowned self] in self.calendar?.step(direction) })
        }
        func mode(_ title: String, _ view: StudiumCalendarView) -> NSMenuItem {
            CommandItem(title, when: { [unowned self] in self.calendar != nil }, update: { [unowned self] in
                $0.setChecked(self.calendar?.calendarView == view)
            }, run: { [unowned self] in self.calendar?.showView(view) })
        }
        return NSMenu(title: "Studium", groups: [
            [
                page("Kalender", .studiumCalendar, key: "K"),
                page("Termine", .studiumEvents, key: "T"),
                page("Probleme", .studiumProblems, count: { [unowned self] in self.state.studiumProblemCount }),
                page("Einstellungen", .studiumSettings)
            ],
            [
                CommandItem("Heute", key: "t", when: { [unowned self] in self.isFree && self.isConnected }, run: { [unowned self] in
                    self.window()?.showCalendar(on: Date())
                }),
                step(-1, "Vorherige Woche", "Vorheriger Monat", Key.left),
                step(1, "Nächste Woche", "Nächster Monat", Key.right),
                mode("Wochenansicht", .week),
                mode("Monatsansicht", .month)
            ],
            [
                CommandItem("Kalender jetzt abgleichen", when: { [unowned self] in self.isConnected }, run: { [unowned self] in
                    self.syncCalendar()
                })
            ]
        ])
    }

    private func syncCalendar() {
        state.showToast("Kalender wird abgeglichen…")
        state.runStudiumSync { [state] result in
            switch result {
            case .success: state.showToast("Kalender-Synchronisation abgeschlossen.")
            case .failure(.cancelled): break
            case .failure(let error): state.showToast(error.userMessage, isError: true)
            }
        }
    }

    // MARK: - Fenster & Hilfe

    private func makeWindowMenu() -> NSMenu {
        NSMenu(title: "Fenster", groups: [
            [
                NSMenuItem(title: "Im Dock ablegen", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
                NSMenuItem(title: "Zoomen", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
            ],
            [
                CommandItem("Hauptfenster zeigen", key: "0", modifiers: [.command, .option]) { [unowned self] in
                    self.window()?.bringToFront()
                },
                NSMenuItem(title: "Alle nach vorne bringen", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
            ]
        ])
    }

    private func makeHelpMenu() -> NSMenu {
        NSMenu(title: "Hilfe", groups: [[
            CommandItem("Weboberfläche öffnen", when: { [unowned self] in self.server != nil }, run: { [unowned self] in
                if let server = self.server { self.openInBrowser("\(server)/dashboard") }
            }),
            CommandItem("Dokumentation von Paperless-ngx") { [unowned self] in
                self.openInBrowser("https://docs.paperless-ngx.com/")
            }
        ]])
    }
}
