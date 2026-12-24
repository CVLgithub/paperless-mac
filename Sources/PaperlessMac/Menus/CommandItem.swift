import AppKit

/// A menu item that knows what it does, when it can and how it looks right now.
final class CommandItem: NSMenuItem, NSMenuItemValidation {
    private let isAvailable: () -> Bool
    private let update: ((NSMenuItem) -> Void)?
    private let run: () -> Void

    /// - Parameters:
    ///   - isAvailable: Asked whenever the menu opens and before a key does something.
    ///   - update: Sets title and check mark before the menu is shown.
    init(
        _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
        when isAvailable: @escaping () -> Bool = { true }, update: ((NSMenuItem) -> Void)? = nil,
        run: @escaping () -> Void
    ) {
        self.isAvailable = isAvailable
        self.update = update
        self.run = run
        super.init(title: title, action: #selector(runCommand), keyEquivalent: key)
        keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        update?(menuItem)
        return isAvailable()
    }

    @objc private func runCommand() { run() }
}

extension NSMenuItem {
    /// Only text: a heading, or something there is nothing to do about.
    static func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    convenience init(submenu: NSMenu) {
        self.init(title: submenu.title, action: nil, keyEquivalent: "")
        self.submenu = submenu
    }

    func setChecked(_ isChecked: Bool) { state = isChecked ? .on : .off }
}

extension NSMenu {
    /// Leaves out empty groups, so that no two lines follow each other.
    convenience init(title: String, groups: [[NSMenuItem]]) {
        self.init(title: title)
        add(groups)
    }

    func add(_ groups: [[NSMenuItem]]) {
        for group in groups where !group.isEmpty {
            if numberOfItems > 0 { addItem(.separator()) }
            group.forEach { addItem($0) }
        }
    }

    /// An item can only be in one menu.
    func takeItems(of other: NSMenu) {
        for item in other.items {
            other.removeItem(item)
            addItem(item)
        }
    }
}

/// Fills a submenu when it opens. Its items have no keys, so nothing is built when a key is pressed.
final class MenuFiller: NSObject, NSMenuDelegate {
    private let fill: (NSMenu) -> Void

    init(_ fill: @escaping (NSMenu) -> Void) { self.fill = fill }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        fill(menu)
    }

    func menuHasKeyEquivalent(
        _ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        action: UnsafeMutablePointer<Selector?>
    ) -> Bool {
        false
    }
}
