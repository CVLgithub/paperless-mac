import AppKit
import PaperlessCore

/// A menu item that knows what to do.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, image: NSImage? = nil, state: NSControl.StateValue = .off, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        self.image = image
        self.state = state
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

/// Filled when it opens. Nobody waits for hundreds of entries in a menu that is not looked at.
private final class LazyMenu: NSMenu, NSMenuDelegate {
    private var fill: ((NSMenu) -> Void)?

    init(_ fill: @escaping (NSMenu) -> Void) {
        self.fill = fill
        super.init(title: "")
        autoenablesItems = false
        delegate = self
    }

    required init(coder: NSCoder) { fatalError() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let fill = self.fill
        self.fill = nil
        fill?(menu)
    }
}

/// The part of the menu that a card and a row have in common. If the click was on a checked document it is meant
/// for the whole selection, and says so.
final class DocumentMenu {
    private let state: AppState
    private let targets: DocumentTargets
    private weak var anchor: NSView?
    /// The numbers of documents and tags mean nothing in another account. A menu can be open while it changes.
    private let account: SessionEpoch.Ticket
    private var actions: DocumentActions { state.documentActions }

    /// Stays as long as its list is open.
    private static let popover = ChoicePopover()

    /// - Parameters:
    ///   - own: What is only meant for the clicked document.
    ///   - anchor: The card or the row; lists and dialogs hang on it.
    static func fill(
        _ menu: NSMenu, for document: PaperlessDocument, own: [NSMenuItem], state: AppState, anchor: NSView
    ) {
        let targets = state.documentActions.targets(for: document)
        DocumentMenu(state: state, targets: targets, anchor: anchor).fill(menu, own: own, title: document.displayTitle)
    }

    private init(state: AppState, targets: DocumentTargets, anchor: NSView) {
        self.state = state
        self.targets = targets
        self.anchor = anchor
        account = state.sessionEpoch.current
    }

    private func action(
        _ title: String, image: NSImage? = nil, mark: NSControl.StateValue = .off, handler: @escaping () -> Void
    ) -> NSMenuItem {
        ActionMenuItem(title, image: image, state: mark) { [state, account] in
            if state.sessionEpoch.isCurrent(account) { handler() }
        }
    }

    private func fill(_ menu: NSMenu, own: [NSMenuItem], title: String) {
        menu.autoenablesItems = false
        if let heading = targets.menuTitle {
            menu.addItem(Self.heading(heading))
            details.forEach(menu.addItem)
            menu.addItem(.separator())
            menu.addItem(action("Herunterladen…") { self.actions.download(self.targets, in: self.window) })
            files.forEach(menu.addItem)
            menu.addItem(.separator())
            leaving.forEach(menu.addItem)
            menu.addItem(.separator())
            menu.addItem(Self.heading("Nur „\(Self.shortened(title))“"))
            own.forEach(menu.addItem)
        } else {
            own.forEach(menu.addItem)
            menu.addItem(.separator())
            details.forEach(menu.addItem)
            menu.addItem(.separator())
            files.forEach(menu.addItem)
            menu.addItem(.separator())
            leaving.forEach(menu.addItem)
        }
    }

    private var window: NSWindow? { anchor?.window }

    private static func heading(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private static func shortened(_ title: String) -> String { title.count > 40 ? title.prefix(38) + "…" : title }

    // MARK: - Items

    private var details: [NSMenuItem] {
        let isAllowed = actions.canChangeDocuments && !targets.changeable.isEmpty
        func submenu(_ title: String, _ fill: @escaping (NSMenu) -> Void) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            // Without a submenu it cannot be opened, whatever AppKit thinks of its state.
            if isAllowed { item.submenu = LazyMenu(fill) }
            return item
        }
        let items = [
            submenu("Tags", fillTags), submenu("Korrespondent", fillCorrespondents), submenu("Dokumenttyp", fillDocumentTypes),
            action("Eigene Felder…") { self.actions.editCustomFields(of: self.targets, in: self.window) }
        ]
        for item in items where !isAllowed {
            item.isEnabled = false
            item.toolTip = DocumentText.onlyReadable(targets.count)
        }
        return items
    }

    private var files: [NSMenuItem] {
        let allPinned = !targets.documents.isEmpty && targets.documents.allSatisfy { state.isDocumentPinnedOffline($0.id) }
        let pin = action(
            "Dauerhaft lokal behalten",
            image: VectorIcons.icon(.pin, size: 13, template: true),
            mark: allPinned ? .on : .off
        ) {
            self.state.setDocumentsPinnedOffline(!allPinned, documents: self.targets.documents)
        }
        let link = action(targets.isSeveral ? "Freigabelinks kopieren…" : "Freigabelink kopieren") {
            self.actions.copyShareLinks(for: self.targets, in: self.window)
        }
        link.isEnabled = actions.canCreateShareLinks
        return [pin, link, action("Teilen…") {
            if let anchor = self.anchor { self.actions.share(self.targets, from: anchor) }
        }]
    }

    private var leaving: [NSMenuItem] {
        var items: [NSMenuItem] = []
        if actions.canTakeOutOfInbox(targets) {
            items.append(action("Aus dem Posteingang nehmen") { self.actions.takeOutOfInbox(self.targets) })
        }
        items.append(action(targets.isSeveral ? "In Papierkorb verschieben…" : "In Papierkorb verschieben") {
            self.actions.moveToTrash(self.targets, in: self.window)
        })
        return items
    }

    // MARK: - Submenus

    private func fillTags(_ menu: NSMenu) {
        let all = state.tags.map { (choice: ChoiceEntry(id: $0.id, title: $0.name, color: $0.color), documentCount: $0.documentCount ?? 0) }
        let used = targets.documents.map { $0.tags ?? [] }
        let choices = AssignmentChoices(candidates: all, used: used)
        add(choices, to: menu, emptyText: "Keine Tags vorhanden", image: { Self.dot(NSColor.fromHex($0.color) ?? RedesignTheme.accent) }) {
            $0.mark == .all ? .removeTag($0.choice.id) : .addTag($0.choice.id)
        }
        // Tags that all of them have can only be taken off, and that is what the menu above is for.
        let common = used.dropFirst().reduce(Set(used.first ?? [])) { $0.intersection($1) }
        addMore(
            choices, to: menu, searchPlaceholder: "Tag suchen", emptyTitle: nil, selectedID: -1,
            entries: all.map { $0.choice }.filter { !common.contains($0.id) }
        ) { id in id.map { .addTag($0) } }
    }

    private func fillCorrespondents(_ menu: NSMenu) {
        fillSingle(
            menu, all: state.correspondents.map { (ChoiceEntry(id: $0.id, title: $0.name), $0.documentCount ?? 0) },
            used: targets.documents.map { $0.correspondent }, emptyTitle: "Kein Korrespondent", searchPlaceholder: "Korrespondent suchen",
            image: { Self.dot(RedesignTheme.correspondentColor(for: $0.id)) }, assignment: { .correspondent($0) }
        )
    }

    private func fillDocumentTypes(_ menu: NSMenu) {
        fillSingle(
            menu, all: state.documentTypes.map { (ChoiceEntry(id: $0.id, title: $0.name), $0.documentCount ?? 0) },
            used: targets.documents.map { $0.documentType }, emptyTitle: "Kein Dokumenttyp", searchPlaceholder: "Dokumenttyp suchen",
            image: { _ in nil }, assignment: { .documentType($0) }
        )
    }

    /// Of which a document has one or none.
    private func fillSingle(
        _ menu: NSMenu, all: [(choice: ChoiceEntry, documentCount: Int)], used: [Int?], emptyTitle: String,
        searchPlaceholder: String, image: (ChoiceEntry) -> NSImage?, assignment: @escaping (Int?) -> DocumentAssignment
    ) {
        let without = used.filter { $0 == nil }.count
        menu.addItem(item(emptyTitle, nil, without == 0 ? .none : without == used.count ? .all : .some, assignment(nil)))
        menu.addItem(.separator())
        let choices = AssignmentChoices(candidates: all, used: used.map { $0.map { [$0] } ?? [] })
        add(choices, to: menu, emptyText: "Keine vorhanden", image: image) { assignment($0.choice.id) }
        let isSame = Set(used).count == 1
        addMore(
            choices, to: menu, searchPlaceholder: searchPlaceholder, emptyTitle: emptyTitle,
            selectedID: isSame ? used.first ?? nil : -1, entries: all.map { $0.choice }
        ) { assignment($0) }
    }

    private func add(
        _ choices: AssignmentChoices, to menu: NSMenu, emptyText: String, image: (ChoiceEntry) -> NSImage?,
        assignment: (AssignmentChoices.Entry) -> DocumentAssignment
    ) {
        if choices.entries.isEmpty { menu.addItem(Self.heading(emptyText)) }
        for entry in choices.entries {
            menu.addItem(item(entry.choice.title, image(entry.choice), entry.mark, assignment(entry)))
        }
    }

    private func item(
        _ title: String, _ image: NSImage?, _ mark: AssignmentChoices.Mark, _ assignment: DocumentAssignment
    ) -> NSMenuItem {
        let shown: NSControl.StateValue
        switch mark {
        case .none: shown = .off
        case .some: shown = .mixed
        case .all: shown = .on
        }
        return action(title, image: image, mark: shown) { self.actions.assign(assignment, to: self.targets) }
    }

    /// The whole list with a search field, for everything that is not in the menu.
    private func addMore(
        _ choices: AssignmentChoices, to menu: NSMenu, searchPlaceholder: String, emptyTitle: String?, selectedID: Int?,
        entries: [ChoiceEntry], assignment: @escaping (Int?) -> DocumentAssignment?
    ) {
        guard choices.hasMore else { return }
        menu.addItem(.separator())
        menu.addItem(action("Weitere…") {
            guard let anchor = self.anchor, anchor.window != nil else { return }
            Self.popover.close()
            Self.popover.toggle(from: anchor, options: ChoicePopover.Options(
                entries: ChoiceEntry.sorted(entries), selectedID: selectedID, emptyTitle: emptyTitle, searchPlaceholder: searchPlaceholder
            ), onPick: { id in
                guard self.state.sessionEpoch.isCurrent(self.account), let assignment = assignment(id) else { return }
                self.actions.assign(assignment, to: self.targets)
            })
        })
    }

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
            return true
        }
    }
}
