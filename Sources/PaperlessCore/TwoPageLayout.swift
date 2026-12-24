import CoreGraphics

/// Two pages side by side like an open book: the first page stands alone, then come 2 and 3, 4 and 5.
public enum TwoPageLayout {
    /// Narrower than this nothing could be read.
    public static let narrowestWidth: CGFloat = 500

    /// - Parameter width: Room for the pages.
    public static func fits(width: CGFloat, pageCount: Int) -> Bool {
        // Next to a first page that stands alone, a second one would have nobody beside it.
        pageCount > 2 && width >= narrowestWidth
    }

    /// PDFKit names the left one of two pages. Whoever sees the last page beside it is at the end.
    /// Pages count from 1.
    public static func pageRead(current page: Int, of pageCount: Int, isTwoUp: Bool) -> Int {
        guard isTwoUp, page > 1 else { return page }
        let right = page % 2 == 0 ? page + 1 : page
        return right >= pageCount ? pageCount : page
    }
}
