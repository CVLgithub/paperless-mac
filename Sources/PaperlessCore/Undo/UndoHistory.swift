import Foundation

/// An action that can be taken back.
public struct UndoStep: Equatable {
    public enum Work: Equatable {
        case details([DocumentChange])
        /// With the events that had been chosen by hand, which the server forgets with the document.
        case trash([Int], events: [Int: Int?])
    }

    public enum State: Equatable {
        /// What it changes is still being looked up.
        case preparing
        /// Sent, but the server is not through.
        case running
        case done
        /// The server took too long to wait for it.
        case unconfirmed
    }

    public let id: Int
    /// For the menu, as in "In den Papierkorb".
    public let name: String
    public internal(set) var work: Work?
    public internal(set) var state = State.preparing

    public var documentIDs: Set<Int> {
        switch work {
        case .details(let changes)?: return Set(changes.map { $0.id })
        case .trash(let ids, _)?: return Set(ids)
        case nil: return []
        }
    }
}

/// The last actions, the newest at the end. They belong to one account.
public struct UndoHistory {
    public static let limit = 20

    public private(set) var steps: [UndoStep] = []
    private var lastID = 0

    public init() {}

    /// Notes an action as soon as it is asked for, so that the next undo is meant for it and for none before it.
    public mutating func begin(_ name: String) -> Int {
        lastID += 1
        steps.append(UndoStep(id: lastID, name: name, work: nil))
        return lastID
    }

    public func step(_ id: Int) -> UndoStep? { steps.first { $0.id == id } }

    /// - Parameter work: Nothing if it is only known when the server has answered.
    public mutating func sent(_ id: Int, _ work: UndoStep.Work?) {
        change(id) {
            $0.work = work ?? $0.work
            $0.state = .running
        }
    }

    public mutating func finish(_ id: Int, _ work: UndoStep.Work? = nil, isConfirmed: Bool = true) {
        change(id) {
            $0.work = work ?? $0.work
            $0.state = isConfirmed ? .done : .unconfirmed
        }
        if let index = steps.firstIndex(where: { $0.id == id }), steps[index].work == nil { steps.remove(at: index) }
        // An older one only has to go for one that can really be taken back.
        let ready = steps.filter { $0.state == .done || $0.state == .unconfirmed }
        let old = Set(ready.dropLast(Self.limit).map { $0.id })
        steps.removeAll { old.contains($0.id) }
    }

    /// Taken back, failed, or not to be taken back after all.
    @discardableResult
    public mutating func remove(_ id: Int) -> UndoStep? {
        steps.firstIndex { $0.id == id }.map { steps.remove(at: $0) }
    }

    /// Numbers are not used again: an answer for another account must not find a new step.
    public mutating func removeAll() { steps = [] }

    private mutating func change(_ id: Int, _ body: (inout UndoStep) -> Void) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        body(&steps[index])
    }
}

/// Own changes on their way. Whatever is read of the same details meanwhile may be from before or after them, so
/// it must not be taken for an old state.
public struct ChangesUnderWay {
    private enum Scope {
        /// Still being prepared, so the server knows nothing of it.
        case notSent
        case unknown
        case only([Int: Set<DocumentDetail>])
    }

    private struct Entry {
        let id: Int
        let documentIDs: Set<Int>
        var scope = Scope.notSent
        var end: Int?
    }

    private var entries: [Entry] = []
    private var clock = 0

    public init() {}

    /// - Returns: The moment to compare with later.
    public mutating func now() -> Int {
        clock += 1
        return clock
    }

    public mutating func start(_ documentIDs: Set<Int>) -> Int {
        clock += 1
        entries.append(Entry(id: clock, documentIDs: documentIDs))
        return clock
    }

    /// - Parameter changes: What will change, or nothing if that is not known.
    public mutating func send(_ id: Int, _ changes: [DocumentChange]?) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].scope = changes.map { .only(Dictionary($0.map { ($0.id, $0.details) }, uniquingKeysWith: { $0.union($1) })) }
            ?? .unknown
    }

    public mutating func finish(_ id: Int) {
        clock += 1
        if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].end = clock }
        // Nothing takes so long that more than these could still matter.
        let old = Set(entries.filter { $0.end != nil }.dropLast(200).map { $0.id })
        entries.removeAll { old.contains($0.id) }
    }

    /// Whether anything about these documents is on its way.
    public func isWorking(on documentIDs: Set<Int>) -> Bool {
        entries.contains { $0.end == nil && !$0.documentIDs.isDisjoint(with: documentIDs) }
    }

    /// Whether exactly these details may have been something else at the server when they were read.
    public func mayHaveDisturbed(_ changes: [DocumentChange], since moment: Int) -> Bool {
        entries.contains { entry in
            if let end = entry.end, end < moment { return false }
            return changes.contains { change in
                guard entry.documentIDs.contains(change.id) else { return false }
                switch entry.scope {
                case .notSent: return false
                case .unknown: return true
                case .only(let details): return !(details[change.id] ?? []).isDisjoint(with: change.details)
                }
            }
        }
    }
}
