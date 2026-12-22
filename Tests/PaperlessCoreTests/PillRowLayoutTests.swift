import XCTest
@testable import PaperlessCore

final class PillRowLayoutTests: XCTestCase {
    func testAllPillsFitOnOneRowWithoutExpandButton() {
        let layout = PillRowLayout.compute(
            widths: [100, 80, 90],
            availableWidth: 300,
            isExpanded: false
        )
        XCTAssertFalse(layout.hasOverflow)
        XCTAssertEqual(layout.firstRowCount, 3)
        XCTAssertEqual(layout.frames.count, 3)
        XCTAssertTrue(layout.hiddenRange.isEmpty)
        XCTAssertEqual(layout.height, 29)
        XCTAssertEqual(layout.frames[0], CGRect(x: 0, y: 0, width: 100, height: 29))
        XCTAssertEqual(layout.frames[1], CGRect(x: 107, y: 0, width: 80, height: 29))
        XCTAssertEqual(layout.frames[2], CGRect(x: 194, y: 0, width: 90, height: 29))
    }

    func testCollapsedOverflowShowsOnlyCompletePillsAndReservesExpandButton() {
        // Total 3*100 + 2*7 = 314 > 280. Usable = 280 - 29 - 8 = 243.
        // Two 100-pt pills take 207 <= 243; third would take 314 > 243 -> hidden!
        let layout = PillRowLayout.compute(
            widths: [100, 100, 100, 80],
            availableWidth: 280,
            isExpanded: false
        )
        XCTAssertTrue(layout.hasOverflow)
        XCTAssertEqual(layout.firstRowCount, 2)
        XCTAssertEqual(layout.frames.count, 2)
        XCTAssertEqual(layout.hiddenRange, 2..<4)
        XCTAssertEqual(layout.height, 29)
        XCTAssertLessThanOrEqual(layout.frames.last!.maxX, 280 - 29 - 8)
    }

    func testExpandedWrapsIntoMultipleRowsAndClearsHiddenRange() {
        let layout = PillRowLayout.compute(
            widths: [100, 100, 100, 80],
            availableWidth: 280,
            isExpanded: true
        )
        XCTAssertTrue(layout.hasOverflow)
        XCTAssertEqual(layout.firstRowCount, 2)
        XCTAssertEqual(layout.frames.count, 4)
        XCTAssertTrue(layout.hiddenRange.isEmpty)
        XCTAssertEqual(layout.height, 29 + 7 + 29)
        XCTAssertEqual(layout.frames[2].origin, CGPoint(x: 0, y: 36))
        XCTAssertEqual(layout.frames[3].origin, CGPoint(x: 107, y: 36))
    }

    func testVeryLongFirstPillNeverProducesZeroVisiblePills() {
        let layout = PillRowLayout.compute(
            widths: [500, 80],
            availableWidth: 240,
            isExpanded: false
        )
        XCTAssertTrue(layout.hasOverflow)
        XCTAssertEqual(layout.firstRowCount, 1)
        XCTAssertEqual(layout.frames.count, 1)
        XCTAssertEqual(layout.frames[0].width, 240 - 29 - 8)
        XCTAssertEqual(layout.hiddenRange, 1..<2)
    }
}
