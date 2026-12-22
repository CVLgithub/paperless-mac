import AppKit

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
    static let topbarHeight: CGFloat = 56
    static let inspectorWidth: CGFloat = 308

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
    static let bgSidebarGlassTint = dynamic(light: hex(0xF2F2F5, alpha: 0.72), dark: hex(0x222226, alpha: 0.74))
    static let bgSidebarSolid = dynamic(light: hex(0xF2F2F5), dark: hex(0x222226))
    static let bgViewerCanvas = dynamic(light: hex(0xEDEEF1), dark: hex(0x0D0D0F))
    static let bgInspectorSolid = dynamic(light: hex(0xF4F4F7), dark: hex(0x222226))
    static let bgSurface = dynamic(light: hex(0xFFFFFF), dark: hex(0x26262B))
    static let bgSurfaceHover = dynamic(light: hex(0xF6F6F9), dark: hex(0x2F2F35))
    static let bgSurfaceSubtle = dynamic(light: hex(0xEBEBF0), dark: hex(0x313137))
    static let bgPill = dynamic(light: hex(0xEDEDF1), dark: hex(0x2A2A2F))
    static let bgPillHover = dynamic(light: hex(0xE2E2E8), dark: hex(0x35353C))
    static let bgPillActive = dynamic(light: hex(0x1C1C1E), dark: hex(0xF5F5F7))
    static let textPillActive = dynamic(light: hex(0xFFFFFF), dark: hex(0x151517))
    static let bgSegmented = dynamic(light: hex(0xE9E9EE), dark: hex(0x28282D))
    static let bgSegmentedActive = dynamic(light: hex(0xFFFFFF), dark: hex(0x3A3A41))
    static let bgGlassStrong = dynamic(light: hex(0xFCFCFE, alpha: 0.86), dark: hex(0x26262B, alpha: 0.88))
    static let bgGlassStrongSolid = dynamic(light: hex(0xFCFCFE), dark: hex(0x26262B))

    static let borderSubtle = dynamic(light: NSColor(white: 0.07, alpha: 0.08), dark: NSColor(white: 1.0, alpha: 0.08))
    static let borderMedium = dynamic(light: NSColor(white: 0.07, alpha: 0.14), dark: NSColor(white: 1.0, alpha: 0.14))
    static let borderStrong = dynamic(light: NSColor(white: 0.07, alpha: 0.22), dark: NSColor(white: 1.0, alpha: 0.22))

    static let textPrimary = dynamic(light: hex(0x1C1C1E), dark: hex(0xF5F5F7))
    static let textSecondary = dynamic(light: hex(0x68686E), dark: hex(0xA1A1A8))
    static let textTertiary = dynamic(light: hex(0x8E8E95), dark: hex(0x75757D))

    static let accent = dynamic(light: hex(0x0671E3), dark: hex(0x1076EB))
    static let accentHover = dynamic(light: hex(0x0560C4), dark: hex(0x2D8AF5))
    static let accentSoft = dynamic(light: hex(0x0671E3, alpha: 0.14), dark: hex(0x1076EB, alpha: 0.24))
    static let accentSoftHover = dynamic(light: hex(0x0671E3, alpha: 0.20), dark: hex(0x1076EB, alpha: 0.34))

    static let danger = dynamic(light: hex(0xD93025), dark: hex(0xFF5A5F))
    static let dangerSoft = dynamic(light: hex(0xD93025, alpha: 0.10), dark: hex(0xFF5A5F, alpha: 0.15))
    static let dangerBorder = dynamic(light: hex(0xD93025, alpha: 0.24), dark: hex(0xFF5A5F, alpha: 0.30))
    static let success = dynamic(light: hex(0x16A34A), dark: hex(0x22C55E))
    static let successSoft = dynamic(light: hex(0x16A34A, alpha: 0.12), dark: hex(0x22C55E, alpha: 0.18))
    static let successBorder = dynamic(light: hex(0x16A34A, alpha: 0.26), dark: hex(0x22C55E, alpha: 0.32))
    static let warning = dynamic(light: hex(0xD97706), dark: hex(0xF59E0B))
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

    // MARK: - Typography
    static let fontPageTitle = NSFont.systemFont(ofSize: 26, weight: .bold)
    static let fontSectionTitle = NSFont.systemFont(ofSize: 15, weight: .bold)
    static let fontBody = NSFont.systemFont(ofSize: 13.5, weight: .regular)
    static let fontCardTitle = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let fontRowTitle = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    static let fontMeta = NSFont.systemFont(ofSize: 12, weight: .regular)
    static let fontMetaMedium = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let fontMicro = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let fontSidebarItem = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let fontSidebarSection = NSFont.systemFont(ofSize: 11.5, weight: .semibold)

    // MARK: - Helpers
    private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }

    static func resolveCGColor(_ color: NSColor, for appearance: NSAppearance) -> CGColor {
        if #available(macOS 11.0, *) {
            var cg: CGColor = NSColor.clear.cgColor
            appearance.performAsCurrentDrawingAppearance {
                cg = color.cgColor
            }
            return cg
        } else {
            let previous = NSAppearance.current
            NSAppearance.current = appearance
            let cg = color.cgColor
            NSAppearance.current = previous
            return cg
        }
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
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

extension NSColor {
    static func fromHex(_ hexString: String?) -> NSColor? {
        guard var raw = hexString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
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

/// Reusable large frosted-glass surface backed by a single `NSVisualEffectView`.
/// Supports instant toggling between macOS vibrancy glass and a solid fallback surface
/// so the user can A/B compare visuals and CPU smoothness on Catalina.
final class GlassSurfaceView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintLayer = CALayer()

    private let glassMaterial: NSVisualEffectView.Material
    private let glassBlending: NSVisualEffectView.BlendingMode
    private let glassTintColor: NSColor
    private let solidFallbackColor: NSColor
    private let borderColor: NSColor
    private let cornerRadiusValue: CGFloat
    private let showsBorder: Bool

    var isGlassEnabled: Bool = true {
        didSet { applyAppearance() }
    }

    init(
        material: NSVisualEffectView.Material,
        blendingMode: NSVisualEffectView.BlendingMode = .withinWindow,
        glassTint: NSColor,
        solidFallback: NSColor,
        borderColor: NSColor = RedesignTheme.borderSubtle,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true
    ) {
        self.glassMaterial = material
        self.glassBlending = blendingMode
        self.glassTintColor = glassTint
        self.solidFallbackColor = solidFallback
        self.borderColor = borderColor
        self.cornerRadiusValue = cornerRadius
        self.showsBorder = showsBorder
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = cornerRadiusValue
        layer?.masksToBounds = cornerRadiusValue > 0

        effectView.material = glassMaterial
        effectView.blendingMode = glassBlending
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        effectView.layer?.addSublayer(tintLayer)
        applyAppearance()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if isGlassEnabled {
            effectView.isHidden = false
            effectView.state = .active
            tintLayer.backgroundColor = RedesignTheme.resolveCGColor(glassTintColor, for: effectiveAppearance)
            layer?.backgroundColor = NSColor.clear.cgColor
        } else {
            effectView.state = .inactive
            effectView.isHidden = true
            layer?.backgroundColor = RedesignTheme.resolveCGColor(solidFallbackColor, for: effectiveAppearance)
        }

        if showsBorder {
            layer?.borderWidth = 1
            layer?.borderColor = RedesignTheme.resolveCGColor(borderColor, for: effectiveAppearance)
        } else {
            layer?.borderWidth = 0
        }

        CATransaction.commit()
    }
}
