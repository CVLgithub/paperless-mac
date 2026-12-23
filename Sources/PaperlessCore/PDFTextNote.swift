import Foundation

/// Text notes on a page of a PDF: the sizes to choose from and the room a note takes. All sizes are
/// points of the page, so a note keeps its size on paper however far the viewer is zoomed in.
public enum PDFTextNote {
    public static let defaultSize = 13.0
    /// Few enough for a plain menu, also with one odd size of a note from another app.
    public static let sizes: [Double] = [8, 10, 12, 13, 14, 16, 20, 24, 32, 48, 72]
    /// What is still taken for a size; anything else is a broken setting or a broken file.
    public static let allowedSizes = 2.0...300.0

    /// The sizes to offer while `current` is in use.
    public static func choices(including current: Double) -> [ChoiceEntry] {
        let all = sizes.contains(current) ? sizes : (sizes + [current]).sorted()
        return all.map { ChoiceEntry(id: choice(for: $0), title: label(for: $0)) }
    }

    /// Tenths of a point tell the entries apart.
    public static func choice(for size: Double) -> Int { Int((size * 10).rounded()) }
    public static func size(forChoice id: Int) -> Double { Double(id) / 10 }

    /// The next larger or smaller size; the same one at both ends.
    public static func size(from current: Double, larger: Bool) -> Double {
        (larger ? sizes.first { $0 > current } : sizes.last { $0 < current }) ?? current
    }

    public static func label(for size: Double) -> String {
        let tenths = choice(for: size)
        return tenths % 10 == 0 ? "\(tenths / 10) pt" : "\(tenths / 10),\(tenths % 10) pt"
    }

    /// Reads the size of a note from its default appearance in the file, such as `/Helv 24 Tf 0 0 1 rg`.
    /// The font itself may not exist on this Mac.
    public static func size(inAppearance appearance: String) -> Double? {
        let parts = appearance.split { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" }
        guard let end = parts.lastIndex(of: "Tf"), end > 0,
              let size = Double(parts[end - 1]), allowedSizes.contains(size) else { return nil }
        return size
    }

    // MARK: - Room on the page

    /// Where lines break: large letters get longer lines, but a note ends before the edge of the page.
    public static func lineWidth(size: Double, left: Double, pageRight: Double) -> Double {
        let wanted = 300 * max(1, size / defaultSize)
        // Close to the edge, a few letters have to fit all the same.
        return max(size * 6, min(wanted, max(0, pageRight - left - padding(for: size).width)))
    }

    /// The frame around a text that takes `width` and `height`.
    public static func frameSize(width: Double, height: Double, size: Double) -> (width: Double, height: Double) {
        let padding = self.padding(for: size)
        return (max(48, width.rounded(.up) + padding.width), max(24, height.rounded(.up) + padding.height))
    }

    private static func padding(for size: Double) -> (width: Double, height: Double) {
        (max(20, size), max(10, size * 0.4))
    }
}
