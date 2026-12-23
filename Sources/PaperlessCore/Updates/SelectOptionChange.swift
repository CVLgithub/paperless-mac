import Foundation

/// What becomes of the options of a custom field when their list is edited as one text.
///
/// Documents point to the id of an option, not to its name. The server empties the value of every
/// document whose option is no longer there, so an id has to survive whenever the option does.
public struct SelectOptionChange: Equatable {
    public let options: [CustomFieldSelectOption]
    /// Documents with one of these lose their value.
    public let removed: [CustomFieldSelectOption]

    /// The options as they are shown for editing.
    public static func text(for options: [CustomFieldSelectOption]) -> String {
        options.map { $0.label }.joined(separator: ", ")
    }

    /// - Parameters:
    ///   - existing: The options on the server.
    ///   - text: The edited list, separated by commas.
    public init(existing: [CustomFieldSelectOption], text: String) {
        if !existing.isEmpty, Self.trimmed(text) == Self.trimmed(Self.text(for: existing)) {
            options = existing
            removed = []
            return
        }
        let labels = Self.labels(in: text, existing: existing)
        var open = Set(existing.indices)
        var matches: [Int: Int] = [:] // position in `labels`: position in `existing`

        func match(_ isSame: (CustomFieldSelectOption, String) -> Bool) {
            for (position, label) in labels.enumerated() where matches[position] == nil {
                guard let found = existing.indices.first(where: { open.contains($0) && isSame(existing[$0], label) }) else { continue }
                matches[position] = found
                open.remove(found)
            }
        }
        match { Self.trimmed($0.label) == $1 }
        match { Self.isSameName($0.label, $1) }
        // As many as before: what is new in its place is a new name for the old option.
        if labels.count == existing.count {
            for position in labels.indices where matches[position] == nil && open.contains(position) {
                matches[position] = position
                open.remove(position)
            }
        }

        // An id that was in use must not come back with another meaning.
        var usedIDs = Set(existing.map { $0.id })
        options = labels.enumerated().map { position, label in
            if let match = matches[position] {
                let former = existing[match]
                return Self.trimmed(former.label) == label ? former : CustomFieldSelectOption(id: former.id, label: label)
            }
            let id = Self.newID(besides: usedIDs)
            usedIDs.insert(id)
            return CustomFieldSelectOption(id: id, label: label)
        }
        removed = open.sorted().map { existing[$0] }
    }

    // MARK: - Reading the Text

    /// Splits at commas, except inside of names that have been there before.
    private static func labels(in text: String, existing: [CustomFieldSelectOption]) -> [String] {
        let parts = self.parts(of: text)
        let withComma = existing.map { trimmed($0.label) }
            .map { (label: $0, parts: self.parts(of: $0)) }
            .filter { $0.parts.count > 1 }
            .sorted { $0.parts.count > $1.parts.count }
        var labels: [String] = []
        var position = 0
        while position < parts.count {
            let known = withComma.first { candidate in
                let end = position + candidate.parts.count
                return end <= parts.count && zip(candidate.parts, parts[position..<end]).allSatisfy { isSameName($0, $1) }
            }
            labels.append(known?.label ?? parts[position])
            position += known?.parts.count ?? 1
        }
        return labels
    }

    private static func parts(of text: String) -> [String] {
        text.split(separator: ",").map { trimmed(String($0)) }.filter { !$0.isEmpty }
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isSameName(_ one: String, _ other: String) -> Bool {
        trimmed(one).caseInsensitiveCompare(trimmed(other)) == .orderedSame
    }

    // MARK: - New Ids

    /// Like the ones the server makes. It has room for 16 characters where a document keeps its value.
    private static func newID(besides used: Set<String>) -> String {
        let characters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        while true {
            let id = String((0..<16).compactMap { _ in characters.randomElement() })
            if !used.contains(id) { return id }
        }
    }
}
