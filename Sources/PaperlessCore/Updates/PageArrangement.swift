import Foundation

/// The pages of a PDF as the user has arranged them: which original page stands where and how
/// it is turned. The PDF itself is only changed when it is saved.
public struct PageArrangement: Equatable {
    public struct Page: Hashable {
        /// Position in the original file. Stays with the page when it is moved.
        public let id: Int
        public fileprivate(set) var rotation: Int

        public init(id: Int, rotation: Int) {
            self.id = id
            self.rotation = rotation
        }
    }

    public private(set) var pages: [Page]

    /// - Parameter rotations: Rotation of every page of the original file.
    public init(rotations: [Int]) {
        pages = rotations.enumerated().map { Page(id: $0.offset, rotation: $0.element) }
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
        return sorted.map { $0 - 1 }
    }

    /// Moves pages one place to the back and returns where they are then.
    public mutating func moveRight(_ indices: [Int]) -> [Int] {
        let sorted = indices.filter(pages.indices.contains).sorted()
        guard let last = sorted.last, last < pages.count - 1 else { return sorted }
        for index in sorted.reversed() { pages.swapAt(index, index + 1) }
        return sorted.map { $0 + 1 }
    }

    /// Removes pages and returns the page to select next. At least one page stays; otherwise
    /// nothing is removed and the result is nil.
    public mutating func delete(_ indices: [Int]) -> Int? {
        let removed = Set(indices.filter(pages.indices.contains))
        guard let first = removed.min(), pages.count > removed.count else { return nil }
        pages = pages.enumerated().filter { !removed.contains($0.offset) }.map { $0.element }
        return min(first, pages.count - 1)
    }
}
