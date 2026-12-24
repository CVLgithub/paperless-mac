import CoreGraphics
import Foundation

/// Whether the inspector is open (D10). In a narrow window it floats above the document and is
/// closed at first; in a wide one it has its own column and stays the way the user left it.
public struct InspectorVisibility: Equatable {
    /// Narrower windows have no room for a column of its own.
    public static let floatingBelowWidth: CGFloat = 1100

    public private(set) var isFloating = false
    private var isColumnOpen = true
    private var isOverlayOpen = false

    public init() {}

    public var isOpen: Bool { isFloating ? isOverlayOpen : isColumnOpen }

    public mutating func setOpen(_ isOpen: Bool) {
        if isFloating { isOverlayOpen = isOpen } else { isColumnOpen = isOpen }
    }

    public mutating func setWindowWidth(_ width: CGFloat) {
        let shouldFloat = width < Self.floatingBelowWidth
        guard shouldFloat != isFloating else { return }
        isFloating = shouldFloat
        isOverlayOpen = false
    }

    /// The next document opens without anything in front of it.
    public mutating func documentClosed() {
        isOverlayOpen = false
    }
}

/// Places of document and inspector, from the top left corner.
public struct DetailLayout: Equatable {
    /// Between the floating inspector and the edge of the document.
    public static let floatingInset: CGFloat = 10

    /// Across the whole page, above both.
    public let strip: CGRect
    public let stage: CGRect
    public let inspector: CGRect

    /// - Parameter stripHeight: Zero without a strip.
    public static func compute(
        size: CGSize, inspectorWidth: CGFloat, isInspectorOpen: Bool, isFloating: Bool, stripHeight: CGFloat = 0
    ) -> DetailLayout {
        let left: CGFloat = 14, right: CGFloat = 16, bottom: CGFloat = 14, gap: CGFloat = 14
        let strip = CGRect(x: left, y: 8, width: max(0, size.width - left - right), height: stripHeight)
        let top = stripHeight > 0 ? strip.maxY + 10 : strip.minY
        let full = CGRect(x: left, y: top, width: strip.width, height: max(0, size.height - top - bottom))
        if isFloating {
            let inset = floatingInset
            let width = min(inspectorWidth, max(0, full.width - 2 * inset))
            return DetailLayout(strip: strip, stage: full, inspector: CGRect(
                x: full.maxX - inset - width, y: full.minY + inset, width: width, height: max(0, full.height - 2 * inset)
            ))
        }
        let inspector = CGRect(x: full.maxX - inspectorWidth, y: full.minY, width: inspectorWidth, height: full.height)
        guard isInspectorOpen else { return DetailLayout(strip: strip, stage: full, inspector: inspector) }
        let stage = CGRect(x: full.minX, y: full.minY, width: max(0, full.width - inspectorWidth - gap), height: full.height)
        return DetailLayout(strip: strip, stage: stage, inspector: inspector)
    }
}

/// What of the path "Alle Dokumente › Titel" fits next to the buttons of the header (D9).
public struct BreadcrumbLayout: Equatable {
    public let showsParent: Bool
    /// 0 if there is no room for a readable title.
    public let titleWidth: CGFloat

    static let shortestTitle: CGFloat = 120
    static let shortestLoneTitle: CGFloat = 48

    /// - Parameter parentWidth: including the arrow behind it.
    public static func compute(available: CGFloat, parentWidth: CGFloat, titleWidth: CGFloat) -> BreadcrumbLayout {
        let besideParent = available - parentWidth
        if besideParent >= min(titleWidth, shortestTitle) {
            return BreadcrumbLayout(showsParent: true, titleWidth: min(titleWidth, besideParent))
        }
        let alone = min(titleWidth, max(0, available))
        return BreadcrumbLayout(showsParent: false, titleWidth: alone >= min(titleWidth, shortestLoneTitle) ? alone : 0)
    }
}

/// Which rows of a list with equally high rows are on screen.
public enum VisibleRows {
    public static func range(offset: CGFloat, height: CGFloat, firstRowTop: CGFloat, rowPitch: CGFloat, count: Int) -> Range<Int> {
        guard count > 0, rowPitch > 0, height > 0 else { return 0..<0 }
        let first = Int(((offset - firstRowTop) / rowPitch).rounded(.down))
        let end = Int(((offset + height - firstRowTop) / rowPitch).rounded(.up))
        let lower = min(max(0, first), count)
        return lower..<min(max(lower, end), count)
    }
}

/// Lines of tags, each as wide as its text. Too wide ones get a line of their own and are shortened.
public enum WrappingRows {
    public static func frames(
        widths: [CGFloat], available: CGFloat, height: CGFloat, spacing: CGFloat, lineSpacing: CGFloat
    ) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0
        return widths.map { width in
            let fitting = min(width, available)
            if x > 0, x + fitting > available + 0.5 {
                x = 0
                y += height + lineSpacing
            }
            defer { x += fitting + spacing }
            return CGRect(x: x, y: y, width: fitting, height: height)
        }
    }
}

/// The line below the title: `PDF · 2 Seiten · 180 KB` (D2).
public enum FileSummary {
    public static func text(mimeType: String?, fileName: String?, pageCount: Int?, size: String?) -> String {
        var parts = [format(mimeType: mimeType, fileName: fileName)]
        if let pages = pageCount, pages > 0 { parts.append(pages == 1 ? "1 Seite" : "\(pages) Seiten") }
        if let size = size, !size.isEmpty { parts.append(size) }
        return parts.joined(separator: " · ")
    }

    static func format(mimeType: String?, fileName: String?) -> String {
        switch mimeType?.lowercased() {
        case "application/pdf": return "PDF"
        case "image/jpeg", "image/jpg": return "JPEG"
        case "image/png": return "PNG"
        case "image/tiff": return "TIFF"
        case "image/webp": return "WebP"
        case "text/plain": return "Text"
        default:
            let suffix = (fileName as NSString?)?.pathExtension ?? ""
            return suffix.isEmpty ? "Datei" : suffix.uppercased()
        }
    }
}
