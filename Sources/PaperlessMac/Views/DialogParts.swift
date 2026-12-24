import AppKit
import PaperlessCore

// B7, V3: every sheet of the app looks alike. Title, what it is about, the contents, and one main
// action at the bottom right.

enum DialogMetrics {
    /// To the edge and between groups.
    static let wide: CGFloat = 16
    /// Between the rows of a group.
    static let narrow: CGFloat = 12
    static let titleFont = NSFont.systemFont(ofSize: 17, weight: .bold)
    static let labelFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
}

/// A window without a frame of its own that can still be typed into.
final class DialogPanel: NSPanel {
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Whether the main action is possible now.
    var canConfirm: () -> Bool = { true }

    override var canBecomeKey: Bool { true }

    /// The system lays a ground of its own behind every sheet. Its corners are less round than those of the glass
    /// and look out behind them.
    func beginAsSheet(of host: NSWindow, completion: ((NSApplication.ModalResponse) -> Void)? = nil) {
        host.beginSheet(self, completionHandler: completion)
        hideSystemGround()
    }

    override func becomeKey() {
        super.becomeKey()
        if isSheet { hideSystemGround() }
    }

    private func hideSystemGround() {
        guard let content = contentView, let frame = content.superview else { return }
        let grounds = frame.subviews.filter { $0 !== content && $0 is NSVisualEffectView && !$0.isHidden }
        guard !grounds.isEmpty else { return }
        grounds.forEach { $0.isHidden = true }
        invalidateShadow()
    }

    /// Return in a field.
    func confirm() {
        if canConfirm() { onConfirm?() } else { NSSound.beep() }
    }

    /// Escape, wherever the keyboard is.
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        // Return, Enter and Escape also work if no control has the keyboard.
        switch event.keyCode {
        case 36, 76: confirm()
        case 53: cancelOperation(nil)
        default: super.keyDown(with: event)
        }
    }
}

/// The surface of a dialog with title, text, contents, error and buttons: glass in a window of its own,
/// through which the window below is seen.
final class DialogView: NSView {
    private let glass = GlassSurfaceView(kind: .sheet, blending: .behindWindow, cornerRadius: GlassRadius.dialog)
    private var edge: GlassEdge?
    /// Cuts the edge to the shape of the glass. The window would cut its shadow to a square and leave the rest of it
    /// in the corners; the shadow around the dialog comes from the window itself.
    private let edgeShape = CALayer()
    private var glassObserver: GlassObserver?
    let width: CGFloat
    /// The contents. Everything in it is as wide as the dialog allows.
    let body = NSStackView()
    let confirmButton: PillTextButton
    let cancelButton = PillTextButton(title: "Abbrechen", style: .neutral)
    /// Set apart at the left, for what is neither yes nor no.
    private(set) var sideButton: PillTextButton?

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let badge = NSView()
    private let badgeIcon = NSImageView()
    private var badgeTint: NSColor?
    private let errorBox = NSView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let column = NSStackView()
    private let footer = NSView()

    var contentWidth: CGFloat { width - 2 * DialogMetrics.wide }

    /// - Parameter icon: Small sign beside the title, in the colour of what is at stake.
    init(
        title: String, message: String?, confirmTitle: String, confirmStyle: RedesignTheme.ButtonStyle,
        width: CGFloat, icon: VectorIcons.Name? = nil
    ) {
        self.width = width
        confirmButton = PillTextButton(title: confirmTitle, style: confirmStyle)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 200))
        wantsLayer = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        edgeShape.stopImplicitAnimations()
        edgeShape.cornerRadius = GlassRadius.dialog
        edgeShape.masksToBounds = true
        edgeShape.zPosition = 1
        layer?.addSublayer(edgeShape)
        edge = GlassEdge(on: edgeShape)
        glassObserver = GlassObserver { [weak self] in self?.placeEdge() }
        for button in [cancelButton, confirmButton] { button.isOnGlass = true }

        let textWidth = contentWidth - (icon == nil ? 0 : 36 + DialogMetrics.narrow)
        titleLabel.font = DialogMetrics.titleFont
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.stringValue = title
        messageLabel.font = NSFont.systemFont(ofSize: 12.5)
        messageLabel.textColor = RedesignTheme.secondaryOnGlass
        for label in [titleLabel, messageLabel] {
            label.isSelectable = false
            label.preferredMaxLayoutWidth = textWidth
        }
        showMessage(message ?? "")
        let texts = NSStackView(views: [titleLabel, messageLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 5
        texts.detachesHiddenViews = true

        let head = NSStackView(views: [texts])
        head.orientation = .horizontal
        head.alignment = .top
        head.spacing = DialogMetrics.narrow
        if let icon = icon {
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 18
            badgeTint = confirmStyle == .destructive ? RedesignTheme.dangerOnGlass : RedesignTheme.accentOnGlass
            badgeIcon.image = VectorIcons.icon(icon, size: 16, template: true)
            badgeIcon.contentTintColor = badgeTint
            badgeIcon.frame = NSRect(x: 10, y: 10, width: 16, height: 16)
            badge.addSubview(badgeIcon)
            badge.widthAnchor.constraint(equalToConstant: 36).isActive = true
            badge.heightAnchor.constraint(equalToConstant: 36).isActive = true
            head.insertArrangedSubview(badge, at: 0)
        }

        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = DialogMetrics.narrow
        body.detachesHiddenViews = true

        errorBox.wantsLayer = true
        errorBox.layer?.cornerRadius = RedesignTheme.radiusSM
        errorBox.layer?.borderWidth = 1
        errorBox.isHidden = true
        errorLabel.font = NSFont.systemFont(ofSize: 12)
        errorLabel.textColor = RedesignTheme.dangerOnGlass
        errorLabel.preferredMaxLayoutWidth = contentWidth - 20
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBox.addSubview(errorLabel)

        cancelButton.keyEquivalent = "\u{1b}"
        confirmButton.keyEquivalent = "\r"
        for button in [cancelButton, confirmButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            footer.addSubview(button)
        }

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = DialogMetrics.wide
        column.detachesHiddenViews = true
        column.translatesAutoresizingMaskIntoConstraints = false
        for part in [head, body, errorBox, footer] {
            column.addArrangedSubview(part)
            part.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        }
        body.isHidden = true
        addSubview(column)

        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),

            column.topAnchor.constraint(equalTo: topAnchor, constant: DialogMetrics.wide),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DialogMetrics.wide),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DialogMetrics.wide),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -DialogMetrics.wide),

            errorLabel.topAnchor.constraint(equalTo: errorBox.topAnchor, constant: 8),
            errorLabel.bottomAnchor.constraint(equalTo: errorBox.bottomAnchor, constant: -8),
            errorLabel.leadingAnchor.constraint(equalTo: errorBox.leadingAnchor, constant: 10),
            errorLabel.trailingAnchor.constraint(equalTo: errorBox.trailingAnchor, constant: -10),

            confirmButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            confirmButton.topAnchor.constraint(equalTo: footer.topAnchor),
            confirmButton.bottomAnchor.constraint(equalTo: footer.bottomAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: confirmButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: confirmButton.centerYAnchor)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func showMessage(_ text: String) {
        messageLabel.setText(text)
        messageLabel.setIsHidden(text.isEmpty)
    }

    func addSideButton(title: String, style: RedesignTheme.ButtonStyle) -> PillTextButton {
        let button = PillTextButton(title: title, style: style)
        button.isOnGlass = true
        button.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(button)
        button.leadingAnchor.constraint(equalTo: footer.leadingAnchor).isActive = true
        button.centerYAnchor.constraint(equalTo: footer.centerYAnchor).isActive = true
        sideButton = button
        return button
    }

    // MARK: - Contents

    /// - Parameter gap: Room below it, if it ends a group.
    func add(_ view: NSView, gap: CGFloat? = nil) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        if let gap = gap { body.setCustomSpacing(gap, after: view) }
        body.isHidden = false
    }

    /// A name above the control it belongs to.
    static func labeled(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = DialogMetrics.labelFont
        label.textColor = RedesignTheme.secondaryOnGlass
        let stack = NSStackView(views: [label, control])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    /// Controls of the same width beside each other.
    static func columns(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .top
        row.distribution = .fillEqually
        row.spacing = DialogMetrics.narrow
        return row
    }

    static func hint(_ text: String, width: CGFloat) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11.5)
        label.textColor = RedesignTheme.secondaryOnGlass
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        return label
    }

    func showError(_ message: String?) {
        errorLabel.setText(message ?? "")
        errorBox.setIsHidden(message == nil)
        if let message = message {
            NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
                .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        }
    }

    // MARK: - Appearance

    /// The contents come in a little after the glass that holds them.
    func arrive() { Motion.arrive(column) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeEdge()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { placeEdge() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        placeEdge()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        placeEdge()
    }

    /// Only the light inside is seen of it; line and shadow outside belong to the window.
    private func placeEdge() {
        edgeShape.frame = bounds
        edge?.update(
            bounds: bounds, radius: GlassRadius.dialog, shadow: .floating, mode: GlassEnvironment.shared.mode,
            isDark: RedesignTheme.isDark(effectiveAppearance), scale: window?.backingScaleFactor ?? 2
        )
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: appearance) }
        errorBox.layer?.backgroundColor = color(RedesignTheme.dangerLens)
        errorBox.layer?.borderColor = color(RedesignTheme.dangerBorder)
        if let tint = badgeTint { badge.layer?.backgroundColor = color(tint.faded(0.13)) }
    }
}

/// Shows a `DialogView` as a sheet. It keeps itself alive until it is closed.
class DialogController: NSWindowController {
    let dialog: DialogView
    private static var shownDialogs: [ObjectIdentifier: DialogController] = [:]
    private var onClose: (() -> Void)?

    init(
        title: String, message: String? = nil, confirmTitle: String,
        confirmStyle: RedesignTheme.ButtonStyle = .primary, width: CGFloat = 460, icon: VectorIcons.Name? = nil
    ) {
        dialog = DialogView(
            title: title, message: message, confirmTitle: confirmTitle, confirmStyle: confirmStyle, width: width, icon: icon
        )
        let panel = DialogPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.borderless], backing: .buffered, defer: false
        )
        // Not drawn, but read out by VoiceOver.
        panel.title = title
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.autorecalculatesKeyViewLoop = true
        panel.contentView = dialog
        super.init(window: panel)

        panel.canConfirm = { [weak self] in self?.dialog.confirmButton.isEnabled == true }
        panel.onConfirm = { [weak self] in self?.confirm() }
        panel.onCancel = { [weak self] in
            if self?.dialog.cancelButton.isEnabled == true { self?.cancel() }
        }
        dialog.confirmButton.target = self
        dialog.confirmButton.action = #selector(confirmClicked)
        dialog.cancelButton.target = self
        dialog.cancelButton.action = #selector(cancelClicked)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - For Subclasses

    /// The main action.
    func confirm() {}

    func cancel() { closeDialog() }

    @objc private func confirmClicked() { confirm() }
    @objc private func cancelClicked() { cancel() }

    func showError(_ message: String?) {
        dialog.showError(message)
        fitHeight()
    }

    /// Follows its contents; the top stays where it is.
    func fitHeight() {
        guard let window = window else { return }
        dialog.layoutSubtreeIfNeeded()
        let height = ceil(dialog.fittingSize.height)
        guard height != window.frame.height || dialog.width != window.frame.width else { return }
        var frame = window.frame
        frame.origin.y += frame.height - height
        frame.size = NSSize(width: dialog.width, height: height)
        window.setFrame(frame, display: true)
        window.invalidateShadow()
    }

    // MARK: - Showing

    var isShown: Bool { Self.shownDialogs[ObjectIdentifier(self)] != nil }

    /// Without a window to hang on, it stands alone in the middle of the screen.
    func present(from host: NSWindow?, onClose: (() -> Void)? = nil) {
        guard let window = window as? DialogPanel else { return }
        let key = ObjectIdentifier(self)
        Self.shownDialogs[key] = self
        self.onClose = onClose
        fitHeight()
        if let host = host {
            window.beginAsSheet(of: host) { [weak self] _ in self?.hasClosed() }
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
        dialog.arrive()
    }

    func closeDialog() {
        guard let window = window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.orderOut(nil)
            hasClosed()
        }
    }

    private func hasClosed() {
        Self.shownDialogs[ObjectIdentifier(self)] = nil
        let handler = onClose
        onClose = nil
        handler?()
    }
}

// MARK: - List in a Dialog

/// A box of fixed height with rows that scroll in it.
final class DialogListBox: NSView {
    private let scroll = OverlayScrollView()
    private let stack = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private static let padding: CGFloat = 8

    init(height: CGFloat, spacing: CGFloat, emptyText: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusSM
        layer?.borderWidth = 1

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = DialogFlippedView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        emptyLabel.stringValue = emptyText
        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.textColor = RedesignTheme.textSecondary
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: Self.padding),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Self.padding),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.padding),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.padding),
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ rows: [NSView]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        emptyLabel.isHidden = !rows.isEmpty
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}

/// Contents of a dialog that are longer than the window. They scroll, title and buttons stay.
final class DialogForm: NSView {
    private let scroll = OverlayScrollView()
    private let stack = NSStackView()
    /// Room for the focus ring at the left and for the scroll bar at the right.
    private static let left: CGFloat = 4
    private static let right: CGFloat = 14
    let contentWidth: CGFloat

    init(width: CGFloat, height: CGFloat) {
        contentWidth = width - Self.left - Self.right
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DialogMetrics.narrow
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = DialogFlippedView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -Self.left),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.left),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func add(_ view: NSView, gap: CGFloat? = nil) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        if let gap = gap { stack.setCustomSpacing(gap, after: view) }
    }
}

final class DialogFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A tag with its colour that can be ticked.
final class DialogTagRow: NSView {
    let checkbox: RoundCheckbox
    private let dot = NSView()
    private let color: NSColor
    private let onToggle: (Bool) -> Void

    init(tag: Tag, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
        checkbox = RoundCheckbox(title: tag.name)
        color = NSColor.fromHex(tag.color) ?? RedesignTheme.accent
        self.onToggle = onToggle
        super.init(frame: .zero)
        checkbox.isOn = isOn
        checkbox.target = self
        checkbox.action = #selector(toggled)
        checkbox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        for part in [checkbox, dot] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.trailingAnchor.constraint(lessThanOrEqualTo: dot.leadingAnchor, constant: -8),
            dot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggled() { onToggle(checkbox.isOn) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        dot.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: effectiveAppearance)
    }
}

// MARK: - Check Box with Text

/// The round check mark of the app (B5) with a text beside it. Otherwise a plain check box.
class RoundCheckbox: RingButton {
    private static let size: CGFloat = 18
    private let text: String

    init(title: String) {
        text = title
        super.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
        imagePosition = .imageLeading
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    var isOn: Bool {
        get { state == .on }
        set { state = newValue ? .on : .off }
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.45 }
    }

    override var focusRingRect: NSRect {
        guard let frame = cell?.imageRect(forBounds: bounds), frame.width > 0 else { return bounds }
        return NSRect(x: frame.midX - Self.size / 2, y: frame.midY - Self.size / 2, width: Self.size, height: Self.size)
    }
    override var focusRingRadius: CGFloat { Self.size / 2 }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 4, height: max(20, base.height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        image = Self.picture(isOn: false, appearance: effectiveAppearance)
        alternateImage = Self.picture(isOn: true, appearance: effectiveAppearance)
        attributedTitle = NSAttributedString(string: " \(text)", attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium), .foregroundColor: RedesignTheme.textPrimary
        ])
    }

    private static func picture(isOn: Bool, appearance: NSAppearance) -> NSImage {
        func color(_ color: NSColor) -> NSColor { NSColor(cgColor: RedesignTheme.resolveCGColor(color, for: appearance)) ?? color }
        let fill = color(isOn ? RedesignTheme.accent : RedesignTheme.bgSurface)
        let border = color(isOn ? RedesignTheme.accent : RedesignTheme.borderStrong)
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
            fill.setFill()
            circle.fill()
            border.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
            guard isOn else { return true }
            let check = NSBezierPath()
            check.move(to: NSPoint(x: rect.width * 0.29, y: rect.height * 0.49))
            check.line(to: NSPoint(x: rect.width * 0.44, y: rect.height * 0.34))
            check.line(to: NSPoint(x: rect.width * 0.72, y: rect.height * 0.65))
            check.lineWidth = 1.8
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
            return true
        }
    }
}
