import XCTest
@testable import PaperlessCore

final class QuickFilterTests: XCTestCase {
    func testClickingTheOnlyActiveFilterExcludesItAndThenResets() {
        var filter = QuickFilter()
        filter.click(1)
        XCTAssertEqual(filter, QuickFilter(selected: [1]))
        filter.click(1)
        XCTAssertEqual(filter, QuickFilter(excluded: [1]))
        filter.click(1)
        XCTAssertTrue(filter.isEmpty)
    }

    func testSeveralActiveFiltersAreRemovedOneByOneBeforeTheLastIsExcluded() {
        var filter = QuickFilter()
        filter.click(1)
        filter.click(2)
        XCTAssertEqual(filter, QuickFilter(selected: [1, 2]))
        filter.click(1)
        XCTAssertEqual(filter, QuickFilter(selected: [2]))
        filter.click(2)
        XCTAssertEqual(filter, QuickFilter(excluded: [2]))
    }

    func testWhileOnlyExcludingEveryClickExcludes() {
        var filter = QuickFilter(excluded: [1])
        filter.click(2)
        XCTAssertEqual(filter, QuickFilter(excluded: [1, 2]))
        filter.click(1)
        XCTAssertEqual(filter, QuickFilter(excluded: [2]))
        filter.click(2)
        XCTAssertTrue(filter.isEmpty)
        filter.click(3)
        XCTAssertEqual(filter, QuickFilter(selected: [3]), "Without exclusions a click filters again")
    }

    func testExcludingDropsActiveFiltersOfTheRow() {
        var filter = QuickFilter(selected: [1, 2])
        filter.toggleExclusion(of: 3)
        XCTAssertEqual(filter, QuickFilter(excluded: [3]))

        filter = QuickFilter(selected: [1, 2])
        filter.toggleExclusion(of: 1)
        XCTAssertEqual(filter, QuickFilter(excluded: [1]))
        filter.toggleExclusion(of: 1)
        XCTAssertTrue(filter.isEmpty)
    }

    func testFilteringNeverMixesWithExclusions() {
        var filter = QuickFilter(selected: [1], excluded: [2])
        filter.click(3)
        XCTAssertEqual(filter, QuickFilter(selected: [1, 3]))

        filter = QuickFilter(selected: [1], excluded: [2])
        filter.click(2)
        XCTAssertTrue(filter.isEmpty)
    }

    func testStateAndHintFollowTheNextClick() {
        XCTAssertEqual(QuickFilter().hint(for: 1), "Klick: filtern · Rechtsklick: ausblenden")

        let one = QuickFilter(selected: [1])
        XCTAssertEqual(one.state(of: 1), .active)
        XCTAssertEqual(one.state(of: 2), .normal)
        XCTAssertEqual(one.hint(for: 1), "Gefiltert · Klick: ausblenden")
        XCTAssertEqual(one.hint(for: 2), "Klick: filtern · Rechtsklick: ausblenden")

        let two = QuickFilter(selected: [1, 2])
        XCTAssertEqual(two.hint(for: 1), "Gefiltert · Klick: entfernen · Rechtsklick: ausblenden")

        let excluding = QuickFilter(excluded: [1])
        XCTAssertEqual(excluding.state(of: 1), .excluded)
        XCTAssertEqual(excluding.hint(for: 1), "Ausgeblendet · Klick: zurücksetzen")
        XCTAssertEqual(excluding.hint(for: 2), "Klick: ausblenden")
    }

    func testClearEmptiesBothSides() {
        var filter = QuickFilter(selected: [1], excluded: [2])
        filter.clear()
        XCTAssertTrue(filter.isEmpty)
    }
}
