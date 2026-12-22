import Foundation

/// Which views of a list can stay when its rows change. A view stays if there is a row with the
/// same content; a row that only changed in place is told apart from a new one, so that the
/// keyboard focus can move from the old view to the new one.
public struct KeyedRowPlan: Equatable {
    public enum Source: Equatable {
        /// The view of a former row, by its position.
        case kept(Int)
        /// A new view; the former one with the same key goes, if there was one.
        case built(replacing: Int?)
    }

    /// One entry for every new row.
    public let sources: [Source]
    /// Positions of the former rows whose views go.
    public let removed: [Int]

    public init<Row: Equatable, Key: Hashable>(from old: [Row], to new: [Row], key: (Row) -> Key) {
        var places: [Key: [Int]] = [:]
        for (index, row) in old.enumerated().reversed() { places[key(row), default: []].append(index) }
        var kept = Set<Int>()
        sources = new.map { row in
            guard let place = places[key(row)]?.popLast() else { return .built(replacing: nil) }
            guard old[place] == row else { return .built(replacing: place) }
            kept.insert(place)
            return .kept(place)
        }
        removed = old.indices.filter { !kept.contains($0) }
    }
}
