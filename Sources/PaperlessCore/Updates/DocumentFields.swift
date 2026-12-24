import Foundation

/// Which fields of a document the server sends. What is left out is `nil` in the answer: unknown, and
/// never to be taken for empty.
public struct DocumentFields: Equatable {
    /// The keys `PaperlessDocument` reads, so none of them can be misspelled. The server leaves out
    /// names it does not know without a word.
    let keys: [PaperlessDocument.CodingKeys]

    /// Everything a list needs: what cards and rows show, what groups, sorts and filters it, the right
    /// to change a document, and the names under which its picture and file are cached. The text, custom
    /// fields and notes are missing. They make up most of the answer and only the full document shows them.
    public static let list = DocumentFields(keys: [
        .id, .title, .correspondent, .documentType, .storagePath, .tags, .created, .added, .modified, .owner,
        .userCanChange, .archiveSerialNumber, .pageCount, .mimeType, .originalFileName, .archivedFileName, .versions
    ])

    /// Documents that have got a new version or were put together by the server.
    public static let versionInbox = DocumentFields(keys: [.id, .title, .added, .modified, .originalFileName, .versions])

    /// Only which documents there are.
    public static let ids = DocumentFields(keys: [.id])

    /// What decides which study events fit a document.
    public static let eventCandidates = DocumentFields(keys: [.id, .correspondent, .documentType, .tags, .created])

    /// What an action can change and undo can put back. The text is missing: a list only has its beginning.
    public static let details = DocumentFields(keys: [
        .id, .title, .created, .correspondent, .documentType, .storagePath, .tags, .archiveSerialNumber, .customFields,
        .userCanChange
    ])

    var parameter: String { keys.map { $0.rawValue }.joined(separator: ",") }
}
