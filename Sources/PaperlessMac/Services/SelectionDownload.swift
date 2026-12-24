import Foundation
import PaperlessCore

/// Saves several documents, as one ZIP file or as files in a folder. Ends by itself if the account changes, and
/// leaves no half files behind. Main thread only.
final class SelectionDownload {
    enum Step {
        /// Nobody knows how long it takes.
        case waiting(String)
        case running(String, fraction: Double)
    }

    var onStep: ((Step) -> Void)?
    /// - Parameter file: What to show in the Finder, if there is anything.
    var onEnd: ((_ result: SelectionDownloadResult, _ files: [URL], _ problem: String?) -> Void)?

    private let state: AppState
    private let documents: [PaperlessDocument]
    private let content: DownloadContent
    private let client: PaperlessAPIClient
    private let account: SessionEpoch.Ticket
    private var task: URLSessionTask?
    private var result = SelectionDownloadResult()
    private var files: [URL] = []
    private var isOver = false
    /// A file is being put into its place. That is not broken off, so that it can be told what is there.
    private var isWriting = false
    private var isStopping = false
    private var parts: SelectionDownload?
    private var lastStep: TimeInterval = 0

    /// Asked for at once, so that the address does not get too long.
    private static let idsPerRequest = 100

    init(documents: [PaperlessDocument], content: DownloadContent, state: AppState) {
        self.documents = documents
        self.content = content
        self.state = state
        client = state.apiClient
        account = state.sessionEpoch.current
        NotificationCenter.default.addObserver(
            self, selector: #selector(cancel), name: .paperlessSessionDidChange, object: state
        )
    }

    /// What was saved before stays.
    @objc func cancel() {
        guard !isOver else { return }
        isStopping = true
        if isWriting { return }
        result.isCancelled = true
        end(problem: nil)
    }

    private func end(problem: String?) {
        guard !isOver else { return }
        isOver = true
        task?.cancel()
        task = nil
        parts?.cancel()
        parts = nil
        NotificationCenter.default.removeObserver(self)
        onEnd?(result, files, problem)
        onEnd = nil
        onStep = nil
    }

    private var isRunning: Bool { !isOver && state.sessionEpoch.isCurrent(account) }

    // MARK: - ZIP File

    /// - Parameter destination: Replaced if there is a file; the user was asked about that.
    func saveArchive(to destination: URL) {
        if state.isDemoMode { return saveDemoArchive(to: destination) }
        loadArchive(of: documents.map { $0.id }, to: destination, isRetry: false)
    }

    private func loadArchive(of ids: [Int], to destination: URL, isRetry: Bool) {
        onStep?(.waiting(SelectionDownloadText.packing(ids.count)))
        let loaded = Self.temporaryFile()
        task = client.downloadDocuments(documentIds: ids, content: content, destinationURL: loaded, onProgress: { [weak self] progress in
            DispatchQueue.main.async { self?.show(progress) }
        }, completion: { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self = self, self.isRunning else { return Self.remove(loaded) }
                self.task = nil
                switch outcome {
                case .success: self.keepArchive(loaded, count: ids.count, at: destination)
                case .failure(.http(status: 400, message: _)) where !isRetry, .failure(.http(status: 403, message: _)) where !isRetry,
                     .failure(.http(status: 404, message: _)) where !isRetry:
                    // One document that is gone or locked is enough for the server to refuse all of them.
                    self.findReadable(ids) { readable, problem in
                        guard problem == nil, !readable.isEmpty, readable.count < ids.count else {
                            if problem == nil, readable.isEmpty { self.result.leftOutCount = ids.count }
                            let isRefused = problem == nil && !readable.isEmpty
                            return self.end(problem: problem ?? (isRefused ? "Der Server hat das Herunterladen abgelehnt." : nil))
                        }
                        self.result.leftOutCount = ids.count - readable.count
                        self.loadArchive(of: readable, to: destination, isRetry: true)
                    }
                case .failure(let error): self.end(problem: Self.text(of: error))
                }
            }
        })
    }

    private func show(_ progress: DownloadProgress) {
        guard isRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastStep > 0.1 || progress.fraction == 1 else { return }
        lastStep = now
        let text = SelectionDownloadText.receiving(progress)
        onStep?(progress.fraction.map { .running(text, fraction: $0) } ?? .waiting(text))
    }

    private static func text(of error: PaperlessAPIError) -> String {
        switch error {
        case .timeout, .http(status: 502, message: _), .http(status: 504, message: _):
            return "Der Server war mit dem Packen nicht rechtzeitig fertig. Wähle weniger Dokumente, oder lade sie als einzelne Dateien."
        default: return error.userMessage
        }
    }

    /// Which of the documents are still there and may be looked at.
    private func findReadable(_ ids: [Int], completion: @escaping (_ ids: [Int], _ problem: String?) -> Void) {
        var found: Set<Int> = []
        func ask(from start: Int) {
            let part = ids[start..<min(start + Self.idsPerRequest, ids.count)]
            task = client.fetchDocuments(
                pageSize: Self.idsPerRequest, extraQuery: ["id__in": part.map { String($0) }.joined(separator: ",")], fields: .ids
            ) { [weak self] answer in
                DispatchQueue.main.async {
                    guard let self = self, self.isRunning else { return }
                    switch answer {
                    case .failure(let error): completion([], error.userMessage)
                    case .success(let page):
                        found.formUnion(page.results.map { $0.id })
                        if part.endIndex < ids.count { ask(from: part.endIndex) } else { completion(ids.filter(found.contains), nil) }
                    }
                }
            }
        }
        ask(from: 0)
    }

    private func keepArchive(_ loaded: URL, count: Int, at destination: URL) {
        isWriting = true
        onStep?(.waiting("Die Datei wird gesichert …"))
        DispatchQueue.global(qos: .userInitiated).async {
            let copied = Result { try FileReplacement.copy(loaded, to: destination) }
            Self.remove(loaded)
            DispatchQueue.main.async {
                switch copied {
                case .success:
                    self.result.savedCount = count
                    self.files = [destination]
                    self.end(problem: nil)
                case .failure(let error): self.end(problem: "Die Datei ließ sich nicht sichern: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Folder

    func saveFiles(in folder: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            let present = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            DispatchQueue.main.async {
                guard self.isRunning else { return }
                self.saveNext(0, FreeFileNames(taken: present), in: folder)
            }
        }
    }

    /// One document after the other, so that a big selection does not keep the server busy for everybody else.
    private func saveNext(_ index: Int, _ names: FreeFileNames, in folder: URL) {
        guard isRunning else { return }
        guard index < documents.count else { return end(problem: nil) }
        let document = documents[index]
        onStep?(.running(
            SelectionDownloadText.saving(index + 1, of: documents.count, name: document.displayTitle),
            fraction: Double(index) / Double(documents.count)
        ))
        save(content.files(of: document)[...], of: document, names, in: folder) { [weak self] outcome, names in
            guard let self = self, self.isRunning else { return }
            switch outcome {
            case .saved: self.result.savedCount += 1
            case .gone: self.result.leftOutCount += 1
            case .failed: self.result.failures.append(document.displayTitle)
            case .stopped(let problem): return self.end(problem: problem)
            }
            self.saveNext(index + 1, names, in: folder)
        }
    }

    private enum Outcome {
        case saved
        case gone
        case failed
        /// Going on makes no sense: there is no network, no room, or no login.
        case stopped(String)
    }

    private func save(
        _ rest: ArraySlice<DownloadFile>, of document: PaperlessDocument, _ names: FreeFileNames, in folder: URL,
        completion: @escaping (Outcome, FreeFileNames) -> Void
    ) {
        guard let file = rest.first else { return completion(.saved, names) }
        load(file, of: document) { loaded in
            switch loaded {
            case .failure(.http(status: let status, message: _)) where status == 403 || status == 404: completion(.gone, names)
            case .failure(.http(status: _, message: _)), .failure(.parse): completion(.failed, names)
            case .failure(let error): completion(.stopped(error.userMessage), names)
            case .success(let (source, isTemporary)):
                self.isWriting = true
                DispatchQueue.global(qos: .userInitiated).async {
                    var taken = names
                    let added = Result {
                        try FileReplacement.add(source, named: file.name, to: folder, names: &taken, isTemporary: isTemporary)
                    }
                    DispatchQueue.main.async {
                        self.isWriting = false
                        if let place = try? added.get() { self.files.append(place) }
                        if self.isStopping {
                            if case .success = added, rest.count == 1 { self.result.savedCount += 1 }
                            return self.cancel()
                        }
                        switch added {
                        case .success:
                            self.save(rest.dropFirst(), of: document, taken, in: folder, completion: completion)
                        case .failure(let error):
                            completion(.stopped("In den Ordner ließ sich nicht schreiben: \(error.localizedDescription)"), taken)
                        }
                    }
                }
            }
        }
    }

    /// Past the cache for opened documents, which a big selection would push everything else out of.
    private func load(
        _ file: DownloadFile, of document: PaperlessDocument,
        completion: @escaping (Result<(file: URL, isTemporary: Bool), PaperlessAPIError>) -> Void
    ) {
        if state.isDemoMode {
            DragFileManager.shared.ensureLocalFile(for: document, state: state, original: file.isOriginal) { [weak self] loaded in
                if self?.isRunning == true { completion(loaded.map { ($0, false) }) }
            }
            return
        }
        let target = Self.temporaryFile()
        task = client.downloadDocument(documentId: document.id, original: file.isOriginal, destinationURL: target) { [weak self] loaded in
            DispatchQueue.main.async {
                guard let self = self, self.isRunning else { return Self.remove(target) }
                self.task = nil
                completion(loaded.map { _ in (target, true) })
            }
        }
    }

    // MARK: - Files on the Way

    private static func temporaryFile() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("paperless-mac-\(UUID().uuidString).download")
    }

    private static func remove(_ file: URL) {
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: file) }
    }

    // MARK: - Demo

    /// Without a server the Mac packs the invented documents itself.
    private func saveDemoArchive(to destination: URL) {
        let folder = Self.temporaryFile().deletingPathExtension().appendingPathComponent("Dokumente", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return end(problem: error.localizedDescription)
        }
        onStep?(.waiting(SelectionDownloadText.packing(documents.count)))
        let parts = SelectionDownload(documents: documents, content: content, state: state)
        self.parts = parts
        parts.onEnd = { result, _, problem in
            DispatchQueue.global(qos: .userInitiated).async {
                let packed = Self.temporaryFile()
                var failure: Error?
                var coordination: NSError?
                NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordination) { archive in
                    do { try FileManager.default.copyItem(at: archive, to: packed) } catch { failure = error }
                }
                Self.remove(folder.deletingLastPathComponent())
                DispatchQueue.main.async {
                    guard self.isRunning else { return Self.remove(packed) }
                    self.parts = nil
                    self.result = result
                    if let problem = problem ?? (failure ?? coordination)?.localizedDescription { return self.end(problem: problem) }
                    self.keepArchive(packed, count: result.savedCount, at: destination)
                }
            }
        }
        parts.saveFiles(in: folder)
    }
}
