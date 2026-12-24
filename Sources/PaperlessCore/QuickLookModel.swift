import Foundation

/// What Quick Look shows and what comes next, without its window.
public struct QuickLookModel: Equatable {
    public enum Scope: Equatable {
        /// One document. The arrow keys move through the list behind it.
        case marked
        /// Exactly the checked documents, in the order of the list.
        case checked
    }

    public enum Content: Equatable {
        case loading
        case file(URL)
        case failed(PaperlessAPIError)
    }

    /// Given out for every file that is asked for, so that one that comes too late is recognised, also if
    /// the window was closed and opened again in the meantime.
    public struct Request: Equatable {
        fileprivate let id = UUID()
    }

    public enum Change: Equatable {
        case none
        /// The same document, but there are others around it.
        case others
        case document
        /// Nothing is left to be shown.
        case closed
    }

    public enum KeyAction: Equatable {
        case close
        case step(forward: Bool)
        /// The grid or the list moves on as it always does.
        case moveInList
        /// What Return does in the grid or the list.
        case pressReturn
    }

    public private(set) var scope: Scope
    public private(set) var currentID: Int
    public private(set) var content = Content.loading
    private var checked: [Int]
    /// As last seen: it tells what follows a document that is gone.
    private var list: [Int]
    /// The only answer that is still of use.
    private var openRequest: Request?

    /// For the space bar: the checked documents, beginning with the marked one if it is one of them, or
    /// else the marked one alone. `nil` if there is nothing to look at.
    public init?(marked: Int?, list: [Int], checked: Set<Int>) {
        let chosen = list.filter { checked.contains($0) }
        if let first = chosen.first {
            scope = .checked
            currentID = chosen.first { $0 == marked } ?? first
        } else if let marked = marked, list.contains(marked) {
            scope = .marked
            currentID = marked
        } else {
            return nil
        }
        self.checked = chosen
        self.list = list
    }

    /// For the context menu: a document that is not checked is shown alone.
    public init?(clicked: Int, list: [Int], checked: Set<Int>) {
        self.init(marked: clicked, list: list, checked: checked.contains(clicked) ? checked : [])
    }

    /// The documents in the window.
    public var shownIDs: [Int] { scope == .checked ? checked : [currentID] }
    public var currentIndex: Int { shownIDs.firstIndex(of: currentID) ?? 0 }

    // MARK: - Moving on

    /// The user went to another document, in the grid, in the list or with the buttons of the window.
    /// - Returns: `false` if it is shown already or does not belong here.
    public mutating func move(to id: Int) -> Bool {
        guard id != currentID, (scope == .checked ? checked : list).contains(id) else { return false }
        show(id)
        return true
    }

    /// The next or the previous of the checked documents. `false` at the ends.
    public mutating func step(forward: Bool) -> Bool {
        let index = currentIndex + (forward ? 1 : -1)
        return shownIDs.indices.contains(index) && move(to: shownIDs[index])
    }

    /// The list has changed: documents were deleted, loaded or checked. In place of a document that is gone
    /// comes the one after it, or the one before it at the end.
    public mutating func update(list newList: [Int], checked newChecked: Set<Int>) -> Change {
        let formerIDs = shownIDs
        let order = scope == .checked ? checked : list
        let chosen = newList.filter { newChecked.contains($0) }
        if scope == .checked, chosen.isEmpty {
            // The selection has ended. Its documents are gone as well if they were deleted.
            guard newList.contains(currentID) else { return .closed }
            scope = .marked
        }
        guard let next = Self.survivor(of: currentID, in: order, left: Set(scope == .checked ? chosen : newList)) else {
            return .closed
        }
        list = newList
        checked = scope == .checked ? chosen : []
        guard next == currentID else {
            show(next)
            return .document
        }
        return shownIDs == formerIDs ? .none : .others
    }

    private static func survivor(of id: Int, in order: [Int], left: Set<Int>) -> Int? {
        if left.contains(id) { return id }
        guard let index = order.firstIndex(of: id) else { return nil }
        return order[index...].first { left.contains($0) } ?? order[..<index].last { left.contains($0) }
    }

    private mutating func show(_ id: Int) {
        currentID = id
        content = .loading
        openRequest = nil
    }

    // MARK: - File

    /// - Parameter keepingContent: What is shown stays until the new file is there.
    public mutating func startLoading(keepingContent: Bool = false) -> Request {
        let request = Request()
        openRequest = request
        if !keepingContent { content = .loading }
        return request
    }

    /// - Returns: `false` if nothing new is to be shown, for example because the user has moved on.
    public mutating func finishLoading(_ request: Request, with result: Result<URL, PaperlessAPIError>) -> Bool {
        guard request == openRequest else { return false }
        openRequest = nil
        switch result {
        case .success(let file):
            content = .file(file)
        case .failure(let error):
            // The former file is better than none.
            if case .file = content { return false }
            content = .failed(error)
        }
        return true
    }

    // MARK: - Keyboard

    /// What a key without modifiers does while the window is open. `nil`: nothing.
    public func action(forKey keyCode: UInt16) -> KeyAction? {
        switch keyCode {
        case 49, 53: return .close // Space, Esc
        case 36: return .pressReturn
        case 123, 126: return scope == .checked ? .step(forward: false) : .moveInList // left, up
        case 124, 125: return scope == .checked ? .step(forward: true) : .moveInList // right, down
        default: return nil
        }
    }
}
