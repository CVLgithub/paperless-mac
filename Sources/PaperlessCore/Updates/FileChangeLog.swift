/// Which documents have got another file while something was made from the former one. Their originals must
/// not be deleted then: the newer file would exist nowhere else.
public struct FileChangeLog {
    /// How far the files were when something was made from them.
    public struct Mark: Equatable {
        fileprivate let counts: [Int: Int]
    }

    private var counts: [Int: Int] = [:]
    private var expected: [Int: Int] = [:]

    public init() {}

    /// A new file is on its way to the server or still processed there. Each call needs an `ended`.
    public mutating func began(_ id: Int) {
        expected[id, default: 0] += 1
    }

    public mutating func ended(_ id: Int) {
        guard let count = expected[id] else { return }
        expected[id] = count > 1 ? count - 1 : nil
    }

    /// The document has another file now.
    public mutating func changed(_ id: Int) {
        counts[id, default: 0] += 1
    }

    public func mark(of ids: [Int]) -> Mark {
        Mark(counts: Dictionary(ids.map { ($0, counts[$0] ?? 0) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Whether the document has got another file since then, or will get one.
    public func hasNewerFile(_ id: Int, since mark: Mark) -> Bool {
        expected[id] != nil || counts[id] ?? 0 != mark.counts[id] ?? 0
    }
}
