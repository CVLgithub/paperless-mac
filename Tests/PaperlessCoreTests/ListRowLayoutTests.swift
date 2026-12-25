import CoreGraphics
import XCTest
@testable import PaperlessCore

final class ListRowLayoutTests: XCTestCase {
    func testFullWidthUsesAllFixedColumnsAndProportionalSplit() {
        // 1320 window - 232 sidebar - 24 shellGap - 40 list margins = 1024 row width
        let layout = ListRowLayout.compute(rowWidth: 1024)

        XCTAssertEqual(layout.check.x, 10)
        XCTAssertEqual(layout.check.width, 20)
        XCTAssertEqual(layout.thumb.x, 42)
        XCTAssertEqual(layout.thumb.width, 34)
        XCTAssertEqual(layout.type?.width, 116)
        XCTAssertEqual(layout.pages?.width, 50)
        XCTAssertEqual(layout.date.width, 96)
        XCTAssertEqual(layout.eye.width, 30)
        XCTAssertNotNil(layout.tags)
        XCTAssertEqual(layout.gap, 12)
        XCTAssertGreaterThanOrEqual(layout.title.width, 220)
        XCTAssertGreaterThan(layout.title.width, layout.tags!.width)
        XCTAssertEqual(layout.eye.maxX, 1024 - 14, accuracy: 1.0)
    }

    func testProgressiveDroppingFromTagsToPagesToType() {
        // Medium width (1060 window -> ~764 row width): keeps Type & Pages, compacts Tags
        let medium = ListRowLayout.compute(rowWidth: 764)
        XCTAssertNotNil(medium.tags)
        XCTAssertNotNil(medium.type)
        XCTAssertNotNil(medium.pages)
        XCTAssertGreaterThanOrEqual(medium.title.width, 220)

        // Narrower width (~700): drops Pages first, keeps Type and compact Tags
        let noPages = ListRowLayout.compute(rowWidth: 700)
        XCTAssertNotNil(noPages.tags)
        XCTAssertNotNil(noPages.type)
        XCTAssertNil(noPages.pages)
        XCTAssertGreaterThanOrEqual(noPages.title.width, 220)

        // 960x620 minimum window (960 - 232 - 24 - 40 = 664 row width): drops Type & Pages, title >= 220
        let minimum = ListRowLayout.compute(rowWidth: 664)
        XCTAssertNotNil(minimum.tags)
        XCTAssertNil(minimum.type)
        XCTAssertNil(minimum.pages)
        XCTAssertGreaterThanOrEqual(minimum.title.width, 220)
        XCTAssertEqual(minimum.eye.maxX, 664 - 14, accuracy: 1.0)
    }

    func testFitTagsTruncatesOverflowToPlusN() {
        let overflow: (Int) -> CGFloat = { _ in 34 }

        // All fit
        let all = ListRowLayout.fitTags(widths: [70, 65], availableWidth: 160, gap: 5, overflowPillWidth: overflow)
        XCTAssertEqual(all, ListRowLayout.TagFitResult(visibleCount: 2, overflowCount: 0))

        // First tag + "+2" fits (70 + 5 + 34 = 109 <= 120), second does not
        let partial = ListRowLayout.fitTags(widths: [70, 65, 55], availableWidth: 120, gap: 5, overflowPillWidth: overflow)
        XCTAssertEqual(partial, ListRowLayout.TagFitResult(visibleCount: 1, overflowCount: 2))

        // Too narrow for even first tag: collapses all into "+3"
        let compact = ListRowLayout.fitTags(widths: [80, 70, 60], availableWidth: 58, gap: 5, overflowPillWidth: overflow)
        XCTAssertEqual(compact, ListRowLayout.TagFitResult(visibleCount: 0, overflowCount: 3))
    }

    func testGroupPositionsForSingleAndMultipleRows() {
        XCTAssertEqual(RowGroupPosition.forIndex(0, count: 1), .single)
        XCTAssertEqual(RowGroupPosition.forIndex(0, count: 2), .first)
        XCTAssertEqual(RowGroupPosition.forIndex(1, count: 2), .last)
        XCTAssertEqual(RowGroupPosition.forIndex(0, count: 4), .first)
        XCTAssertEqual(RowGroupPosition.forIndex(1, count: 4), .middle)
        XCTAssertEqual(RowGroupPosition.forIndex(2, count: 4), .middle)
        XCTAssertEqual(RowGroupPosition.forIndex(3, count: 4), .last)
    }
}
