import AppKit

/// Keeps a pop-up button in step with its data. The menu is built again only if its entries
/// differ, and never while it is open.
final class PopUpMenuFiller: NSObject {
    struct Entry: Equatable {
        let id: Int
        let title: String
    }

    /// Called after the menu was closed if new entries came in while it was open.
    var onMissedUpdate: (() -> Void)?

    private let popup: NSPopUpButton
    private let placeholder: String
    private var entries: [Entry]?
    private var isOpen = false
    private var hasMissedUpdate = false

    init(_ popup: NSPopUpButton, placeholder: String) {
        self.popup = popup
        self.placeholder = placeholder
        super.init()
        guard let menu = popup.menu else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(menuOpened), name: NSMenu.didBeginTrackingNotification, object: menu)
        center.addObserver(self, selector: #selector(menuClosed), name: NSMenu.didEndTrackingNotification, object: menu)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The placeholder comes first and stands for "nothing selected"; its tag is -1.
    func show(_ newEntries: [Entry], selectedID: Int?) {
        guard !isOpen else {
            hasMissedUpdate = true
            return
        }
        if newEntries != entries {
            entries = newEntries
            popup.removeAllItems()
            popup.menu?.addItem(Self.item(title: placeholder, tag: -1))
            for entry in newEntries {
                popup.menu?.addItem(Self.item(title: entry.title, tag: entry.id))
            }
        }
        let index = newEntries.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? 0
        if popup.indexOfSelectedItem != index { popup.selectItem(at: index) }
    }

    static func item(title: String, tag: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.tag = tag
        return item
    }

    @objc private func menuOpened() {
        isOpen = true
    }

    @objc private func menuClosed() {
        // The action of the chosen item is sent after this notification.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isOpen = false
            guard self.hasMissedUpdate else { return }
            self.hasMissedUpdate = false
            self.onMissedUpdate?()
        }
    }
}
