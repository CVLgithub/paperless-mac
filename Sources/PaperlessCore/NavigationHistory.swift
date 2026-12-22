import Foundation

/// Bounded browser-like back/forward navigation history covering pages, filters, and open documents (T1).
public struct NavigationHistory<Entry: Equatable>: Equatable {
    public private(set) var entries: [Entry] = []
    public private(set) var index: Int = -1
    public let maxEntries: Int

    public init(maxEntries: Int = 100) {
        self.maxEntries = max(1, maxEntries)
    }

    public var current: Entry? {
        entries.indices.contains(index) ? entries[index] : nil
    }

    public var canGoBack: Bool {
        index > 0
    }

    public var canGoForward: Bool {
        index >= 0 && index + 1 < entries.count
    }

    public var peekBack: Entry? {
        canGoBack ? entries[index - 1] : nil
    }

    public var peekForward: Entry? {
        canGoForward ? entries[index + 1] : nil
    }

    /// Records a new state unless it matches the current entry. Drops any forward branch.
    @discardableResult
    public mutating func push(_ entry: Entry) -> Bool {
        if current == entry { return false }
        if index + 1 < entries.count {
            entries.removeSubrange((index + 1)...)
        }
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        index = entries.count - 1
        return true
    }

    /// Replaces the current entry in-place (or pushes if empty).
    @discardableResult
    public mutating func replaceCurrent(_ entry: Entry) -> Bool {
        guard entries.indices.contains(index) else { return push(entry) }
        if entries[index] == entry { return false }
        entries[index] = entry
        return true
    }

    /// Moves one step back and returns the target entry, or `nil` if already at the start.
    @discardableResult
    public mutating func goBack() -> Entry? {
        guard canGoBack else { return nil }
        index -= 1
        return entries[index]
    }

    /// Moves one step forward and returns the target entry, or `nil` if already at the end.
    @discardableResult
    public mutating func goForward() -> Entry? {
        guard canGoForward else { return nil }
        index += 1
        return entries[index]
    }

    /// Clears all history and optionally seeds a single initial entry.
    public mutating func reset(to entry: Entry? = nil) {
        entries.removeAll()
        index = -1
        if let entry = entry {
            entries.append(entry)
            index = 0
        }
    }
}
