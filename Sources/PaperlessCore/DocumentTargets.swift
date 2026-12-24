import Foundation

// Actions from the menu of a card, by dragging, or from the bar below the list: which documents they are meant
// for, what they change there, and how that is told.

/// The documents an action is meant for: the one that was clicked or dragged, or the whole selection if it is one
/// of the checked ones.
public struct DocumentTargets: Equatable {
    public let documents: [PaperlessDocument]

    public init(_ documents: [PaperlessDocument]) {
        self.documents = documents
    }

    /// - Parameter selection: The checked documents in the order of the list.
    public init(clicked: PaperlessDocument, selection: [PaperlessDocument]) {
        documents = selection.contains { $0.id == clicked.id } ? selection : [clicked]
    }

    public var ids: [Int] { documents.map { $0.id } }
    public var count: Int { documents.count }
    public var isSeveral: Bool { count > 1 }

    /// The server turns down a whole request because of a single document that may only be looked at.
    public var changeable: [PaperlessDocument] { documents.filter { !$0.isReadOnly } }
    public var readOnlyCount: Int { documents.count - changeable.count }

    /// The server moves several documents to the trash at once only for the person they belong to.
    /// - Parameter userID: Nothing if this account may do everything, or if it is not known.
    public func deletable(by userID: Int?) -> [PaperlessDocument] {
        guard let userID = userID, isSeveral else { return changeable }
        return changeable.filter { $0.owner == nil || $0.owner == userID }
    }

    /// Above everything in a menu that is meant for more than the clicked document.
    public var menuTitle: String? { isSeveral ? "\(count) ausgewählte Dokumente" : nil }
}

public enum DocumentText {
    public static func count(_ count: Int) -> String {
        count == 1 ? "1 Dokument" : "\(count) Dokumente"
    }

    /// For "bei", "zu" and "von".
    public static func dativeCount(_ count: Int) -> String {
        count == 1 ? "1 Dokument" : "\(count) Dokumenten"
    }

    /// Said after something was changed, about the documents that stay as they are.
    public static func leftOut(readOnly count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "1 Dokument darfst du nur ansehen, es bleibt, wie es ist."
        default: return "\(count) Dokumente darfst du nur ansehen, sie bleiben, wie sie sind."
        }
    }

    /// The same for the trash.
    public static func leftOut(notDeletable count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "1 Dokument darfst du nicht löschen, es bleibt, wo es ist."
        default: return "\(count) Dokumente darfst du nicht löschen, sie bleiben, wo sie sind."
        }
    }

    /// Asked before documents go to the trash.
    public static func trashQuestion(_ count: Int, notDeletable: Int = 0) -> String {
        joined([
            "Möchtest du \(Self.count(count)) in den Papierkorb verschieben?",
            "Du kannst \(count == 1 ? "es" : "sie") dort wiederherstellen.", leftOut(notDeletable: notDeletable)
        ])
    }

    public static func onlyReadable(_ count: Int) -> String {
        count == 1 ? "Du darfst dieses Dokument nur ansehen." : "Du darfst diese Dokumente nur ansehen."
    }

    /// Sentences behind each other; those that do not apply are left out.
    public static func joined(_ sentences: [String?]) -> String {
        sentences.compactMap { $0 }.joined(separator: " ")
    }
}

// MARK: - Tag, Correspondent, Type, Path and Inbox

/// One detail that is given to documents, or taken from them.
public enum DocumentAssignment: Equatable {
    case addTag(Int)
    case removeTag(Int)
    case correspondent(Int?)
    case documentType(Int?)
    case storagePath(Int?)
    case leaveInbox(InboxTags)

    public var method: DocumentBulkEditMethod {
        switch self {
        case .addTag: return .addTag
        case .removeTag: return .removeTag
        case .correspondent: return .setCorrespondent
        case .documentType: return .setDocumentType
        case .storagePath: return .setStoragePath
        case .leaveInbox: return .modifyTags
        }
    }

    public var parameters: [String: AnyCodableValue] {
        switch self {
        case .addTag(let id), .removeTag(let id): return ["tag": .int(id)]
        case .correspondent(let id): return ["correspondent": id.map { .int($0) } ?? .null]
        case .documentType(let id): return ["document_type": id.map { .int($0) } ?? .null]
        case .storagePath(let id): return ["storage_path": id.map { .int($0) } ?? .null]
        case .leaveInbox(let tags): return tags.bulkRemoval
        }
    }

    /// For a single document, where the server answers at once. Nothing for tags: they would be sent as a whole
    /// list, and a tag that was added elsewhere since the list was loaded would be gone.
    public var patch: DocumentPatch? {
        func field(_ id: Int?) -> PatchField<Int> { id.map { .value($0) } ?? .null }
        switch self {
        case .addTag, .removeTag: return nil
        case .correspondent(let id): return DocumentPatch(correspondent: field(id))
        case .documentType(let id): return DocumentPatch(documentType: field(id))
        case .storagePath(let id): return DocumentPatch(storagePath: field(id))
        case .leaveInbox(let tags): return tags.finishing(DocumentPatch())
        }
    }

    public func isDone(for document: PaperlessDocument) -> Bool {
        switch self {
        case .addTag(let id): return document.tags?.contains(id) == true
        case .removeTag(let id): return document.tags?.contains(id) != true
        case .correspondent(let id): return document.correspondent == id
        case .documentType(let id): return document.documentType == id
        case .storagePath(let id): return document.storagePath == id
        case .leaveInbox(let tags): return !tags.contain(document)
        }
    }

    /// The documents that something changes for. Those that may only be looked at are left out.
    public func pending(in targets: DocumentTargets) -> [PaperlessDocument] {
        targets.changeable.filter { !isDone(for: $0) }
    }

    /// The documents that something would change for if they were not only there to be looked at.
    public func lockedCount(in targets: DocumentTargets) -> Int {
        targets.documents.filter { $0.isReadOnly && !isDone(for: $0) }.count
    }

    /// - Parameters:
    ///   - name: Of the tag, the correspondent, the type or the path; not needed for taking one away.
    ///   - count: The documents it is changed for.
    public func doneMessage(name: String, count: Int, readOnly: Int = 0) -> String {
        let change: String
        let documents = DocumentText.dativeCount(count)
        switch self {
        case .addTag: change = count == 1 ? "Tag „\(name)“ hinzugefügt." : "Tag „\(name)“ zu \(documents) hinzugefügt."
        case .removeTag: change = count == 1 ? "Tag „\(name)“ entfernt." : "Tag „\(name)“ bei \(documents) entfernt."
        case .correspondent(let id): change = Self.changed("Korrespondent", id == nil ? nil : name, count)
        case .documentType(let id): change = Self.changed("Dokumenttyp", id == nil ? nil : name, count)
        case .storagePath(let id): change = Self.changed("Speicherpfad", id == nil ? nil : name, count)
        case .leaveInbox: change = "\(DocumentText.count(count)) aus dem Posteingang genommen."
        }
        return DocumentText.joined([change, DocumentText.leftOut(readOnly: readOnly)])
    }

    private static func changed(_ kind: String, _ name: String?, _ count: Int) -> String {
        let place = count == 1 ? "" : " bei \(DocumentText.dativeCount(count))"
        return name.map { "\(kind) „\($0)“\(place) gesetzt." } ?? "\(kind)\(place) entfernt."
    }

    /// Why there is nothing to do.
    public func nothingToDo(for targets: DocumentTargets, name: String) -> (text: String, isError: Bool) {
        guard targets.readOnlyCount < targets.count else { return (DocumentText.onlyReadable(targets.count), true) }
        if let locked = DocumentText.leftOut(readOnly: lockedCount(in: targets)) { return (locked, true) }
        let subject = targets.isSeveral ? "Die Dokumente haben" : "Das Dokument hat"
        switch self {
        case .addTag: return ("\(subject) das Tag „\(name)“ schon.", false)
        case .removeTag: return ("\(subject) das Tag „\(name)“ nicht.", false)
        case .correspondent(let id):
            return (id == nil ? "\(subject) keinen Korrespondenten." : "\(subject) den Korrespondenten „\(name)“ schon.", false)
        case .documentType(let id):
            return (id == nil ? "\(subject) keinen Dokumenttyp." : "\(subject) den Dokumenttyp „\(name)“ schon.", false)
        case .storagePath(let id):
            return (id == nil ? "\(subject) keinen Speicherpfad." : "\(subject) den Speicherpfad „\(name)“ schon.", false)
        case .leaveInbox:
            return (targets.isSeveral ? "Die Dokumente sind nicht im Posteingang." : "Das Dokument ist nicht im Posteingang.", false)
        }
    }
}

// MARK: - Entries of a Menu

/// What the menu of a card offers of many hundred tags or correspondents: those the documents have, then the ones
/// used most. The rest is found by its name.
public struct AssignmentChoices: Equatable {
    public enum Mark: Equatable {
        case none
        /// Only some of the documents have it.
        case some
        case all
    }

    public struct Entry: Equatable {
        public let choice: ChoiceEntry
        public let mark: Mark
    }

    public let entries: [Entry]
    /// There are more than those in `entries`.
    public let hasMore: Bool

    /// - Parameters:
    ///   - candidates: Everything there is, with the number of documents each one has on the server.
    ///   - used: What the documents have, one list for each of them.
    public init(
        candidates: [(choice: ChoiceEntry, documentCount: Int)], used: [[Int]], limit: Int = ChoiceFilter.menuLimit
    ) {
        var counts: [Int: Int] = [:]
        for ids in used { for id in Set(ids) { counts[id, default: 0] += 1 } }
        func mark(_ id: Int) -> Mark {
            guard let count = counts[id] else { return .none }
            return count == used.count ? .all : .some
        }
        func entries(_ choices: [ChoiceEntry]) -> [Entry] { choices.map { Entry(choice: $0, mark: mark($0.id)) } }

        guard candidates.count > limit else {
            self.entries = entries(ChoiceEntry.sorted(candidates.map { $0.choice }))
            hasMore = false
            return
        }
        // By frequency, with the place in the list to decide between equal ones.
        let ranked = candidates.enumerated().sorted { first, second in
            let own = (counts[first.element.choice.id] ?? 0, counts[second.element.choice.id] ?? 0)
            if own.0 != own.1 { return own.0 > own.1 }
            if first.element.documentCount != second.element.documentCount {
                return first.element.documentCount > second.element.documentCount
            }
            return first.offset < second.offset
        }
        self.entries = entries(ranked.prefix(limit).map { $0.element.choice })
        hasMore = true
    }
}
