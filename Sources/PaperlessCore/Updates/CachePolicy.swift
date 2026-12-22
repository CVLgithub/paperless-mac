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

    /// The longest unused files, until the rest fits into `target`. Empty while the limit holds.
    public static func entriesToRemove(_ entries: [Entry], limit: Int64, target: Int64) -> [Entry] {
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > limit else { return [] }
        var removed: [Entry] = []
        for entry in entries.sorted(by: { $0.lastUse < $1.lastUse }) {
            if total <= target { break }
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
