import CoreGraphics
import Foundation

/// A colour in plain sRGB numbers, so that its contrast can be tested without AppKit.
public struct GlassColor: Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(_ hex: UInt32, _ alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    public static func white(_ alpha: Double) -> GlassColor { GlassColor(0xFFFFFF, alpha) }
    public static func black(_ alpha: Double) -> GlassColor { GlassColor(0x000000, alpha) }

    /// What is seen when this colour lies on another one, which may let something through as well.
    public func over(_ ground: GlassColor) -> GlassColor {
        let sum = alpha + ground.alpha * (1 - alpha)
        guard sum > 0 else { return ground }
        func mix(_ top: Double, _ bottom: Double) -> Double { (top * alpha + bottom * ground.alpha * (1 - alpha)) / sum }
        return GlassColor(
            red: mix(red, ground.red), green: mix(green, ground.green), blue: mix(blue, ground.blue), alpha: sum
        )
    }

    /// Relative luminance as in WCAG 2.
    public var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public func contrast(to other: GlassColor) -> Double {
        let (dark, light) = (min(luminance, other.luminance), max(luminance, other.luminance))
        return (light + 0.05) / (dark + 0.05)
    }
}

/// Which version of the glass is shown.
public enum GlassMode: CaseIterable, Hashable {
    /// See-through, with light on its edge.
    case glass
    /// Opaque with a quiet line around it.
    case solid
    /// Opaque with a strong line around it.
    case highContrast

    public var isTranslucent: Bool { self == .glass }

    /// The system settings win over the switch of the app: whoever wants less transparency gets it everywhere.
    public static func resolve(isWanted: Bool, reducesTransparency: Bool, increasesContrast: Bool) -> GlassMode {
        if increasesContrast { return .highContrast }
        return isWanted && !reducesTransparency ? .glass : .solid
    }
}

/// The three kinds of glass. All of them float above the content; cards, rows and pages never are glass.
public enum GlassKind: CaseIterable, Hashable {
    /// Capsules: groups of the top bar, bulk bar, viewer bar, toast.
    case bar
    /// Large panels: sidebar and inspector.
    case panel
    /// What asks for all the attention: dialogs, popovers and the card for dropped files.
    case sheet

    /// Lies on the material of the system and makes sure that text can be read.
    public func tint(isDark: Bool) -> GlassColor {
        switch self {
        case .bar: return isDark ? GlassColor(0x1C1C20, 0.66) : GlassColor(0xFFFFFF, 0.56)
        case .panel: return isDark ? GlassColor(0x1B1B1F, 0.68) : GlassColor(0xF4F4F8, 0.62)
        case .sheet: return isDark ? GlassColor(0x202024, 0.76) : GlassColor(0xFAFAFC, 0.74)
        }
    }

    /// Takes the place of material and tint without transparency.
    public func solid(isDark: Bool) -> GlassColor {
        switch self {
        case .bar: return isDark ? GlassColor(0x26262B) : GlassColor(0xFCFCFE)
        case .panel: return isDark ? GlassColor(0x222226) : GlassColor(0xF2F2F5)
        case .sheet: return isDark ? GlassColor(0x1C1C1F) : GlassColor(0xFEFEFE)
        }
    }

    public func ground(isDark: Bool, mode: GlassMode) -> GlassColor {
        mode.isTranslucent ? tint(isDark: isDark) : solid(isDark: isDark)
    }
}

/// Colours of what lies on the glass. The usual grey of secondary text would be too light there.
public struct GlassInk: Equatable {
    public let primary: GlassColor
    public let secondary: GlassColor
    public let accent: GlassColor
    public let danger: GlassColor
    public let warning: GlassColor
    public let success: GlassColor
    /// Ground of the chosen entry, below text in the accent colour.
    public let lens: GlassColor
    /// Ground of a button that deletes, below text in the danger colour.
    public let dangerLens: GlassColor
    /// Ground of a button or row below the pointer.
    public let hover: GlassColor

    public static func ink(isDark: Bool) -> GlassInk { isDark ? dark : light }

    static let light = GlassInk(
        primary: GlassColor(0x1C1C1E), secondary: GlassColor(0x48484E),
        accent: GlassColor(0x04489C), danger: GlassColor(0x98180F),
        warning: GlassColor(0x743F00), success: GlassColor(0x0A5628),
        lens: GlassColor(0xD5E5FA, 0.88), dangerLens: GlassColor(0xFAE0DD, 0.88), hover: .white(0.45)
    )
    static let dark = GlassInk(
        primary: GlassColor(0xF5F5F7), secondary: GlassColor(0xCBCBD2),
        accent: GlassColor(0x8AC2FF), danger: GlassColor(0xFFA3A5),
        warning: GlassColor(0xFFC266), success: GlassColor(0x7BE0A0),
        lens: GlassColor(0x163B66, 0.88), dangerLens: GlassColor(0x541C1E, 0.88), hover: .white(0.07)
    )
}

/// The light on the edge: bright above, dim at the sides, a reflection below.
public struct GlassEdgeStyle: Equatable {
    public struct Stop: Equatable {
        /// From 0 at the top to 1 at the bottom.
        public let location: Double
        public let color: GlassColor
    }

    /// Width of the edge in points.
    public static let rimWidth: CGFloat = 1
    /// How far the light reaches into the glass.
    public static let glowWidth: CGFloat = 4
    /// Dark line outside of the edge. Without it a light edge would vanish on white paper.
    public static let hairlineWidth: CGFloat = 0.5

    public let top: GlassColor
    public let side: GlassColor
    public let bottom: GlassColor
    public let glow: GlassColor
    public let hairline: GlassColor

    /// - Parameter isTinted: The glass has a colour of its own, such as blue. Only a soft light suits it.
    public static func edge(isDark: Bool, mode: GlassMode, isTinted: Bool = false) -> GlassEdgeStyle {
        if isTinted, mode == .glass {
            let soft = edge(isDark: true, mode: mode)
            return GlassEdgeStyle(
                top: soft.top, side: soft.side, bottom: soft.bottom, glow: soft.glow,
                hairline: edge(isDark: isDark, mode: mode).hairline
            )
        }
        switch mode {
        case .glass:
            return isDark
                ? GlassEdgeStyle(top: .white(0.42), side: .white(0.10), bottom: .white(0.20), glow: .white(0.07), hairline: .black(0.55))
                : GlassEdgeStyle(top: .white(1), side: .white(0.42), bottom: .white(0.62), glow: .white(0.55), hairline: .black(0.14))
        case .solid:
            return plain(isDark ? .white(0.10) : .black(0.10))
        case .highContrast:
            return plain(isDark ? .white(0.70) : .black(0.62))
        }
    }

    private static func plain(_ line: GlassColor) -> GlassEdgeStyle {
        GlassEdgeStyle(top: line, side: line, bottom: line, glow: .black(0), hairline: .black(0))
    }

    /// Colours of the edge from top to bottom. `reach` is the way from the bright end to the side colour.
    public func stops(height: CGFloat, reach: CGFloat) -> [Stop] {
        let part = height > 0 ? min(0.5, max(0, Double(reach / height))) : 0.5
        return [
            Stop(location: 0, color: top), Stop(location: part, color: side),
            Stop(location: 1 - part, color: side), Stop(location: 1, color: bottom)
        ]
    }

    /// Panels keep the light near their ends, capsules bend it around half of their height.
    public static func reach(radius: CGFloat, height: CGFloat) -> CGFloat {
        isCapsule(radius: radius, height: height) ? 0.46 * height : 22
    }

    public static func isCapsule(radius: CGFloat, height: CGFloat) -> Bool {
        height > 0 && 2 * radius >= height - 1
    }
}

/// Two soft shadows: a narrow one where the glass lies on and a wide one for its height.
/// `blur` counts as in CSS and Core Graphics, that is twice the radius of a layer shadow.
public struct GlassShadow: Hashable {
    public struct Part: Hashable {
        public let offset: CGFloat
        public let blur: CGFloat
        public let lightOpacity: Double
        public let darkOpacity: Double

        public func opacity(isDark: Bool) -> Double { isDark ? darkOpacity : lightOpacity }
    }

    public let contact: Part
    public let depth: Part

    /// Room around the glass that both shadows need.
    public var margin: CGFloat { [contact, depth].map { $0.offset + $0.blur }.max().map { ($0 + 2).rounded(.up) } ?? 0 }

    /// Groups of the top bar.
    public static let bar = GlassShadow(
        contact: Part(offset: 0.5, blur: 1.5, lightOpacity: 0.10, darkOpacity: 0.34),
        depth: Part(offset: 3, blur: 8, lightOpacity: 0.12, darkOpacity: 0.34)
    )
    /// Bars above the content, toast, dialogs.
    public static let floating = GlassShadow(
        contact: Part(offset: 0.5, blur: 1.5, lightOpacity: 0.10, darkOpacity: 0.36),
        depth: Part(offset: 8, blur: 18, lightOpacity: 0.16, darkOpacity: 0.52)
    )
    /// Sidebar and inspector.
    public static let panel = GlassShadow(
        contact: Part(offset: 0.5, blur: 1.5, lightOpacity: 0.08, darkOpacity: 0.30),
        depth: Part(offset: 7, blur: 18, lightOpacity: 0.10, darkOpacity: 0.38)
    )
}

/// Corners that share their centre: inside = outside minus the distance.
public enum GlassRadius {
    public static func inner(of outer: CGFloat, distance: CGFloat, atLeast least: CGFloat = 0) -> CGFloat {
        max(least, outer - distance)
    }

    public static let sidebar: CGFloat = 22
    public static let stage: CGFloat = 22
    public static let dialog: CGFloat = 24
    public static let popover: CGFloat = 14
}

/// The picture of an edge is drawn once and stretched like a rubber stamp: only its middle grows.
/// The parts around the middle are as wide as corner, light and shadow need.
public struct GlassEdgeSlice: Equatable {
    /// Size of the picture in points, with the shadow around the glass.
    public let size: CGSize
    /// The glass inside the picture.
    public let shape: CGRect
    /// The part that is stretched, from 0 to 1. It lies in the middle both ways, so flipped layers need no other one.
    public let center: CGRect

    public static func compute(radius: CGFloat, height: CGFloat, shadow: GlassShadow, scale: CGFloat) -> GlassEdgeSlice {
        let pixel = 1 / max(1, scale)
        let margin = shadow.margin
        let corner = max(radius, GlassEdgeStyle.glowWidth + GlassEdgeStyle.rimWidth).rounded(.up)
        let width = 2 * corner + pixel
        // A capsule is drawn in its own height, because its light runs over all of it.
        let isCapsule = GlassEdgeStyle.isCapsule(radius: radius, height: height)
        let inner = isCapsule ? height : 2 * max(corner, GlassEdgeStyle.reach(radius: radius, height: height)) + pixel
        let size = CGSize(width: width + 2 * margin, height: inner + 2 * margin)
        return GlassEdgeSlice(
            size: size,
            shape: CGRect(x: margin, y: margin, width: width, height: inner),
            center: CGRect(
                x: (size.width - pixel) / 2 / size.width, y: (size.height - pixel) / 2 / size.height,
                width: pixel / size.width, height: pixel / size.height
            )
        )
    }
}

/// The soft end of the content below the top bar. It keeps the bar readable without a line.
public enum GlassScrollEdge {
    public static let height: CGFloat = 72

    /// Opacity of the canvas from the top edge down.
    public static func stops(mode: GlassMode, barHeight: CGFloat) -> [(location: Double, opacity: Double)] {
        guard mode.isTranslucent else {
            return [(0, 1), (Double(barHeight / height), 1), (1, 0)]
        }
        return [(0, 0.94), (0.42, 0.66), (0.76, 0.28), (1, 0)]
    }
}
