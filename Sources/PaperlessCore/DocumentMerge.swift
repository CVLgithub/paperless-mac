import Foundation

/// Several documents that become one: their order, the name of the new document, and whose details it
/// gets. The pages are put together on this Mac, so that the result can be looked at first, and the
/// name goes along with the upload.
///
/// List entries say nothing about own fields: `complete(with:)` before `fields` are sent.
public struct DocumentMerge: Equatable {
    public private(set) var documents: [PaperlessDocument]
    /// Whose details (correspondent, type, tags …) the new document gets.
    public var detailsID: Int?
    /// As typed; see `title`.
    public var name = ""
    public var deletesOriginals = false

    /// The server cuts off longer titles.
    static let longestTitle = 127

    public init(documents: [PaperlessDocument]) {
        self.documents = documents
    }

    public var isPossible: Bool { documents.count >= 2 }

    // MARK: - Order

    public func canMove(_ id: Int, up: Bool) -> Bool {
        documents.firstIndex { $0.id == id }.map { up ? $0 > 0 : $0 < documents.count - 1 } ?? false
    }

    public mutating func move(_ id: Int, up: Bool) {
        guard canMove(id, up: up), let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents.swapAt(index, up ? index - 1 : index + 1)
    }

    public mutating func remove(_ id: Int) {
        documents.removeAll { $0.id == id }
        if detailsID == id { detailsID = nil }
    }

    // MARK: - The new document

    /// Takes the full document in place of its list entry. The name stays the one that was shown.
    public mutating func complete(with document: PaperlessDocument) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        name = title
        documents[index] = document
    }

    private var detailsDocument: PaperlessDocument? { documents.first { $0.id == detailsID } }

    /// After the document that gives its details, or else the first one.
    public var suggestedName: String {
        let addition = " (zusammengeführt)"
        guard let base = detailsDocument ?? documents.first else { return "Dokument" + addition }
        return base.displayTitle.prefix(Self.longestTitle - addition.count) + addition
    }

    /// An empty name stands for the suggested one.
    public var title: String {
        let typed = name.split(whereSeparator: { $0.isNewline }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? suggestedName : String(typed.prefix(Self.longestTitle))
    }

    /// Short enough for the file system of the server, whatever the letters.
    public var fileName: String { FilenameBuilder.sanitize(String(title.prefix(60))) + ".pdf" }

    /// Documents whose details the new one can get.
    public var detailsChoices: [ChoiceEntry] {
        documents.map { ChoiceEntry(id: $0.id, title: "\($0.displayTitle) (#\($0.id))") }
    }

    /// Without the archive number: as long as the originals exist, it belongs to one of them.
    public var fields: PostDocumentFields {
        guard let details = detailsDocument else { return PostDocumentFields(title: title) }
        return PostDocumentFields(title: title, detailsOf: details)
    }

    /// Which archive number the new document takes over once the originals go, and from which one. The
    /// server does the same when it merges.
    public var archiveNumber: (number: Int, documentID: Int)? {
        guard deletesOriginals,
              let holder = ([detailsDocument].compactMap { $0 } + documents).first(where: { $0.archiveSerialNumber != nil }),
              let number = holder.archiveSerialNumber else { return nil }
        return (number, holder.id)
    }
}

extension PostDocumentFields {
    /// Everything that is known about a document goes on in a new one, except for the archive number,
    /// which only one document can have. It takes the full document: lists leave out own fields.
    public init(title: String, detailsOf document: PaperlessDocument) {
        self.init(
            title: title,
            created: document.effectiveCreatedDateString.map { String($0.prefix(10)) },
            correspondent: document.correspondent,
            documentType: document.documentType,
            storagePath: document.storagePath,
            tags: document.tags,
            customFieldValues: document.customFields
        )
    }
}
