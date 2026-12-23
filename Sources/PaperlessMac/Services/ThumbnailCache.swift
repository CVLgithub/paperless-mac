import AppKit
import Foundation
import ImageIO
import PDFKit
import PaperlessCore

/// Stands for one view waiting for a preview. Cancelling it never disturbs other views that
/// wait for the same picture.
final class ThumbnailToken {
    fileprivate let id = UUID()
    fileprivate var key: String?
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        let isFirst = !cancelled
        cancelled = true
        lock.unlock()
        if isFirst, let key = key { ThumbnailCache.shared.leave(key, id: id) }
    }
}

/// Asynchronous, downsampling preview loader with two levels of cache (memory + disk).
/// Never decodes images or performs network I/O on the main thread.
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    /// The names a demo page is drawn with.
    typealias DemoContext = (correspondent: String?, docType: String?, tags: [String])

    private final class Load {
        /// The queue keeps the operation, whose block in turn keeps the load.
        weak var operation: Operation?
        var request: URLSessionTask?

        var isCancelled: Bool { operation?.isCancelled ?? true }
    }

    private static let diskLimit: Int64 = 200 * 1024 * 1024
    private static let writesBetweenChecks = 200

    private let memoryCache = NSCache<NSString, NSImage>()
    private let decodeQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "de.cvl.paperless-mac.thumbnails"
        q.maxConcurrentOperationCount = 3
        // Below the user interface, which must not wait for previews while scrolling.
        q.qualityOfService = .utility
        return q
    }()
    private let bundler = RequestBundler<String, NSImage?>()
    private let failures = FailureMemo<String>(lifetime: 60)
    private let diskDirectory: URL

    private let lock = NSLock()
    private var loads: [String: Load] = [:]
    private var serverKey = "demo"
    private var revisions: [Int: Int] = [:]
    private var writesSinceCheck = 0
    /// Advances when the cache is emptied; pictures loaded before must not come back.
    private var generation = 0

    init() {
        memoryCache.countLimit = 200
        // A shown picture exists three times: the bitmap, the copy of Core Animation and the
        // texture in graphics memory. The limit is for the bitmap alone.
        memoryCache.totalCostLimit = 30 * 1024 * 1024

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        diskDirectory = caches
            .appendingPathComponent("de.cvl.paperless-mac", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        limitDiskUsage()
    }

    /// Document ids of different servers overlap, so each server has entries of its own.
    func setServer(_ serverURL: String?) {
        lock.lock()
        serverKey = serverURL.map { CacheKey.host($0) } ?? "demo"
        lock.unlock()
        failures.removeAll()
    }

    func clearMemoryCache() {
        memoryCache.removeAllObjects()
        failures.removeAll()
    }

    /// Also removes thumbnails from disk (logout).
    func clearAll() {
        clearMemoryCache()
        lock.lock()
        generation += 1
        lock.unlock()
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    /// Makes the next request for these documents load a new picture.
    func invalidate(documentIDs: [Int]) {
        lock.lock()
        for id in documentIDs { revisions[id, default: 0] += 1 }
        let server = serverKey
        lock.unlock()
        // The checksum may stay the same, so the old picture would be back after the next start.
        let directory = diskDirectory, ids = Set(documentIDs)
        DispatchQueue.global(qos: .utility).async {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                guard let id = CacheKey.documentID(ofThumbnail: file.lastPathComponent, server: server),
                      ids.contains(id) else { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Names the picture a view shows; changes whenever a new one has to be loaded.
    func key(for document: PaperlessDocument, maxPixelSize: CGFloat) -> String {
        lock.lock()
        defer { lock.unlock() }
        return "\(serverKey)_\(document.id)_\(version(of: document))_\(Int(maxPixelSize.rounded()))"
    }

    /// The server delivers one size, so all sizes share a file.
    private func diskFile(for document: PaperlessDocument) -> URL {
        lock.lock()
        let name = CacheKey.thumbnail(server: serverKey, documentId: document.id, version: version(of: document))
        lock.unlock()
        return diskDirectory.appendingPathComponent("\(name).bin")
    }

    /// Call with the lock held.
    private func version(of document: PaperlessDocument) -> String {
        let version = document.thumbnailCacheKey ?? "v1"
        return revisions[document.id].map { "\(version)|\($0)" } ?? version
    }

    func cachedImage(forKey key: String) -> NSImage? {
        memoryCache.object(forKey: key as NSString)
    }

    /// Delivers the picture on the main thread; at once if it is in memory. `nil` if there is none.
    @discardableResult
    func loadThumbnail(
        for document: PaperlessDocument,
        maxPixelSize: CGFloat,
        apiClient: PaperlessAPIClient?,
        demoContext: DemoContext?,
        completion: @escaping (NSImage?) -> Void
    ) -> ThumbnailToken {
        let token = ThumbnailToken()
        let key = self.key(for: document, maxPixelSize: maxPixelSize)
        if let cached = cachedImage(forKey: key) {
            completion(cached)
            return token
        }
        if failures.failedRecently(key) || (demoContext == nil && apiClient == nil) {
            completion(nil)
            return token
        }

        token.key = key
        let isFirst = bundler.join(key, id: token.id) { image in
            DispatchQueue.main.async {
                if !token.isCancelled { completion(image) }
            }
        }
        guard isFirst else { return token }

        let operation = BlockOperation()
        let load = Load()
        load.operation = operation
        if let demo = demoContext {
            operation.addExecutionBlock { [weak self] in
                self?.drawDemoPage(for: document, context: demo, maxPixelSize: maxPixelSize, key: key, load: load)
            }
        } else if let client = apiClient {
            let file = diskFile(for: document)
            operation.addExecutionBlock { [weak self] in
                self?.fetch(document, from: client, file: file, maxPixelSize: maxPixelSize, key: key, load: load)
            }
        }
        lock.lock()
        loads[key] = load
        lock.unlock()
        decodeQueue.addOperation(operation)
        return token
    }

    /// Bytes on disk; call off the main thread.
    func diskUsage() -> Int64 {
        return FileManager.default.totalFileSize(in: diskDirectory)
    }

    // MARK: - Loading

    fileprivate func leave(_ key: String, id: UUID) {
        guard bundler.leave(key, id: id) else { return }
        lock.lock()
        let load = loads.removeValue(forKey: key)
        let request = load?.request
        lock.unlock()
        load?.operation?.cancel()
        request?.cancel()
    }

    private func finish(_ load: Load, key: String, image: NSImage?) {
        lock.lock()
        let isCurrent = loads[key] === load
        if isCurrent { loads[key] = nil }
        lock.unlock()
        // A cancelled load may be over after a new one for the same picture has started.
        if isCurrent { bundler.finish(key, with: image) }
    }

    private func remember(_ image: NSImage, key: String) {
        // The bitmap can have more bytes than points suggest: Retina scale, padding, deep colour.
        let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let cost = bitmap.map { $0.bytesPerRow * $0.height } ?? Int(image.size.width * image.size.height * 4)
        memoryCache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private func drawDemoPage(
        for document: PaperlessDocument,
        context: DemoContext,
        maxPixelSize: CGFloat,
        key: String,
        load: Load
    ) {
        guard !load.isCancelled else { return }
        let image: NSImage? = autoreleasepool {
            let pdfData = DemoPDFGenerator.shared.pdfData(
                for: document,
                correspondentName: context.correspondent,
                documentTypeName: context.docType,
                tagNames: context.tags
            )
            guard !load.isCancelled,
                  let page = PDFDocument(data: pdfData)?.page(at: 0) else { return nil }
            let drawn = page.thumbnail(of: NSSize(width: maxPixelSize, height: maxPixelSize * 1.414), for: .mediaBox)
            guard let bitmap = drawn.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return drawn }
            return NSImage(cgImage: bitmap, size: drawn.size)
        }
        if let image = image { remember(image, key: key) }
        finish(load, key: key, image: image)
    }

    private func fetch(
        _ document: PaperlessDocument,
        from client: PaperlessAPIClient,
        file: URL,
        maxPixelSize: CGFloat,
        key: String,
        load: Load
    ) {
        guard !load.isCancelled else { return }
        if let data = try? Data(contentsOf: file),
           let image = Self.downsampledImage(from: data, maxPixelSize: maxPixelSize) {
            // The date tells which files were not needed for the longest time.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            remember(image, key: key)
            finish(load, key: key, image: image)
            return
        }

        lock.lock()
        let startGeneration = generation
        lock.unlock()
        let request = client.fetchThumbnailData(
            documentId: document.id,
            cacheKey: document.thumbnailCacheKey
        ) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                if error != .cancelled { self.failures.recordFailure(key) }
                self.finish(load, key: key, image: nil)
            case .success(let data):
                self.decodeQueue.addOperation {
                    let image = Self.downsampledImage(from: data, maxPixelSize: maxPixelSize)
                    // Discarded in the meantime: this one may still be from before.
                    let isSameKey = self.key(for: document, maxPixelSize: maxPixelSize) == key
                    self.lock.lock()
                    let isCurrent = self.generation == startGeneration && isSameKey
                    self.lock.unlock()
                    if let image = image, isCurrent {
                        // Only keep what can be displayed; a broken answer must not stick on disk.
                        self.write(data, to: file)
                        self.remember(image, key: key)
                    } else if image == nil {
                        self.failures.recordFailure(key)
                    }
                    self.finish(load, key: key, image: image)
                }
            }
        }
        lock.lock()
        load.request = request
        let isAbandoned = loads[key] !== load
        lock.unlock()
        if isAbandoned { request?.cancel() }
    }

    private func write(_ data: Data, to file: URL) {
        try? data.write(to: file, options: .atomic)
        lock.lock()
        writesSinceCheck += 1
        let isDue = writesSinceCheck >= Self.writesBetweenChecks
        if isDue { writesSinceCheck = 0 }
        lock.unlock()
        if isDue { limitDiskUsage() }
    }

    private func limitDiskUsage() {
        let directory = diskDirectory
        DispatchQueue.global(qos: .background).async {
            CacheLimit.enforce(in: directory, limit: Self.diskLimit, target: Self.diskLimit * 3 / 4)
        }
    }

    // MARK: - Decoding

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

extension AppState {
    /// Loads a preview with what the current mode needs for it.
    func loadThumbnail(
        for document: PaperlessDocument,
        maxPixelSize: CGFloat,
        completion: @escaping (NSImage?) -> Void
    ) -> ThumbnailToken {
        let context: ThumbnailCache.DemoContext? = isDemoMode
            ? (
                correspondent: correspondentName(for: document.correspondent),
                docType: documentTypeName(for: document.documentType),
                tags: tagNames(for: document.tags ?? [])
            )
            : nil
        return ThumbnailCache.shared.loadThumbnail(
            for: document,
            maxPixelSize: maxPixelSize,
            apiClient: apiClient,
            demoContext: context,
            completion: completion
        )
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
