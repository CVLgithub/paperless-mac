import Foundation

// Working through the inbox: which tags make it up, which document comes next, and what is said at the end.

/// The tags that make up the inbox. There may be several of them or none.
public struct InboxTags: Equatable {
    public let ids: Set<Int>
    /// Together with everything below them, which the server takes away as well.
    let leaving: Set<Int>

    public init(_ tags: [Tag]) {
        ids = Set(tags.filter { $0.isInboxTag == true }.map { $0.id })
        var found = ids
        var level = ids
        while !level.isEmpty {
            let below = tags.filter { tag in tag.parent.map { level.contains($0) } ?? false }.map { $0.id }
            level = Set(below).subtracting(found)
            found.formUnion(level)
        }
        leaving = found
    }

    public func contain(_ document: PaperlessDocument) -> Bool {
        !ids.isDisjoint(with: document.tags ?? [])
    }

    /// The same changes, and the document leaves the inbox with them. The server keeps inbox tags that are new
    /// in the same request, so they must not be among the tags to save.
    public func finishing(_ patch: DocumentPatch) -> DocumentPatch {
        var result = patch
        result.removeInboxTags = .value(true)
        if case .value(let tags) = patch.tags { result.tags = .value(tags.filter { !leaving.contains($0) }) }
        return result
    }

    /// For the bulk action that changes tags. It adds nothing.
    public var bulkRemoval: [String: AnyCodableValue] {
        ["add_tags": .array([]), "remove_tags": .array(ids.sorted().map { .int($0) })]
    }
}

/// How the shown list and the inbox go together.
public enum InboxScope: Equatable {
    /// Exactly the inbox.
    case inbox
    /// Only documents of the inbox, but not all of them.
    case partOfInbox
    /// All documents, or a page without a list. Nobody chose a part, so the whole inbox is meant.
    case everything
    /// Chosen by a filter, a view or a page. Some of them may be in the inbox.
    case selection

    public init(_ request: DocumentQuery.Request?, inbox: InboxTags) {
        guard case .parameters(let parameters)? = request else {
            self = request == nil ? .everything : .selection
            return
        }
        guard !parameters.isEmpty else {
            self = .everything
            return
        }
        let tags = Set((parameters["tags__id__all"] ?? "").split(separator: ",").compactMap { Int($0) })
        let isInbox = parameters["is_in_inbox"] == FilterRules.queryValue(true)
        // The page of the only inbox tag lists the same as the inbox.
        let isOnlyTag = tags == inbox.ids && tags.count == 1
        if isInbox || !tags.isDisjoint(with: inbox.ids) {
            self = parameters.count == 1 && (isInbox || isOnlyTag) ? .inbox : .partOfInbox
        } else {
            self = .selection
        }
    }

    /// Every page of the list has more documents of the inbox. In others looking for them could take forever.
    public var isWorthLoadingMore: Bool { self == .inbox || self == .partOfInbox }
}

/// Where somebody was in the list when they left a document. It is noted beforehand, because the document
/// is gone from the list once it is done.
public struct InboxPlace: Equatable {
    public let documentID: Int?
    let above: Set<Int>

    /// Before the first document.
    public static let start = InboxPlace()

    private init() {
        documentID = nil
        above = []
    }

    /// - Parameter list: As it is seen, from top to bottom.
    public init(of id: Int, in list: [PaperlessDocument]) {
        documentID = id
        above = list.contains { $0.id == id } ? Set(list.prefix { $0.id != id }.map { $0.id }) : []
    }
}

/// One go through the inbox.
public struct InboxRun: Equatable {
    public enum Step: Equatable {
        case open(Int)
        /// What comes next is not loaded yet.
        case loadMore
        case end
    }

    public private(set) var doneIDs: Set<Int> = []
    public private(set) var skippedIDs: Set<Int> = []

    public init() {}

    public mutating func finish(_ id: Int) {
        doneIDs.insert(id)
        skippedIDs.remove(id)
    }

    public mutating func skip(_ id: Int) { skippedIDs.insert(id) }

    /// It is back in the inbox and comes up again.
    public mutating func reopen(_ id: Int) { doneIDs.remove(id) }

    /// Downwards from where the document was, and after the last page once more from the top.
    /// - Parameter list: As it is seen, from top to bottom.
    public func next(after place: InboxPlace, in list: [PaperlessDocument], inbox: InboxTags, hasMore: Bool) -> Step {
        let open = list.filter {
            $0.id != place.documentID && inbox.contain($0) && !doneIDs.contains($0.id) && !skippedIDs.contains($0.id)
        }
        if let below = open.first(where: { !place.above.contains($0.id) }) { return .open(below.id) }
        if hasMore { return .loadMore }
        return open.first.map { .open($0.id) } ?? .end
    }
}

/// How many documents wait, for the strip above an open one.
public enum InboxProgress {
    /// - Parameter count: With the open document. Zero if the server has not told yet.
    public static func text(count: Int, skipped: Int) -> String {
        let rest: String
        switch count {
        case ..<1: rest = "Im Posteingang"
        case 1: rest = "Letztes Dokument im Posteingang"
        default: rest = "Noch \(count) im Posteingang"
        }
        return skipped > 0 ? "\(rest) · \(skipped) übersprungen" : rest
    }
}

/// What is said when no document comes next.
public struct InboxEnding: Equatable {
    public enum Offer: Equatable {
        /// Once more through what was skipped.
        case again
        /// The list was only a part of the inbox.
        case restOfInbox

        public var title: String {
            switch self {
            case .again: return "Nochmal durchgehen"
            case .restOfInbox: return "Weiter im Posteingang"
            }
        }
    }

    public let title: String
    public let message: String
    /// Nothing if the inbox is empty.
    public let offer: Offer?

    /// - Parameter left: How many documents are still in the inbox.
    /// - Parameter isWholeInbox: Whether the list was the inbox itself.
    public init(run: InboxRun, left: Int, isWholeInbox: Bool) {
        let done = run.doneIDs.count
        let work: String? = done > 0 ? "Du hast \(Self.documents(done)) erledigt." : nil
        let rest = left == 1 ? "1 Dokument liegt noch im Posteingang." : "\(left) Dokumente liegen noch im Posteingang."
        if left < 1 {
            title = "Alles erledigt"
            message = [work, "Der Posteingang ist leer."].compactMap { $0 }.joined(separator: " ")
            offer = nil
        } else if isWholeInbox || left <= run.skippedIDs.count {
            title = "Einmal durch"
            message = [work, rest].compactMap { $0 }.joined(separator: " ")
            offer = .again
        } else {
            title = "Diese Liste ist fertig"
            message = [work, rest].compactMap { $0 }.joined(separator: " ")
            offer = .restOfInbox
        }
    }

    private static func documents(_ count: Int) -> String { count == 1 ? "1 Dokument" : "\(count) Dokumente" }
}

/// A value the server suggests for a document.
public enum SuggestedValue: Equatable {
    case correspondent(Int)
    case documentType(Int)
    case storagePath(Int)
    case tag(Int)
    case date(String)
}

extension DocumentDraft {
    /// Takes over all suggestions that fit: only empty fields are filled, each with the first suggestion for it,
    /// and tags are added. Nothing that is there already changes.
    /// - Parameter inbox: Its tags are not added. They would keep the document in the inbox.
    public func filled(with suggestions: [SuggestedValue], inbox: InboxTags) -> DocumentDraft {
        var result = self
        for suggestion in suggestions {
            switch suggestion {
            case .correspondent(let id): result.correspondent = result.correspondent ?? id
            case .documentType(let id): result.documentType = result.documentType ?? id
            case .storagePath(let id): result.storagePath = result.storagePath ?? id
            case .tag(let id):
                if !result.tags.contains(id), !inbox.leaving.contains(id) { result.tags.append(id) }
            case .date(let date):
                if result.createdDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.createdDate = date }
            }
        }
        if result.tags != tags { result.tags.sort() }
        return result
    }
}
