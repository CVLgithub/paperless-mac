import Foundation

/// Remembers next to a cached file which content it has, in the words of the server (`ETag`).
///
/// Neither the date of a document nor the checksum of its versions tells whether the PDF is still the
/// same: a new title changes the date but not the file, and text recognition changes the file but
/// neither of the two. Asking with the tag costs one small answer instead of the whole file.
public enum ContentTag {
    /// Hidden, so the cache does not take it for a document.
    static let fileName = ".content-tag"

    public struct KnownFile: Equatable {
        public let file: URL
        public let tag: String
    }

    public static func read(for file: URL) -> String? {
        let tag = try? String(contentsOf: tagFile(for: file), encoding: .utf8)
        return tag?.isEmpty == false ? tag : nil
    }

    public static func write(_ tag: String?, for file: URL) {
        let target = tagFile(for: file)
        if let tag = tag, !tag.isEmpty {
            try? Data(tag.utf8).write(to: target, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: target)
        }
    }

    /// The file itself, or else the newest one of the same document and variant, for example from
    /// before a new title.
    /// - Parameters:
    ///   - target: A file in a folder of its own, named `<document and variant>_<key>`.
    ///   - root: Where these folders are.
    public static func known(for target: URL, in root: URL) -> KnownFile? {
        if let tag = read(for: target), FolderCache.contains(target) { return KnownFile(file: target, tag: tag) }
        guard let variant = variant(ofFolder: target.deletingLastPathComponent().lastPathComponent) else { return nil }
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        func date(_ folder: URL) -> Date {
            (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        let same = folders.filter { self.variant(ofFolder: $0.lastPathComponent) == variant }.sorted { date($0) > date($1) }
        for folder in same {
            let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            guard files.count == 1, let file = files.first, FolderCache.contains(file), let tag = read(for: file) else { continue }
            return KnownFile(file: file, tag: tag)
        }
        return nil
    }

    static func variant(ofFolder name: String) -> String? {
        name.lastIndex(of: "_").map { String(name[..<$0]) }
    }

    private static func tagFile(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(fileName)
    }
}
