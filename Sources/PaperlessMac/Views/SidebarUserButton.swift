import AppKit

/// Foot of the sidebar: who is signed in, and the way to the settings (N3). In the narrow sidebar
/// only the round initials are left, at the very same place.
final class SidebarUserButton: PlainButton {
    struct Content: Equatable {
        let initials: String
        let name: String
        /// Server or mode; only shown in the tooltip.
        let place: String
        /// The settings are open.
        let isActive: Bool
        let isCollapsed: Bool
    }

    static let height: CGFloat = 40
    private static let avatarSize: CGFloat = 28
    private static let iconSize: CGFloat = 18
    private static let padding: CGFloat = 9
    private static let nameFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let initialsFont = NSFont.systemFont(ofSize: 11, weight: .bold)

    private let avatar = NSView()
    private let initialsLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var shown: Content?
    /// Width in the open sidebar. Name and icon keep their places when it gets narrow, the edge passes them.
    private let fullWidth: CGFloat

    init(fullWidth: CGFloat) {
        self.fullWidth = fullWidth
        super.init(cornerRadius: 11)
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = Self.avatarSize / 2
        addSubview(avatar)
        initialsLabel.font = Self.initialsFont
        initialsLabel.alignment = .center
        avatar.addSubview(initialsLabel)
        nameLabel.font = Self.nameFont
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)
        addSubview(icon)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ content: Content) {
        guard content != shown else { return }
        let former = shown
        shown = content
        initialsLabel.setText(content.initials)
        nameLabel.setText(content.name)
        if former?.isActive != content.isActive {
            icon.image = VectorIcons.icon(.navSettings, size: Self.iconSize, stroke: 1.35, isActive: content.isActive)
        }
        if former?.isCollapsed != content.isCollapsed {
            let isAnimated = former != nil && window?.isVisible == true && !Motion.isReduced
            for view in [nameLabel, icon] {
                SidebarText.show(
                    !content.isCollapsed, view, end: frame.minX + view.frame.maxX, isAnimated: isAnimated
                )
            }
        }
        toolTip = "Einstellungen (⌘,)\n\(content.name)\n\(content.place)"
        setAccessibilityLabel("Einstellungen, \(content.name)")
        setAccessibilityHelp(content.place)
        needsLayout = true
        updateColors()
    }

    override func isAccessibilitySelected() -> Bool { shown?.isActive == true }

    override func layout() {
        super.layout()
        let size = Self.avatarSize, middle = bounds.height / 2
        avatar.frame = roundedToPixels(NSRect(x: Self.padding, y: middle - size / 2, width: size, height: size))
        let initialsHeight = ValueStyle.lineHeight(of: Self.initialsFont)
        initialsLabel.place(NSRect(x: 0, y: (size - initialsHeight) / 2, width: size, height: initialsHeight))
        icon.frame = roundedToPixels(NSRect(
            x: fullWidth - Self.padding - Self.iconSize, y: middle - Self.iconSize / 2,
            width: Self.iconSize, height: Self.iconSize
        ))
        let nameHeight = ValueStyle.lineHeight(of: Self.nameFont)
        let nameX = avatar.frame.maxX + 9
        nameLabel.place(NSRect(
            x: nameX, y: middle - nameHeight / 2, width: max(0, icon.frame.minX - 8 - nameX), height: nameHeight
        ))
    }

    override func updateColors() {
        let isActive = shown?.isActive == true
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: effectiveAppearance) }
        if isActive {
            layer?.backgroundColor = color(isHovered ? RedesignTheme.lensHover : RedesignTheme.lens)
        } else {
            layer?.backgroundColor = isHovered ? color(RedesignTheme.hoverOnGlass) : NSColor.clear.cgColor
        }
        avatar.layer?.backgroundColor = color(isActive ? RedesignTheme.bgSurface : RedesignTheme.bgSurfaceSubtle)
        avatar.layer?.borderWidth = isActive ? 1.5 : 1
        avatar.layer?.borderColor = color(isActive ? RedesignTheme.accent : RedesignTheme.borderSubtle)
        initialsLabel.textColor = isActive ? RedesignTheme.accentOnGlass : RedesignTheme.textPrimary
        nameLabel.textColor = isActive ? RedesignTheme.accentOnGlass : RedesignTheme.textPrimary
        icon.contentTintColor = isActive ? RedesignTheme.accentOnGlass : RedesignTheme.secondaryOnGlass
    }
}
