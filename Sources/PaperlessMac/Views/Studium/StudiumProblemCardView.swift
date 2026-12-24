import AppKit
import PaperlessCore

/// White card for one document or event (P2–P4): title, one grey line, the message, events to pick
/// and on the right the actions. If the window is too narrow for both, message and events take the
/// full width below the actions.
final class StudiumProblemCardView: NSView {
    struct Message {
        let text: String
        let isProblem: Bool
    }

    struct Content {
        var title: String
        /// Opens the document; without it the title is plain text.
        var onOpen: (() -> Void)?
        var titleChip: StudiumChipView?
        var meta: String
        var messages: [Message] = []
        /// Events to pick with one click.
        var suggestions: [PillTextButton] = []
        /// Grey sentence at the end.
        var note: String?
        /// First of the actions; it only opens something, so it can be used while the card is busy.
        var openButton: NSButton?
        var actions: [NSButton] = []
    }

    /// Which part of a card has the keyboard focus.
    struct FocusPosition {
        /// Nothing for the title of the card.
        let button: String?
        let showsRing: Bool
    }

    private static let padding: CGFloat = 16
    private static let actionGap: CGFloat = 8
    private static let columnGap: CGFloat = 20
    /// Texts next to the actions would be too narrow to read.
    private static let shortestColumn: CGFloat = 320
    private static let messageFont = NSFont.systemFont(ofSize: 12)
    private static let messageIcon: CGFloat = 13

    private let content: Content
    private let actions: [NSButton]
    private let titleView: NSView
    private let metaLabel = NSTextField(wrappingLabelWithString: "")
    private var messageViews: [(icon: NSImageView, label: NSTextField)] = []
    private let noteLabel: NSTextField?
    private var lastShadowSize: NSSize = .zero
    private var heightConstraint: NSLayoutConstraint?

    init(_ content: Content) {
        self.content = content
        actions = [content.openButton].compactMap { $0 } + content.actions
        if let onOpen = content.onOpen {
            titleView = ProblemsLinkButton(title: content.title, handler: onOpen)
        } else {
            let label = NSTextField(labelWithString: content.title)
            label.font = RedesignTheme.fontRowTitle
            label.textColor = RedesignTheme.textPrimary
            label.lineBreakMode = .byTruncatingTail
            titleView = label
        }
        noteLabel = content.note.map { NSTextField(wrappingLabelWithString: $0) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        shadow = NSShadow()
        layer?.masksToBounds = false
        layer?.cornerRadius = RedesignTheme.radiusMD
        layer?.borderWidth = 1

        addSubview(titleView)
        if let chip = content.titleChip { addSubview(chip) }
        metaLabel.stringValue = content.meta
        metaLabel.font = RedesignTheme.fontMeta
        metaLabel.textColor = RedesignTheme.textSecondary
        // The date is at its end and must not get lost beside the actions of a narrow window.
        metaLabel.maximumNumberOfLines = 2
        metaLabel.cell?.truncatesLastVisibleLine = true
        metaLabel.isSelectable = false
        metaLabel.toolTip = content.meta
        addSubview(metaLabel)
        for message in content.messages { add(message) }
        if let label = noteLabel {
            label.font = Self.messageFont
            label.textColor = RedesignTheme.textSecondary
            label.isSelectable = false
            addSubview(label)
        }
        content.suggestions.forEach(addSubview)
        actions.forEach(addSubview)

        let height = heightAnchor.constraint(equalToConstant: 80)
        height.isActive = true
        heightConstraint = height
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// An action is running: nothing else can be chosen until it has ended.
    var isBusy = false {
        didSet {
            guard isBusy != oldValue else { return }
            content.suggestions.forEach { $0.isEnabled = !isBusy }
            content.actions.forEach { $0.isEnabled = !isBusy }
        }
    }

    /// Height until the first layout.
    var startHeight: CGFloat = 80 {
        didSet { if startHeight > 0 { heightConstraint?.constant = startHeight } }
    }

    // MARK: - Keyboard focus

    var focusPosition: FocusPosition? {
        guard let focused = window?.firstResponder as? NSView, focused.isDescendant(of: self) else { return nil }
        guard let button = focused as? RingButton else { return nil }
        return FocusPosition(button: button === titleView ? nil : button.title, showsRing: button.hasKeyboardFocus)
    }

    /// Takes over the focus from the card that was here before.
    func restoreFocus(at position: FocusPosition) {
        let buttons: [NSView] = content.suggestions + actions
        let same = buttons.first { ($0 as? NSButton)?.title == position.button }
        ((same ?? titleView) as? RingButton)?.takeOverFocus(showsRing: position.showsRing)
    }

    private func add(_ message: Message) {
        let color = message.isProblem ? RedesignTheme.danger : RedesignTheme.textSecondary
        let icon = NSImageView()
        icon.image = VectorIcons.icon(message.isProblem ? .warning : .info, size: Self.messageIcon, template: true)
        icon.contentTintColor = color
        let label = NSTextField(wrappingLabelWithString: message.text)
        label.font = Self.messageFont
        label.textColor = color
        label.isSelectable = false
        addSubview(icon)
        addSubview(label)
        messageViews.append((icon, label))
    }

    // MARK: - Layout

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        let needed = arrange(width: bounds.width)
        if let constraint = heightConstraint, abs(constraint.constant - needed) > 0.5 { constraint.constant = needed }
        letOverflow()
        if bounds.size != lastShadowSize {
            lastShadowSize = bounds.size
            let radius = min(RedesignTheme.radiusMD, bounds.width / 2, bounds.height / 2)
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    /// Places everything and returns the height it takes.
    private func arrange(width: CGFloat) -> CGFloat {
        let left = Self.padding, right = width - Self.padding
        let actionArea = placeActions(left: left, right: right)
        let columnWidth = actionArea.minX - Self.columnGap - left
        let isColumn = columnWidth >= Self.shortestColumn

        // The title always stays beside the actions, unless they fill the whole line.
        let isTitleBeside = columnWidth >= 150
        var y = isTitleBeside ? Self.padding : actionArea.bottom + 10
        let titleWidth = isTitleBeside ? columnWidth : right - left
        y = placeHead(x: left, y: y, width: titleWidth)

        if !isColumn { y = max(y, actionArea.bottom) }
        let bodyWidth = isColumn ? columnWidth : right - left
        for (icon, label) in messageViews {
            y += 9
            let height = textHeight(label, width: bodyWidth - 20)
            icon.frame = roundedToPixels(NSRect(x: left, y: y + 2, width: Self.messageIcon, height: Self.messageIcon))
            label.place(NSRect(x: left + 20, y: y, width: bodyWidth - 20, height: height))
            y += height
        }
        if let label = noteLabel {
            y += 9
            let height = textHeight(label, width: bodyWidth)
            label.place(NSRect(x: left, y: y, width: bodyWidth, height: height))
            y += height
        }
        if !content.suggestions.isEmpty {
            y += 11
            let widths = content.suggestions.map { $0.intrinsicContentSize.width }
            let frames = WrappingRows.frames(
                widths: widths, available: bodyWidth, height: Self.actionHeight, spacing: 8, lineSpacing: 8
            )
            for (button, frame) in zip(content.suggestions, frames) {
                button.frame = roundedToPixels(frame.offsetBy(dx: left, dy: y))
            }
            y += frames.last?.maxY ?? 0
        }
        return ceil(max(y, actionArea.bottom) + Self.padding)
    }

    private static let actionHeight: CGFloat = 32

    /// Right-aligned, in several lines if one is not enough.
    private func placeActions(left: CGFloat, right: CGFloat) -> (minX: CGFloat, bottom: CGFloat) {
        guard !actions.isEmpty else { return (right + Self.columnGap, 0) }
        let widths = actions.map { $0.intrinsicContentSize.width }
        let frames = WrappingRows.frames(
            widths: widths, available: right - left, height: Self.actionHeight, spacing: Self.actionGap, lineSpacing: 8
        )
        var minX = right
        for (button, frame) in zip(actions, frames) {
            let lineEnd = frames.filter { $0.minY == frame.minY }.map { $0.maxX }.max() ?? frame.maxX
            let x = right - lineEnd + frame.minX
            minX = min(minX, x)
            button.frame = roundedToPixels(NSRect(
                x: x, y: Self.padding - 2 + frame.minY, width: frame.width, height: frame.height
            ))
        }
        return (minX, Self.padding - 2 + (frames.last?.maxY ?? 0))
    }

    private func placeHead(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let titleHeight = ValueStyle.lineHeight(of: RedesignTheme.fontRowTitle)
        let chipSize = content.titleChip?.fittingSize ?? .zero
        let chipRoom = chipSize.width > 0 ? chipSize.width + 8 : 0
        let titleWidth = min(ValueStyle.width(of: content.title, font: RedesignTheme.fontRowTitle) + 2, width - chipRoom)
        titleView.place(NSRect(x: x, y: y, width: max(0, titleWidth), height: titleHeight))
        content.titleChip?.frame = roundedToPixels(NSRect(
            x: x + titleWidth + 8, y: y + (titleHeight - chipSize.height) / 2, width: chipSize.width, height: chipSize.height
        ))
        let line = ValueStyle.lineHeight(of: RedesignTheme.fontMeta)
        let isLong = ValueStyle.width(of: content.meta, font: RedesignTheme.fontMeta) > width
        let metaHeight = isLong ? 2 * line : line
        metaLabel.place(NSRect(x: x, y: y + titleHeight + 4, width: width, height: metaHeight))
        return y + titleHeight + 4 + metaHeight
    }

    private func textHeight(_ label: NSTextField, width: CGFloat) -> CGFloat {
        ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? 16)
    }

    // MARK: - Colours

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        RedesignTheme.Shadow.card.apply(to: layer, appearance: appearance)
    }

    // MARK: - For the check in CI

    var suggestionCount: Int { content.suggestions.count }

    /// Nothing leaves the card or lies on top of something else.
    var isTidy: Bool {
        layoutSubtreeIfNeeded()
        // One by one: as a single sum of arrays this kept the compiler busy for a minute.
        var parts: [NSView] = [titleView, metaLabel]
        for message in messageViews { parts.append(message.label) }
        if let note = noteLabel { parts.append(note) }
        for suggestion in content.suggestions { parts.append(suggestion) }
        for action in actions { parts.append(action) }
        let frames = parts.map { $0.alignmentRect(forFrame: $0.frame) }
        let isInside = frames.allSatisfy { $0.minX >= 0 && $0.maxX <= bounds.width && $0.maxY <= bounds.height }
        let areApart = frames.indices.allSatisfy { index in
            frames[(index + 1)...].allSatisfy { !$0.insetBy(dx: 0.6, dy: 0.6).intersects(frames[index]) }
        }
        return isInside && areApart
    }
}

/// Title that opens a document.
final class ProblemsLinkButton: RingButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        isBordered = false
        alignment = .left
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: RedesignTheme.fontRowTitle, .foregroundColor: RedesignTheme.accentText]
        )
        lineBreakMode = .byTruncatingTail
        toolTip = "\(title) öffnen"
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { handler() }
}
