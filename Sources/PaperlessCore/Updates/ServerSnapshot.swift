import Foundation

/// What the app showed last for one server and user, so the next start has content at once.
/// Holds neither tokens nor recognised text.
public struct ServerSnapshot: Codable, Equatable {
    static let currentVersion = 1

    public private(set) var version = ServerSnapshot.currentVersion
    public var documents: [PaperlessDocument]
    public var documentCount: Int
    public var tags: [Tag]
    public var correspondents: [Correspondent]
    public var documentTypes: [DocumentType]
    public var storagePaths: [StoragePath]
    public var customFields: [CustomField]
    public var savedViews: [SavedView]
    public var savedViewSettings: SavedViewSettings?
    public var statistics: Statistics?
    /// Missing in files of earlier versions of the app.
    public var recentDocuments: RecentDocuments?

    public init(
        documents: [PaperlessDocument] = [],
        documentCount: Int = 0,
        tags: [Tag] = [],
        correspondents: [Correspondent] = [],
        documentTypes: [DocumentType] = [],
        storagePaths: [StoragePath] = [],
        customFields: [CustomField] = [],
        savedViews: [SavedView] = [],
        savedViewSettings: SavedViewSettings? = nil,
        statistics: Statistics? = nil,
        recentDocuments: RecentDocuments? = nil
    ) {
        self.documents = documents.map { $0.withoutText }
        self.documentCount = documentCount
        self.tags = tags
        self.correspondents = correspondents
        self.documentTypes = documentTypes
        self.storagePaths = storagePaths
        self.customFields = customFields
        self.savedViews = savedViews
        self.savedViewSettings = savedViewSettings
        self.statistics = statistics
        self.recentDocuments = recentDocuments
    }
}

/// Reads and writes snapshots, one file per server and user.
public final class ServerSnapshotStore {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func fileURL(for session: PaperlessSession) -> URL {
        directory.appendingPathComponent("\(CacheKey.server(session)).json")
    }

    public func load(for session: PaperlessSession) -> ServerSnapshot? {
        guard let data = try? Data(contentsOf: fileURL(for: session)),
              let snapshot = try? JSONDecoder().decode(ServerSnapshot.self, from: data),
              snapshot.version == ServerSnapshot.currentVersion else { return nil }
        return snapshot
    }

    public func save(_ snapshot: ServerSnapshot, for session: PaperlessSession) throws {
        let files = FileManager.default
        try files.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let data = try JSONEncoder().encode(snapshot)
        let target = fileURL(for: session)
        // Written next to the target with its final rights, so it is never readable by others.
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard files.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(temporary.path, target.path) == 0 else {
            try? files.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}

extension PaperlessDocument {
    /// The same document without its recognised text.
    public var withoutText: PaperlessDocument {
        content == nil ? self : copy(title: title, content: nil)
    }

    public func withTitle(_ newTitle: String) -> PaperlessDocument {
        copy(title: newTitle, content: content)
    }

    /// Some answers leave out whether the user may change the document. What was known before then
    /// still holds.
    public func keepingChangeRight(of known: PaperlessDocument?) -> PaperlessDocument {
        guard userCanChange == nil, let known = known, known.id == id, let right = known.userCanChange else { return self }
        return copy(title: title, content: content, userCanChange: right)
    }

    /// The viewer shows its pages: a PDF, which every archive version is, or a picture. Everything else
    /// is text or cannot be shown.
    public var isShownAsPages: Bool {
        archivedFileName != nil || mimeType == "application/pdf" || mimeType?.hasPrefix("image/") == true
    }

    /// Servers that say nothing about it decide when the change is sent.
    public var isReadOnly: Bool { userCanChange == false }

    private func copy(title: String?, content: String?, userCanChange newRight: Bool? = nil) -> PaperlessDocument {
        PaperlessDocument(
            id: id,
            correspondent: correspondent,
            documentType: documentType,
            storagePath: storagePath,
            title: title,
            content: content,
            tags: tags,
            checksum: checksum,
            created: created,
            createdDate: createdDate,
            modified: modified,
            added: added,
            mimeType: mimeType,
            originalFileName: originalFileName,
            archivedFileName: archivedFileName,
            archiveSerialNumber: archiveSerialNumber,
            pageCount: pageCount,
            notes: notes,
            versions: versions,
            customFields: customFields,
            deletedAt: deletedAt,
            rootDocument: rootDocument,
            userCanChange: newRight ?? userCanChange,
            owner: owner
        )
    }
}
