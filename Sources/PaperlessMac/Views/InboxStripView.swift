import AppKit
import PaperlessCore

/// What the strip above a document of the inbox shows.
struct InboxStripState: Equatable {
    var progress = ""
    /// The user may only look at the document, so it cannot leave the inbox.
    var isReadOnly = false
    /// It is being saved, or the next one is looked for.
    var isBusy = false
}

/// Opaque strip above a document that lies in the inbox: how many are left, and the two ways on.
/// It is no glass, because the page has as many pieces of it as it may.
final class InboxStripView: NSView {
    static let height: CGFloat = 44
    private static let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)

    var onFinish: (() -> Void)?
    var onSkip: (() -> Void)?

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let skipButton = PillTextButton(title: "Überspringen", style: .neutral, height: 30)
    private let doneButton = PillIconButton(icon: .check, title: "Erledigt", style: .primary, height: 30, iconSize: 12)
    private var shown: InboxStripState?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        layer?.borderWidth = 1
        icon.image = VectorIcons.icon(.inbox, size: 15, template: true)
        icon.contentTintColor = RedesignTheme.accentText
        label.font = Self.font
        label.textColor = RedesignTheme.textPrimary
        label.lineBreakMode = .byTruncatingTail
        skipButton.toolTip = "Ohne Änderung zum nächsten Dokument im Posteingang (⇧⌘⏎)"
        skipButton.onClick = { [weak self] in self?.onSkip?() }
        doneButton.target = self
        doneButton.action = #selector(doneClicked)
        for view in [icon, label, skipButton, doneButton] as [NSView] { addSubview(view) }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Posteingang")
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ state: InboxStripState) {
        guard state != shown else { return }
        shown = state
        if label.stringValue != state.progress {
            label.stringValue = state.progress
            label.toolTip = state.progress
            needsLayout = true
        }
        doneButton.isEnabled = !state.isReadOnly && !state.isBusy
        skipButton.isEnabled = !state.isBusy
        doneButton.toolTip = state.isReadOnly
            ? "Du darfst dieses Dokument nur ansehen. Deshalb bleibt es im Posteingang."
            : "Speichern, aus dem Posteingang nehmen und das nächste öffnen (⌘⏎)"
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        icon.frame = roundedToPixels(NSRect(x: 16, y: (bounds.height - 15) / 2, width: 15, height: 15))
        var end = bounds.width - 7
        for button in [doneButton, skipButton] as [NSView] {
            let size = button.intrinsicContentSize
            button.frame = roundedToPixels(NSRect(
                x: end - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height
            ))
            end = button.frame.minX - 8
        }
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(x: 40, y: (bounds.height - height) / 2, width: max(0, end - 4 - 40), height: height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveOpaque(RedesignTheme.accentSoft, over: RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
    }

    @objc private func doneClicked() { onFinish?() }

    // MARK: - Demo

    var demoText: String { label.stringValue }
    var demoButtonFrames: [NSRect] { [label, skipButton, doneButton].map { $0.frame } }
    var demoCanFinish: Bool { doneButton.isEnabled }
    func clickForDemo(finish: Bool) { finish ? doneClicked() : skipButton.performClick(nil) }
}
