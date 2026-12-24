import Foundation

/// What the bell in the top bar lists: documents that got a new version, and documents the server made
/// out of several others.
public struct VersionInboxItem: Equatable, Identifiable {
    public enum Kind: Equatable {
        case version(count: Int)
        case merged(MergedFileName)
    }

    public var id: Int { documentId }
    public let documentId: Int
    public let title: String
    public let kind: Kind
    /// The document itself as long as it has only one version.
    public let latestVersionId: Int
    public let latestVersionLabel: String?
    public let latestAdded: String?
    public var unread: Bool

    public var versionCount: Int {
        if case .version(let count) = kind { return count }
        return 1
    }

    public var isMerged: Bool {
        if case .merged = kind { return true }
        return false
    }

    /// - Parameter readVersionID: The newest version the user has seen.
    public init?(_ document: PaperlessDocument, readVersionID: Int?) {
        documentId = document.id
        title = document.displayTitle
        let versions = document.versions ?? []
        if versions.count > 1, let latest = Self.latest(of: versions) {
            kind = .version(count: versions.count)
            latestVersionId = latest.id
            latestVersionLabel = latest.versionLabel
            // A document that became a version keeps its old date. It came with the last change at the earliest.
            let isOlder = versions.contains { ($0.added ?? "") > (latest.added ?? "") }
            latestAdded = isOlder ? document.modified ?? latest.added : latest.added ?? document.modified
        } else if let name = document.originalFileName.flatMap(MergedFileName.init) {
            kind = .merged(name)
            latestVersionId = document.id
            latestVersionLabel = nil
            latestAdded = document.added ?? document.modified
        } else {
            return nil
        }
        let latestID = latestVersionId
        // Numbers do not tell what is new: a document that became a version may have a smaller one. Without
        // the version that was seen last, the one before it is not new.
        let knowsRead = versions.contains { $0.id == readVersionID }
        unread = knowsRead ? readVersionID != latestID : (readVersionID ?? 0) < latestID
    }

    /// The server lists the newest first. The original is always the oldest, so it shows the order.
    private static func latest(of versions: [DocumentVersionInfo]) -> DocumentVersionInfo? {
        if versions.last?.isRoot == true { return versions.first }
        if versions.first?.isRoot == true { return versions.last }
        return versions.max { ($0.added ?? "") < ($1.added ?? "") }
    }

    /// The newest first, every document once.
    public static func items(from documents: [PaperlessDocument], readMarks: [String: Int]) -> [VersionInboxItem] {
        var known: Set<Int> = []
        return documents
            .filter { known.insert($0.id).inserted }
            .compactMap { VersionInboxItem($0, readVersionID: readMarks[String($0.id)]) }
            .sorted { ($0.latestAdded ?? "") > ($1.latestAdded ?? "") }
    }
}

/// The name the server gives a file it has put together: the numbers of the documents, then `_merged.pdf`.
/// Nothing else in the answer tells where such a document comes from.
public struct MergedFileName: Equatable {
    public static let ending = "_merged.pdf"
    /// The server cuts off the numbers there.
    private static let longestNumbers = 100

    /// At least that many documents if `isCutOff`.
    public let documentCount: Int
    public let isCutOff: Bool

    public init?(_ fileName: String) {
        guard fileName.hasSuffix(Self.ending) else { return nil }
        let numbers = fileName.dropLast(Self.ending.count)
        guard let first = numbers.first, first != "_",
              numbers.allSatisfy({ $0 == "_" || ("0"..."9").contains($0) }) else { return nil }
        documentCount = numbers.split(separator: "_").count
        isCutOff = numbers.count >= Self.longestNumbers
    }

    public var countText: String { isCutOff ? "\(documentCount)+" : "\(documentCount)" }
}
