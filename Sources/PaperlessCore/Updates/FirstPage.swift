import CoreGraphics

/// The first page of a document in the viewer.
public enum FirstPage {
    /// Where the viewer will put the page, so that its picture can stand there before the file is loaded.
    /// - Parameters:
    ///   - picture: Tells the proportions of the page. Its real size is not known yet, so it counts as A4.
    ///   - isOnly: A document with one page stands in the middle if there is room.
    ///   - area: What the pages have, flipped. They are as wide as fits.
    ///   - margins: Beside and above the page, in its own points.
    public static func frame(
        picture: CGSize, isOnly: Bool, in area: CGRect, margins: (side: CGFloat, top: CGFloat)
    ) -> CGRect {
        guard picture.width > 0, picture.height > 0, area.width > 0 else { return .zero }
        let pageWidth: CGFloat = picture.width > picture.height ? 842 : 595
        let scale = area.width / (pageWidth + 2 * margins.side)
        let size = CGSize(width: pageWidth * scale, height: pageWidth * scale * picture.height / picture.width)
        let centered = isOnly ? (area.height - size.height) / 2 : 0
        return CGRect(
            x: area.minX + margins.side * scale, y: area.minY + max(margins.top * scale, centered),
            width: size.width, height: size.height
        )
    }
}
