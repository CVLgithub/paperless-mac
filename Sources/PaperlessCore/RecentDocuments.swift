import Foundation

/// The documents that were opened last, the newest first.
public struct RecentDocuments: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public let id: Int
        public let title: String

        public init(id: Int, title: String) {
            self.id = id
            self.title = title
        }
    }

    public static let limit = 10

    public private(set) var entries: [Entry]

    public init(_ entries: [Entry] = []) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    /// The document was opened, or is open and has got another title.
    public mutating func note(id: Int, title: String) {
        entries.removeAll { $0.id == id }
        entries.insert(Entry(id: id, title: title), at: 0)
        entries = Array(entries.prefix(Self.limit))
    }

    /// Follows a new title without moving the document to the front.
    public mutating func rename(id: Int, to title: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index] = Entry(id: id, title: title)
    }

    public mutating func remove(_ ids: Set<Int>) {
        entries.removeAll { ids.contains($0.id) }
    }

    /// Adds what an earlier start of the app knew, behind everything opened since then.
    public mutating func append(earlier: RecentDocuments) {
        let known = Set(entries.map { $0.id })
        entries = Array((entries + earlier.entries.filter { !known.contains($0.id) }).prefix(Self.limit))
    }
}
