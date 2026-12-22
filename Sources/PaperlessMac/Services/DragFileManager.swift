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

    private let inFlightLock = NSLock()
    private var inFlightPrefetches: Set<Int> = []

    weak var appState: AppState?

    private var cacheNamespace = "demo"

    /// Separates cached files of different servers (and the demo), whose document ids overlap.
    func setCacheNamespace(_ namespace: String) {
        inFlightLock.lock()
        cacheNamespace = namespace
        inFlightLock.unlock()
    }

    /// Stable short key: a changed document (new version, OCR, rotation) never hits an old file.
    private func contentKey(for document: PaperlessDocument) -> String {
        inFlightLock.lock()
        let namespace = cacheNamespace
        inFlightLock.unlock()
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "\(namespace)|\(document.checksum ?? "")|\(document.modified ?? "")".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    private struct PromisePayload {
        let document: PaperlessDocument
        let filename: String
        let isDemo: Bool
    }

    override init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        cacheRoot = caches
            .appendingPathComponent("de.cvl.paperless-mac", isDirectory: true)
            .appendingPathComponent("DragCache", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        pruneCacheIfNeeded(maxBytes: 150 * 1024 * 1024)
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
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 0 {
            return url
        }
        return nil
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

        let targetURL = cacheURL(for: document, original: original, versionId: versionId)
        if state.isDemoMode {
            promiseQueue.addOperation {
                let data = DemoPDFGenerator.shared.pdfData(
                    for: document,
                    correspondentName: state.correspondentName(for: document.correspondent),
                    documentTypeName: state.documentTypeName(for: document.documentType),
                    tagNames: state.tagNames(for: document.tags ?? [])
                )
                do {
                    try FileManager.default.createDirectory(
                        at: targetURL.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try data.write(to: targetURL, options: .atomic)
                    DispatchQueue.main.async { completion(.success(targetURL)) }
                } catch {
                    DispatchQueue.main.async {
                        completion(.failure(.network("Demo-PDF konnte nicht geschrieben werden: \(error.localizedDescription)")))
                    }
                }
            }
            return
        }

        _ = state.apiClient.downloadDocument(
            documentId: document.id,
            original: original,
            versionId: versionId,
            destinationURL: targetURL
        ) { result in
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    func prefetchInBackground(document: PaperlessDocument, state: AppState) {
        if localFileURLIfCached(for: document) != nil { return }
        inFlightLock.lock()
        if inFlightPrefetches.contains(document.id) {
            inFlightLock.unlock()
            return
        }
        inFlightPrefetches.insert(document.id)
        inFlightLock.unlock()

        ensureLocalFile(for: document, state: state) { [weak self] _ in
            self?.inFlightLock.lock()
            self?.inFlightPrefetches.remove(document.id)
            self?.inFlightLock.unlock()
        }
    }

    func makePasteboardWriter(for document: PaperlessDocument, state: AppState) -> NSPasteboardWriting {
        self.appState = state

        // In Demo mode we can materialize the tiny vector PDF synchronously in a few milliseconds
        // so dragging works immediately everywhere including browser upload fields.
        if state.isDemoMode, localFileURLIfCached(for: document) == nil {
            let targetURL = cacheURL(for: document)
            let data = DemoPDFGenerator.shared.pdfData(
                for: document,
                correspondentName: state.correspondentName(for: document.correspondent),
                documentTypeName: state.documentTypeName(for: document.documentType),
                tagNames: state.tagNames(for: document.tags ?? [])
            )
            try? FileManager.default.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: targetURL, options: .atomic)
        }

        if let localURL = localFileURLIfCached(for: document) {
            return localURL as NSURL
        }

        // Not yet cached locally: provide an NSFilePromiseProvider for Finder/Mail AND start caching
        // in the background so a subsequent drag to a browser upload field has a real local file.
        prefetchInBackground(document: document, state: state)

        let uti = FilenameBuilder.utiString(for: document.mimeType)
        let provider = NSFilePromiseProvider(fileType: uti, delegate: self)
        provider.userInfo = PromisePayload(
            document: document,
            filename: FilenameBuilder.suggestedFilename(for: document),
            isDemo: state.isDemoMode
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
        guard let payload = filePromiseProvider.userInfo as? PromisePayload,
              let state = appState else {
            completionHandler(NSError(domain: "PaperlessMac", code: -1, userInfo: [NSLocalizedDescriptionKey: "Dokument nicht verfügbar."]))
            return
        }

        if let cached = localFileURLIfCached(for: payload.document) {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try FileManager.default.copyItem(at: cached, to: url)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
            return
        }

        if payload.isDemo {
            let data = DemoPDFGenerator.shared.pdfData(
                for: payload.document,
                correspondentName: state.correspondentName(for: payload.document.correspondent),
                documentTypeName: state.documentTypeName(for: payload.document.documentType),
                tagNames: state.tagNames(for: payload.document.tags ?? [])
            )
            do {
                try data.write(to: url, options: .atomic)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
            return
        }

        let semaphore = DispatchSemaphore(value: 0)
        var capturedError: Error?
        let cacheTarget = cacheURL(for: payload.document)

        _ = state.apiClient.downloadDocument(documentId: payload.document.id, original: false, destinationURL: cacheTarget) { result in
            switch result {
            case .success(let savedURL):
                do {
                    if FileManager.default.fileExists(atPath: url.path) {
                        try FileManager.default.removeItem(at: url)
                    }
                    try FileManager.default.copyItem(at: savedURL, to: url)
                } catch {
                    capturedError = error
                }
            case .failure(let apiError):
                capturedError = NSError(
                    domain: "PaperlessMac",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: apiError.userMessage]
                )
            }
            semaphore.signal()
        }

        _ = semaphore.wait(timeout: .now() + 90)
        completionHandler(capturedError)
    }

    /// Bytes on disk; call off the main thread.
    func diskUsage() -> Int64 {
        return FileManager.default.totalFileSize(in: cacheRoot)
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: cacheRoot)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }

    private func pruneCacheIfNeeded(maxBytes: Int64) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: cacheRoot,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int64, date: Date)] = []
        var totalSize: Int64 = 0

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            let date = values.contentModificationDate ?? .distantPast
            entries.append((fileURL, size, date))
            totalSize += size
        }

        guard totalSize > maxBytes else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries {
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
            if totalSize <= maxBytes / 2 { break }
        }
    }
}
