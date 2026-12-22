import AppKit
import Foundation
import PaperlessCore

/// Handles drag-out and local file caching for Finder, Mail, and browser upload fields.
///
/// Strategy for maximum compatibility on macOS 10.15+:
/// 1. When a document is already cached locally (always true in Demo mode, always true when open
///    in the PDF viewer, and prefetched automatically on selection), we expose its real `file://`
///    `NSURL` on the pasteboard. This works synchronously in Finder, Mail, Safari, Chrome, and Firefox.
/// 2. When dragging an uncached document directly from the grid/list, we provide an
///    `NSFilePromiseProvider` (which Finder & Mail fulfill asynchronously) AND trigger a background
///    cache prefetch so subsequent drags to browser upload fields immediately have a real local file.
final class DragFileManager: NSObject, NSFilePromiseProviderDelegate {
    static let shared = DragFileManager()

    private let cacheRoot: URL
    private let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "de.cvl.paperless-mac.file-promises"
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .userInitiated
        return q
    }()

    /// Opening, prefetching and dragging the same document share one download, by target file.
    private let downloads = RequestBundler<URL, Result<URL, PaperlessAPIError>>()
    private let maintenanceQueue = DispatchQueue(label: "de.cvl.paperless-mac.drag-cache", qos: .utility)
    private static let maxCacheBytes: Int64 = 150 * 1024 * 1024
    /// Longest wait for a file dragged to the Finder or into a mail.
    private static let promiseTimeout: TimeInterval = 90
    /// A selection shorter than this is only passed by, for example with the arrow keys.
    private static let prefetchDelay: TimeInterval = 0.4
    private var pendingPrefetch: DispatchWorkItem?

    private let namespaceLock = NSLock()
    private var cacheNamespace = "demo"

    /// Separates cached files of different servers (and the demo), whose document ids overlap.
    func setCacheNamespace(_ namespace: String) {
        namespaceLock.lock()
        cacheNamespace = namespace
        namespaceLock.unlock()
        pendingPrefetch?.cancel()
        pendingPrefetch = nil
    }

    private var currentNamespace: String {
        namespaceLock.lock()
        defer { namespaceLock.unlock() }
        return cacheNamespace
    }

    /// Stable short key: a changed document (new version, OCR, rotation) never hits an old file.
    private func contentKey(for document: PaperlessDocument) -> String {
        let namespace = currentNamespace
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "\(namespace)|\(document.checksum ?? "")|\(document.modified ?? "")".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// Everything needed to write the dragged file off the main thread.
    private struct PromisePayload {
        let filename: String
        let cacheURL: URL
        let source: FileSource
    }

    /// Where a file comes from. Made on the main thread, used on any.
    private enum FileSource {
        case demo(DemoFile)
        case server(client: PaperlessAPIClient, documentID: Int, original: Bool, versionID: Int?)
    }

    private struct DemoFile {
        let document: PaperlessDocument
        let correspondent: String?
        let documentType: String?
        let tags: [String]

        func data() -> Data {
            DemoPDFGenerator.shared.pdfData(
                for: document,
                correspondentName: correspondent,
                documentTypeName: documentType,
                tagNames: tags
            )
        }
    }

    private func source(
        for document: PaperlessDocument, state: AppState, original: Bool = false, versionId: Int? = nil
    ) -> FileSource {
        if state.isDemoMode {
            return .demo(DemoFile(
                document: document,
                correspondent: state.correspondentName(for: document.correspondent),
                documentType: state.documentTypeName(for: document.documentType),
                tags: state.tagNames(for: document.tags ?? [])
            ))
        }
        return .server(client: state.apiClient, documentID: document.id, original: original, versionID: versionId)
    }

    override init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        cacheRoot = caches
            .appendingPathComponent("de.cvl.paperless-mac", isDirectory: true)
            .appendingPathComponent("DragCache", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        pruneCache()
    }

    func cacheURL(for document: PaperlessDocument, original: Bool = false, versionId: Int? = nil) -> URL {
        let filename = FilenameBuilder.suggestedFilename(for: document, original: original)
        let suffix: String
        if let versionId = versionId {
            suffix = original ? "\(document.id)_v\(versionId)_orig" : "\(document.id)_v\(versionId)"
        } else {
            suffix = original ? "\(document.id)_orig" : String(document.id)
        }
        return cacheRoot
            .appendingPathComponent("\(suffix)_\(contentKey(for: document))", isDirectory: true)
            .appendingPathComponent(filename)
    }

    func invalidateCache(for documentId: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: nil) else { return }
        let prefixExact = String(documentId)
        let prefixWithUnderscore = "\(documentId)_"
        for url in entries {
            let name = url.lastPathComponent
            if name == prefixExact || name.hasPrefix(prefixWithUnderscore) {
                try? fm.removeItem(at: url)
            }
        }
    }

    func localFileURLIfCached(for document: PaperlessDocument, original: Bool = false, versionId: Int? = nil) -> URL? {
        let url = cacheURL(for: document, original: original, versionId: versionId)
        return Self.isUsableFile(url) ? url : nil
    }

    func ensureLocalFile(
        for document: PaperlessDocument,
        state: AppState,
        original: Bool = false,
        versionId: Int? = nil,
        completion: @escaping (Result<URL, PaperlessAPIError>) -> Void
    ) {
        if let existing = localFileURLIfCached(for: document, original: original, versionId: versionId) {
            DispatchQueue.main.async { completion(.success(existing)) }
            return
        }

        load(
            source(for: document, state: state, original: original, versionId: versionId),
            to: cacheURL(for: document, original: original, versionId: versionId)
        ) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Brings the file into the cache. The answer comes on any thread.
    private func load(_ source: FileSource, to target: URL, completion: @escaping (Result<URL, PaperlessAPIError>) -> Void) {
        guard downloads.join(target, waiter: completion) else { return }
        switch source {
        case .demo(let file):
            DispatchQueue.global(qos: .userInitiated).async { [downloads] in
                downloads.finish(target, with: Self.write(file, to: target))
            }
        case .server(let client, let documentID, let original, let versionID):
            let namespace = currentNamespace
            _ = client.downloadDocument(
                documentId: documentID,
                original: original,
                versionId: versionID,
                destinationURL: target
            ) { [weak self, downloads] result in
                guard let self = self, self.currentNamespace == namespace else {
                    // Logged out in the meantime: nothing of that account may stay behind.
                    try? FileManager.default.removeItem(at: target)
                    downloads.finish(target, with: .failure(.cancelled))
                    return
                }
                downloads.finish(target, with: result)
                self.pruneCache()
            }
        }
    }

    private static func write(_ file: DemoFile, to target: URL) -> Result<URL, PaperlessAPIError> {
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try file.data().write(to: target, options: .atomic)
            return .success(target)
        } catch {
            return .failure(.network("Demo-PDF konnte nicht geschrieben werden: \(error.localizedDescription)"))
        }
    }

    /// Fetches the document that stays selected, so it can be dragged into a browser right away.
    func prefetchInBackground(document: PaperlessDocument, state: AppState) {
        pendingPrefetch?.cancel()
        let work = DispatchWorkItem { [weak self, weak state] in
            guard let self = self, let state = state, self.localFileURLIfCached(for: document) == nil else { return }
            self.ensureLocalFile(for: document, state: state) { _ in }
        }
        pendingPrefetch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.prefetchDelay, execute: work)
    }

    func makePasteboardWriter(for document: PaperlessDocument, state: AppState) -> NSPasteboardWriting {
        let source = self.source(for: document, state: state)
        let target = cacheURL(for: document)

        // In Demo mode we can materialize the tiny vector PDF synchronously in a few milliseconds
        // so dragging works immediately everywhere including browser upload fields.
        if case .demo(let file) = source, localFileURLIfCached(for: document) == nil {
            _ = Self.write(file, to: target)
        }

        if let localURL = localFileURLIfCached(for: document) {
            return localURL as NSURL
        }

        // Not yet cached locally: provide an NSFilePromiseProvider for Finder/Mail AND start caching
        // in the background so a subsequent drag to a browser upload field has a real local file.
        ensureLocalFile(for: document, state: state) { _ in }

        let provider = NSFilePromiseProvider(
            fileType: FilenameBuilder.utiString(for: document.mimeType),
            delegate: self
        )
        provider.userInfo = PromisePayload(
            filename: FilenameBuilder.suggestedFilename(for: document),
            cacheURL: target,
            source: source
        )
        return provider
    }

    // MARK: - NSFilePromiseProviderDelegate

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        if let payload = filePromiseProvider.userInfo as? PromisePayload {
            return payload.filename
        }
        return "Dokument.pdf"
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        return promiseQueue
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let payload = filePromiseProvider.userInfo as? PromisePayload else {
            completionHandler(Self.error("Dokument nicht verfügbar."))
            return
        }

        // The queue belongs to file promises, so waiting here blocks nothing else.
        if !Self.isUsableFile(payload.cacheURL) {
            let finished = DispatchSemaphore(value: 0)
            let failure = Atomic<String?>(nil)
            load(payload.source, to: payload.cacheURL) { result in
                if case .failure(let error) = result { failure.value = error.userMessage }
                finished.signal()
            }
            guard finished.wait(timeout: .now() + Self.promiseTimeout) == .success else {
                completionHandler(Self.error("Das Dokument konnte nicht rechtzeitig vom Server geladen werden."))
                return
            }
            if let message = failure.value {
                completionHandler(Self.error(message))
                return
            }
        }

        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.copyItem(at: payload.cacheURL, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "PaperlessMac", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func isUsableFile(_ url: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return ((attributes?[.size] as? NSNumber)?.intValue ?? 0) > 0
    }

    /// Bytes on disk; call off the main thread.
    func diskUsage() -> Int64 {
        return FileManager.default.totalFileSize(in: cacheRoot)
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: cacheRoot)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }

    /// Reading the whole folder takes a while, so it never happens on the main thread.
    private func pruneCache() {
        let root = cacheRoot
        maintenanceQueue.async {
            CacheLimit.enforce(in: root, limit: Self.maxCacheBytes, target: Self.maxCacheBytes / 2)
        }
    }
}

/// A value that one thread writes and another reads.
private final class Atomic<Value> {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}
