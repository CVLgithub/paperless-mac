import Foundation

/// One or two characters for each view, for the narrow sidebar (N1). A letter is enough while the
/// views begin differently; the others get a second character that tells them apart.
public enum SavedViewInitials {
    public static func labels(for names: [String]) -> [String] {
        let words = names.map { name in
            name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let short = words.map { $0.first.map { String($0.prefix(1)).uppercased() } ?? "?" }
        var labels = short
        for index in names.indices where short.filter({ $0 == short[index] }).count > 1 {
            labels[index] = longLabel(for: words[index]) ?? short[index]
        }
        // Still the same, like "Rechnungen" and "Rezepte": take the first letter in which they differ.
        let letters = words.map { Array($0.joined().lowercased()) }
        let doubtful = labels
        for index in names.indices {
            let rivals = names.indices.filter { $0 != index && doubtful[$0] == doubtful[index] }.map { letters[$0] }
            guard !rivals.isEmpty, let difference = letters[index].indices.dropFirst().first(where: { position in
                rivals.allSatisfy { position >= $0.count || $0[position] != letters[index][position] }
            }) else { continue }
            labels[index] = short[index] + String(letters[index][difference])
        }
        return labels
    }

    private static func longLabel(for words: [String]) -> String? {
        guard let first = words.first else { return nil }
        guard words.count > 1, let last = words.last else {
            return first.prefix(1).uppercased() + first.dropFirst().prefix(1).lowercased()
        }
        // "Steuer 2025" and "Steuer 2026" differ in the year, not in a letter.
        if last.count > 1, last.allSatisfy({ $0.isNumber }) { return String(last.suffix(2)) }
        return (first.prefix(1) + last.prefix(1)).uppercased()
    }
}

/// How many documents a view has, as far as an answer of the server has already told (N7).
/// Nothing is ever fetched only for a number.
public struct SavedViewCounts: Equatable {
    private struct Entry: Equatable {
        let rules: [FilterRule]
        let count: Int
    }

    private var entries: [Int: Entry] = [:]
    /// An answer that was on its way when documents changed does not count any more.
    public private(set) var generation = 0

    public init() {}

    /// Unknown if the view filters differently by now.
    public func count(for view: SavedView) -> Int? {
        guard let entry = entries[view.id], entry.rules == view.filterRules else { return nil }
        return entry.count
    }

    /// Whether that changed anything.
    public mutating func record(_ count: Int, for view: SavedView, generation asked: Int) -> Bool {
        guard asked == generation else { return false }
        let entry = Entry(rules: view.filterRules, count: count)
        guard entries[view.id] != entry else { return false }
        entries[view.id] = entry
        return true
    }

    /// The last numbers stay until the next answer: most changes do not concern a view at all.
    public mutating func documentsDidChange() {
        generation += 1
    }

    public mutating func removeAll() {
        entries = [:]
        generation += 1
    }
}
