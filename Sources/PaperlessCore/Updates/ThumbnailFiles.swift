import CoreGraphics
import Foundation

/// How large the picture of a first page has to be, in pixels of its longest side.
public struct ThumbnailSize: Equatable {
    /// In memory.
    public let pixels: Int
    /// On disk, where the cards and rows of a screen share one file.
    public let filePixels: Int

    private static let cardPixels = 360

    /// The server has no more than about 500 × 707 pixels of a page, so nothing is gained beyond 2x.
    public static func card(scale: CGFloat) -> ThumbnailSize {
        let pixels = scale > 1 ? 2 * cardPixels : cardPixels
        return ThumbnailSize(pixels: pixels, filePixels: pixels)
    }

    /// Rows show pictures of about 45 points, for which this is enough on every screen.
    public static func row(scale: CGFloat) -> ThumbnailSize {
        ThumbnailSize(pixels: 96, filePixels: card(scale: scale).filePixels)
    }
}

/// The files of one picture in the cache folder. The server sends WebP, which the app has to decode by
/// itself, so the picture is kept as a JPEG that is no larger than needed.
public struct ThumbnailFiles {
    private static let sizes = [1, 2].map { ThumbnailSize.card(scale: $0).filePixels }
    private let name: String

    /// - Parameter name: See `CacheKey.thumbnail`.
    public init(name: String) {
        self.name = name
    }

    /// What the server sent: pictures with transparent parts, which JPEG cannot hold, and all that were
    /// loaded by an earlier version of the app.
    public var original: String { "\(name).bin" }

    public func jpeg(for size: ThumbnailSize) -> String { jpeg(size.filePixels) }

    private func jpeg(_ pixels: Int) -> String { "\(name).\(pixels).jpg" }

    /// Files that are sharp enough, the quickest first.
    public func candidates(for size: ThumbnailSize) -> [String] {
        Self.sizes.filter { $0 >= size.pixels }.map(jpeg) + [original]
    }

    /// Not sharp enough, but better than nothing if the server does not answer.
    public func smaller(than size: ThumbnailSize) -> [String] {
        Self.sizes.filter { $0 < size.pixels }.reversed().map(jpeg)
    }

    /// The files that are not needed any more once this one is there.
    public func replaced(by file: String) -> [String] {
        (Self.sizes.map(jpeg) + [original]).filter { $0 != file }
    }
}
