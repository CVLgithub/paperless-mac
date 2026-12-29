import Foundation

/// How long documents are kept locally automatically for offline access.
/// Individually pinned documents always stay locally, regardless of this window.
public enum OfflineRetention: String, CaseIterable, Codable, Equatable, Hashable {
    case days7 = "7d"
    case days30 = "30d"
    case days90 = "90d"
    case forever = "forever"

    public static let defaultValue: OfflineRetention = .days30

    public var title: String {
        switch self {
        case .days7: return "7 Tage"
        case .days30: return "30 Tage"
        case .days90: return "90 Tage"
        case .forever: return "Dauerhaft"
        }
    }

    /// Number of days kept automatically, or `nil` when all documents stay permanently.
    public var days: Int? {
        switch self {
        case .days7: return 7
        case .days30: return 30
        case .days90: return 90
        case .forever: return nil
        }
    }

    /// Earliest date included in the automatic offline window, or `nil` for `.forever`.
    public func cutoffDate(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let days = days else { return nil }
        let startOfToday = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -days, to: startOfToday)
    }

    /// `YYYY-MM-DD` value for Paperless' `added__date__gte` query parameter, or `nil` for `.forever`.
    public func addedFromQueryValue(from now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let cutoff = cutoffDate(from: now, calendar: calendar) else { return nil }
        let components = calendar.dateComponents([.year, .month, .day], from: cutoff)
        guard let year = components.year, let month = components.month, let day = components.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

/// Metadata for a single document whose PDF/file is persisted locally for offline access.
public struct OfflineEntry: Codable, Equatable {
    public let document: PaperlessDocument
    /// Path relative to the account's `files` directory, e.g. `"42/2026-12-01_Rechnung.pdf"`.
    public let relativePath: String
    /// Tracks whether the document's checksum/version/modified state changed since last sync.
    public let contentKey: String
    /// HTTP `ETag` from the server for cheap `If-None-Match` (304) revalidation.
    public let contentTag: String?
    public let fileSize: Int64
    public let savedAt: Date

    public init(
        document: PaperlessDocument,
        relativePath: String,
        contentKey: String,
        contentTag: String?,
        fileSize: Int64,
        savedAt: Date
    ) {
        self.document = document.withoutText
        self.relativePath = relativePath
        self.contentKey = contentKey
        self.contentTag = contentTag
        self.fileSize = fileSize
        self.savedAt = savedAt
    }
}

/// Persistent per-account index of pinned document IDs and locally stored offline entries.
public struct OfflineIndex: Codable, Equatable {
    static let currentVersion = 1

    public private(set) var version = OfflineIndex.currentVersion
    /// Document IDs explicitly marked by the user to remain locally available permanently.
    public var pinnedIDs: Set<Int>
    /// Locally persisted documents, keyed by document ID.
    public var entries: [Int: OfflineEntry]

    public init(pinnedIDs: Set<Int> = [], entries: [Int: OfflineEntry] = [:]) {
        self.pinnedIDs = pinnedIDs
        self.entries = entries
    }

    public func isPinned(_ documentID: Int) -> Bool {
        pinnedIDs.contains(documentID)
    }

    public func isStored(_ documentID: Int) -> Bool {
        entries[documentID] != nil
    }

    public var storedCount: Int {
        entries.count
    }

    public var pinnedCount: Int {
        pinnedIDs.count
    }

    public var automaticCount: Int {
        entries.keys.filter { !pinnedIDs.contains($0) }.count
    }

    public var totalBytes: Int64 {
        entries.values.reduce(Int64(0)) { $0 + max(0, $1.fileSize) }
    }
}

/// Pure rules deciding which documents belong in local offline storage, which need downloading,
/// and which can be pruned when they fall outside the retention window.
public enum OfflinePolicy {
    public struct SyncPlan: Equatable {
        /// Documents that must be downloaded or revalidated, ordered pinned-first then newest-first.
        public let toSync: [PaperlessDocument]
        /// Locally stored document IDs that are neither pinned nor in the server's active window.
        public let toPrune: [Int]
        /// Documents whose local file is already up to date, paired with fresh server metadata.
        public let metadataOnly: [PaperlessDocument]

        public init(toSync: [PaperlessDocument], toPrune: [Int], metadataOnly: [PaperlessDocument] = []) {
            self.toSync = toSync
            self.toPrune = toPrune
            self.metadataOnly = metadataOnly
        }
    }

    /// Stable key capturing version/checksum/modification state of a document's file.
    public static func contentKey(for document: PaperlessDocument) -> String {
        let versionChecksum = document.versions?.first?.checksum ?? ""
        let raw = "\(document.checksum ?? "")|\(versionChecksum)|\(document.modified ?? "")"
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in raw.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// Best date to compare against the retention window: `added` first, falling back to `created`.
    public static func documentDate(of document: PaperlessDocument) -> Date? {
        if let added = document.added, let date = parseDate(added) {
            return date
        }
        if let created = document.effectiveCreatedDateString, let date = parseDate(created) {
            return date
        }
        return nil
    }

    /// Whether a document falls inside the chosen automatic retention window.
    public static func isWithinRetention(
        _ document: PaperlessDocument,
        retention: OfflineRetention,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard let cutoff = retention.cutoffDate(from: now, calendar: calendar) else {
            return true
        }
        guard let date = documentDate(of: document) else { return false }
        return date >= cutoff
    }

    /// Plans a full sync pass after fetching the server's retention window and any extra pinned documents.
    /// Never prunes pinned documents.
    public static func planSync(
        index: OfflineIndex,
        remoteWindow: [PaperlessDocument],
        remotePinned: [PaperlessDocument] = [],
        retention: OfflineRetention,
        fileExists: (OfflineEntry) -> Bool,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> SyncPlan {
        var desiredByID: [Int: PaperlessDocument] = [:]
        for doc in remoteWindow {
            if isWithinRetention(doc, retention: retention, now: now, calendar: calendar) || index.pinnedIDs.contains(doc.id) {
                desiredByID[doc.id] = doc
            }
        }
        for doc in remotePinned where index.pinnedIDs.contains(doc.id) {
            desiredByID[doc.id] = doc
        }
        // Pinned documents that were already known locally stay desired even if not returned in remoteWindow.
        for id in index.pinnedIDs where desiredByID[id] == nil {
            if let existing = index.entries[id] {
                desiredByID[id] = existing.document
            }
        }

        var toSync: [PaperlessDocument] = []
        var metadataOnly: [PaperlessDocument] = []
        for doc in desiredByID.values {
            let key = contentKey(for: doc)
            if let entry = index.entries[doc.id], fileExists(entry) {
                if entry.contentKey == key {
                    if entry.document != doc.withoutText {
                        metadataOnly.append(doc)
                    }
                } else {
                    toSync.append(doc)
                }
            } else {
                toSync.append(doc)
            }
        }

        // Download pinned documents first, then newest documents first.
        toSync.sort { lhs, rhs in
            let lhsPinned = index.pinnedIDs.contains(lhs.id)
            let rhsPinned = index.pinnedIDs.contains(rhs.id)
            if lhsPinned != rhsPinned { return lhsPinned }
            let lhsDate = documentDate(of: lhs) ?? .distantPast
            let rhsDate = documentDate(of: rhs) ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return lhs.id > rhs.id
        }

        let toPrune = index.entries.keys
            .filter { !index.pinnedIDs.contains($0) && desiredByID[$0] == nil }
            .sorted()

        return SyncPlan(toSync: toSync, toPrune: toPrune, metadataOnly: metadataOnly)
    }

    /// Prunes unpinned entries that are older than the newly selected retention window immediately
    /// (works even without network). Pinned documents are never returned here.
    public static func idsToPruneOffline(
        index: OfflineIndex,
        retention: OfflineRetention,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Int] {
        guard retention != .forever else { return [] }
        return index.entries.compactMap { id, entry in
            guard !index.pinnedIDs.contains(id) else { return nil }
            return isWithinRetention(entry.document, retention: retention, now: now, calendar: calendar) ? nil : id
        }.sorted()
    }

    /// Locally stored documents sorted newest-first for offline browsing when the server is unreachable.
    public static func sortedOfflineDocuments(from index: OfflineIndex) -> [PaperlessDocument] {
        index.entries.values
            .map { $0.document }
            .sorted { lhs, rhs in
                let lhsDate = documentDate(of: lhs) ?? .distantPast
                let rhsDate = documentDate(of: rhs) ?? .distantPast
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return lhs.id > rhs.id
            }
    }

    // MARK: - Date Parsing

    private static let isoLock = NSLock()
    private static let isoWithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoStandard: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let dateOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        isoLock.lock()
        defer { isoLock.unlock() }
        if let d = isoWithFractional.date(from: trimmed) { return d }
        if let d = isoStandard.date(from: trimmed) { return d }
        if trimmed.count >= 10, let d = dateOnly.date(from: String(trimmed.prefix(10))) { return d }
        return nil
    }
}

/// Manages persistent offline files and per-account index on disk (in Application Support,
/// outside `~/Library/Caches` so macOS does not purge pinned or offline documents).
public final class OfflineStore {
    private let rootDirectory: URL

    public init(directory: URL) {
        self.rootDirectory = directory
    }

    public func accountDirectory(for accountKey: String) -> URL {
        rootDirectory.appendingPathComponent(accountKey, isDirectory: true)
    }

    public func filesDirectory(for accountKey: String) -> URL {
        accountDirectory(for: accountKey).appendingPathComponent("files", isDirectory: true)
    }

    public func indexURL(for accountKey: String) -> URL {
        accountDirectory(for: accountKey).appendingPathComponent("index.json")
    }

    public func fileURL(for entry: OfflineEntry, in accountKey: String) -> URL {
        filesDirectory(for: accountKey).appendingPathComponent(entry.relativePath)
    }

    public func fileExists(for entry: OfflineEntry, in accountKey: String) -> Bool {
        FolderCache.contains(fileURL(for: entry, in: accountKey))
    }

    public func loadIndex(for accountKey: String) -> OfflineIndex {
        let url = indexURL(for: accountKey)
        guard let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(OfflineIndex.self, from: data),
              index.version == OfflineIndex.currentVersion else {
            return OfflineIndex()
        }
        return index
    }

    public func saveIndex(_ index: OfflineIndex, for accountKey: String) throws {
        let dir = accountDirectory(for: accountKey)
        let files = FileManager.default
        try files.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let data = try JSONEncoder().encode(index)
        let target = indexURL(for: accountKey)
        let temporary = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard files.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(temporary.path, target.path) == 0 else {
            try? files.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Stores a downloaded file for `document` atomically and removes any stale filename in that document's folder.
    public func storeFile(
        from sourceURL: URL,
        for document: PaperlessDocument,
        contentTag: String?,
        in accountKey: String,
        now: Date = Date()
    ) throws -> OfflineEntry {
        let fm = FileManager.default
        let filename = FilenameBuilder.suggestedFilename(for: document, original: false)
        let docDir = filesDirectory(for: accountKey).appendingPathComponent(String(document.id), isDirectory: true)
        try fm.createDirectory(at: docDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = docDir.appendingPathComponent(filename)
        try FileReplacement.copy(sourceURL, to: destination)

        // Clean up any previous file name for the same document ID.
        if let siblings = try? fm.contentsOfDirectory(at: docDir, includingPropertiesForKeys: nil) {
            for sibling in siblings where sibling.lastPathComponent != filename {
                try? fm.removeItem(at: sibling)
            }
        }

        let attrs = try? fm.attributesOfItem(atPath: destination.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return OfflineEntry(
            document: document,
            relativePath: "\(document.id)/\(filename)",
            contentKey: OfflinePolicy.contentKey(for: document),
            contentTag: contentTag,
            fileSize: size,
            savedAt: now
        )
    }

    /// Updates an existing entry's metadata and renames the file on disk if the suggested filename changed.
    public func updateMetadata(
        for document: PaperlessDocument,
        existing: OfflineEntry,
        contentTag: String? = nil,
        in accountKey: String,
        now: Date = Date()
    ) -> OfflineEntry {
        let fm = FileManager.default
        let filename = FilenameBuilder.suggestedFilename(for: document, original: false)
        let desiredRelative = "\(document.id)/\(filename)"
        let currentURL = fileURL(for: existing, in: accountKey)
        var finalRelative = existing.relativePath

        if existing.relativePath != desiredRelative, FolderCache.contains(currentURL) {
            let destination = filesDirectory(for: accountKey).appendingPathComponent(desiredRelative)
            try? fm.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            if (try? FileReplacement.copy(currentURL, to: destination)) != nil {
                try? fm.removeItem(at: currentURL)
                finalRelative = desiredRelative
            }
        }

        let finalURL = filesDirectory(for: accountKey).appendingPathComponent(finalRelative)
        let attrs = try? fm.attributesOfItem(atPath: finalURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? existing.fileSize
        return OfflineEntry(
            document: document,
            relativePath: finalRelative,
            contentKey: OfflinePolicy.contentKey(for: document),
            contentTag: contentTag ?? existing.contentTag,
            fileSize: size,
            savedAt: now
        )
    }

    public func removeFile(documentID: Int, in accountKey: String) {
        let docDir = filesDirectory(for: accountKey).appendingPathComponent(String(documentID), isDirectory: true)
        try? FileManager.default.removeItem(at: docDir)
    }

    public func removeAccount(_ accountKey: String) {
        try? FileManager.default.removeItem(at: accountDirectory(for: accountKey))
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: rootDirectory)
    }

    public func diskUsage(for accountKey: String) -> Int64 {
        Self.directorySize(of: accountDirectory(for: accountKey))
    }

    public func totalDiskUsage() -> Int64 {
        Self.directorySize(of: rootDirectory)
    }

    private static func directorySize(of directory: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}
