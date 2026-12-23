import CWebPDecoder
import Foundation

/// Raw premultiplied RGBA pixels, `width * 4` bytes per row.
public struct DecodedBitmap: Equatable {
    public let width: Int
    public let height: Int
    public let rgba: Data

    /// Nothing shines through, so the picture can do without its fourth channel.
    public var isOpaque: Bool {
        rgba.withUnsafeBytes { bytes in stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 } }
    }
}

/// Paperless serves thumbnails as WebP, which macOS itself only decodes from version 11 on.
/// This bundled decoder makes them work on Catalina.
public enum WebPDecoder {
    public static func isWebP(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let head = [UInt8](data.prefix(12))
        return head[0..<4].elementsEqual("RIFF".utf8) && head[8..<12].elementsEqual("WEBP".utf8)
    }

    /// Shrinks while decoding so that the longer side is at most `maxPixelSize`; never enlarges.
    public static func decode(_ data: Data, maxPixelSize: Int) -> DecodedBitmap? {
        guard isWebP(data) else { return nil }
        var width: Int32 = 0
        var height: Int32 = 0
        let pixels = data.withUnsafeBytes { raw -> UnsafeMutablePointer<UInt8>? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return cwebp_decode_rgba(base, raw.count, Int32(max(0, maxPixelSize)), &width, &height)
        }
        guard let buffer = pixels else { return nil }
        let rgba = Data(
            bytesNoCopy: buffer,
            count: Int(width) * Int(height) * 4,
            deallocator: .custom { pointer, _ in
                cwebp_free(pointer.assumingMemoryBound(to: UInt8.self))
            }
        )
        return DecodedBitmap(width: Int(width), height: Int(height), rgba: rgba)
    }
}
