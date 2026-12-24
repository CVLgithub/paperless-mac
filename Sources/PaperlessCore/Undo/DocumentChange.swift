import Foundation

// What an action changed about documents, detail by detail, so that exactly that can be put back.

/// One thing about a document that can be put back. A tag and an own field count for themselves, because
/// others may change the rest of them at any time.
public enum DocumentDetail: Hashable {
    case title
    case created
    case correspondent
    case documentType
    case storagePath
    case archiveSerialNumber
    case content
    case tag(Int)
    case customField(Int)

    /// In the order of the form.
    public enum Kind: Int, CaseIterable {
        case title, created, correspondent, documentType, storagePath, archiveSerialNumber, tags, customFields, content

        public var name: String {
            switch self {
            case .title: return "Titel"
            case .created: return "Datum"
            case .correspondent: return "Korrespondent"
            case .documentType: return "Dokumenttyp"
            case .storagePath: return "Speicherpfad"
            case .archiveSerialNumber: return "Archivnummer"
            case .tags: return "Tags"
            case .customFields: return "Eigene Felder"
            case .content: return "Text"
            }
        }
    }

    public var kind: Kind {
        switch self {
        case .title: return .title
        case .created: return .created
        case .correspondent: return .correspondent
        case .documentType: return .documentType
        case .storagePath: return .storagePath
        case .archiveSerialNumber: return .archiveSerialNumber
        case .content: return .content
        case .tag: return .tags
        case .customField: return .customFields
        }
    }

    var customFieldID: Int? {
        if case .customField(let id) = self { return id }
        return nil
    }
}

extension AnyCodableValue {
    /// The server writes 12.0, which is read as a whole number.
    func isSame(as other: AnyCodableValue) -> Bool {
        switch (self, other) {
        case (.int(let whole), .double(let number)), (.double(let number), .int(let whole)): return Double(whole) == number
        default: return self == other
        }
    }
}

/// Everything about a document that can be put back, as the server has it.
public struct DocumentDetails: Equatable {
    public let id: Int
    public let isReadOnly: Bool
    /// A tag or an own field that the document does not have is missing here. Everything else is missing only
    /// if the server was not asked for it.
    private(set) var values: [DocumentDetail: AnyCodableValue]

    /// Nothing if a part was left out of the answer: unknown must never be taken for empty.
    /// - Parameter isComplete: What is missing is known to be empty. Only the demo can say that.
    public init?(_ document: PaperlessDocument, isComplete: Bool = false) {
        guard let title = document.title, let created = document.effectiveCreatedDateString, created.count >= 10,
              let tags = document.tags ?? (isComplete ? [] : nil),
              let fields = document.customFields ?? (isComplete ? [] : nil) else { return nil }
        id = document.id
        isReadOnly = document.isReadOnly
        func number(_ value: Int?) -> AnyCodableValue { value.map { .int($0) } ?? .null }
        values = [
            .title: .string(title),
            .created: .string(String(created.prefix(10))),
            .correspondent: number(document.correspondent),
            .documentType: number(document.documentType),
            .storagePath: number(document.storagePath),
            .archiveSerialNumber: number(document.archiveSerialNumber)
        ]
        for tag in tags { values[.tag(tag)] = .bool(true) }
        for field in fields { values[.customField(field.field)] = field.value }
        if let text = document.content { values[.content] = Self.content(text, of: document.versions) }
    }

    public subscript(_ detail: DocumentDetail) -> AnyCodableValue? {
        get { values[detail] }
        set { values[detail] = newValue }
    }

    var tags: Set<Int> {
        get {
            Set(values.keys.compactMap { detail in
                if case .tag(let id) = detail { return id }
                return nil
            })
        }
        set {
            for id in tags.subtracting(newValue) { values[.tag(id)] = nil }
            for id in newValue { values[.tag(id)] = .bool(true) }
        }
    }

    /// Every version has its own text. Behind a new version the same words are another text.
    private static func content(_ text: String, of versions: [DocumentVersionInfo]?) -> AnyCodableValue {
        .array([.int(versions?.map { $0.id }.max() ?? 0), .string(text)])
    }

    static func text(of content: AnyCodableValue) -> String? { content.arrayValue?.last?.stringValue }
}

/// Which tag is below which. The server takes away everything below a tag along with it, and gives everything
/// above it as well.
public struct TagTree {
    private var parents: [Int: Int] = [:]
    private var children: [Int: [Int]] = [:]
    /// All tags there are.
    public let ids: Set<Int>

    public init(_ tags: [Tag]) {
        ids = Set(tags.map { $0.id })
        for tag in tags {
            guard let parent = tag.parent else { continue }
            parents[tag.id] = parent
            children[parent, default: []].append(tag.id)
        }
    }

    func withAncestors(_ tags: Set<Int>) -> Set<Int> {
        reach(from: tags) { id in parents[id].map { [$0] } ?? [] }
    }

    func withDescendants(_ tags: Set<Int>) -> Set<Int> {
        reach(from: tags) { children[$0] ?? [] }
    }

    /// What the server makes of the tags of a document.
    func modify(_ tags: Set<Int>, adding: Set<Int>, removing: Set<Int>) -> Set<Int> {
        tags.subtracting(withDescendants(removing)).union(withAncestors(adding))
    }

    private func reach(from tags: Set<Int>, _ next: (Int) -> [Int]) -> Set<Int> {
        var found = tags
        var level = Array(tags)
        while !level.isEmpty {
            level = level.flatMap(next).filter { found.insert($0).inserted }
        }
        return found
    }
}

/// What an action changed about one document.
public struct DocumentChange: Equatable {
    public let id: Int
    /// Only what differs. What the document did not have is missing, as in `DocumentDetails`.
    let old: [DocumentDetail: AnyCodableValue]
    let new: [DocumentDetail: AnyCodableValue]
    public let details: Set<DocumentDetail>

    /// Nothing if the document stayed as it was.
    /// - Parameter isPart: Whether the action can have changed a detail. Everything else was somebody else.
    init?(from old: DocumentDetails, to new: DocumentDetails, where isPart: (DocumentDetail) -> Bool = { _ in true }) {
        details = Set(old.values.keys).union(new.values.keys).filter { detail in
            isPart(detail) && !Self.isSame(old[detail], new[detail])
        }
        guard !details.isEmpty else { return nil }
        id = old.id
        let changed = details
        self.old = old.values.filter { changed.contains($0.key) }
        self.new = new.values.filter { changed.contains($0.key) }
    }

    static func isSame(_ first: AnyCodableValue?, _ second: AnyCodableValue?) -> Bool {
        switch (first, second) {
        case (nil, nil): return true
        case (let first?, let second?): return first.isSame(as: second)
        default: return false
        }
    }

    func isOld(_ detail: DocumentDetail, in now: DocumentDetails) -> Bool { Self.isSame(old[detail], now[detail]) }
    func isNew(_ detail: DocumentDetail, in now: DocumentDetails) -> Bool { Self.isSame(new[detail], now[detail]) }
}
