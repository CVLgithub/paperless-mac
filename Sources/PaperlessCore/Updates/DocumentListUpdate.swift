import Foundation

/// Position of a document inside the grouped list.
public struct DocumentPosition: Hashable {
    public let section: Int
    public let item: Int

    public init(section: Int, item: Int) {
        self.section = section
        self.item = item
    }
}

/// What a grid or list has to do to get from the shown groups to the new ones.
public enum DocumentListUpdate: Equatable {
    /// The same documents at the same places. The rows may still need new content.
    case unchanged
    /// A few rows come or go. Deletions refer to the old positions, insertions to the new ones.
    case partial(Changes)
    /// Too different: load everything anew.
    case reload

    public struct Changes: Equatable {
        public var deletedSections: IndexSet
        public var deletedItems: [DocumentPosition]
        public var insertedSections: IndexSet
        public var insertedItems: [DocumentPosition]
    }

    /// Removing more rows than this is cheaper as a full reload.
    static let maximumDeletions = 24

    public static func between(old: [DocumentTimeGroup], new: [DocumentTimeGroup]) -> DocumentListUpdate {
        if sameLayout(old, new) { return .unchanged }
        if old.isEmpty || new.isEmpty { return .reload }

        let oldKeys = old.map { $0.key }
        let newKeys = new.map { $0.key }
        guard Set(oldKeys).count == oldKeys.count, Set(newKeys).count == newKeys.count else { return .reload }
        let keptOld = oldKeys.filter { newKeys.contains($0) }
        let keptNew = newKeys.filter { oldKeys.contains($0) }
        guard keptOld == keptNew, !keptOld.isEmpty else { return .reload }

        var changes = Changes(deletedSections: [], deletedItems: [], insertedSections: [], insertedItems: [])
        var deletedCount = 0
        for (index, group) in old.enumerated() where !newKeys.contains(group.key) {
            changes.deletedSections.insert(index)
            deletedCount += group.documents.count
        }
        for (index, group) in new.enumerated() where !oldKeys.contains(group.key) {
            changes.insertedSections.insert(index)
        }

        for (newIndex, newGroup) in new.enumerated() {
            guard let oldIndex = oldKeys.firstIndex(of: newGroup.key) else { continue }
            let oldIDs = old[oldIndex].documents.map { $0.id }
            let newIDs = newGroup.documents.map { $0.id }
            if oldIDs == newIDs { continue }
            let oldSet = Set(oldIDs)
            let newSet = Set(newIDs)
            // A document listed twice has no unique place to animate from.
            guard oldSet.count == oldIDs.count, newSet.count == newIDs.count else { return .reload }
            guard oldIDs.filter({ newSet.contains($0) }) == newIDs.filter({ oldSet.contains($0) }) else {
                return .reload
            }
            for (item, id) in oldIDs.enumerated() where !newSet.contains(id) {
                changes.deletedItems.append(DocumentPosition(section: oldIndex, item: item))
                deletedCount += 1
            }
            for (item, id) in newIDs.enumerated() where !oldSet.contains(id) {
                changes.insertedItems.append(DocumentPosition(section: newIndex, item: item))
            }
        }

        let oldCount = old.reduce(0) { $0 + $1.documents.count }
        guard deletedCount <= maximumDeletions, deletedCount < oldCount else { return .reload }
        return .partial(changes)
    }

    private static func sameLayout(_ old: [DocumentTimeGroup], _ new: [DocumentTimeGroup]) -> Bool {
        guard old.count == new.count else { return false }
        for (left, right) in zip(old, new) {
            guard left.key == right.key,
                  left.label == right.label,
                  left.documents.count == right.documents.count else { return false }
            let same = zip(left.documents, right.documents).allSatisfy { $0.id == $1.id }
            if !same { return false }
        }
        return true
    }
}

/// Keeps the recency groups of a growing list without looking at known documents again.
public struct DocumentGroupCache {
    private var documents: [PaperlessDocument] = []
    private var sortField: String?
    private var day: Date?
    private var groups: [DocumentTimeGroup] = []

    public init() {}

    public mutating func grouped(
        documents newDocuments: [PaperlessDocument],
        sortField newSortField: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [DocumentTimeGroup] {
        let today = calendar.startOfDay(for: now)
        let sameRules = day == today && sortField == newSortField
        if sameRules && documents == newDocuments { return groups }

        if sameRules, !documents.isEmpty, newDocuments.count > documents.count,
           newDocuments.starts(with: documents) {
            let added = DocumentGrouper.groupByRecency(
                documents: Array(newDocuments[documents.count...]),
                sortField: newSortField,
                now: now,
                calendar: calendar
            )
            groups = Self.merge(groups, added)
        } else {
            groups = DocumentGrouper.groupByRecency(
                documents: newDocuments,
                sortField: newSortField,
                now: now,
                calendar: calendar
            )
        }
        documents = newDocuments
        sortField = newSortField
        day = today
        return groups
    }

    private static func merge(_ first: [DocumentTimeGroup], _ second: [DocumentTimeGroup]) -> [DocumentTimeGroup] {
        let order: [DocumentTimeGroup.Key] = [.today, .week, .older, .all]
        return order.compactMap { key in
            let left = first.first { $0.key == key }
            let right = second.first { $0.key == key }
            guard let label = left?.label ?? right?.label else { return nil }
            return DocumentTimeGroup(
                key: key,
                label: label,
                documents: (left?.documents ?? []) + (right?.documents ?? [])
            )
        }
    }
}

public enum DocumentSelection {
    /// The selection after a list was loaded: documents that are gone from it cannot stay selected.
    public static func pruned(_ selected: Set<Int>, to documents: [PaperlessDocument]) -> Set<Int> {
        guard !selected.isEmpty else { return selected }
        return selected.intersection(documents.map { $0.id })
    }

    /// The selected ones in the order of the list. What is not on it comes last, oldest first.
    public static func ordered(_ selected: Set<Int>, as list: [Int]) -> [Int] {
        var open = selected
        return list.filter { open.remove($0) != nil } + open.sorted()
    }

    /// Titles one below the other, numbered, for a question. Long lists are cut off.
    public static func numbered(_ titles: [String], limit: Int = 8) -> String {
        // A last line that only stands for one title could just as well show it.
        let shown = titles.count <= limit + 1 ? titles : Array(titles.prefix(limit))
        var lines = shown.enumerated().map { "\($0.offset + 1). \($0.element)" }
        if shown.count < titles.count { lines.append("… und \(titles.count - shown.count) weitere") }
        return lines.joined(separator: "\n")
    }

    /// Adds a page. The server moves documents between pages while they are loaded, so ids
    /// can arrive twice.
    public static func appending(_ page: [PaperlessDocument], to documents: [PaperlessDocument]) -> [PaperlessDocument] {
        let known = Set(documents.map { $0.id })
        return documents + page.filter { !known.contains($0.id) }
    }
}
