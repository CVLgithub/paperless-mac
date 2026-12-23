import AppKit
import PaperlessCore

/// Design tokens ported directly from `paperless-ngx/src-ui/src/redesign-theme.scss`.
/// Uses `NSColor(name:dynamicProvider:)` (available since macOS 10.15 Catalina) so the UI
/// follows the macOS system appearance (Light / Dark) automatically.
enum RedesignTheme {
    // MARK: - Spacing & Radii
    static let sidebarWidth: CGFloat = 232
    static let sidebarCollapsedWidth: CGFloat = 68
    static let shellGap: CGFloat = 12
    /// Vertical centre of the sidebar's first line (window buttons, title), from the sidebar's top.
    static let sidebarHeaderCenter: CGFloat = 27
    /// The buttons that open and close sidebar and inspector are easy to hit several times in a row.
    static let sidebarToggleWidth: CGFloat = 46
    static let topbarHeight: CGFloat = 56
    static let topbarControlHeight: CGFloat = 34
    static let inspectorWidth: CGFloat = 332

    static let radiusXS: CGFloat = 6
    static let radiusSM: CGFloat = 10
    static let radiusMD: CGFloat = 14
    static let radiusLG: CGFloat = 18
    static let radiusXL: CGFloat = 22

    // MARK: - Correspondent Deterministic Colors
    static let correspondentDotHexColors: [String] = [
        "#c92a2a",
        "#7c5a3c",
        "#1b7f4b",
        "#1c4e80",
        "#5c6670",
        "#7048e8",
        "#d9480f",
        "#0b7285"
    ]

    static func correspondentColor(for id: Int) -> NSColor {
        let idx = abs(id) % correspondentDotHexColors.count
        return NSColor.fromHex(correspondentDotHexColors[idx]) ?? accent
    }

    // MARK: - Dynamic Palette
    static let bgCanvas = dynamic(light: hex(0xFEFEFE), dark: hex(0x151517))
    static let bgSidebarSolid = dynamic(light: hex(0xF2F2F5), dark: hex(0x222226))
    static let bgInspectorSolid = dynamic(light: hex(0xF4F4F7), dark: hex(0x222226))
    static let bgViewerCanvas = dynamic(light: hex(0xEDEEF1), dark: hex(0x0D0D0F))
    static let bgSurface = dynamic(light: hex(0xFFFFFF), dark: hex(0x26262B))
    static let bgSurfaceHover = dynamic(light: hex(0xF6F6F9), dark: hex(0x2F2F35))
    static let bgSurfaceSubtle = dynamic(light: hex(0xEBEBF0), dark: hex(0x313137))
    static let bgPill = dynamic(light: hex(0xEDEDF1), dark: hex(0x2A2A2F))
    static let bgPillHover = dynamic(light: hex(0xE2E2E8), dark: hex(0x35353C))
    static let bgPillActive = dynamic(light: hex(0x1C1C1E), dark: hex(0xF5F5F7))
    static let textPillActive = dynamic(light: hex(0xFFFFFF), dark: hex(0x151517))
    static let bgSegmented = dynamic(light: hex(0xE9E9EE), dark: hex(0x28282D))
    static let bgSegmentedActive = dynamic(light: hex(0xFFFFFF), dark: hex(0x3A3A41))
    static let bgGlassStrongSolid = dynamic(light: hex(0xFCFCFE), dark: hex(0x26262B))

    static let borderSubtle = dynamic(light: NSColor(white: 0.07, alpha: 0.08), dark: NSColor(white: 1.0, alpha: 0.08))
    static let borderMedium = dynamic(light: NSColor(white: 0.07, alpha: 0.14), dark: NSColor(white: 1.0, alpha: 0.14))
    static let borderStrong = dynamic(light: NSColor(white: 0.07, alpha: 0.22), dark: NSColor(white: 1.0, alpha: 0.22))

    static let textPrimary = dynamic(light: hex(0x1C1C1E), dark: hex(0xF5F5F7))
    static let textSecondary = dynamic(light: hex(0x68686E), dark: hex(0xA1A1A8))
    static let textTertiary = dynamic(light: hex(0x6E6E75), dark: hex(0x909098))

    // What lies on glass. More contrast than on an opaque ground, see `GlassInk` for the numbers.
    static let secondaryOnGlass = onGlass { $0.secondary }
    static let accentOnGlass = onGlass { $0.accent }
    static let dangerOnGlass = onGlass { $0.danger }
    static let warningOnGlass = onGlass { $0.warning }
    static let successOnGlass = onGlass { $0.success }
    /// Ground of the chosen entry, below `accentOnGlass`.
    static let lens = onGlass { $0.lens }
    static let lensHover = onGlass { $0.hover.over($0.lens) }
    /// Ground of a button that deletes, below `dangerOnGlass`.
    static let dangerLens = onGlass { $0.dangerLens }
    static let dangerLensHover = onGlass { $0.hover.over($0.dangerLens) }
    /// Ground of a button or row below the pointer.
    static let hoverOnGlass = onGlass { $0.hover }

    static let accent = dynamic(light: hex(0x0671E3), dark: hex(0x1076EB))
    /// Text and icons in the accent colour, readable on `accentSoft` too. `accent` itself has too little
    /// contrast for them; it stays the colour of surfaces, borders and insertion points.
    static let accentText = dynamic(light: hex(0x0560C4), dark: hex(0x5CADFF))
    /// Text of the badges for study events: the colour of the web interface, a little darker in the light.
    static let studiumBadgeText = dynamic(light: hex(0x0560C4), dark: hex(0x70ADF3))
    static let accentHover = dynamic(light: hex(0x0560C4), dark: hex(0x2D8AF5))
    static let accentSoft = dynamic(light: hex(0x0671E3, alpha: 0.14), dark: hex(0x1076EB, alpha: 0.24))
    static let accentSoftHover = dynamic(light: hex(0x0671E3, alpha: 0.20), dark: hex(0x1076EB, alpha: 0.34))
    static let accentRing = dynamic(light: hex(0x0671E3, alpha: 0.30), dark: hex(0x1076EB, alpha: 0.42))

    static let danger = dynamic(light: hex(0xBF2A20), dark: hex(0xFF7B7F))
    static let dangerSoft = dynamic(light: hex(0xD93025, alpha: 0.10), dark: hex(0xFF5A5F, alpha: 0.15))
    static let dangerBorder = dynamic(light: hex(0xD93025, alpha: 0.24), dark: hex(0xFF5A5F, alpha: 0.30))
    /// Ground of a red button: dark enough for white text in both appearances.
    static let dangerFill = dynamic(light: hex(0xD93025), dark: hex(0xD93B3F))
    static let dangerFillHover = dynamic(light: hex(0xB9261C), dark: hex(0xE54A4F))
    static let success = dynamic(light: hex(0x16A34A), dark: hex(0x22C55E))
    static let successSoft = dynamic(light: hex(0x16A34A, alpha: 0.12), dark: hex(0x22C55E, alpha: 0.18))
    static let successBorder = dynamic(light: hex(0x16A34A, alpha: 0.26), dark: hex(0x22C55E, alpha: 0.32))
    static let warning = dynamic(light: hex(0xD97706), dark: hex(0xF59E0B))
    /// Text on a light ground or on `warningSoft`, where `warning` is too bright to be read.
    static let warningText = dynamic(light: hex(0x8F4E04), dark: hex(0xF59E0B))
    static let warningSoft = dynamic(light: hex(0xD97706, alpha: 0.12), dark: hex(0xF59E0B, alpha: 0.18))
    static let warningBorder = dynamic(light: hex(0xD97706, alpha: 0.28), dark: hex(0xF59E0B, alpha: 0.34))

    static func studiumColor(hex: String?, fallbackID: Int) -> NSColor {
        if let h = hex, !h.isEmpty, let c = NSColor.fromHex(h) {
            return c
        }
        return correspondentColor(for: fallbackID)
    }

    static let pageBadgeBg = dynamic(light: hex(0x1C1C20, alpha: 0.80), dark: hex(0x101014, alpha: 0.86))
    static let pageBadgeText = dynamic(light: hex(0xFFFFFF), dark: hex(0xF5F5F7))

    // MARK: - Button Styles (G4)

    enum ButtonStyle: Equatable {
        /// Blue primary call-to-action (white text & icon).
        case primary
        /// Red main action that deletes something (white text).
        case destructive
        /// Soft red button that leads to such an action.
        case dangerSoft
        /// Soft blue active / highlighted control.
        case accentSoft
        /// Subtle neutral pill with text.
        case neutral
        /// Opaque white/surface control with pill shadow for icons & icon groups (Catalina-safe, no per-button blur).
        case surface
    }

    // MARK: - Shadow Tokens (G1)

    /// Fixed elevation tokens matching `redesign-theme.scss`. Always paired with an explicit `shadowPath`.
    struct ShadowSpec: Equatable {
        let lightOpacity: Float
        let darkOpacity: Float
        let radius: CGFloat
        /// Downward vertical offset in points.
        let offsetY: CGFloat

        func opacity(for appearance: NSAppearance) -> Float {
            RedesignTheme.isDark(appearance) ? darkOpacity : lightOpacity
        }

        func apply(to layer: CALayer?, appearance: NSAppearance, path: CGPath? = nil) {
            guard let layer = layer else { return }
            let sign: CGFloat = layer.isGeometryFlipped ? 1 : -1
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = opacity(for: appearance)
            layer.shadowRadius = radius
            layer.shadowOffset = CGSize(width: 0, height: sign * offsetY)
            if let path = path { layer.shadowPath = path }
        }
    }

    enum Shadow {
        /// White icon pills, search pill, pill groups.
        static let pill = ShadowSpec(lightOpacity: 0.08, darkOpacity: 0.32, radius: 4, offsetY: 2)
        /// Subtle shadow for segmented control active thumb.
        static let segment = ShadowSpec(lightOpacity: 0.08, darkOpacity: 0.28, radius: 2, offsetY: 1)
        /// Grid cards, list group cards, dashboard cards.
        static let card = ShadowSpec(lightOpacity: 0.07, darkOpacity: 0.28, radius: 5, offsetY: 2)
        /// Elevated card on hover.
        static let cardHover = ShadowSpec(lightOpacity: 0.13, darkOpacity: 0.46, radius: 11, offsetY: 7)
        /// PDF document sheet.
        static let paper = ShadowSpec(lightOpacity: 0.09, darkOpacity: 0.36, radius: 13, offsetY: 7)
    }

    // MARK: - Typography
    static let fontPageTitle = NSFont.systemFont(ofSize: 28, weight: .bold)
    static let fontSectionTitle = NSFont.systemFont(ofSize: 15, weight: .bold)
    static let kernPageTitle: CGFloat = -0.8
    static let kernSectionTitle: CGFloat = -0.2
    static let fontBody = NSFont.systemFont(ofSize: 13.5, weight: .regular)
    static let fontCardTitle = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let fontRowTitle = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    static let fontMeta = NSFont.systemFont(ofSize: 12, weight: .regular)
    static let fontMetaMedium = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let fontMicro = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let fontSidebarItem = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let fontSidebarSection = NSFont.systemFont(ofSize: 11.5, weight: .semibold)

    private static let truncatingParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    /// Tightly tracked 28 pt bold page heading (G2).
    static func pageTitleString(_ text: String, color: NSColor = textPrimary) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: fontPageTitle,
            .kern: kernPageTitle,
            .foregroundColor: color,
            .paragraphStyle: truncatingParagraphStyle
        ])
    }

    /// Tightly tracked 15 pt bold section / group heading (G2).
    static func sectionTitleString(_ text: String, color: NSColor = textPrimary) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: fontSectionTitle,
            .kern: kernSectionTitle,
            .foregroundColor: color,
            .paragraphStyle: truncatingParagraphStyle
        ])
    }

    // MARK: - Helpers
    private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    private static func onGlass(_ pick: (GlassInk) -> GlassColor) -> NSColor {
        dynamic(light: pick(.ink(isDark: false)).nsColor, dark: pick(.ink(isDark: true)).nsColor)
    }

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }

    // Colours are resolved for every card and row, always the same few. Main thread only.
    // Holding the colour object keeps its identity from being used again.
    private static var resolvedColors: [ObjectIdentifier: (color: NSColor, values: [NSAppearance.Name: CGColor])] = [:]
    private static var darkAppearances: [NSAppearance.Name: Bool] = [:]
    private static let systemColorObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: NSColor.systemColorsDidChangeNotification,
        object: nil,
        queue: nil
    ) { _ in RedesignTheme.resolvedColors.removeAll() }

    static func resolveCGColor(_ color: NSColor, for appearance: NSAppearance) -> CGColor {
        guard Thread.isMainThread else { return resolveUncached(color, for: appearance) }
        _ = systemColorObserver
        let key = ObjectIdentifier(color)
        if let known = resolvedColors[key]?.values[appearance.name] { return known }
        let resolved = resolveUncached(color, for: appearance)
        if resolvedColors.count > 500 { resolvedColors.removeAll() }
        resolvedColors[key, default: (color, [:])].values[appearance.name] = resolved
        return resolved
    }

    private static func resolveUncached(_ color: NSColor, for appearance: NSAppearance) -> CGColor {
        let previous = NSAppearance.current
        NSAppearance.current = appearance
        defer { NSAppearance.current = previous }
        return color.cgColor
    }

    /// Flattens a translucent tint onto an opaque base so text stays readable above other content.
    static func resolveOpaque(_ tint: NSColor, over base: NSColor, for appearance: NSAppearance) -> CGColor {
        guard let t = NSColor(cgColor: resolveCGColor(tint, for: appearance))?.usingColorSpace(.sRGB),
              let b = NSColor(cgColor: resolveCGColor(base, for: appearance))?.usingColorSpace(.sRGB) else {
            return resolveCGColor(base, for: appearance)
        }
        let a = t.alphaComponent
        return NSColor(
            srgbRed: t.redComponent * a + b.redComponent * (1 - a),
            green: t.greenComponent * a + b.greenComponent * (1 - a),
            blue: t.blueComponent * a + b.blueComponent * (1 - a),
            alpha: 1
        ).cgColor
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        guard Thread.isMainThread else {
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        if let known = darkAppearances[appearance.name] { return known }
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        darkAppearances[appearance.name] = isDark
        return isDark
    }
}

extension NSColor {
    private static var hexColors: [String: NSColor] = [:]
    private static var fadedColors: [ObjectIdentifier: (base: NSColor, variants: [CGFloat: NSColor])] = [:]

    /// The colour with another opacity, light and dark. The same object every time, so it can be cached.
    func faded(_ alpha: CGFloat) -> NSColor {
        let base = self
        guard Thread.isMainThread else { return base.withAlphaComponent(alpha) }
        let key = ObjectIdentifier(base)
        if let known = NSColor.fadedColors[key]?.variants[alpha] { return known }
        let color = NSColor(name: nil) { appearance in
            let resolved = NSColor(cgColor: RedesignTheme.resolveCGColor(base, for: appearance)) ?? base
            return resolved.withAlphaComponent(alpha)
        }
        if NSColor.fadedColors.count > 200 { NSColor.fadedColors.removeAll() }
        NSColor.fadedColors[key, default: (base, [:])].variants[alpha] = color
        return color
    }

    static func fromHex(_ hexString: String?) -> NSColor? {
        guard let hexString = hexString else { return nil }
        guard Thread.isMainThread else { return parseHex(hexString) }
        if let known = hexColors[hexString] { return known }
        guard let color = parseHex(hexString) else { return nil }
        if hexColors.count > 1000 { hexColors.removeAll() }
        hexColors[hexString] = color
        return color
    }

    private static func parseHex(_ hexString: String) -> NSColor? {
        var raw = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") {
            raw.removeFirst()
        }
        if raw.count == 3 {
            raw = raw.map { "\($0)\($0)" }.joined()
        }
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else {
            return nil
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
