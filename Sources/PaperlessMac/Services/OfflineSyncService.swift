import Foundation
import PaperlessCore

/// Protocol used by `DragFileManager` to read from and write into persistent offline storage
/// without tightly coupling to `AppState`.
protocol OfflineFileProvider: AnyObject {
    /// Returns the local file URL if stored offline and still matching `document`'s current content key.
    func currentLocalFileURL(for document: PaperlessDocument) -> URL?
    /// Returns any local offline file URL for `document` (even if server metadata changed), for offline fallback.
    func anyLocalFileURL(for document: PaperlessDocument) -> URL?
    /// Stores a newly downloaded file into offline storage if the document is pinned or within the retention window.
    func adoptDownloadedFile(_ fileURL: URL, for document: PaperlessDocument, contentTag: String?)
    /// Marks local entries as needing revalidation after edits/rotations/new versions.
    func invalidate(documentIDs: Set<Int>)
}

/// Manages persistent offline storage for individually pinned documents and the selectable
/// automatic retention window (`7 Tage`, `30 Tage`, `90 Tage`, `Dauerhaft`).
final class OfflineSyncService: OfflineFileProvider {
    struct SyncStatus: Equatable {
        let isRunning: Bool
        let completed: Int
        let total: Int
        let storedCount: Int
        let pinnedCount: Int
        let automaticCount: Int
        let totalBytes: Int64
        let lastError: String?
    }

    private unowned let state: AppState
    private let store: OfflineStore
    private let ioQueue = DispatchQueue(label: "de.cvl.paperless-mac.offline-sync", qos: .utility)

    private let lock = NSLock()
    private var accountKey: String?
    private var isDemo = false
    private var index = OfflineIndex()
    private var syncGeneration = 0
    private var isSyncing = false
    private var syncCompleted = 0
    private var syncTotal = 0
    private var lastSyncError: String?
    private var scheduledSyncItem: DispatchWorkItem?
    private var activeTask: URLSessionTask?

    private static let syncPageSize = 100
    private static let pinnedBatchSize = 50

    private static var offlineDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return support
            .appendingPathComponent("de.cvl.paperless-mac", isDirectory: true)
            .appendingPathComponent("Offline", isDirectory: true)
    }

    init(state: AppState, directory: URL? = nil) {
        self.state = state
        self.store = OfflineStore(directory: directory ?? Self.offlineDirectory)
    }

    // MARK: - Account Lifecycle

    func activateLive(session: PaperlessSession) {
        cancelSync()
        let key = CacheKey.server(session)
        lock.lock()
        accountKey = key
        isDemo = false
        index = OfflineIndex()
        lastSyncError = nil
        lock.unlock()

        let retention = state.offlineRetention
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            var loaded = self.store.loadIndex(for: key)
            // Remove entries whose files vanished externally, while keeping pinnedIDs intact.
            let missing = loaded.entries.filter { !self.store.fileExists(for: $0.value, in: key) }.map { $0.key }
            for id in missing { loaded.entries.removeValue(forKey: id) }
            let stale = OfflinePolicy.idsToPruneOffline(index: loaded, retention: retention)
            for id in stale {
                self.store.removeFile(documentID: id, in: key)
                loaded.entries.removeValue(forKey: id)
            }
            if !missing.isEmpty || !stale.isEmpty {
                try? self.store.saveIndex(loaded, for: key)
            }
            self.lock.lock()
            guard self.accountKey == key, !self.isDemo else {
                self.lock.unlock()
                return
            }
            self.index = loaded
            self.lock.unlock()
            self.notifyOfflineChanged(affectsBadges: true)
        }
    }

    func activateDemo() {
        cancelSync()
        lock.lock()
        accountKey = "demo"
        isDemo = true
        index = OfflineIndex()
        lastSyncError = nil
        lock.unlock()
        syncDemoDocuments()
    }

    func clearCurrentAccount() {
        cancelSync()
        lock.lock()
        let key = accountKey
        let wasDemo = isDemo
        accountKey = nil
        isDemo = false
        index = OfflineIndex()
        lastSyncError = nil
        lock.unlock()

        if let key = key, !wasDemo {
            ioQueue.async { [store] in
                store.removeAccount(key)
            }
        }
        notifyOfflineChanged(affectsBadges: true)
    }

    func cancelSync() {
        lock.lock()
        syncGeneration += 1
        scheduledSyncItem?.cancel()
        scheduledSyncItem = nil
        let task = activeTask
        activeTask = nil
        let wasRunning = isSyncing
        isSyncing = false
        syncCompleted = 0
        syncTotal = 0
        lock.unlock()
        task?.cancel()
        if wasRunning { notifyOfflineChanged(affectsBadges: false) }
    }

    // MARK: - Queries (Thread-Safe)

    func isPinned(_ documentID: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return index.isPinned(documentID)
    }

    func isLocallyAvailable(_ documentID: Int) -> Bool {
        lock.lock()
        let key = accountKey
        let entry = index.entries[documentID]
        let demo = isDemo
        lock.unlock()
        if demo { return entry != nil }
        guard let key = key, let entry = entry else { return false }
        return store.fileExists(for: entry, in: key)
    }

    func status() -> SyncStatus {
        lock.lock()
        defer { lock.unlock() }
        return SyncStatus(
            isRunning: isSyncing,
            completed: syncCompleted,
            total: syncTotal,
            storedCount: index.storedCount,
            pinnedCount: index.pinnedCount,
            automaticCount: index.automaticCount,
            totalBytes: index.totalBytes,
            lastError: lastSyncError
        )
    }

    /// Locally stored documents sorted newest-first, used as fallback when offline.
    func offlineDocuments() -> [PaperlessDocument] {
        lock.lock()
        let snapshot = index
        lock.unlock()
        return OfflinePolicy.sortedOfflineDocuments(from: snapshot)
    }

    /// Bytes on disk for the active account (call off the main thread).
    func diskUsage() -> Int64 {
        lock.lock()
        let key = accountKey
        let demo = isDemo
        let bytes = index.totalBytes
        lock.unlock()
        if demo { return bytes }
        guard let key = key else { return 0 }
        return store.diskUsage(for: key)
    }

    // MARK: - OfflineFileProvider

    func currentLocalFileURL(for document: PaperlessDocument) -> URL? {
        lock.lock()
        let key = accountKey
        let demo = isDemo
        let entry = index.entries[document.id]
        lock.unlock()
        guard !demo, let key = key, let entry = entry else { return nil }
        guard entry.contentKey == OfflinePolicy.contentKey(for: document) else { return nil }
        let url = store.fileURL(for: entry, in: key)
        return FolderCache.contains(url) ? url : nil
    }

    func anyLocalFileURL(for document: PaperlessDocument) -> URL? {
        lock.lock()
        let key = accountKey
        let demo = isDemo
        let entry = index.entries[document.id]
        lock.unlock()
        guard !demo, let key = key, let entry = entry else { return nil }
        let url = store.fileURL(for: entry, in: key)
        return FolderCache.contains(url) ? url : nil
    }

    func adoptDownloadedFile(_ fileURL: URL, for document: PaperlessDocument, contentTag: String?) {
        let retention = state.offlineRetention
        lock.lock()
        let key = accountKey
        let demo = isDemo
        let pinned = index.isPinned(document.id)
        let existing = index.entries[document.id]
        lock.unlock()
        guard !demo, let key = key else { return }
        guard pinned || OfflinePolicy.isWithinRetention(document, retention: retention) else { return }
        let wantedKey = OfflinePolicy.contentKey(for: document)
        if let existing = existing, existing.contentKey == wantedKey, store.fileExists(for: existing, in: key) {
            return
        }
        ioQueue.async { [weak self] in
            guard let self = self, FolderCache.contains(fileURL) else { return }
            guard let entry = try? self.store.storeFile(
                from: fileURL, for: document, contentTag: contentTag, in: key
            ) else { return }
            self.commitEntry(entry, for: key)
            self.notifyOfflineChanged(affectsBadges: false)
        }
    }

    func invalidate(documentIDs: Set<Int>) {
        guard !documentIDs.isEmpty else { return }
        lock.lock()
        let key = accountKey
        let demo = isDemo
        var affected = false
        for id in documentIDs {
            if let old = index.entries[id] {
                // Keep the file as offline fallback until refreshed, but force contentKey mismatch so next sync refreshes it.
                index.entries[id] = OfflineEntry(
                    document: old.document,
                    relativePath: old.relativePath,
                    contentKey: "",
                    contentTag: nil,
                    fileSize: old.fileSize,
                    savedAt: old.savedAt
                )
                affected = true
            }
        }
        let updated = index
        lock.unlock()
        guard affected else { return }
        if !demo, let key = key {
            ioQueue.async { [store] in try? store.saveIndex(updated, for: key) }
            scheduleSync(delay: 2.0)
        }
    }

    func removeDocuments(_ documentIDs: Set<Int>) {
        guard !documentIDs.isEmpty else { return }
        lock.lock()
        let key = accountKey
        let demo = isDemo
        var changed = false
        for id in documentIDs {
            if index.pinnedIDs.remove(id) != nil { changed = true }
            if index.entries.removeValue(forKey: id) != nil { changed = true }
        }
        let updated = index
        lock.unlock()
        guard changed else { return }
        if !demo, let key = key {
            ioQueue.async { [store] in
                for id in documentIDs { store.removeFile(documentID: id, in: key) }
                try? store.saveIndex(updated, for: key)
            }
        }
        notifyOfflineChanged(affectsBadges: true)
    }

    // MARK: - User Actions (Pinning, Retention, Cleanup)

    func setPinned(_ pinned: Bool, documents: [PaperlessDocument]) {
        guard !documents.isEmpty else { return }
        let retention = state.offlineRetention

        lock.lock()
        let key = accountKey
        let demo = isDemo
        var prunedIDs: [Int] = []
        for doc in documents {
            if pinned {
                index.pinnedIDs.insert(doc.id)
            } else {
                index.pinnedIDs.remove(doc.id)
                if !OfflinePolicy.isWithinRetention(doc, retention: retention) {
                    if index.entries.removeValue(forKey: doc.id) != nil {
                        prunedIDs.append(doc.id)
                    }
                }
            }
        }
        let updated = index
        lock.unlock()

        if demo {
            if pinned {
                for doc in documents {
                    storeDemoEntry(for: doc)
                }
            }
            notifyOfflineChanged(affectsBadges: true)
            return
        }

        if let key = key {
            ioQueue.async { [store] in
                for id in prunedIDs { store.removeFile(documentID: id, in: key) }
                try? store.saveIndex(updated, for: key)
            }
            if pinned {
                downloadPinnedImmediately(documents, accountKey: key)
            }
        }
        notifyOfflineChanged(affectsBadges: true)
    }

    func retentionDidChange(to retention: OfflineRetention) {
        lock.lock()
        let key = accountKey
        let demo = isDemo
        let stale = OfflinePolicy.idsToPruneOffline(index: index, retention: retention)
        for id in stale { index.entries.removeValue(forKey: id) }
        let updated = index
        lock.unlock()

        if demo {
            syncDemoDocuments()
            return
        }

        if let key = key, !stale.isEmpty {
            ioQueue.async { [store] in
                for id in stale { store.removeFile(documentID: id, in: key) }
                try? store.saveIndex(updated, for: key)
            }
        }
        notifyOfflineChanged(affectsBadges: false)
        scheduleSync(delay: 0.4)
    }

    /// Removes automatic (non-pinned) offline files while keeping all pinned documents untouched.
    func clearAutomaticFiles() {
        cancelSync()
        lock.lock()
        let key = accountKey
        let demo = isDemo
        let unpinned = index.entries.keys.filter { !index.pinnedIDs.contains($0) }
        for id in unpinned { index.entries.removeValue(forKey: id) }
        let updated = index
        lastSyncError = nil
        lock.unlock()

        if !demo, let key = key {
            ioQueue.async { [store] in
                for id in unpinned { store.removeFile(documentID: id, in: key) }
                try? store.saveIndex(updated, for: key)
            }
        }
        notifyOfflineChanged(affectsBadges: false)
    }

    // MARK: - Sync Orchestration

    func scheduleSync(delay: TimeInterval = 3.0) {
        lock.lock()
        guard !isDemo, accountKey != nil else {
            lock.unlock()
            return
        }
        scheduledSyncItem?.cancel()
        let generation = syncGeneration
        let item = DispatchWorkItem { [weak self] in
            self?.startSyncIfCurrent(expectedGeneration: generation)
        }
        scheduledSyncItem = item
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func syncNow() {
        lock.lock()
        let demo = isDemo
        scheduledSyncItem?.cancel()
        scheduledSyncItem = nil
        let generation = syncGeneration
        lock.unlock()
        if demo {
            syncDemoDocuments()
            return
        }
        startSyncIfCurrent(expectedGeneration: generation)
    }

    private func startSyncIfCurrent(expectedGeneration: Int) {
        guard !state.isDemoMode, !state.isSessionExpired, state.session != nil else { return }
        lock.lock()
        guard syncGeneration == expectedGeneration, let key = accountKey, !isDemo else {
            lock.unlock()
            return
        }
        // Start a fresh sync pass (superseding any previous one).
        syncGeneration += 1
        let generation = syncGeneration
        let previousTask = activeTask
        activeTask = nil
        isSyncing = true
        syncCompleted = 0
        syncTotal = 0
        lastSyncError = nil
        let pinnedIDs = Array(index.pinnedIDs).sorted()
        lock.unlock()

        previousTask?.cancel()
        notifyOfflineChanged(affectsBadges: false)

        let retention = state.offlineRetention
        let client = state.apiClient!
        var extraQuery: [String: String] = [:]
        if let dateFrom = retention.addedFromQueryValue() {
            extraQuery["added__date__gte"] = dateFrom
        }

        fetchAllPages(
            client: client,
            page: 1,
            extraQuery: extraQuery,
            collected: [],
            generation: generation
        ) { [weak self] windowResult in
            guard let self = self, self.isGenerationCurrent(generation) else { return }
            switch windowResult {
            case .failure(let error):
                self.finishSync(generation: generation, error: error.isTemporary ? nil : error.userMessage)
            case .success(let remoteWindow):
                let windowIDs = Set(remoteWindow.map { $0.id })
                let missingPinned = pinnedIDs.filter { !windowIDs.contains($0) }
                self.fetchPinnedMetadata(
                    client: client,
                    ids: missingPinned,
                    collected: [],
                    generation: generation
                ) { [weak self] pinnedResult in
                    guard let self = self, self.isGenerationCurrent(generation) else { return }
                    let remotePinned: [PaperlessDocument]
                    switch pinnedResult {
                    case .success(let docs): remotePinned = docs
                    case .failure: remotePinned = []
                    }
                    self.executePlan(
                        accountKey: key,
                        retention: retention,
                        remoteWindow: remoteWindow,
                        remotePinned: remotePinned,
                        client: client,
                        generation: generation
                    )
                }
            }
        }
    }

    private func fetchAllPages(
        client: PaperlessAPIClient,
        page: Int,
        extraQuery: [String: String],
        collected: [PaperlessDocument],
        generation: Int,
        completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void
    ) {
        guard isGenerationCurrent(generation) else { return }
        let task = client.fetchDocuments(
            page: page,
            pageSize: Self.syncPageSize,
            ordering: "-added",
            extraQuery: extraQuery,
            fields: .list
        ) { [weak self] result in
            guard let self = self, self.isGenerationCurrent(generation) else { return }
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let response):
                let all = collected + response.results
                if response.next != nil && all.count < response.count {
                    self.fetchAllPages(
                        client: client,
                        page: page + 1,
                        extraQuery: extraQuery,
                        collected: all,
                        generation: generation,
                        completion: completion
                    )
                } else {
                    completion(.success(all))
                }
            }
        }
        setActiveTask(task, generation: generation)
    }

    private func fetchPinnedMetadata(
        client: PaperlessAPIClient,
        ids: [Int],
        collected: [PaperlessDocument],
        generation: Int,
        completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void
    ) {
        guard isGenerationCurrent(generation) else { return }
        guard !ids.isEmpty else {
            completion(.success(collected))
            return
        }
        let batch = Array(ids.prefix(Self.pinnedBatchSize))
        let remaining = Array(ids.dropFirst(Self.pinnedBatchSize))
        let query = ["id__in": batch.map(String.init).joined(separator: ",")]
        let task = client.fetchDocuments(
            page: 1,
            pageSize: batch.count,
            ordering: "-added",
            extraQuery: query,
            fields: .list
        ) { [weak self] result in
            guard let self = self, self.isGenerationCurrent(generation) else { return }
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let response):
                self.fetchPinnedMetadata(
                    client: client,
                    ids: remaining,
                    collected: collected + response.results,
                    generation: generation,
                    completion: completion
                )
            }
        }
        setActiveTask(task, generation: generation)
    }

    private func executePlan(
        accountKey: String,
        retention: OfflineRetention,
        remoteWindow: [PaperlessDocument],
        remotePinned: [PaperlessDocument],
        client: PaperlessAPIClient,
        generation: Int
    ) {
        ioQueue.async { [weak self] in
            guard let self = self, self.isGenerationCurrent(generation) else { return }

            self.lock.lock()
            let currentIndex = self.index
            self.lock.unlock()

            let plan = OfflinePolicy.planSync(
                index: currentIndex,
                remoteWindow: remoteWindow,
                remotePinned: remotePinned,
                retention: retention,
                fileExists: { self.store.fileExists(for: $0, in: accountKey) }
            )

            // 1. Apply pruning & metadata-only updates first.
            if !plan.toPrune.isEmpty || !plan.metadataOnly.isEmpty {
                var updatedMetadata: [Int: OfflineEntry] = [:]
                for doc in plan.metadataOnly {
                    if let existing = currentIndex.entries[doc.id] {
                        updatedMetadata[doc.id] = self.store.updateMetadata(
                            for: doc, existing: existing, in: accountKey
                        )
                    }
                }
                for id in plan.toPrune {
                    self.store.removeFile(documentID: id, in: accountKey)
                }

                self.lock.lock()
                guard self.syncGeneration == generation else {
                    self.lock.unlock()
                    return
                }
                for id in plan.toPrune where !self.index.pinnedIDs.contains(id) {
                    self.index.entries.removeValue(forKey: id)
                }
                for (id, entry) in updatedMetadata {
                    self.index.entries[id] = entry
                }
                let savedIndex = self.index
                self.lock.unlock()
                try? self.store.saveIndex(savedIndex, for: accountKey)
            }

            // 2. Download missing or changed files sequentially.
            self.lock.lock()
            guard self.syncGeneration == generation else {
                self.lock.unlock()
                return
            }
            self.syncCompleted = 0
            self.syncTotal = plan.toSync.count
            self.lock.unlock()
            self.notifyOfflineChanged(affectsBadges: false)

            self.downloadNext(
                queue: plan.toSync,
                position: 0,
                accountKey: accountKey,
                client: client,
                generation: generation
            )
        }
    }

    private func downloadNext(
        queue: [PaperlessDocument],
        position: Int,
        accountKey: String,
        client: PaperlessAPIClient,
        generation: Int
    ) {
        guard isGenerationCurrent(generation) else { return }
        guard position < queue.count else {
            finishSync(generation: generation, error: nil)
            return
        }

        let document = queue[position]
        lock.lock()
        let existing = index.entries[document.id]
        lock.unlock()

        let hasExistingFile = existing.map { store.fileExists(for: $0, in: accountKey) } ?? false
        let knownTag = hasExistingFile ? existing?.contentTag : nil
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paperless-offline-\(UUID().uuidString).pdf")

        let task = client.downloadDocument(
            documentId: document.id,
            original: false,
            versionId: nil,
            knownTag: knownTag,
            timeout: 120,
            destinationURL: tempURL
        ) { [weak self] result in
            guard let self = self, self.isGenerationCurrent(generation) else {
                try? FileManager.default.removeItem(at: tempURL)
                return
            }
            self.ioQueue.async {
                defer { try? FileManager.default.removeItem(at: tempURL) }
                guard self.isGenerationCurrent(generation) else { return }

                switch result {
                case .success(.loaded(let tag)):
                    if let entry = try? self.store.storeFile(
                        from: tempURL, for: document, contentTag: tag, in: accountKey
                    ) {
                        self.commitEntry(entry, for: accountKey)
                    }
                case .success(.unchanged):
                    if let existing = existing {
                        let updated = self.store.updateMetadata(
                            for: document, existing: existing, contentTag: knownTag, in: accountKey
                        )
                        self.commitEntry(updated, for: accountKey)
                    }
                case .failure(let error):
                    if error == .cancelled { return }
                    if error.isTemporary {
                        // Offline or server temporarily unreachable: stop cleanly and keep everything we have.
                        self.finishSync(generation: generation, error: nil)
                        return
                    }
                    if case .http(status: 404, message: _) = error {
                        // Document deleted on server.
                        self.store.removeFile(documentID: document.id, in: accountKey)
                        self.lock.lock()
                        self.index.entries.removeValue(forKey: document.id)
                        self.index.pinnedIDs.remove(document.id)
                        let saved = self.index
                        self.lock.unlock()
                        try? self.store.saveIndex(saved, for: accountKey)
                    }
                }

                self.lock.lock()
                guard self.syncGeneration == generation else {
                    self.lock.unlock()
                    return
                }
                self.syncCompleted = position + 1
                self.lock.unlock()
                self.notifyOfflineChanged(affectsBadges: false)

                self.downloadNext(
                    queue: queue,
                    position: position + 1,
                    accountKey: accountKey,
                    client: client,
                    generation: generation
                )
            }
        }
        setActiveTask(task, generation: generation)
    }

    /// Immediately fetches newly pinned documents with high priority so the user doesn't wait for a full scan.
    private func downloadPinnedImmediately(_ documents: [PaperlessDocument], accountKey: String) {
        guard !state.isDemoMode, !state.isSessionExpired, state.session != nil else { return }
        let client = state.apiClient!
        let missing = documents.filter { doc in
            lock.lock()
            let existing = index.entries[doc.id]
            lock.unlock()
            guard let existing = existing else { return true }
            return existing.contentKey != OfflinePolicy.contentKey(for: doc)
                || !store.fileExists(for: existing, in: accountKey)
        }
        guard !missing.isEmpty else { return }

        lock.lock()
        let generation = syncGeneration
        lock.unlock()

        ioQueue.async { [weak self] in
            guard let self = self else { return }
            self.downloadPinnedBatch(
                documents: missing,
                position: 0,
                accountKey: accountKey,
                client: client,
                generation: generation
            )
        }
    }

    private func downloadPinnedBatch(
        documents: [PaperlessDocument],
        position: Int,
        accountKey: String,
        client: PaperlessAPIClient,
        generation: Int
    ) {
        guard position < documents.count else { return }
        lock.lock()
        let sameAccount = (self.accountKey == accountKey && !self.isDemo)
        let doc = documents[position]
        let existing = index.entries[doc.id]
        lock.unlock()
        guard sameAccount else { return }

        let knownTag = existing.flatMap { store.fileExists(for: $0, in: accountKey) ? $0.contentTag : nil }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paperless-pin-\(UUID().uuidString).pdf")

        _ = client.downloadDocument(
            documentId: doc.id,
            original: false,
            versionId: nil,
            knownTag: knownTag,
            timeout: 120,
            destinationURL: tempURL
        ) { [weak self] result in
            guard let self = self else {
                try? FileManager.default.removeItem(at: tempURL)
                return
            }
            self.ioQueue.async {
                defer { try? FileManager.default.removeItem(at: tempURL) }
                switch result {
                case .success(.loaded(let tag)):
                    if let entry = try? self.store.storeFile(
                        from: tempURL, for: doc, contentTag: tag, in: accountKey
                    ) {
                        self.commitEntry(entry, for: accountKey)
                        self.notifyOfflineChanged(affectsBadges: false)
                    }
                case .success(.unchanged):
                    if let existing = existing {
                        let updated = self.store.updateMetadata(
                            for: doc, existing: existing, contentTag: knownTag, in: accountKey
                        )
                        self.commitEntry(updated, for: accountKey)
                        self.notifyOfflineChanged(affectsBadges: false)
                    }
                case .failure:
                    break
                }
                self.downloadPinnedBatch(
                    documents: documents,
                    position: position + 1,
                    accountKey: accountKey,
                    client: client,
                    generation: generation
                )
            }
        }
    }

    // MARK: - Demo Mode

    private func syncDemoDocuments() {
        let retention = state.offlineRetention
        let allDocs = state.demoStore.dataset.documents
        lock.lock()
        guard isDemo else {
            lock.unlock()
            return
        }
        var entries: [Int: OfflineEntry] = [:]
        for doc in allDocs where index.pinnedIDs.contains(doc.id) || OfflinePolicy.isWithinRetention(doc, retention: retention) {
            let filename = FilenameBuilder.suggestedFilename(for: doc, original: false)
            let simulatedSize = Int64(max(1, doc.pageCount ?? 1)) * 180_000
            entries[doc.id] = OfflineEntry(
                document: doc,
                relativePath: "\(doc.id)/\(filename)",
                contentKey: OfflinePolicy.contentKey(for: doc),
                contentTag: nil,
                fileSize: simulatedSize,
                savedAt: Date()
            )
        }
        index.entries = entries
        isSyncing = false
        syncCompleted = 0
        syncTotal = 0
        lastSyncError = nil
        lock.unlock()
        notifyOfflineChanged(affectsBadges: true)
    }

    private func storeDemoEntry(for doc: PaperlessDocument) {
        lock.lock()
        defer { lock.unlock() }
        guard isDemo else { return }
        let filename = FilenameBuilder.suggestedFilename(for: doc, original: false)
        let simulatedSize = Int64(max(1, doc.pageCount ?? 1)) * 180_000
        index.entries[doc.id] = OfflineEntry(
            document: doc,
            relativePath: "\(doc.id)/\(filename)",
            contentKey: OfflinePolicy.contentKey(for: doc),
            contentTag: nil,
            fileSize: simulatedSize,
            savedAt: Date()
        )
    }

    // MARK: - Helpers

    private func commitEntry(_ entry: OfflineEntry, for key: String) {
        lock.lock()
        guard accountKey == key, !isDemo else {
            lock.unlock()
            return
        }
        index.entries[entry.document.id] = entry
        let saved = index
        lock.unlock()
        try? store.saveIndex(saved, for: key)
    }

    private func isGenerationCurrent(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return syncGeneration == generation
    }

    private func setActiveTask(_ task: URLSessionTask?, generation: Int) {
        lock.lock()
        if syncGeneration == generation {
            activeTask = task
        } else {
            task?.cancel()
        }
        lock.unlock()
    }

    private func finishSync(generation: Int, error: String?) {
        lock.lock()
        guard syncGeneration == generation else {
            lock.unlock()
            return
        }
        isSyncing = false
        activeTask = nil
        lastSyncError = error
        lock.unlock()
        notifyOfflineChanged(affectsBadges: false)
    }

    private func notifyOfflineChanged(affectsBadges: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.state.notifyOfflineDidChange(affectsBadges: affectsBadges)
        }
    }
}
