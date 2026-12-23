import Foundation

/// The loaded part of a document list. Documents that an action is about to take away are left out
/// until the server has answered, whatever is loaded in the meantime, and can come back.
public struct LoadedDocuments<Scope: Hashable> {
    private struct Hiding {
        let ids: Set<Int>
        /// `nil` for every list.
        let scope: Scope?
    }

    /// Everything the server has listed, also what is hidden.
    private var all: [PaperlessDocument] = []
    private var serverCount = 0
    private var scope: Scope?
    private var hidings: [Int: Hiding] = [:]
    private var lastHiding = 0
    /// Documents were taken out here, so the pages of the server have moved up since.
    private var hasGap = false

    /// What is shown.
    public private(set) var documents: [PaperlessDocument] = []
    /// How many there are, including those that are not loaded.
    public private(set) var count = 0

    public init() {}

    public mutating func show(_ list: [PaperlessDocument], count: Int, in scope: Scope) {
        all = list
        serverCount = count
        self.scope = scope
        hasGap = false
        update()
    }

    public mutating func append(_ page: [PaperlessDocument], count: Int) {
        all = DocumentSelection.appending(page, to: all)
        serverCount = count
        hasGap = false
        update()
    }

    public mutating func replace(_ document: PaperlessDocument) {
        guard let index = all.firstIndex(where: { $0.id == document.id }) else { return }
        all[index] = document
        update()
    }

    public mutating func remove(_ ids: Set<Int>) {
        let remaining = all.filter { !ids.contains($0.id) }
        guard remaining.count != all.count else { return }
        serverCount = max(remaining.count, serverCount - (all.count - remaining.count))
        all = remaining
        hasGap = true
        update()
    }

    /// - Parameter scope: The only list they are missing from, or `nil` for every list.
    /// - Returns: The name of this change for `finishHiding`.
    public mutating func hide(_ ids: Set<Int>, onlyIn scope: Scope? = nil) -> Int {
        lastHiding += 1
        hidings[lastHiding] = Hiding(ids: ids, scope: scope)
        update()
        return lastHiding
    }

    /// - Parameter areGone: Whether the server has taken them away. Otherwise they are shown again.
    public mutating func finishHiding(_ name: Int, areGone: Bool) {
        guard let hiding = hidings.removeValue(forKey: name) else { return }
        if areGone, hiding.scope == nil || hiding.scope == scope { remove(hiding.ids) }
        update()
    }

    /// Late answers may still name an old change, so names are never used twice.
    public mutating func removeAll() {
        let used = lastHiding
        self = LoadedDocuments()
        lastHiding = used
    }

    /// The page that goes on where the list ends. After a gap that is one that was loaded already,
    /// for the documents that have moved up into it.
    public func nextPage(after current: Int, pageSize: Int) -> Int {
        hasGap ? min(current, all.count / pageSize) + 1 : current + 1
    }

    private mutating func update() {
        let hidden = hidings.values.filter { $0.scope == nil || $0.scope == scope }.reduce(into: Set<Int>()) { $0.formUnion($1.ids) }
        documents = hidden.isEmpty ? all : all.filter { !hidden.contains($0.id) }
        count = max(documents.count, serverCount - (all.count - documents.count))
    }
}
