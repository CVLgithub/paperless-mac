import AppKit
import PaperlessCore
import QuartzCore

// MARK: - Shared Pill Buttons (G4)

/// A disabled pill becomes paler as a whole. AppKit would fade its text and icon once more, until
/// nobody can read them.
final class PillButtonCell: NSButtonCell {
    override init(textCell string: String) {
        super.init(textCell: string)
        imageDimsWhenDisabled = false
    }

    override init(imageCell image: NSImage?) {
        super.init(imageCell: image)
        imageDimsWhenDisabled = false
    }

    required init(coder: NSCoder) { fatalError() }

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        guard !isEnabled else { return super.drawTitle(title, withFrame: frame, in: controlView) }
        let text = attributedTitle
        let size = text.size()
        let hasIcon = image != nil && imagePosition != .noImage
        text.draw(at: NSPoint(
            x: hasIcon ? frame.minX : frame.midX - size.width / 2, y: frame.midY - size.height / 2
        ))
        return frame
    }
}

/// Colours of a button in one of the common styles.
private struct ButtonLook {
    let fill: NSColor
    let border: NSColor?
    let text: NSColor
    let weight: NSFont.Weight

    init(_ style: RedesignTheme.ButtonStyle, isHovered: Bool, isOnGlass: Bool) {
        switch style {
        case .primary:
            fill = isHovered ? RedesignTheme.accentHover : RedesignTheme.accent
            border = nil
            text = .white
            weight = .semibold
        case .destructive:
            fill = isHovered ? RedesignTheme.dangerFillHover : RedesignTheme.dangerFill
            border = nil
            text = .white
            weight = .semibold
        case .accentSoft where isOnGlass:
            fill = isHovered ? RedesignTheme.lensHover : RedesignTheme.lens
            border = nil
            text = RedesignTheme.accentOnGlass
            weight = .semibold
        case .accentSoft:
            fill = isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft
            border = RedesignTheme.accent.faded(0.28)
            text = RedesignTheme.accentText
            weight = .semibold
        case .dangerSoft where isOnGlass:
            fill = isHovered ? RedesignTheme.dangerLensHover : RedesignTheme.dangerLens
            border = nil
            text = RedesignTheme.dangerOnGlass
            weight = .semibold
        case .dangerSoft:
            fill = isHovered ? RedesignTheme.danger.faded(0.20) : RedesignTheme.dangerSoft
            border = RedesignTheme.dangerBorder
            text = RedesignTheme.danger
            weight = .semibold
        case .neutral:
            fill = isHovered ? RedesignTheme.bgPillHover : RedesignTheme.bgPill
            border = RedesignTheme.borderSubtle
            text = RedesignTheme.textPrimary
            weight = .medium
        case .surface:
            fill = isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface
            border = RedesignTheme.borderSubtle
            text = RedesignTheme.textPrimary
            weight = .medium
        }
    }

    /// - Parameter capsule: Set if the button is a piece of glass itself.
    func apply(
        to layer: CALayer?, appearance: NSAppearance, style: RedesignTheme.ButtonStyle, isHovered: Bool, capsule: GlassCapsule?
    ) {
        if let capsule = capsule {
            let isPlain = style == .neutral || style == .surface
            let isTinted = style == .primary || style == .destructive
            capsule.apply(isHovered: isHovered, fill: isPlain ? nil : fill, isTinted: isTinted)
            return
        }
        layer?.backgroundColor = RedesignTheme.resolveCGColor(fill, for: appearance)
        layer?.borderWidth = border == nil ? 0 : 1
        layer?.borderColor = border.map { RedesignTheme.resolveCGColor($0, for: appearance) }
    }
}

/// A control of the top bar that is a piece of glass itself. The bar puts the material behind it.
protocol GlassControl: NSView {
    var capsule: GlassCapsule? { get }
    func becomeGlass()
}

/// Rounded pill or circular icon button in one of the common styles.
final class PillIconButton: RingButton, GlassControl {
    override class var cellClass: AnyClass? {
        get { PillButtonCell.self }
        set {}
    }

    var style: RedesignTheme.ButtonStyle {
        didSet {
            if style != oldValue { applyColors() }
        }
    }

    var isActiveState: Bool = false {
        didSet {
            if isActiveState != oldValue { applyColors() }
        }
    }

    /// It lies on glass, where text needs more contrast.
    var isOnGlass = false {
        didSet { if isOnGlass != oldValue { applyColors() } }
    }
    private(set) var capsule: GlassCapsule?

    func becomeGlass() {
        guard capsule == nil else { return }
        capsule = GlassCapsule(self, radius: buttonHeight / 2) { [weak self] in self?.applyColors() }
        isOnGlass = true
    }

    private let buttonHeight: CGFloat
    private let textFont: NSFont
    private var isHovered = false
    private var lastShadowSize: NSSize = .zero
    private var rawTitle: String
    private let isIconTrailing: Bool

    /// - Parameter isIconTrailing: Puts the icon behind the title, as for arrows that lead on. Such
    ///   links are quieter than buttons that do something.
    init(
        icon: VectorIcons.Name,
        title: String?,
        style: RedesignTheme.ButtonStyle = .neutral,
        height: CGFloat = 32,
        iconSize: CGFloat = 14,
        isIconTrailing: Bool = false
    ) {
        self.style = style
        self.isIconTrailing = isIconTrailing
        self.buttonHeight = height
        self.rawTitle = title?.trimmingCharacters(in: .whitespaces) ?? ""
        self.textFont = NSFont.systemFont(
            ofSize: 12.5,
            weight: style == .primary ? .semibold : .medium
        )
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.masksToBounds = false
        imageHugsTitle = true
        layer?.cornerRadius = height / 2
        image = VectorIcons.icon(icon, size: iconSize, template: true)
        font = textFont
        applyTitleLayout()
        applyColors()
        followMouse()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows the text next to the icon, or the icon alone if empty.
    func setTitle(_ newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespaces)
        guard trimmed != rawTitle else { return }
        rawTitle = trimmed
        applyTitleLayout()
        applyColors()
        invalidateIntrinsicContentSize()
    }

    private func applyTitleLayout() {
        imagePosition = rawTitle.isEmpty ? .imageOnly : (isIconTrailing ? .imageTrailing : .imageLeading)
    }

    override var intrinsicContentSize: NSSize {
        if rawTitle.isEmpty {
            return NSSize(width: buttonHeight, height: buttonHeight)
        }
        let base = super.intrinsicContentSize
        return NSSize(width: ceil(base.width) + 22, height: buttonHeight)
    }

    override func layout() {
        super.layout()
        updateShadowPathIfNeeded()
        capsule?.placeEdge()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        capsule?.placeEdge()
    }

    private func showShadow(_ isShown: Bool) {
        if isShown {
            if shadow == nil {
                shadow = NSShadow()
                lastShadowSize = .zero
            }
            RedesignTheme.Shadow.pill.apply(to: layer, appearance: effectiveAppearance)
            updateShadowPathIfNeeded()
        } else if shadow != nil {
            shadow = nil
            layer?.shadowOpacity = 0
        }
    }

    override var isEnabled: Bool {
        didSet { if isEnabled != oldValue { alphaValue = isEnabled ? 1 : 0.45 } }
    }

    private func updateShadowPathIfNeeded() {
        guard shadow != nil else { return }
        letOverflow()
        guard bounds.size != lastShadowSize else { return }
        lastShadowSize = bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(buttonHeight / 2, bounds.width / 2, bounds.height / 2)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if isHovered, !isUnderMouse {
            isHovered = false
            applyColors()
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        let effectiveStyle: RedesignTheme.ButtonStyle = isActiveState ? .accentSoft : style
        let look = ButtonLook(effectiveStyle, isHovered: isHovered, isOnGlass: isOnGlass)
        look.apply(to: layer, appearance: appearance, style: effectiveStyle, isHovered: isHovered, capsule: capsule)
        showShadow(effectiveStyle == .surface && capsule == nil)
        let isQuiet = effectiveStyle == .surface || (effectiveStyle == .neutral && isIconTrailing)
        let quietColor = isOnGlass ? RedesignTheme.secondaryOnGlass : RedesignTheme.textSecondary
        let foreground = isQuiet && !isHovered ? quietColor : look.text

        contentTintColor = foreground
        if rawTitle.isEmpty {
            if !title.isEmpty || attributedTitle.length > 0 {
                title = ""
                attributedTitle = NSAttributedString(string: "")
            }
        } else {
            attributedTitle = NSAttributedString(
                string: isIconTrailing ? rawTitle + " " : " " + rawTitle,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: look.weight),
                    // On white only the icon is grey, as in the web interface.
                    .foregroundColor: effectiveStyle == .surface ? look.text : foreground
                ]
            )
        }
    }
}

/// Rounded text pill in one of the common styles (G4).
final class PillTextButton: RingButton, GlassControl {
    override class var cellClass: AnyClass? {
        get { PillButtonCell.self }
        set {}
    }

    var style: RedesignTheme.ButtonStyle {
        didSet {
            if style != oldValue { applyColors() }
        }
    }

    /// It lies on glass, where text needs more contrast.
    var isOnGlass = false {
        didSet { if isOnGlass != oldValue { applyColors() } }
    }
    private(set) var capsule: GlassCapsule?

    func becomeGlass() {
        guard capsule == nil else { return }
        capsule = GlassCapsule(self, radius: buttonHeight / 2) { [weak self] in self?.applyColors() }
        isOnGlass = true
    }

    private let buttonHeight: CGFloat
    private var isHovered = false
    private var lastShadowSize: NSSize = .zero
    private var rawTitle: String
    /// Small grey words behind the title.
    private let note: String?
    /// In place of a target with an action.
    var onClick: (() -> Void)? {
        didSet {
            target = self
            action = #selector(clicked)
        }
    }

    init(title: String, note: String? = nil, style: RedesignTheme.ButtonStyle, height: CGFloat = 32) {
        self.style = style
        self.buttonHeight = height
        self.note = note
        self.rawTitle = title
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.cornerRadius = height / 2
        font = NSFont.systemFont(ofSize: 12.5, weight: style == .primary ? .semibold : .medium)
        applyColors()
        followMouse()
    }

    convenience init(title: String, primary: Bool, height: CGFloat = 32) {
        self.init(title: title, style: primary ? .primary : .neutral, height: height)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onClick?() }

    func setTitle(_ newTitle: String) {
        guard rawTitle != newTitle else { return }
        rawTitle = newTitle
        title = newTitle
        applyColors()
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: ceil(base.width) + 26, height: buttonHeight)
    }

    override func layout() {
        super.layout()
        updateShadowPathIfNeeded()
        capsule?.placeEdge()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        capsule?.placeEdge()
    }

    private func showShadow(_ isShown: Bool) {
        if isShown {
            if shadow == nil {
                shadow = NSShadow()
                lastShadowSize = .zero
            }
            RedesignTheme.Shadow.pill.apply(to: layer, appearance: effectiveAppearance)
            updateShadowPathIfNeeded()
        } else if shadow != nil {
            shadow = nil
            layer?.shadowOpacity = 0
        }
    }

    override var isEnabled: Bool {
        didSet { if isEnabled != oldValue { alphaValue = isEnabled ? 1 : 0.45 } }
    }

    private func updateShadowPathIfNeeded() {
        guard shadow != nil else { return }
        letOverflow()
        guard bounds.size != lastShadowSize else { return }
        lastShadowSize = bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(buttonHeight / 2, bounds.width / 2, bounds.height / 2)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if isHovered, !isUnderMouse {
            isHovered = false
            applyColors()
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        let showsHover = isHovered && isEnabled
        let look = ButtonLook(style, isHovered: showsHover, isOnGlass: isOnGlass)
        look.apply(to: layer, appearance: appearance, style: style, isHovered: showsHover, capsule: capsule)
        showShadow(style == .surface && capsule == nil)

        let text = NSMutableAttributedString(
            string: rawTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: look.weight),
                .foregroundColor: look.text
            ]
        )
        if let note = note {
            text.append(NSAttributedString(string: "  \(note)", attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: isOnGlass ? RedesignTheme.secondaryOnGlass : RedesignTheme.textSecondary
            ]))
        }
        attributedTitle = text
    }
}

// MARK: - Surface Pill Group (G4, T1, T4)

/// Tells when its entries have their place, which the view around it cannot know.
final class ReportingStackView: NSStackView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

/// Pill container for grouped icon actions (such as history Back/Forward and Grid/List toggle):
/// opaque with a cached shadow, or a piece of glass in the top bar.
final class SurfacePillGroupView: NSView, GlassControl {
    private let pillHeight: CGFloat
    private let stack = ReportingStackView()
    private var lastShadowSize: NSSize = .zero
    private(set) var capsule: GlassCapsule?
    private var marker: SlidingMarker?

    /// The entry with the marker below it, for a group in which one is always chosen.
    var selectedItem: PillGroupItemButton? {
        didSet {
            guard selectedItem !== oldValue else { return }
            for item in [oldValue, selectedItem].compactMap({ $0 }) {
                item.hasSharedMarker = true
                item.isActiveState = item === selectedItem
            }
            if marker == nil {
                marker = SlidingMarker(cornerRadius: GlassRadius.inner(of: pillHeight / 2, distance: 3))
                applyColors()
            }
            placeMarker(animated: window?.isVisible == true)
        }
    }

    /// The marker fades with the entries while none of them can be chosen.
    var isEnabled = true {
        didSet { if isEnabled != oldValue { marker?.layer.opacity = isEnabled ? 1 : 0.35 } }
    }

    init(height: CGFloat = RedesignTheme.topbarControlHeight, spacing: CGFloat = 2) {
        self.pillHeight = height
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.cornerRadius = height / 2

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.onLayout = { [weak self] in self?.placeMarker(animated: false) }
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func becomeGlass() {
        guard capsule == nil else { return }
        capsule = GlassCapsule(self, radius: pillHeight / 2) { [weak self] in self?.applyColors() }
        for case let item as PillGroupItemButton in stack.arrangedSubviews { item.isOnGlass = true }
        applyColors()
    }

    func addItem(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        if capsule != nil { (view as? PillGroupItemButton)?.isOnGlass = true }
    }

    private func placeMarker(animated: Bool) {
        guard let marker = marker else { return }
        marker.move(to: selectedItem.map { stack.convert($0.frame, to: self) }, in: layer, animated: animated)
    }

    override func layout() {
        super.layout()
        capsule?.placeEdge()
        placeShadow()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        capsule?.placeEdge()
    }

    private func placeShadow() {
        guard shadow != nil else { return }
        letOverflow()
        guard bounds.size != lastShadowSize, bounds.width > 0, bounds.height > 0 else { return }
        lastShadowSize = bounds.size
        let radius = min(pillHeight / 2, bounds.width / 2, bounds.height / 2)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        marker?.layer.backgroundColor = RedesignTheme.resolveCGColor(
            capsule == nil ? RedesignTheme.accentSoft : RedesignTheme.lens, for: appearance
        )
        if let capsule = capsule {
            if shadow != nil {
                shadow = nil
                layer?.shadowOpacity = 0
            }
            capsule.apply(isHovered: false)
            return
        }
        if shadow == nil {
            shadow = NSShadow()
            lastShadowSize = .zero
        }
        layer?.borderWidth = 1
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        RedesignTheme.Shadow.pill.apply(to: layer, appearance: appearance)
        placeShadow()
    }
}

/// Circular 28×28 icon button inside a `SurfacePillGroupView`.
final class PillGroupItemButton: RingButton {
    var isActiveState: Bool = false {
        didSet {
            if isActiveState != oldValue { applyColors() }
        }
    }

    override var isEnabled: Bool {
        didSet {
            if isEnabled != oldValue { applyColors() }
        }
    }

    /// The group shows below it that it is chosen.
    var hasSharedMarker = false {
        didSet { if hasSharedMarker != oldValue { applyColors() } }
    }

    /// The group is a piece of glass, where icons need more contrast.
    var isOnGlass = false {
        didSet { if isOnGlass != oldValue { applyColors() } }
    }

    private let itemSize: CGFloat
    private let tint: NSColor?
    private var isHovered = false

    /// - Parameter tint: Colour of the icon if it is to stand out, such as red for the trash.
    init(icon: VectorIcons.Name, iconSize: CGFloat = 14, size: CGFloat = 28, tint: NSColor? = nil) {
        self.itemSize = size
        self.tint = tint
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = size / 2
        image = VectorIcons.icon(icon, size: iconSize, template: true)
        imagePosition = .imageOnly
        applyColors()
        followMouse()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: itemSize, height: itemSize)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if isHovered, !isUnderMouse {
            isHovered = false
            applyColors()
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        alphaValue = isEnabled ? 1.0 : 0.35
        let showsHover = isHovered && isEnabled
        if isActiveState, !hasSharedMarker {
            let ground = isOnGlass
                ? (isHovered ? RedesignTheme.lensHover : RedesignTheme.lens)
                : (isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft)
            layer?.backgroundColor = RedesignTheme.resolveCGColor(ground, for: appearance)
        } else {
            layer?.backgroundColor = showsHover
                ? RedesignTheme.resolveCGColor(isOnGlass ? RedesignTheme.hoverOnGlass : RedesignTheme.bgPill, for: appearance)
                : NSColor.clear.cgColor
        }
        if isActiveState {
            contentTintColor = isOnGlass ? RedesignTheme.accentOnGlass : RedesignTheme.accentText
        } else {
            let quietColor = isOnGlass ? RedesignTheme.secondaryOnGlass : RedesignTheme.textSecondary
            contentTintColor = tint ?? (showsHover ? RedesignTheme.textPrimary : quietColor)
        }
    }
}

// MARK: - B1: Pill Search Field

/// Reusable pill-shaped search field replacing native `NSSearchField` (B1, T2).
/// Opaque white/dark pill with cached `Shadow.pill`, leading loupe icon, borderless text field,
/// trailing keyboard-shortcut chip (e.g. `⌘F`) when empty, clear button when non-empty, and accent focus ring.
final class PillSearchField: NSView, NSTextFieldDelegate, GlassControl {
    var onTextChange: ((String) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onClear: (() -> Void)?
    var onCancel: (() -> Void)?
    /// ↑ and ↓ move through the list that belongs to the field, by -1 and 1.
    var onMove: ((Int) -> Void)?

    private let pillHeight: CGFloat
    private let shortcutHint: String?

    private let searchIcon = NSImageView()
    private let textField = FocusReportingTextField()
    private let shortcutChip = NSView()
    private let shortcutLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton()

    private var quietColor = RedesignTheme.textTertiary
    private var isFocused = false
    private var lastLayoutSize: NSSize = .zero
    private var trailingToChipConstraint: NSLayoutConstraint?
    private var trailingToClearConstraint: NSLayoutConstraint?
    private var trailingToEdgeConstraint: NSLayoutConstraint?

    var stringValue: String {
        get { textField.stringValue }
        set {
            guard textField.stringValue != newValue else { return }
            textField.stringValue = newValue
            updateTrailingAccessory()
        }
    }

    init(
        placeholder: String = "Suchen",
        shortcutHint: String? = nil,
        height: CGFloat = RedesignTheme.topbarControlHeight
    ) {
        self.pillHeight = height
        self.shortcutHint = shortcutHint
        super.init(frame: .zero)
        setup(placeholder: placeholder)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// What takes the keyboard, for windows that open with it.
    var field: NSTextField { textField }

    private(set) var capsule: GlassCapsule?

    func becomeGlass() {
        guard capsule == nil else { return }
        capsule = GlassCapsule(self, radius: pillHeight / 2) { [weak self] in self?.applyColors() }
        useColorsOnGlass()
        applyColors()
    }

    /// Icons and quiet text need more contrast on glass than in a white pill.
    func useColorsOnGlass() {
        quietColor = RedesignTheme.secondaryOnGlass
        searchIcon.contentTintColor = quietColor
        shortcutLabel.textColor = quietColor
        clearButton.contentTintColor = quietColor
        setPlaceholder(textField.placeholderAttributedString?.string ?? "")
    }

    func focus() {
        window?.makeFirstResponder(textField)
    }

    func setPlaceholder(_ text: String) {
        textField.placeholderAttributedString = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: quietColor
            ]
        )
    }

    override func mouseDown(with event: NSEvent) {
        focus()
    }

    private func setup(placeholder: String) {
        wantsLayer = true
        shadow = NSShadow()
        layer?.masksToBounds = false
        layer?.cornerRadius = pillHeight / 2
        layer?.borderWidth = 1

        searchIcon.image = VectorIcons.icon(.search, size: 14, template: true)
        searchIcon.contentTintColor = RedesignTheme.textTertiary
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(searchIcon)

        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NSFont.systemFont(ofSize: 13)
        textField.textColor = RedesignTheme.textPrimary
        textField.usesSingleLineMode = true
        textField.lineBreakMode = .byClipping
        textField.cell?.isScrollable = true
        textField.delegate = self
        textField.setAccessibilityLabel(placeholder)
        textField.onFocusChange = { [weak self] focused in
            self?.setFocused(focused)
        }
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)
        setPlaceholder(placeholder)

        shortcutChip.wantsLayer = true
        shortcutChip.layer?.cornerRadius = RedesignTheme.radiusXS
        shortcutChip.layer?.borderWidth = 1
        shortcutChip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shortcutChip)

        shortcutLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        shortcutLabel.textColor = RedesignTheme.textTertiary
        shortcutLabel.stringValue = shortcutHint ?? ""
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false
        shortcutChip.addSubview(shortcutLabel)

        clearButton.isBordered = false
        clearButton.image = VectorIcons.icon(.close, size: 10, template: true)
        clearButton.contentTintColor = RedesignTheme.textTertiary
        clearButton.toolTip = "Suche leeren"
        clearButton.setAccessibilityLabel("Suche leeren")
        clearButton.target = self
        clearButton.action = #selector(clearClicked)
        clearButton.isHidden = true
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clearButton)

        let toChip = textField.trailingAnchor.constraint(equalTo: shortcutChip.leadingAnchor, constant: -6)
        let toClear = textField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -4)
        let toEdge = textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        trailingToChipConstraint = toChip
        trailingToClearConstraint = toClear
        trailingToEdgeConstraint = toEdge

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: pillHeight),

            searchIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            searchIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 14),
            searchIcon.heightAnchor.constraint(equalToConstant: 14),

            textField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),

            shortcutChip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            shortcutChip.centerYAnchor.constraint(equalTo: centerYAnchor),
            shortcutChip.heightAnchor.constraint(equalToConstant: 20),

            shortcutLabel.leadingAnchor.constraint(equalTo: shortcutChip.leadingAnchor, constant: 5),
            shortcutLabel.trailingAnchor.constraint(equalTo: shortcutChip.trailingAnchor, constant: -5),
            shortcutLabel.centerYAnchor.constraint(equalTo: shortcutChip.centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 20),
            clearButton.heightAnchor.constraint(equalToConstant: 20)
        ])

        updateTrailingAccessory()
        applyColors()
    }

    private func setFocused(_ focused: Bool) {
        guard isFocused != focused else { return }
        isFocused = focused
        applyColors()
    }

    private func updateTrailingAccessory() {
        let hasText = !textField.stringValue.isEmpty
        let showChip = !hasText && shortcutHint != nil
        clearButton.setIsHidden(!hasText)
        shortcutChip.setIsHidden(!showChip)
        trailingToClearConstraint?.isActive = hasText
        trailingToChipConstraint?.isActive = showChip
        trailingToEdgeConstraint?.isActive = !hasText && !showChip
    }

    override func layout() {
        super.layout()
        if shadow != nil { letOverflow() }
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(pillHeight / 2, bounds.width / 2, bounds.height / 2)
        if capsule == nil {
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        capsule?.placeEdge()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        capsule?.placeEdge()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        shortcutChip.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            capsule == nil ? RedesignTheme.bgPill : RedesignTheme.hoverOnGlass, for: appearance
        )
        shortcutChip.layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(
            isFocused ? RedesignTheme.accent : RedesignTheme.borderSubtle,
            for: appearance
        )
        if let capsule = capsule {
            if shadow != nil { shadow = nil }
            layer?.shadowOpacity = 0
            capsule.apply(isHovered: isFocused)
            // Lies above the light edge.
            layer?.borderWidth = isFocused ? ValueBackdropView.focusWidth : 0
            return
        }
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
        layer?.borderWidth = isFocused ? ValueBackdropView.focusWidth : 1
        if isFocused {
            if shadow != nil { shadow = nil }
            layer?.shadowOpacity = 0
        } else {
            if shadow == nil {
                shadow = NSShadow()
                lastLayoutSize = .zero
            }
            RedesignTheme.Shadow.pill.apply(to: layer, appearance: appearance)
            letOverflow()
            if bounds.width > 0, bounds.height > 0, bounds.size != lastLayoutSize {
                lastLayoutSize = bounds.size
                let radius = min(pillHeight / 2, bounds.width / 2, bounds.height / 2)
                layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            }
        }
    }

    @objc private func clearClicked() {
        textField.stringValue = ""
        updateTrailingAccessory()
        onClear?()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        setFocused(true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        setFocused(false)
    }

    func controlTextDidChange(_ obj: Notification) {
        updateTrailingAccessory()
        onTextChange?(textField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?(textField.stringValue)
            return true
        }
        if let onMove = onMove {
            if commandSelector == #selector(NSResponder.moveDown(_:)) { onMove(1); return true }
            if commandSelector == #selector(NSResponder.moveUp(_:)) { onMove(-1); return true }
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !textField.stringValue.isEmpty {
                textField.stringValue = ""
                updateTrailingAccessory()
                onClear?()
            } else {
                onCancel?()
                window?.makeFirstResponder(nil)
            }
            return true
        }
        return false
    }
}

class FocusReportingTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }
}

/// Longer text in a box that shows with its frame that somebody types there, like a field.
final class FocusReportingTextView: NSTextView {
    var onFocusChange: (() -> Void)?
    private(set) var hasFocus = false

    override func becomeFirstResponder() -> Bool {
        let isFirst = super.becomeFirstResponder()
        if isFirst { setFocus(true) }
        return isFirst
    }

    override func resignFirstResponder() -> Bool {
        let hasResigned = super.resignFirstResponder()
        if hasResigned { setFocus(false) }
        return hasResigned
    }

    private func setFocus(_ new: Bool) {
        guard new != hasFocus else { return }
        hasFocus = new
        onFocusChange?()
    }
}

// MARK: - B2: Pill Segmented Control

/// Reusable segmented pill control replacing native `NSSegmentedControl` (B2, F2, K2, P1, V1).
/// Gray pill container, active segment white/elevated with cached subtle shadow, optional trailing icon and count chip.
final class PillSegmentedControl<Value: Hashable>: NSView {
    struct Segment: Equatable {
        let value: Value
        let title: String
        let icon: VectorIcons.Name?
        let isIconLeading: Bool
        let count: Int?
        let isWarningCount: Bool
        let toolTip: String?

        init(
            value: Value,
            title: String,
            icon: VectorIcons.Name? = nil,
            isIconLeading: Bool = false,
            count: Int? = nil,
            isWarningCount: Bool = false,
            toolTip: String? = nil
        ) {
            self.value = value
            self.title = title
            self.icon = icon
            self.isIconLeading = isIconLeading
            self.count = count
            self.isWarningCount = isWarningCount
            self.toolTip = toolTip
        }
    }

    var onSelect: ((Value) -> Void)?

    private let controlHeight: CGFloat
    private let stack = ReportingStackView()
    /// Ground of the chosen entry; it glides to the next one.
    private let marker: SlidingMarker
    private var segments: [Segment] = []
    private var selectedValue: Value?
    private var buttons: [PillSegmentItemButton] = []

    init(height: CGFloat = 32, accessibilityLabel: String? = nil) {
        self.controlHeight = height
        marker = SlidingMarker(cornerRadius: GlassRadius.inner(of: height / 2, distance: 3))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = height / 2
        layer?.borderWidth = 1
        if let label = accessibilityLabel {
            setAccessibilityLabel(label)
        }

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        // As wide as its entries, not as the page.
        stack.setHuggingPriority(.defaultHigh, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.onLayout = { [weak self] in self?.placeMarker(animated: false) }
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(segments newSegments: [Segment], selected: Value?) {
        guard newSegments != segments || selected != selectedValue else { return }
        let needsRebuild = newSegments.count != buttons.count
        segments = newSegments
        selectedValue = selected

        if needsRebuild {
            for btn in buttons {
                stack.removeArrangedSubview(btn)
                btn.removeFromSuperview()
            }
            buttons = newSegments.indices.map { index in
                let btn = PillSegmentItemButton(height: controlHeight - 6)
                btn.tag = index
                btn.target = self
                btn.action = #selector(segmentClicked(_:))
                btn.isEnabled = isEnabled
                btn.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                stack.addArrangedSubview(btn)
                return btn
            }
        }

        for (index, segment) in newSegments.enumerated() {
            let isSelected = (segment.value == selected)
            buttons[index].configure(
                title: segment.title,
                icon: segment.icon,
                isIconLeading: segment.isIconLeading,
                count: segment.count,
                isWarningCount: segment.isWarningCount,
                isSelected: isSelected,
                toolTip: segment.toolTip
            )
        }
        // New entries have no place yet; their layout puts the marker there.
        if !needsRebuild { placeMarker(animated: window?.isVisible == true) }
    }

    private func placeMarker(animated: Bool) {
        let index = segments.firstIndex { $0.value == selectedValue }
        let frame = index.flatMap { buttons.indices.contains($0) ? stack.convert(buttons[$0].frame, to: self) : nil }
        marker.move(to: frame, in: layer, animated: animated)
        let radius = marker.layer.cornerRadius
        let size = marker.layer.bounds.size
        guard size.width >= 2 * radius, size.height >= 2 * radius else { return }
        marker.layer.shadowPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: size), cornerWidth: radius, cornerHeight: radius, transform: nil
        )
    }

    @objc private func segmentClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard segments.indices.contains(idx) else { return }
        onSelect?(segments[idx].value)
    }

    /// Whether text, icon and count of every entry keep a gap between them.
    var areSegmentsTidy: Bool {
        layoutSubtreeIfNeeded()
        return buttons.allSatisfy { button in
            let parts = button.partFrames
            return zip(parts, parts.dropFirst()).allSatisfy { $0.maxX + 3 <= $1.minX }
                && parts.allSatisfy { $0.minX >= 4 && $0.maxX <= button.bounds.width - 4 }
        }
    }

    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            alphaValue = isEnabled ? 1 : 0.45
            buttons.forEach { $0.isEnabled = isEnabled }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmented, for: appearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        marker.layer.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSegmentedActive, for: appearance)
        RedesignTheme.Shadow.segment.apply(to: marker.layer, appearance: appearance)
    }
}

/// One entry: text, then a small icon (or the icon first), then the count in its own circle. All of it is placed by hand,
/// so the text and the count can never run into each other.
private final class PillSegmentItemButton: PlainButton {
    private struct Config: Equatable {
        let title: String
        let icon: VectorIcons.Name?
        let isIconLeading: Bool
        let count: Int?
        let isWarningCount: Bool
        let isSelected: Bool
        let toolTip: String?
    }

    private static let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let selectedFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
    private static let iconSize: CGFloat = 11
    private static let countHeight: CGFloat = 17
    private static let padding: CGFloat = 11
    private static let gap: CGFloat = 6

    private let itemHeight: CGFloat
    private var config: Config?
    private let label = NSTextField(labelWithString: "")
    private var iconView: NSImageView?
    private var countPill: NSView?
    private var countLabel: NSTextField?

    init(height: CGFloat) {
        itemHeight = height
        super.init(cornerRadius: height / 2)
        layer?.masksToBounds = false
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        setAccessibilityRole(.radioButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        title: String,
        icon: VectorIcons.Name?,
        isIconLeading: Bool,
        count: Int?,
        isWarningCount: Bool,
        isSelected: Bool,
        toolTip: String?
    ) {
        let next = Config(
            title: title,
            icon: icon,
            isIconLeading: isIconLeading,
            count: count,
            isWarningCount: isWarningCount,
            isSelected: isSelected,
            toolTip: toolTip
        )
        guard next != config else { return }
        config = next
        self.toolTip = toolTip
        setAccessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        setAccessibilityValue(isSelected ? 1 : 0)
        label.setText(title)
        label.font = isSelected ? Self.selectedFont : Self.font
        showIcon(icon)
        showCount(count)
        updateColors()
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func showIcon(_ icon: VectorIcons.Name?) {
        if icon != nil, iconView == nil {
            let view = NSImageView()
            addSubview(view)
            iconView = view
        }
        iconView?.setIsHidden(icon == nil)
        if let icon = icon { iconView?.image = VectorIcons.icon(icon, size: Self.iconSize, template: true) }
    }

    private func showCount(_ count: Int?) {
        if count != nil, countPill == nil {
            let pill = NSView()
            pill.wantsLayer = true
            pill.layer?.cornerRadius = Self.countHeight / 2
            let label = NSTextField(labelWithString: "")
            label.font = Self.countFont
            label.alignment = .center
            pill.addSubview(label)
            addSubview(pill)
            countPill = pill
            countLabel = label
        }
        countPill?.setIsHidden(count == nil)
        if let count = count { countLabel?.setText(String(count)) }
    }

    /// The wider of both weights, so nothing moves when another entry is picked.
    private var textWidth: CGFloat {
        guard let title = config?.title else { return 0 }
        return max(ValueStyle.width(of: title, font: Self.font), ValueStyle.width(of: title, font: Self.selectedFont))
    }

    private var countWidth: CGFloat {
        guard let count = config?.count else { return 0 }
        return max(Self.countHeight, ValueStyle.width(of: String(count), font: Self.countFont) + 7)
    }

    override var intrinsicContentSize: NSSize {
        var width = Self.padding + textWidth
        if config?.icon != nil { width += Self.gap + Self.iconSize }
        // The circle needs less room to the edge than text.
        width += config?.count == nil ? Self.padding : Self.gap + countWidth + 7
        return NSSize(width: ceil(width), height: itemHeight)
    }

    /// Where text, icon and count are, for the check that they keep apart.
    var partFrames: [NSRect] {
        layoutSubtreeIfNeeded()
        return [label, iconView, countPill].compactMap { $0 }.filter { !$0.isHidden }.map { $0.frame }
            .sorted { $0.minX < $1.minX }
    }

    override func layout() {
        super.layout()
        var x = Self.padding + max(0, (bounds.width - intrinsicContentSize.width) / 2)
        let height = ValueStyle.lineHeight(of: label.font ?? Self.font)
        func placeIcon() {
            iconView?.frame = roundedToPixels(NSRect(
                x: x, y: (bounds.height - Self.iconSize) / 2, width: Self.iconSize, height: Self.iconSize
            ))
            x += Self.iconSize + Self.gap
        }
        if config?.icon != nil, config?.isIconLeading == true { placeIcon() }
        // Centred in the room for the wider weight.
        let ownWidth = ValueStyle.width(of: label.stringValue, font: label.font ?? Self.font)
        label.place(NSRect(x: x + (textWidth - ownWidth) / 2, y: (bounds.height - height) / 2, width: ownWidth, height: height))
        x += textWidth + Self.gap
        if config?.icon != nil, config?.isIconLeading == false { placeIcon() }
        if config?.count != nil {
            let size = NSSize(width: countWidth, height: Self.countHeight)
            countPill?.frame = roundedToPixels(NSRect(x: x, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            let height = ValueStyle.lineHeight(of: Self.countFont)
            countLabel?.frame = roundedToPixels(NSRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height))
        }
    }

    override func updateColors() {
        guard let config = config else { return }
        let appearance = effectiveAppearance
        // The ground of the chosen entry is the marker below all of them.
        label.textColor = config.isSelected || isHovered ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
        // In front it belongs to the text; behind it tells something of its own, such as the direction.
        iconView?.contentTintColor = config.isIconLeading ? label.textColor : RedesignTheme.accentText
        countPill?.layer?.backgroundColor = RedesignTheme.resolveCGColor(
            config.isWarningCount ? RedesignTheme.warningSoft : RedesignTheme.textSecondary.faded(0.14), for: appearance
        )
        countLabel?.textColor = config.isWarningCount ? RedesignTheme.warningText : RedesignTheme.textSecondary
    }
}

// MARK: - B6: Badge Icon Button

/// The number at the corner of a round button: a circle for one digit, longer for more. A gap in the color of the
/// ground keeps it apart from the button. Everything is drawn in one go, because a layer lets its ground shine through
/// at the outer edge of a border.
private final class CountBadgeView: NSView {
    private static let height: CGFloat = 15
    private static let gap: CGFloat = 2
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)

    private var text = NSAttributedString(string: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        // The edge of the glass lies above the contents of the button and would run across the number.
        layer?.zPosition = 2
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The button takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ number: String) {
        guard number != text.string else { return }
        text = NSAttributedString(string: number, attributes: [.font: Self.font, .foregroundColor: NSColor.white])
        needsDisplay = true
    }

    var neededSize: NSSize {
        let width = max(Self.height, ceil(text.size().width) + 8)
        return NSSize(width: width + 2 * Self.gap, height: Self.height + 2 * Self.gap)
    }

    override func draw(_ dirtyRect: NSRect) {
        RedesignTheme.bgCanvas.setFill()
        Self.capsule(bounds).fill()
        RedesignTheme.accent.setFill()
        Self.capsule(bounds.insetBy(dx: Self.gap, dy: Self.gap)).fill()
        // Digits are as high as capitals. Without line fragments the origin is the start of the baseline.
        let size = text.size()
        let start = NSPoint(x: (bounds.width - size.width) / 2, y: ((bounds.height - Self.font.capHeight) / 2).rounded())
        text.draw(with: NSRect(origin: start, size: size), options: [], context: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private static func capsule(_ rect: NSRect) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
    }
}

/// Circular white surface button with a small blue counter badge at the top-right corner (B6, T4).
final class BadgeIconButton: RingButton, GlassControl {
    private(set) var capsule: GlassCapsule?

    func becomeGlass() {
        guard capsule == nil else { return }
        capsule = GlassCapsule(self, radius: buttonSize / 2) { [weak self] in self?.applyColors() }
        applyColors()
    }

    var isActiveState: Bool = false {
        didSet {
            if isActiveState != oldValue { applyColors() }
        }
    }

    private let buttonSize: CGFloat
    private let baseAccessibilityLabel: String
    private var badgeCount: Int = 0
    private var isHovered = false
    private var lastShadowSize: NSSize = .zero

    private let badge = CountBadgeView()

    init(
        icon: VectorIcons.Name,
        size: CGFloat = RedesignTheme.topbarControlHeight,
        iconSize: CGFloat = 15,
        accessibilityLabel: String
    ) {
        self.buttonSize = size
        self.baseAccessibilityLabel = accessibilityLabel
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        shadow = NSShadow()
        layer?.masksToBounds = false
        layer?.cornerRadius = size / 2
        layer?.borderWidth = 1
        image = VectorIcons.icon(icon, size: iconSize, template: true)
        imagePosition = .imageOnly

        badge.isHidden = true
        addSubview(badge)

        setAccessibilityLabel(accessibilityLabel)
        applyColors()
        followMouse()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setBadgeCount(_ count: Int) {
        let clamped = max(0, count)
        guard clamped != badgeCount else { return }
        badgeCount = clamped
        if clamped > 0 {
            badge.show(clamped > 99 ? "99+" : String(clamped))
            badge.setIsHidden(false)
            setAccessibilityLabel("\(baseAccessibilityLabel), \(clamped) ungelesen")
        } else {
            badge.setIsHidden(true)
            setAccessibilityLabel(baseAccessibilityLabel)
        }
        applyColors()
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: buttonSize, height: buttonSize)
    }

    override func layout() {
        super.layout()
        if !badge.isHidden {
            let size = badge.neededSize, overhang: CGFloat = 4
            // NSButton is flipped on macOS: y = 0 is the top edge.
            let y = isFlipped ? -overhang : bounds.height - size.height + overhang
            badge.frame = NSRect(x: bounds.width - size.width + overhang, y: y, width: size.width, height: size.height)
        }
        capsule?.placeEdge()
        if shadow != nil { letOverflow() }
        guard capsule == nil, bounds.size != lastShadowSize else { return }
        lastShadowSize = bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(buttonSize / 2, bounds.width / 2, bounds.height / 2)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        capsule?.placeEdge()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if isHovered, !isUnderMouse {
            isHovered = false
            applyColors()
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() {
        let appearance = effectiveAppearance
        if let capsule = capsule {
            if shadow != nil { shadow = nil }
            layer?.shadowOpacity = 0
            capsule.apply(isHovered: isHovered, fill: isActiveState ? RedesignTheme.lens : nil)
            contentTintColor = isActiveState
                ? RedesignTheme.accentOnGlass
                : ((isHovered || badgeCount > 0) ? RedesignTheme.textPrimary : RedesignTheme.secondaryOnGlass)
            return
        }
        if isActiveState {
            if shadow != nil { shadow = nil }
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.accentSoftHover : RedesignTheme.accentSoft,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.accent.faded(0.28), for: appearance)
            layer?.shadowOpacity = 0
            contentTintColor = RedesignTheme.accentText
        } else {
            if shadow == nil {
                shadow = NSShadow()
                lastShadowSize = .zero
            }
            layer?.backgroundColor = RedesignTheme.resolveCGColor(
                isHovered ? RedesignTheme.bgPill : RedesignTheme.bgSurface,
                for: appearance
            )
            layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
            RedesignTheme.Shadow.pill.apply(to: layer, appearance: appearance)
            letOverflow()
            if bounds.width > 0, bounds.height > 0, bounds.size != lastShadowSize {
                lastShadowSize = bounds.size
                let radius = min(buttonSize / 2, bounds.width / 2, bounds.height / 2)
                layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            }
            contentTintColor = (isHovered || badgeCount > 0) ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
        }
    }
}

// MARK: - T7: Upload Ring Pill Button

/// Glass pill with a static progress ring (no infinite spinner animation),
/// shown in the top bar only while uploads are actively running (T7).
final class UploadRingPillButton: RingButton, GlassControl {
    private(set) var capsule: GlassCapsule?

    func becomeGlass() {
        guard capsule == nil else { return }
        capsule = GlassCapsule(self, radius: pillHeight / 2) { [weak self] in self?.applyColors() }
        applyColors()
    }

    private let pillHeight: CGFloat = RedesignTheme.topbarControlHeight
    private let ringView = UploadProgressRingView()
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var shownState: (count: Int, percent: Int)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        imagePosition = .noImage
        layer?.masksToBounds = false
        layer?.cornerRadius = pillHeight / 2

        ringView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ringView)

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = RedesignTheme.textPrimary
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: pillHeight),

            ringView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            ringView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 14),
            ringView.heightAnchor.constraint(equalToConstant: 14),

            label.leadingAnchor.constraint(equalTo: ringView.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        toolTip = "Upload-Fortschritt anzeigen"
        setAccessibilityRole(.button)
        setAccessibilityLabel("Upload-Status")
        applyColors()
        followMouse()
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(fileCount: Int, progress: Double) {
        let clamped = min(1, max(0, progress))
        let percent = Int((clamped * 100).rounded())
        if let shown = shownState, shown.count == fileCount, shown.percent == percent { return }
        shownState = (fileCount, percent)
        let noun = fileCount == 1 ? "Datei" : "Dateien"
        let text = "\(fileCount) \(noun) · \(percent) %"
        label.setText(text)
        ringView.progress = CGFloat(clamped)
        setAccessibilityLabel("Upload läuft: \(text)")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Its parts give the width.
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    override func layout() {
        super.layout()
        capsule?.placeEdge()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        capsule?.placeEdge()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if isHovered, !isUnderMouse {
            isHovered = false
            applyColors()
        }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyColors() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyColors() }

    private func applyColors() { capsule?.apply(isHovered: isHovered) }
}

private final class UploadProgressRingView: NSView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private var lastSize: NSSize = .zero

    var progress: CGFloat = 0 {
        didSet {
            guard progress != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressLayer.strokeEnd = max(0.04, min(1, progress))
            CATransaction.commit()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        for shape in [trackLayer, progressLayer] {
            shape.fillColor = nil
            shape.lineWidth = 2.2
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        progressLayer.strokeEnd = 0.04
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(1, min(bounds.width, bounds.height) / 2 - 1.5)
        let path = CGMutablePath()
        // Non-flipped layer: pi/2 is 12 o'clock; clockwise=true sweeps clockwise on screen.
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.path = path
        progressLayer.frame = bounds
        progressLayer.path = path
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        trackLayer.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: appearance)
        progressLayer.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
    }
}

// MARK: - Circular Selection Checkbox (B5)

/// Reusable 20 pt circular checkbox for Grid cards, List rows, and Trash (B5).
/// Uses purely manual frame layout (zero constraints, zero NSStackView) so cards and rows scroll
/// without Auto Layout overhead, while still reporting a 20×20 intrinsic size for Auto Layout hosts.
final class CircularCheckboxButton: RingButton {
    override var focusRingRect: NSRect { circleView.frame }
    override var focusRingRadius: CGFloat { Self.circleDiameter / 2 }

    enum SurfaceStyle {
        /// Used in list rows and Trash cards against themed surfaces.
        case surface
        /// Used over white/colored document thumbnails in Grid cards (crisp white disc, no per-card blur).
        /// Most pages are white with small print, so the disc is opaque and has a dark ring and a shadow.
        case onDocumentSheet
    }

    static let circleDiameter: CGFloat = 20
    private static let checkIconSize: CGFloat = 11
    private static let sheetFill = NSColor.white.cgColor
    private static let outline = CGPath(
        ellipseIn: CGRect(x: 0, y: 0, width: circleDiameter, height: circleDiameter), transform: nil
    )
    /// 4.5 : 1 against a white page.
    private static let sheetBorder = NSColor(white: 0.11, alpha: 0.60).cgColor

    private let surfaceStyle: SurfaceStyle
    private let circleView = NSView()
    private let checkIcon = NSImageView()
    private var isHovered = false
    /// Cards are many and leave it out completely. In rows it stays within reach of the keyboard and VoiceOver.
    private lazy var fading = FadingControl(self, isHiddenCompletely: surfaceStyle == .onDocumentSheet)
    /// Apart from the keyboard, which brings it back too.
    private var isWanted = true

    var isChecked: Bool = false {
        didSet {
            guard isChecked != oldValue else { return }
            checkIcon.isHidden = !isChecked
            setAccessibilityValue(isChecked ? 1 : 0)
            let label = isChecked ? "Auswahl aufheben" : "Dokument auswählen"
            setAccessibilityLabel(label)
            toolTip = label
            applyColors()
        }
    }

    /// - Parameter belongsToDocument: Then `show` says when it can be seen. Until then it cannot.
    init(surfaceStyle: SurfaceStyle = .surface, belongsToDocument: Bool = false) {
        self.surfaceStyle = surfaceStyle
        super.init(frame: NSRect(x: 0, y: 0, width: Self.circleDiameter, height: Self.circleDiameter))
        isBordered = false
        title = ""

        circleView.wantsLayer = true
        circleView.layer?.cornerRadius = Self.circleDiameter / 2
        circleView.layer?.borderWidth = 1.5
        if surfaceStyle == .onDocumentSheet {
            circleView.shadow = NSShadow()
            circleView.layer?.masksToBounds = false
        }
        addSubview(circleView)

        checkIcon.image = VectorIcons.icon(.check, size: Self.checkIconSize, template: true)
        checkIcon.contentTintColor = .white
        checkIcon.isHidden = true
        circleView.addSubview(checkIcon)

        setAccessibilityRole(.checkBox)
        setAccessibilityValue(0)
        setAccessibilityLabel("Dokument auswählen")
        toolTip = "Dokument auswählen"
        applyColors()
        followMouse()
        if belongsToDocument { show(isChecked: false, isMouseOver: false, isSelecting: false, animated: false) }
    }

    /// The same for every document in the app, on cards and in rows: the circle comes with the mouse and stays on what is
    /// checked. While documents are being picked it is on all of them, as a click then picks instead of opening.
    /// - Parameter isMouseOver: Over the card or the row.
    func show(isChecked: Bool, isMouseOver: Bool, isSelecting: Bool, animated: Bool) {
        self.isChecked = isChecked
        isWanted = isChecked || isMouseOver || isSelecting
        fading.setShown(isWanted || hasKeyboardFocus, animated: animated)
    }

    override func keyboardFocusChanged() { fading.setShown(isWanted || hasKeyboardFocus, animated: false) }

    /// For the check in CI.
    var isSeen: Bool { !isHidden && alphaValue == 1 }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.circleDiameter, height: Self.circleDiameter)
    }

    override var isEnabled: Bool {
        didSet {
            if isEnabled != oldValue { applyColors() }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let d = Self.circleDiameter
        let circleFrame = roundedToPixels(NSRect(
            x: (bounds.width - d) / 2,
            y: (bounds.height - d) / 2,
            width: d,
            height: d
        ))
        if circleView.frame != circleFrame { circleView.frame = circleFrame }
        let iconFrame = roundedToPixels(NSRect(
            x: (d - Self.checkIconSize) / 2,
            y: (d - Self.checkIconSize) / 2,
            width: Self.checkIconSize,
            height: Self.checkIconSize
        ))
        if checkIcon.frame != iconFrame { checkIcon.frame = iconFrame }
        if surfaceStyle == .onDocumentSheet { circleView.letOverflow() }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    func resetHover() {
        if isHovered {
            isHovered = false
            applyColors()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let accent = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        if isChecked {
            circleView.layer?.backgroundColor = accent
            circleView.layer?.borderColor = accent
            checkIcon.contentTintColor = .white
        } else {
            switch surfaceStyle {
            case .surface:
                circleView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: appearance)
                circleView.layer?.borderColor = isHovered
                    ? accent
                    : RedesignTheme.resolveCGColor(RedesignTheme.borderStrong, for: appearance)
            case .onDocumentSheet:
                circleView.layer?.backgroundColor = Self.sheetFill
                circleView.layer?.borderColor = isHovered ? accent : Self.sheetBorder
            }
        }
        if surfaceStyle == .onDocumentSheet {
            RedesignTheme.Shadow.pill.apply(to: circleView.layer, appearance: appearance, path: Self.outline)
        }
        circleView.alphaValue = isEnabled ? 1.0 : 0.45
    }
}

// MARK: - Circular Preview Eye Button (X3)

/// Lightweight manual-layout eye icon button for opening a document in its standalone PDF window (X3).
/// Supports a floating opaque disc on Grid cards and a ghost icon button in List rows.
final class CircularEyeButton: RingButton {
    override var focusRingRect: NSRect { discView.frame }
    override var focusRingRadius: CGFloat { discDiameter / 2 }

    enum Style {
        /// 26 pt opaque surface circle on top-left of Grid card thumbnails (no blur per card).
        case cardOverlay
        /// 28 pt transparent circle on the right edge of List rows.
        case listRow
    }

    private let style: Style
    private let discDiameter: CGFloat
    private let iconSize: CGFloat
    private let discView = NSView()
    private let iconView = NSImageView()
    private var isHovered = false
    private var isParentHovered = false
    private var lastShadowSize: NSSize = .zero
    /// For the one on a card, which comes and goes with the mouse.
    private(set) lazy var fading = FadingControl(self, isHiddenCompletely: true)

    init(style: Style) {
        self.style = style
        self.discDiameter = (style == .cardOverlay) ? 26 : 28
        self.iconSize = (style == .cardOverlay) ? 13.5 : 14
        super.init(frame: NSRect(x: 0, y: 0, width: discDiameter, height: discDiameter))
        isBordered = false
        title = ""

        discView.wantsLayer = true
        discView.layer?.cornerRadius = discDiameter / 2
        if style == .cardOverlay {
            discView.layer?.borderWidth = 1
            discView.shadow = NSShadow()
            discView.layer?.masksToBounds = false
        }
        addSubview(discView)

        iconView.image = VectorIcons.icon(.eye, size: iconSize, template: true)
        discView.addSubview(iconView)

        toolTip = "In eigenem Fenster öffnen"
        setAccessibilityLabel("PDF in eigenem Fenster öffnen")
        applyColors()
        followMouse()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setParentHovered(_ hovered: Bool) {
        guard hovered != isParentHovered else { return }
        isParentHovered = hovered
        applyColors()
    }

    func resetHover() {
        if isHovered || isParentHovered {
            isHovered = false
            isParentHovered = false
            applyColors()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let d = discDiameter
        let discFrame = roundedToPixels(NSRect(
            x: (bounds.width - d) / 2,
            y: (bounds.height - d) / 2,
            width: d,
            height: d
        ))
        if discView.frame != discFrame { discView.frame = discFrame }
        let iconFrame = roundedToPixels(NSRect(
            x: (d - iconSize) / 2,
            y: (d - iconSize) / 2,
            width: iconSize,
            height: iconSize
        ))
        if iconView.frame != iconFrame { iconView.frame = iconFrame }

        if style == .cardOverlay { discView.letOverflow() }
        if style == .cardOverlay, discView.bounds.size != lastShadowSize {
            lastShadowSize = discView.bounds.size
            let r = discView.bounds.width / 2
            discView.layer?.shadowPath = CGPath(roundedRect: discView.bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        switch style {
        case .cardOverlay:
            let bg = isHovered ? RedesignTheme.bgSurface : RedesignTheme.bgGlassStrongSolid
            let border = isHovered ? RedesignTheme.accent.faded(0.45) : RedesignTheme.borderMedium
            discView.layer?.backgroundColor = RedesignTheme.resolveCGColor(bg, for: appearance)
            discView.layer?.borderColor = RedesignTheme.resolveCGColor(border, for: appearance)
            RedesignTheme.Shadow.pill.apply(to: discView.layer, appearance: appearance)
            iconView.contentTintColor = isHovered ? RedesignTheme.accentText : RedesignTheme.textPrimary
        case .listRow:
            discView.layer?.backgroundColor = isHovered
                ? RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
                : NSColor.clear.cgColor
            discView.layer?.borderWidth = isHovered ? 1 : 0
            discView.layer?.borderColor = isHovered
                ? RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
                : nil
            if isHovered {
                iconView.contentTintColor = RedesignTheme.accentText
                alphaValue = 1.0
            } else if isParentHovered {
                iconView.contentTintColor = RedesignTheme.textSecondary
                alphaValue = 1.0
            } else {
                iconView.contentTintColor = RedesignTheme.textTertiary
                alphaValue = 0.50
            }
        }
    }
}
