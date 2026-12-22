import XCTest
@testable import PaperlessCore

final class RowDifferenceTests: XCTestCase {
    /// What a table does: removes by old positions, then inserts at the new ones.
    private func apply(_ difference: RowDifference, from old: [String], to new: [String]) -> [String] {
        var rows = old
        for index in difference.removed.reversed() { rows.remove(at: index) }
        for index in difference.inserted { rows.insert(new[index], at: index) }
        return rows
    }

    func testOpeningAndClosingASection() throws {
        let closed = ["home", "tags", "types", "trash"]
        let open = ["home", "tags", "a", "b", "types", "trash"]

        let opening = try XCTUnwrap(RowDifference(from: closed, to: open))
        XCTAssertEqual(opening.removed, [])
        XCTAssertEqual(opening.inserted, [2, 3])
        XCTAssertEqual(apply(opening, from: closed, to: open), open)

        let closing = try XCTUnwrap(RowDifference(from: open, to: closed))
        XCTAssertEqual(closing.removed, [2, 3])
        XCTAssertEqual(closing.inserted, [])
        XCTAssertEqual(apply(closing, from: open, to: closed), closed)
    }

    func testRowsComeAndGoAtOnce() throws {
        let old = ["a", "b", "c", "d"], new = ["x", "b", "d", "y"]
        let difference = try XCTUnwrap(RowDifference(from: old, to: new))
        XCTAssertEqual(difference.count, 4)
        XCTAssertEqual(apply(difference, from: old, to: new), new)
    }

    func testEmptyLists() throws {
        XCTAssertTrue(try XCTUnwrap(RowDifference(from: ["a"], to: ["a"])).isEmpty)
        XCTAssertEqual(try XCTUnwrap(RowDifference(from: [String](), to: ["a"])).inserted, [0])
        XCTAssertEqual(try XCTUnwrap(RowDifference(from: ["a"], to: [String]())).removed, [0])
    }

    func testMovedOrRepeatedRowsHaveNoDifference() {
        XCTAssertNil(RowDifference(from: ["a", "b"], to: ["b", "a"]))
        XCTAssertNil(RowDifference(from: ["a", "a"], to: ["a"]))
        XCTAssertNil(RowDifference(from: ["a"], to: ["a", "a"]))
    }
}
