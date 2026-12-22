import AppKit
import Foundation
import ImageIO
import PDFKit
import PaperlessCore

final class ThumbnailToken {
    private let lock = NSLock()
    private var cancelled = false
    weak var urlTask: URLSessionDataTask?
    weak var operation: Operation?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = urlTask
        let op = operation
        lock.unlock()
        task?.cancel()
        op?.cancel()
    }
}

/// Asynchronous, downsampling thumbnail loader & two-level cache (memory + disk).
/// Never decodes images or performs network I/O on the main thread.
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let memoryCache = NSCache<NSString, NSImage>()
    private let decodeQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "de.cvl.paperless-mac.thumbnails"
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()

    private let diskDirectory: URL

    init() {
        memoryCache.countLimit = 240
        memoryCache.totalCostLimit = 64 * 1024 * 1024 // 64 MB

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        diskDirectory = caches
            .appendingPathComponent("de.cvl.paperless-mac", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    /// Also removes thumbnails from disk (logout).
    func clearAll() {
        clearMemoryCache()
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    @discardableResult
    func loadThumbnail(
        for document: PaperlessDocument,
        maxPixelSize: CGFloat,
        apiClient: PaperlessAPIClient?,
        demoContext: (correspondent: String?, docType: String?, tags: [String])?,
        completion: @escaping (NSImage?) -> Void
    ) -> ThumbnailToken {
        let token = ThumbnailToken()
        let bucket = Int(maxPixelSize.rounded())
        let cacheVersion = document.thumbnailCacheKey ?? "v1"
        let modePrefix = demoContext != nil ? "demo" : "live"
        let keyString = "\(modePrefix)_\(document.id)_\(cacheVersion)_\(bucket)"

        if let cached = memoryCache.object(forKey: keyString as NSString) {
            completion(cached)
            return token
        }

        // Demo mode: render PDF page 1 off the main thread
        if let demo = demoContext {
            let op = BlockOperation { [weak self] in
                guard let self = self, !token.isCancelled else { return }
                let pdfData = DemoPDFGenerator.shared.pdfData(
                    for: document,
                    correspondentName: demo.correspondent,
                    documentTypeName: demo.docType,
                    tagNames: demo.tags
                )
                guard !token.isCancelled,
                      let pdfDoc = PDFDocument(data: pdfData),
                      let firstPage = pdfDoc.page(at: 0) else {
                    DispatchQueue.main.async {
                        if !token.isCancelled { completion(nil) }
                    }
                    return
                }
                let size = NSSize(width: maxPixelSize, height: maxPixelSize * 1.414)
                let image = firstPage.thumbnail(of: size, for: .mediaBox)
                let cost = Int(size.width * size.height * 4)
                self.memoryCache.setObject(image, forKey: keyString as NSString, cost: cost)
                DispatchQueue.main.async {
                    if !token.isCancelled { completion(image) }
                }
            }
            token.operation = op
            decodeQueue.addOperation(op)
            return token
        }

        guard let client = apiClient else {
            completion(nil)
            return token
        }

        let safeKey = FilenameBuilder.sanitize(keyString)
        let diskURL = diskDirectory.appendingPathComponent("\(safeKey).bin")

        let op = BlockOperation { [weak self] in
            guard let self = self, !token.isCancelled else { return }

            if let diskData = try? Data(contentsOf: diskURL),
               let image = Self.downsampledImage(from: diskData, maxPixelSize: maxPixelSize) {
                let cost = Int(image.size.width * image.size.height * 4)
                self.memoryCache.setObject(image, forKey: keyString as NSString, cost: cost)
                DispatchQueue.main.async {
                    if !token.isCancelled { completion(image) }
                }
                return
            }

            let task = client.fetchThumbnailData(documentId: document.id, cacheKey: document.thumbnailCacheKey) { [weak self] result in
                guard let self = self, !token.isCancelled else { return }
                switch result {
                case .failure:
                    DispatchQueue.main.async {
                        if !token.isCancelled { completion(nil) }
                    }
                case .success(let data):
                    self.decodeQueue.addOperation {
                        guard !token.isCancelled else { return }
                        let image = Self.downsampledImage(from: data, maxPixelSize: maxPixelSize)
                        if let image = image {
                            // Only keep what can be displayed; a broken answer must not stick on disk.
                            try? data.write(to: diskURL, options: .atomic)
                            let cost = Int(image.size.width * image.size.height * 4)
                            self.memoryCache.setObject(image, forKey: keyString as NSString, cost: cost)
                        }
                        DispatchQueue.main.async {
                            if !token.isCancelled { completion(image) }
                        }
                    }
                }
            }
            token.urlTask = task
        }

        token.operation = op
        decodeQueue.addOperation(op)
        return token
    }

    /// Bytes on disk; call off the main thread.
    func diskUsage() -> Int64 {
        return FileManager.default.totalFileSize(in: diskDirectory)
    }

    private static func webPImage(from data: Data, maxPixelSize: Int) -> NSImage? {
        guard let bitmap = WebPDecoder.decode(data, maxPixelSize: maxPixelSize),
              let provider = CGDataProvider(data: bitmap.rgba as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cgImage = CGImage(
                width: bitmap.width,
                height: bitmap.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bitmap.width * 4,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: bitmap.width, height: bitmap.height))
    }

    private static func downsampledImage(from data: Data, maxPixelSize: CGFloat) -> NSImage? {
        if WebPDecoder.isWebP(data) {
            return webPImage(from: data, maxPixelSize: max(64, Int(maxPixelSize)))
        }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return NSImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, Int(maxPixelSize))
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return NSImage(data: data)
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

extension FileManager {
    func totalFileSize(in directory: URL) -> Int64 {
        guard let files = enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }
}
