import Foundation

/// Where reading a document stopped. Pages count from 1.
public struct ReadingMark: Equatable {
    public let documentID: Int
    public let page: Int
    public let pageCount: Int
    /// When it was opened last, or nothing if it is not in the list of opened documents any more.
    public let openedAt: Date?

    public init(documentID: Int, page: Int, pageCount: Int, openedAt: Date?) {
        self.documentID = documentID
        self.pageCount = max(1, pageCount)
        self.page = min(max(1, page), self.pageCount)
        self.openedAt = openedAt
    }

    /// Whoever stopped on the first or on the last page begins at the front again.
    public var isStarted: Bool { page > 1 && page < pageCount }

    /// "Seite 12 von 48" for a document that is not read to its end.
    public var progressText: String? { isStarted ? "Seite \(page) von \(pageCount)" : nil }

    /// Where to go on, or nothing for the front. A new version can have fewer pages.
    public func startPage(of newCount: Int) -> Int? {
        let start = min(page, newCount)
        return isStarted && start > 1 ? start : nil
    }

    fileprivate var stored: [Int] {
        [documentID, page, pageCount, openedAt.map { Int($0.timeIntervalSince1970) } ?? 0]
    }

    fileprivate init?(stored: [Int]) {
        guard stored.count == 4, stored[0] > 0 else { return nil }
        self.init(
            documentID: stored[0], page: stored[1], pageCount: stored[2],
            openedAt: stored[3] > 0 ? Date(timeIntervalSince1970: TimeInterval(stored[3])) : nil
        )
    }
}

/// The marks of one account, the document opened last first.
public struct ReadingHistory: Equatable {
    /// The ones not opened for the longest time go first.
    public static let limit = 500
    /// Documents in "Zuletzt geöffnet".
    public static let recentLimit = 8

    public private(set) var marks: [ReadingMark] = []

    public init() {}

    public func mark(for documentID: Int) -> ReadingMark? {
        marks.first { $0.documentID == documentID }
    }

    /// The document is on screen, at this page.
    public mutating func open(_ documentID: Int, page: Int, pageCount: Int, at date: Date) {
        marks.removeAll { $0.documentID == documentID }
        marks.insert(ReadingMark(documentID: documentID, page: page, pageCount: pageCount, openedAt: date), at: 0)
        if marks.count > Self.limit { marks.removeLast(marks.count - Self.limit) }
    }

    /// Reading goes on; the order stays. Returns `false` if nothing is new.
    public mutating func read(_ documentID: Int, page: Int, pageCount: Int) -> Bool {
        guard let index = marks.firstIndex(where: { $0.documentID == documentID }) else {
            // Its mark had to go while it was open.
            marks.insert(ReadingMark(documentID: documentID, page: page, pageCount: pageCount, openedAt: nil), at: 0)
            if marks.count > Self.limit { marks.removeLast() }
            return true
        }
        let new = ReadingMark(documentID: documentID, page: page, pageCount: pageCount, openedAt: marks[index].openedAt)
        guard new != marks[index] else { return false }
        marks[index] = new
        return true
    }

    /// Opened documents, the last one first.
    public var recentIDs: [Int] { marks.filter { $0.openedAt != nil }.map { $0.documentID } }

    /// Takes documents out of the list. The pages where reading stopped stay.
    public mutating func removeFromList(_ isGone: (Int) -> Bool) {
        marks = marks.compactMap { mark in
            guard mark.openedAt != nil, isGone(mark.documentID) else { return mark }
            guard mark.isStarted else { return nil }
            return ReadingMark(documentID: mark.documentID, page: mark.page, pageCount: mark.pageCount, openedAt: nil)
        }
    }

    // MARK: - Storage

    /// Only numbers, no titles: number of the document, page, pages, time.
    public var stored: [[Int]] { marks.map { $0.stored } }

    public init(stored: [[Int]]) {
        var known = Set<Int>()
        marks = Array(stored.compactMap(ReadingMark.init(stored:)).filter { known.insert($0.documentID).inserted }.prefix(Self.limit))
    }
}

/// Whose marks these are.
public enum ReadingAccount: Equatable {
    /// Nobody is signed in: nothing is noted.
    case nobody
    /// Lives as long as the demo is open.
    case demo
    case user(String)
}

/// Keeps the marks of the current account. Turning pages changes them in memory at once and on disk a
/// moment later, many pages together. Use it from the main thread only.
public final class ReadingMemory {
    static let keyPrefix = "de.cvl.paperless-mac.reading"
    public static let saveDelay: TimeInterval = 2

    private let defaults: UserDefaults
    private let schedule: (@escaping () -> Void) -> Void
    private var account = ReadingAccount.nobody
    private var isUnsaved = false
    private var isSaveScheduled = false
    /// Changes with the account; what belongs to a former one is not noted any more.
    fileprivate private(set) var turn = 0
    public private(set) var history = ReadingHistory()
    /// Runs after every change, also after turning a page.
    public var onChange: (() -> Void)?

    /// - Parameter schedule: Runs the block after `saveDelay`.
    public init(
        defaults: UserDefaults = .standard,
        schedule: @escaping (@escaping () -> Void) -> Void = { block in
            DispatchQueue.main.asyncAfter(deadline: .now() + ReadingMemory.saveDelay, execute: block)
        }
    ) {
        self.defaults = defaults
        self.schedule = schedule
    }

    /// Does nothing if the account is still the same.
    public func select(_ new: ReadingAccount) {
        guard new != account else { return }
        save()
        account = new
        turn += 1
        history = ReadingHistory()
        if case .user(let name) = new {
            history = ReadingHistory(stored: defaults.array(forKey: Self.key(for: name)) as? [[Int]] ?? [])
        }
    }

    /// The document is about to be shown. `nil` if nobody is there to remember it for.
    public func bookmark(for documentID: Int) -> ReadingBookmark? {
        account == .nobody ? nil : ReadingBookmark(documentID: documentID, memory: self)
    }

    public func clearList() { removeFromList { _ in true } }

    /// They are deleted, or this account may not see them any more.
    public func removeFromList(_ ids: Set<Int>) {
        if !ids.isEmpty { removeFromList { ids.contains($0) } }
    }

    private func removeFromList(_ isGone: (Int) -> Bool) {
        let old = history
        history.removeFromList(isGone)
        if history != old { changed() }
    }

    /// Signing out leaves nothing behind.
    public func forget(accounts: Set<String>) {
        accounts.forEach { defaults.removeObject(forKey: Self.key(for: $0)) }
        guard case .user(let name) = account, accounts.contains(name) else { return }
        isUnsaved = false
        account = .nobody
        turn += 1
        history = ReadingHistory()
    }

    /// Writes what is still waiting, for example before the app ends.
    public func save() {
        guard isUnsaved else { return }
        isUnsaved = false
        if case .user(let name) = account { defaults.set(history.stored, forKey: Self.key(for: name)) }
    }

    fileprivate func open(_ documentID: Int, page: Int, pageCount: Int) {
        history.open(documentID, page: page, pageCount: pageCount, at: Date())
        changed()
    }

    fileprivate func read(_ documentID: Int, page: Int, pageCount: Int) {
        if history.read(documentID, page: page, pageCount: pageCount) { changed() }
    }

    private func changed() {
        defer { onChange?() }
        guard case .user = account else { return }
        isUnsaved = true
        guard !isSaveScheduled else { return }
        isSaveScheduled = true
        schedule { [weak self] in
            self?.isSaveScheduled = false
            self?.save()
        }
    }

    private static func key(for account: String) -> String { "\(keyPrefix).\(account)" }
}

/// Belongs to one open document. After a change of the account it does nothing any more, so a page
/// turned too late never ends up with somebody else.
public final class ReadingBookmark {
    public let documentID: Int
    private weak var memory: ReadingMemory?
    private let turn: Int
    private var seen: (page: Int, count: Int)?

    fileprivate init(documentID: Int, memory: ReadingMemory) {
        self.documentID = documentID
        self.memory = memory
        turn = memory.turn
    }

    private var current: ReadingMemory? { memory?.turn == turn ? memory : nil }

    /// Reading stopped somewhere in the middle, so it will not begin at the front.
    public var isStarted: Bool { current?.history.mark(for: documentID)?.isStarted == true }

    /// Where to go on, or nothing for the front.
    public func startPage(of pageCount: Int) -> Int? {
        current?.history.mark(for: documentID)?.startPage(of: pageCount)
    }

    /// The document is on screen now.
    public func open(page: Int = 1, of pageCount: Int = 1) {
        seen = (page, pageCount)
        current?.open(documentID, page: page, pageCount: pageCount)
    }

    /// The view came to this page by itself. It counts when somebody turns away from it: PDFKit names the
    /// page in the middle, so with low pages every opening would otherwise move the mark one further.
    public func arrive(at page: Int, of pageCount: Int) { seen = (page, pageCount) }

    /// The same page once more is nothing new. Another window may be further by now.
    public func read(page: Int, of pageCount: Int) {
        if let seen = seen, seen == (page, pageCount) { return }
        seen = (page, pageCount)
        current?.read(documentID, page: page, pageCount: pageCount)
    }
}
