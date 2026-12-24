import AppKit

/// Opens the menu of macOS with the iPhones and iPads nearby. What they send goes to the importer.
final class DeviceScanButton: NSView {
    private let importer: FileImporter
    private let button = PillIconButton(icon: .phone, title: "Vom iPhone scannen")

    init(importer: FileImporter) {
        self.importer = importer
        super.init(frame: .zero)
        button.target = self
        button.action = #selector(showMenu)
        button.toolTip = "Seiten mit dem iPhone oder iPad scannen oder fotografieren"
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // It gets the keyboard for the menu only; with the Tab key one reaches the button.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    override func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        importer.requestor(forSendType: sendType, returnType: returnType)
            ?? super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    /// AppKit adds the devices by itself to a context menu, if whoever has the keyboard takes pictures.
    @objc private func showMenu() {
        guard let window = window else { return }
        let menu = NSMenu(title: "Vom iPhone scannen")
        // Without a device in reach the menu would be empty and the button seem broken.
        menu.addItem(withTitle: "Gerät fehlt? So geht es …", action: #selector(showHelp), keyEquivalent: "").target = self
        window.makeFirstResponder(self)
        let corner = NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 4 : button.bounds.minY - 4)
        // The place of the real event is that of the mouse, and with the keyboard it has none.
        guard let event = NSEvent.mouseEvent(
            with: .leftMouseUp, location: button.convert(corner, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 0
        ) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: button)
    }

    @objc private func showHelp() {
        ConfirmDialog.tell(
            "Mit dem iPhone oder iPad scannen",
            message: "Wähle im Menü dein Gerät und dann „Dokumente scannen“. Der fertige Scan erscheint hier in der Liste.\n\n"
                + "Dein Gerät fehlt im Menü? Dann prüfe:\n"
                + "• Es ist entsperrt und liegt in der Nähe.\n"
                + "• WLAN und Bluetooth sind auf beiden Geräten an.\n"
                + "• Beide nutzen dieselbe Apple-ID, und die Zwei-Faktor-Anmeldung ist an.\n"
                + "• Auf dem Gerät läuft iOS 12 oder neuer.",
            icon: .phone, in: window
        )
    }
}
