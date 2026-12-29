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
    /// How often the files of a document were declared out of date. Written on the main thread only.
    private let invalidations = Atomic<[Int: Int]>([:])
    /// Those who want to know when a download begins to arrive.
    private let beginnings = RequestBundler<URL, Void>()
    private let files: FolderCache
    private static let maxCacheBytes: Int64 = 150 * 1024 * 1024
    /// Longest wait for a file dragged to the Finder or into a mail.
    private static let promiseTimeout: TimeInterval = 90
    /// A selection shorter than this is only passed by, for example with the arrow keys.
    private static let prefetchDelay: TimeInterval = 0.4
    private var pendingPrefetch: DispatchWorkItem?

    /// Persistent offline storage consulted before the temporary drag cache.
    weak var offlineProvider: OfflineFileProvider?

    /// The file in the viewer, which stays however long it is open.
    var viewedFile: URL? {
        didSet {
            guard viewedFile != oldValue else { return }
            if let file = viewedFile { files.hold(file) }
            if let file = oldValue { files.release(file) }
        }
    }

    /// Keeps a cached file alive while an independent preview window is displaying it (X3).
    func holdFile(_ url: URL) {
        files.hold(url)
    }

    func releaseFile(_ url: URL) {
        files.release(url)
    }

    /// When the server last said that a file is the current one, by file.
    private let confirmations = Atomic<[URL: Date]>([:])
    /// The server is not asked about the same file again for this long.
    private static let confirmationTime: TimeInterval = 60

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

    /// Stable short key: a changed document (new version, rotation) never hits an old file. Text
    /// recognition does not show in it, so the server is asked as well, see `isConfirmed`.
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
        files = FolderCache(directory: cacheRoot, limit: DragFileManager.maxCacheBytes, target: DragFileManager.maxCacheBytes / 2)
        super.init()
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        files.enforceLimit()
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
        invalidateCache(for: [documentId])
    }

    func invalidateCache(for documentIDs: Set<Int>) {
        offlineProvider?.invalidate(documentIDs: documentIDs)
        for id in documentIDs { invalidations.value[id, default: 0] += 1 }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: nil) else { return }
        for url in entries {
            guard let id = url.lastPathComponent.split(separator: "_").first.flatMap({ Int($0) }),
                  documentIDs.contains(id) else { continue }
            try? fm.removeItem(at: url)
        }
    }

    /// Whether a cached file can be shown without asking the server. Files without a tag cannot be
    /// asked about; their key has to do.
    private func isConfirmed(_ file: URL, state: AppState) -> Bool {
        if state.isDemoMode || ContentTag.read(for: file) == nil { return true }
        guard let date = confirmations.value[file] else { return false }
        return abs(date.timeIntervalSinceNow) < Self.confirmationTime
    }

    /// Only looks, for example to name a menu item.
    func isCached(_ document: PaperlessDocument) -> Bool {
        if offlineProvider?.anyLocalFileURL(for: document) != nil { return true }
        return FolderCache.contains(cacheURL(for: document))
    }

    /// Whether a file from this cache is still there. It then stays for the next minutes.
    func use(_ file: URL) -> Bool {
        if !file.path.hasPrefix(cacheRoot.path) {
            return FolderCache.contains(file)
        }
        return files.use(file)
    }

    /// For somebody who uses the file now: it stays in the cache for the next minutes.
    func localFileURLIfCached(for document: PaperlessDocument, original: Bool = false, versionId: Int? = nil) -> URL? {
        if !original, versionId == nil, let offlineURL = offlineProvider?.currentLocalFileURL(for: document) {
            return offlineURL
        }
        let url = cacheURL(for: document, original: original, versionId: versionId)
        return files.use(url) ? url : nil
    }

    /// - Parameter onAnswer: The file begins to arrive. Not called for a file that is there already, and
    ///   not for one whose download has begun before.
    func ensureLocalFile(
        for document: PaperlessDocument,
        state: AppState,
        original: Bool = false,
        versionId: Int? = nil,
        onAnswer: (() -> Void)? = nil,
        completion: @escaping (Result<URL, PaperlessAPIError>) -> Void
    ) {
        if !original, versionId == nil, !state.isDemoMode,
           let offlineURL = offlineProvider?.currentLocalFileURL(for: document) {
            DispatchQueue.main.async { completion(.success(offlineURL)) }
            return
        }
        if let existing = localFileURLIfCached(for: document, original: original, versionId: versionId),
           isConfirmed(existing, state: state) {
            DispatchQueue.main.async { completion(.success(existing)) }
            return
        }

        let target = cacheURL(for: document, original: original, versionId: versionId)
        let fallbackOffline = (!original && versionId == nil && !state.isDemoMode)
            ? offlineProvider?.anyLocalFileURL(for: document)
            : nil
        if let onAnswer = onAnswer { beginnings.join(target) { DispatchQueue.main.async(execute: onAnswer) } }
        load(source(for: document, state: state, original: original, versionId: versionId), to: target, document: (!original && versionId == nil) ? document : nil, offlineFallback: fallbackOffline) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Brings the file into the cache. The answer comes on any thread.
    private func load(
        _ source: FileSource,
        to target: URL,
        document: PaperlessDocument? = nil,
        offlineFallback: URL? = nil,
        completion: @escaping (Result<URL, PaperlessAPIError>) -> Void
    ) {
        guard downloads.join(target, waiter: completion) else { return }
        files.hold(target)
        switch source {
        case .demo(let file):
            DispatchQueue.global(qos: .userInitiated).async {
                self.finishLoading(target, with: Self.write(file, to: target))
            }
        case .server:
            let namespace = currentNamespace
            DispatchQueue.global(qos: .userInitiated).async {
                let known = ContentTag.known(for: target, in: self.cacheRoot)
                self.fetch(source, to: target, known: known, namespace: namespace, document: document, offlineFallback: offlineFallback)
            }
        }
    }

    /// - Parameter known: A file that is still right if the server says so, for example under an old title.
    private func fetch(
        _ source: FileSource,
        to target: URL,
        known: ContentTag.KnownFile?,
        namespace: String,
        document: PaperlessDocument? = nil,
        offlineFallback: URL? = nil
    ) {
        guard case .server(let client, let documentID, let original, let versionID) = source else { return }
        // Without a network the file that is there has to do, and nobody should wait long for that.
        let hasFile = FolderCache.contains(target) || (offlineFallback.map(FolderCache.contains) ?? false)
        let round = invalidations.value[documentID]
        if let known = known { files.hold(known.file) }
        _ = client.downloadDocument(
            documentId: documentID,
            original: original,
            versionId: versionID,
            knownTag: known?.tag,
            timeout: hasFile ? 10 : 120,
            destinationURL: target,
            onAnswer: { self.beginnings.finish(target, with: ()) }
        ) { result in
            defer { if let known = known { self.files.release(known.file) } }
            guard self.currentNamespace == namespace else {
                // Logged out in the meantime: nothing of that account may stay behind.
                try? FileManager.default.removeItem(at: target.deletingLastPathComponent())
                self.finishLoading(target, with: .failure(.cancelled))
                return
            }
            if case .success = result, self.invalidations.value[documentID] != round {
                // There is a new file since. This one may still be the old one.
                try? FileManager.default.removeItem(at: target)
                self.fetch(source, to: target, known: nil, namespace: namespace, document: document, offlineFallback: offlineFallback)
                return
            }
            var loadedTag: String?
            switch result {
            case .success(.loaded(let tag)):
                loadedTag = tag
                ContentTag.write(tag, for: target)
            case .success(.unchanged):
                loadedTag = known?.tag
                guard let known = known, self.take(known, as: target) else {
                    // The file is gone after all.
                    self.fetch(source, to: target, known: nil, namespace: namespace, document: document, offlineFallback: offlineFallback)
                    return
                }
            case .failure(let error):
                if error.isTemporary {
                    if FolderCache.contains(target) {
                        self.finishLoading(target, with: .success(target))
                        return
                    }
                    if let fallback = offlineFallback, FolderCache.contains(fallback) {
                        self.finishLoading(target, with: .success(fallback))
                        return
                    }
                }
                self.finishLoading(target, with: .failure(error))
                return
            }
            if let doc = document, !original, versionID == nil {
                self.offlineProvider?.adoptDownloadedFile(target, for: doc, contentTag: loadedTag)
            }
            var confirmed = self.confirmations.value.filter { abs($0.value.timeIntervalSinceNow) < Self.confirmationTime }
            confirmed[target] = Date()
            self.confirmations.value = confirmed
            self.finishLoading(target, with: .success(target))
        }
    }

    /// Puts a known file where it belongs under the present title and date.
    private func take(_ known: ContentTag.KnownFile, as target: URL) -> Bool {
        guard FolderCache.contains(known.file) else { return false }
        guard known.file != target else { return true }
        let manager = FileManager.default
        try? manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? FileReplacement.copy(known.file, to: target)) != nil else { return false }
        ContentTag.write(known.tag, for: target)
        return true
    }

    private func finishLoading(_ target: URL, with result: Result<URL, PaperlessAPIError>) {
        // Everybody who waited gets some time to open or copy the file.
        _ = files.use(target)
        files.release(target)
        beginnings.finish(target, with: ())
        downloads.finish(target, with: result)
        files.enforceLimit()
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
            guard let self = self, let state = state else { return }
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

        do {
            try fulfill(payload, at: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    /// The queue belongs to file promises, so waiting here blocks nothing else.
    private func fulfill(_ payload: PromisePayload, at url: URL, isRetry: Bool = false) throws {
        if !files.use(payload.cacheURL) {
            let finished = DispatchSemaphore(value: 0)
            let failure = Atomic<String?>(nil)
            load(payload.source, to: payload.cacheURL) { result in
                if case .failure(let error) = result { failure.value = error.userMessage }
                finished.signal()
            }
            guard finished.wait(timeout: .now() + Self.promiseTimeout) == .success else {
                throw Self.error("Das Dokument konnte nicht rechtzeitig vom Server geladen werden.")
            }
            if let message = failure.value { throw Self.error(message) }
        }
        do {
            try Self.copyFile(payload.cacheURL, to: url)
        } catch {
            // The cache was emptied at this very moment: load the file once more.
            guard !isRetry, !FolderCache.contains(payload.cacheURL) else { throw error }
            try fulfill(payload, at: url, isRetry: true)
        }
    }

    /// Replaces what is at the destination, but only if there is something to put there.
    private static func copyFile(_ file: URL, to destination: URL) throws {
        guard FolderCache.contains(file) else { throw error("Die lokale Datei ist nicht mehr vorhanden.") }
        try FileReplacement.copy(file, to: destination)
    }

    // MARK: - Export

    enum ExportError: Error {
        case download(PaperlessAPIError)
        case copy(Error)
    }

    /// Copies the document to a place the user chose. The answer comes on the main thread.
    func export(
        _ document: PaperlessDocument,
        state: AppState,
        to destination: URL,
        isRetry: Bool = false,
        completion: @escaping (Result<Void, ExportError>) -> Void
    ) {
        ensureLocalFile(for: document, state: state) { result in
            switch result {
            case .failure(let error):
                completion(.failure(.download(error)))
            case .success(let file):
                DispatchQueue.global(qos: .userInitiated).async {
                    let copied = Result { try Self.copyFile(file, to: destination) }
                    let isGone = !FolderCache.contains(file)
                    DispatchQueue.main.async {
                        if case .failure = copied, isGone, !isRetry {
                            // The cache was emptied at this very moment: load the file once more.
                            self.export(document, state: state, to: destination, isRetry: true, completion: completion)
                        } else {
                            completion(copied.mapError { ExportError.copy($0) })
                        }
                    }
                }
            }
        }
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "PaperlessMac", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Bytes on disk; call off the main thread.
    func diskUsage() -> Int64 {
        return FileManager.default.totalFileSize(in: cacheRoot)
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: cacheRoot)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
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
