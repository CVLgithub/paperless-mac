import CryptoKit
import Foundation

/// Names cache entries so different servers, users and versions never share one.
public enum CacheKey {
    /// Separates servers and users without writing either in clear text.
    public static func server(_ session: PaperlessSession?) -> String {
        guard let session = session else { return "demo" }
        return digest("\(session.serverURL.lowercased())|\(session.username ?? "")")
    }

    /// Separates servers only, for files that are deleted on logout anyway.
    public static func host(_ serverURL: String) -> String {
        digest(serverURL.lowercased())
    }

    public static func thumbnail(server: String, documentId: Int, version: String) -> String {
        "\(server)_\(documentId)_\(digest(version))"
    }

    /// The document a cached picture belongs to, or `nil` for another server.
    public static func documentID(ofThumbnail name: String, server: String) -> Int? {
        let parts = name.split(separator: "_")
        guard parts.count == 3, parts[0] == server else { return nil }
        return Int(parts[1])
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}

/// Decides which files leave a cache folder that has grown too large.
public enum CacheLimit {
    public struct Entry: Equatable {
        public let url: URL
        public let size: Int64
        public let lastUse: Date

        public init(url: URL, size: Int64, lastUse: Date) {
            self.url = url
            self.size = size
            self.lastUse = lastUse
        }
    }

    /// The longest unused entries, until the rest fits into `target`. Empty while the limit holds.
    /// Entries that must stay count, but are never part of the result.
    public static func entriesToRemove(
        _ entries: [Entry], limit: Int64, target: Int64, mustStay: (Entry) -> Bool = { _ in false }
    ) -> [Entry] {
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > limit else { return [] }
        var removed: [Entry] = []
        for entry in entries.sorted(by: { $0.lastUse < $1.lastUse }) {
            if total <= target { break }
            if mustStay(entry) { continue }
            removed.append(entry)
            total -= entry.size
        }
        return removed
    }

    /// Reads the folder and removes what is too much. Call off the main thread.
    public static func enforce(in directory: URL, limit: Int64, target: Int64) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return }
        var entries: [Entry] = []
        for case let url as URL in files {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            entries.append(Entry(
                url: url,
                size: Int64(values.fileSize ?? 0),
                lastUse: values.contentModificationDate ?? .distantPast
            ))
        }
        for entry in entriesToRemove(entries, limit: limit, target: target) {
            try? FileManager.default.removeItem(at: entry.url)
        }
    }
}

/// A cache directory with one folder per entry and one file in each. Entries that are being
/// loaded, shown or were used a moment ago stay, even if the limit is exceeded meanwhile.
public final class FolderCache {
    private let directory: URL
    private let limit: Int64
    private let target: Int64
    /// Somebody may still open or copy a file for this long after asking for it.
    private let keepTime: TimeInterval
    private let queue = DispatchQueue(label: "de.cvl.paperless-mac.folder-cache", qos: .utility)

    /// Held while an entry is checked and removed, so nobody can start to use it in between.
    private let lock = NSLock()
    private var lastUses: [String: Date] = [:]
    private var holds: [String: Int] = [:]

    public init(directory: URL, limit: Int64, target: Int64, keepTime: TimeInterval = 600) {
        self.directory = directory
        self.limit = limit
        self.target = target
        self.keepTime = keepTime
    }

    /// Whether the file is there. Does not count as a use.
    public static func contains(_ file: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return ((attributes?[.size] as? NSNumber)?.intValue ?? 0) > 0
    }

    /// Call before using a file. If it is there, it stays for the next minutes.
    public func use(_ file: URL) -> Bool {
        let folder = file.deletingLastPathComponent()
        lock.lock()
        lastUses[Self.key(file)] = Date()
        lock.unlock()
        guard Self.contains(file) else { return false }
        // The date of the folder keeps the order beyond the next launch.
        queue.async {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
        }
        return true
    }

    /// The entry stays until `release` is called as often as `hold`.
    public func hold(_ file: URL) {
        lock.lock()
        holds[Self.key(file), default: 0] += 1
        lock.unlock()
    }

    public func release(_ file: URL) {
        lock.lock()
        let count = (holds[Self.key(file)] ?? 0) - 1
        holds[Self.key(file)] = count > 0 ? count : nil
        lock.unlock()
    }

    /// Removes empty folders and, above the limit, the longest unused entries.
    /// Reading everything takes a while, so it happens on a queue of its own.
    public func enforceLimit() {
        queue.async { self.removeExcess() }
    }

    func removeExcess(now: Date = Date()) {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
        guard let folders = try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { return }

        lock.lock()
        lastUses = lastUses.filter { now.timeIntervalSince($0.value) < keepTime }
        lock.unlock()

        var entries: [CacheLimit.Entry] = []
        for folder in folders {
            guard let values = try? folder.resourceValues(forKeys: keys), values.isDirectory == true else { continue }
            let files = (try? manager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
            )) ?? []
            let size = files.reduce(Int64(0)) { sum, file in
                sum + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            let entry = CacheLimit.Entry(url: folder, size: size, lastUse: values.contentModificationDate ?? .distantPast)
            if size == 0 {
                removeUnlessInUse(entry, now: now)
            } else {
                entries.append(entry)
            }
        }
        let excess = CacheLimit.entriesToRemove(entries, limit: limit, target: target) { entry in
            lock.lock()
            defer { lock.unlock() }
            return isInUse(entry, now: now)
        }
        for entry in excess { removeUnlessInUse(entry, now: now) }
    }

    private func removeUnlessInUse(_ entry: CacheLimit.Entry, now: Date) {
        lock.lock()
        defer { lock.unlock() }
        guard !isInUse(entry, now: now) else { return }
        try? FileManager.default.removeItem(at: entry.url)
    }

    /// Call with the lock held.
    private func isInUse(_ entry: CacheLimit.Entry, now: Date) -> Bool {
        let key = entry.url.lastPathComponent
        if holds[key] != nil { return true }
        let lastUse = max(entry.lastUse, lastUses[key] ?? .distantPast)
        return now.timeIntervalSince(lastUse) < keepTime
    }

    private static func key(_ file: URL) -> String {
        file.deletingLastPathComponent().lastPathComponent
    }
}
