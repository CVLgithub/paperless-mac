import Foundation

/// Titles of the documents opened last, for menus, which cannot wait for the server. Which documents these
/// are, and in which order, is up to `ReadingHistory`.
public struct RecentTitles: Codable, Equatable {
    public struct Entry: Equatable {
        public let id: Int
        public let title: String

        public init(id: Int, title: String) {
            self.id = id
            self.title = title
        }
    }

    private var titles: [Int: String] = [:]

    public init() {}

    public mutating func note(id: Int, title: String) { titles[id] = title }

    /// Adds what an earlier start of the app knew. Newer titles stay.
    public mutating func add(earlier: RecentTitles) {
        titles.merge(earlier.titles) { newer, _ in newer }
    }

    /// Forgets all others.
    public mutating func keep(only ids: [Int]) {
        let kept = Set(ids)
        titles = titles.filter { kept.contains($0.key) }
    }

    /// The first documents of the list. Those without a known title are left out.
    public func entries(for ids: [Int], limit: Int = ReadingHistory.recentLimit) -> [Entry] {
        Array(ids.lazy.compactMap { id in titles[id].map { Entry(id: id, title: $0) } }.prefix(limit))
    }
}
