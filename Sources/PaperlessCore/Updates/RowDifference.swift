import Foundation

/// Which rows of a list went and which came, so that a table can move the rows in between
/// instead of loading everything again.
public struct RowDifference: Equatable {
    /// Positions in the old list.
    public let removed: IndexSet
    /// Positions in the new list.
    public let inserted: IndexSet

    public var isEmpty: Bool { removed.isEmpty && inserted.isEmpty }
    public var count: Int { removed.count + inserted.count }

    /// `nil` if rows changed places or a key is there twice: then the list has to be loaded again.
    public init?<Key: Hashable>(from old: [Key], to new: [Key]) {
        let oldKeys = Set(old), newKeys = Set(new)
        guard oldKeys.count == old.count, newKeys.count == new.count,
              old.filter(newKeys.contains) == new.filter(oldKeys.contains) else { return nil }
        removed = IndexSet(old.indices.filter { !newKeys.contains(old[$0]) })
        inserted = IndexSet(new.indices.filter { !oldKeys.contains(new[$0]) })
    }
}
