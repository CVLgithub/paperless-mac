import AppKit
import PaperlessCore

// Building blocks of the inspector on the detail page (D1–D5).

/// Grey heading of a section, with a count and a button if it needs them.
final class SectionHeadingView: NSView {
    static let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)

    let button: NSButton?
    private let title: String
    private let label: NSTextField

    init(_ title: String, button: NSButton? = nil) {
        self.title = title
        self.button = button
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        label.font = Self.font
        label.textColor = RedesignTheme.secondaryOnGlass
        addSubview(label)
        if let button = button { addSubview(button) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Nothing and zero show the title alone.
    func setCount(_ count: Int?) {
        let text = count.map { $0 > 0 ? "\(title) (\($0))" : title } ?? title
        guard label.stringValue != text else { return }
        label.stringValue = text
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(16, button?.intrinsicContentSize.height ?? 0))
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        var right = bounds.width
        if let button = button {
            let size = button.intrinsicContentSize
            button.frame = roundedToPixels(NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height
            ))
            right = button.frame.minX - 8
        }
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(x: 0, y: (bounds.height - height) / 2, width: max(0, right), height: height))
    }
}

// MARK: - Tags

/// The tags of the document in as many lines as they need, with "+ Tag" at the end (D4).
final class TagFlowView: NSView {
    struct Chip: Equatable {
        let id: Int
        let name: String
        let color: String?
    }

    static let pillHeight: CGFloat = 27

    var onRemove: ((Int) -> Void)?
    let addButton: PillIconButton = {
        let button = PillIconButton(icon: .plus, title: "Tag", style: .accentSoft, height: TagFlowView.pillHeight, iconSize: 10)
        button.isOnGlass = true
        return button
    }()

    private var chips: [Chip] = []
    private var pills: [TagPillView] = []

    /// - Parameter width: The number of lines depends on it, so it is fixed from the start.
    init(width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.pillHeight))
        addButton.toolTip = "Tag hinzufügen"
        addButton.setAccessibilityLabel("Tag hinzufügen")
        addSubview(addButton)
        placePills()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ newChips: [Chip]) {
        guard newChips != chips else { return }
        // Those that stay keep their view.
        var known: [Int: TagPillView] = [:]
        for (chip, pill) in zip(chips, pills) {
            if newChips.contains(chip) { known[chip.id] = pill } else { pill.removeFromSuperview() }
        }
        pills = newChips.map { chip in
            if let pill = known[chip.id] { return pill }
            let pill = TagPillView(chip: chip) { [weak self] in self?.onRemove?(chip.id) }
            addSubview(pill)
            return pill
        }
        chips = newChips
        placePills()
        invalidateIntrinsicContentSize()
    }

    private var frames: [NSRect] {
        WrappingRows.frames(
            widths: pills.map { $0.fullWidth } + [ceil(addButton.intrinsicContentSize.width)],
            available: bounds.width, height: Self.pillHeight, spacing: 6, lineSpacing: 6
        )
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: frames.last?.maxY ?? Self.pillHeight)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNew = newSize.width != frame.width
        super.setFrameSize(newSize)
        if isNew { placePills() }
    }

    private func placePills() {
        for (view, frame) in zip(pills as [NSView] + [addButton], frames) { view.frame = roundedToPixels(frame) }
    }
}

private final class TagPillView: NSView {
    private static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private let dot = NSView()
    private let label: NSTextField
    private let removeButton = NSButton()
    private let color: NSColor
    private let onRemove: () -> Void

    init(chip: TagFlowView.Chip, onRemove: @escaping () -> Void) {
        color = NSColor.fromHex(chip.color) ?? RedesignTheme.accent
        label = NSTextField(labelWithString: chip.name)
        self.onRemove = onRemove
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = TagFlowView.pillHeight / 2
        layer?.borderWidth = 1
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        label.font = Self.font
        label.textColor = RedesignTheme.textPrimary
        label.lineBreakMode = .byTruncatingTail
        toolTip = chip.name
        removeButton.isBordered = false
        removeButton.image = VectorIcons.icon(.close, size: 9, template: true)
        removeButton.imagePosition = .imageOnly
        removeButton.contentTintColor = RedesignTheme.secondaryOnGlass
        removeButton.toolTip = "Tag „\(chip.name)“ entfernen"
        removeButton.setAccessibilityLabel("Tag \(chip.name) entfernen")
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        for view in [dot, label, removeButton] as [NSView] { addSubview(view) }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var fullWidth: CGFloat { 10 + 7 + 7 + ValueStyle.width(of: label.stringValue, font: Self.font) + 5 + 16 + 6 }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        dot.frame = roundedToPixels(NSRect(x: 10, y: (bounds.height - 7) / 2, width: 7, height: 7))
        removeButton.frame = roundedToPixels(NSRect(x: bounds.width - 22, y: (bounds.height - 16) / 2, width: 16, height: 16))
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(
            x: 24, y: (bounds.height - height) / 2, width: max(0, removeButton.frame.minX - 5 - 24), height: height
        ))
    }

    @objc private func removeClicked() { onRemove() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        dot.layer?.backgroundColor = RedesignTheme.resolveCGColor(color, for: appearance)
    }
}

// MARK: - File

/// `PDF · 2 Seiten · 180 KB` (D2). The real local file can be dragged from here straight into the
/// Finder, Mail or any browser upload field.
final class DraggableFileChipView: NSView, NSDraggingSource {
    private let backdrop = ValueBackdropView()
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var hover: HoverTracker?

    private var document: PaperlessDocument?
    private weak var state: AppState?
    private var mouseDownPoint: NSPoint?

    init() {
        super.init(frame: .zero)
        addSubview(backdrop)
        iconView.image = VectorIcons.icon(.dragFile, size: 14, template: true)
        iconView.contentTintColor = RedesignTheme.secondaryOnGlass
        addSubview(iconView)
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = RedesignTheme.secondaryOnGlass
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        hover = HoverTracker(self) { [weak self] in self?.backdrop.isHovered = $0 }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }

    override var isFlipped: Bool { true }
    override var alignmentRectInsets: NSEdgeInsets { ValueStyle.groundInsets }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 24) }

    var shownText: String { label.stringValue }

    func configure(document: PaperlessDocument, state: AppState, text: String, isLocallyReady: Bool) {
        self.document = document
        self.state = state
        label.setText(text)
        let hint = isLocallyReady
            ? "In den Finder, eine Mail oder den Browser ziehen"
            : "Datei wird zum Ziehen vorbereitet …"
        toolTip = "\(FilenameBuilder.suggestedFilename(for: document))\n\(hint)"
        setAccessibilityLabel("Datei: \(text). \(hint)")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let left = ValueStyle.outset
        backdrop.frame = bounds
        iconView.frame = roundedToPixels(NSRect(x: left, y: (bounds.height - 14) / 2, width: 14, height: 14))
        let height = label.intrinsicContentSize.height
        label.place(NSRect(
            x: left + 20, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * left - 20), height: height
        ))
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint,
              let document = document,
              let state = state else { return }
        let current = convert(event.locationInWindow, from: nil)
        let dist = hypot(current.x - start.x, current.y - start.y)
        guard dist >= 4 else { return }
        mouseDownPoint = nil

        let writer = DragFileManager.shared.makePasteboardWriter(for: document, state: state)
        let item = NSDraggingItem(pasteboardWriter: writer)
        let dragImage = VectorIcons.icon(.document, size: 32, template: false)
        item.setDraggingFrame(NSRect(x: current.x - 16, y: current.y - 16, width: 32, height: 32), contents: dragImage)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }
}

// MARK: - Subpages

/// "‹ Zurück zu Details" and the name of the page below it.
final class SubpageHeaderView: NSView {
    static let height: CGFloat = 62
    private let backButton = NSButton()
    private let label: NSTextField
    private let onBack: () -> Void

    init(title: String, onBack: @escaping () -> Void) {
        self.onBack = onBack
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        backButton.isBordered = false
        backButton.image = VectorIcons.icon(.chevronLeft, size: 11, template: true)
        backButton.imagePosition = .imageLeading
        backButton.imageHugsTitle = true
        backButton.contentTintColor = RedesignTheme.accentOnGlass
        backButton.attributedTitle = NSAttributedString(string: " Zurück zu Details", attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: RedesignTheme.accentOnGlass
        ])
        backButton.toolTip = "Zurück zu Details"
        backButton.setAccessibilityLabel("Zurück zu Details")
        backButton.target = self
        backButton.action = #selector(backClicked)
        addSubview(backButton)
        label.font = TitleEditorView.font
        label.textColor = RedesignTheme.textPrimary
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        backButton.frame = NSRect(x: 0, y: 0, width: min(bounds.width, ceil(backButton.intrinsicContentSize.width) + 4), height: 24)
        let height = label.intrinsicContentSize.height
        label.place(NSRect(x: 0, y: 36, width: bounds.width, height: height))
    }

    @objc private func backClicked() { onBack() }

    func goBackForDemo() { backButton.performClick(nil) }
}
