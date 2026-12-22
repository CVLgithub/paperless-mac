import Foundation

/// One entry of a selection list, such as a correspondent or a tag.
public struct ChoiceEntry: Equatable {
    public let id: Int
    public let title: String
    /// Shown as a dot in front of the title.
    public let color: String?

    public init(id: Int, title: String, color: String? = nil) {
        self.id = id
        self.title = title
        self.color = color
    }

    /// Alphabetically, the way people expect it: umlauts and capitals do not matter.
    public static func sorted(_ entries: [ChoiceEntry]) -> [ChoiceEntry] {
        entries.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

/// Search in selection lists.
public enum ChoiceFilter {
    /// Longer lists get a search field instead of a plain menu.
    public static let menuLimit = 12

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Titles that start with the query come first, then those with a word that does, then the rest.
    /// Within each of the three the order stays.
    public static func matches(_ entries: [ChoiceEntry], query: String) -> [ChoiceEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return entries }
        var starts: [ChoiceEntry] = [], words: [ChoiceEntry] = [], others: [ChoiceEntry] = []
        for entry in entries {
            guard let range = entry.title.range(of: term, options: options) else { continue }
            if range.lowerBound == entry.title.startIndex {
                starts.append(entry)
            } else if startsWord(entry.title, term) {
                words.append(entry)
            } else {
                others.append(entry)
            }
        }
        return starts + words + others
    }

    /// The name a new entry would get. Nothing if there is one of that name already.
    public static func newName(for query: String, existing: [ChoiceEntry]) -> String? {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              !existing.contains(where: { $0.title.compare(name, options: .caseInsensitive) == .orderedSame }) else {
            return nil
        }
        return name
    }

    /// The row the keyboard moves to; it stops at both ends.
    public static func movedHighlight(_ current: Int?, by step: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current = current else { return step >= 0 ? 0 : count - 1 }
        return min(max(0, current + step), count - 1)
    }

    private static func startsWord(_ title: String, _ term: String) -> Bool {
        var start = title.startIndex
        while let range = title.range(of: term, options: options, range: start..<title.endIndex) {
            if range.lowerBound > title.startIndex {
                let before = title[title.index(before: range.lowerBound)]
                if !before.isLetter && !before.isNumber { return true }
            }
            guard range.lowerBound < title.endIndex else { return false }
            start = title.index(after: range.lowerBound)
        }
        return false
    }
}
