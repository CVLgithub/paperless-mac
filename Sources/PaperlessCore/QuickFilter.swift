import Foundation

/// One row of filter pills. Either some entries are shown or some are left out, with the same
/// rules as in the web interface.
public struct QuickFilter: Equatable {
    public enum PillState: Equatable {
        case normal
        case active
        case excluded
    }

    public private(set) var selected: Set<Int>
    public private(set) var excluded: Set<Int>

    public init(selected: Set<Int> = [], excluded: Set<Int> = []) {
        self.selected = selected
        self.excluded = excluded
    }

    public var isEmpty: Bool { selected.isEmpty && excluded.isEmpty }

    /// While entries are only left out, a click leaves out one more.
    private var onlyExcludes: Bool { selected.isEmpty && !excluded.isEmpty }

    public func state(of id: Int) -> PillState {
        if excluded.contains(id) { return .excluded }
        return selected.contains(id) ? .active : .normal
    }

    /// A plain click: filter, then leave out, then back to normal.
    public mutating func click(_ id: Int) {
        if excluded.contains(id) || onlyExcludes || selected == [id] {
            toggleExclusion(of: id)
        } else if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
            excluded.removeAll()
        }
    }

    /// A click with the right button or with the option key.
    public mutating func toggleExclusion(of id: Int) {
        selected.removeAll()
        if excluded.contains(id) {
            excluded.remove(id)
        } else {
            excluded.insert(id)
        }
    }

    public mutating func clear() {
        selected.removeAll()
        excluded.removeAll()
    }

    /// What the next click does.
    public func hint(for id: Int) -> String {
        if excluded.contains(id) { return "Ausgeblendet · Klick: zurücksetzen" }
        if onlyExcludes { return "Klick: ausblenden" }
        if selected == [id] { return "Gefiltert · Klick: ausblenden" }
        if selected.contains(id) { return "Gefiltert · Klick: entfernen · Rechtsklick: ausblenden" }
        return "Klick: filtern · Rechtsklick: ausblenden"
    }
}
