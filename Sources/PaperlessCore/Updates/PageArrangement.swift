import Foundation

/// The pages of a PDF as the user has arranged them: which original page stands where, how
/// it is turned, and where document splits occur. The PDF itself is only written when saved.
public struct PageArrangement: Equatable {
    public struct Page: Hashable {
        /// Position in the original file. Stays with the page when it is moved.
        public let id: Int
        public fileprivate(set) var rotation: Int
        /// When `true`, a document split occurs immediately after this page (ignored on the final page).
        public fileprivate(set) var splitAfter: Bool

        public init(id: Int, rotation: Int, splitAfter: Bool = false) {
            self.id = id
            self.rotation = rotation
            self.splitAfter = splitAfter
        }
    }

    public private(set) var pages: [Page]

    /// - Parameter rotations: Rotation of every page of the original file.
    public init(rotations: [Int]) {
        pages = rotations.enumerated().map { Page(id: $0.offset, rotation: $0.element) }
    }

    public init(pages: [Page]) {
        self.pages = pages
        normalizeTrailingSplit()
    }

    public mutating func rotate(_ indices: [Int], by degrees: Int) {
        for index in indices where pages.indices.contains(index) {
            pages[index].rotation = ((pages[index].rotation + degrees) % 360 + 360) % 360
        }
    }

    /// Moves pages one place to the front and returns where they are then.
    public mutating func moveLeft(_ indices: [Int]) -> [Int] {
        let sorted = indices.filter(pages.indices.contains).sorted()
        guard let first = sorted.first, first > 0 else { return sorted }
        for index in sorted { pages.swapAt(index, index - 1) }
        normalizeTrailingSplit()
        return sorted.map { $0 - 1 }
    }

    /// Moves pages one place to the back and returns where they are then.
    public mutating func moveRight(_ indices: [Int]) -> [Int] {
        let sorted = indices.filter(pages.indices.contains).sorted()
        guard let last = sorted.last, last < pages.count - 1 else { return sorted }
        for index in sorted.reversed() { pages.swapAt(index, index + 1) }
        normalizeTrailingSplit()
        return sorted.map { $0 + 1 }
    }

    /// Drag-and-drop reorder: moves the specified pages to insertion index `destination` (`0...pages.count`),
    /// preserving their relative order, and returns their resulting indices.
    @discardableResult
    public mutating func move(indices: [Int], toDestination destination: Int) -> [Int] {
        let uniqueSorted = Array(Set(indices.filter(pages.indices.contains))).sorted()
        guard !uniqueSorted.isEmpty else { return [] }
        let clampedDest = max(0, min(destination, pages.count))
        let movedSet = Set(uniqueSorted)
        let movedPages = uniqueSorted.map { pages[$0] }
        let removedBeforeDest = uniqueSorted.filter { $0 < clampedDest }.count
        let insertIndex = max(0, min(clampedDest - removedBeforeDest, pages.count - uniqueSorted.count))

        var remaining = pages.enumerated()
            .filter { !movedSet.contains($0.offset) }
            .map { $0.element }
        remaining.insert(contentsOf: movedPages, at: insertIndex)
        pages = remaining
        normalizeTrailingSplit()
        return Array(insertIndex..<(insertIndex + movedPages.count))
    }

    /// Removes pages and returns the page to select next. At least one page stays; otherwise
    /// nothing is removed and the result is nil.
    public mutating func delete(_ indices: [Int]) -> Int? {
        let removed = Set(indices.filter(pages.indices.contains))
        guard let first = removed.min(), pages.count > removed.count else { return nil }
        pages = pages.enumerated().filter { !removed.contains($0.offset) }.map { $0.element }
        normalizeTrailingSplit()
        return min(first, pages.count - 1)
    }

    /// Toggles a document split marker immediately after `index` (cannot split after the last page).
    @discardableResult
    public mutating func toggleSplit(after index: Int) -> Bool {
        guard pages.indices.contains(index), index < pages.count - 1 else { return false }
        pages[index].splitAfter.toggle()
        return pages[index].splitAfter
    }

    /// Whether a new document begins after every one of these pages (the last page cannot end one early).
    public func splitsAfterAll(_ indices: [Int]) -> Bool {
        let possible = indices.filter { $0 >= 0 && $0 < pages.count - 1 }
        return !possible.isEmpty && possible.allSatisfy { pages[$0].splitAfter }
    }

    /// Puts a split after every selected page, or takes them away if all are there. With all pages
    /// selected each page becomes a document of its own.
    public mutating func toggleSplits(after indices: [Int]) {
        let newValue = !splitsAfterAll(indices)
        for index in indices where index >= 0 && index < pages.count - 1 {
            pages[index].splitAfter = newValue
        }
    }

    /// Clears all split markers.
    public mutating func clearSplits() {
        for idx in pages.indices {
            pages[idx].splitAfter = false
        }
    }

    public var hasSplits: Bool {
        pages.dropLast().contains { $0.splitAfter }
    }

    /// Partitions `pages` into contiguous non-empty sub-documents according to `splitAfter` markers.
    public func splitParts() -> [[Page]] {
        guard !pages.isEmpty else { return [] }
        var parts: [[Page]] = []
        var current: [Page] = []
        for (idx, page) in pages.enumerated() {
            current.append(page)
            if page.splitAfter && idx < pages.count - 1 {
                parts.append(current)
                current = []
            }
        }
        if !current.isEmpty {
            parts.append(current)
        }
        return parts
    }

    public var splitPartCount: Int {
        splitParts().count
    }

    public var allIndices: [Int] {
        Array(pages.indices)
    }

    private mutating func normalizeTrailingSplit() {
        if !pages.isEmpty {
            pages[pages.count - 1].splitAfter = false
        }
    }
}
