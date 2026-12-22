import XCTest
@testable import PaperlessCore

final class FilterCardTests: XCTestCase {
    // MARK: Kind of search

    func testEveryKindOfSearchHasItsRule() {
        XCTAssertNil(DocumentSearchKind.title.rule(for: "  "))
        let expected: [DocumentSearchKind: Int] = [
            .titleContent: FilterRuleID.simpleText,
            .title: FilterRuleID.simpleTitle,
            .mimeType: FilterRuleID.mimeType,
            .fulltext: FilterRuleID.fulltextQuery,
            // These have no use for a text, so a search from the top bar stays an ordinary one.
            .asn: FilterRuleID.simpleText,
            .duplicates: FilterRuleID.simpleText
        ]
        for kind in DocumentSearchKind.allCases {
            XCTAssertEqual(kind.rule(for: " Rechnung "), FilterRule(ruleType: expected[kind] ?? 0, value: "Rechnung"))
        }
    }

    func testOwnerRules() {
        XCTAssertNil(OwnerFilter.everyone.rule)
        XCTAssertEqual(OwnerFilter.mine(3).rule, FilterRule(ruleType: FilterRuleID.owner, value: "3"))
        XCTAssertEqual(OwnerFilter.sharedWithMe(3).rule, FilterRule(ruleType: FilterRuleID.ownerDoesNotInclude, value: "3"))
        XCTAssertEqual(OwnerFilter.unowned.rule, FilterRule(ruleType: FilterRuleID.ownerIsNull, value: "true"))
        XCTAssertEqual(Set(OwnerFilter.all(user: 1).map { $0.title }).count, 5)
    }

    func testOwnerIsPartOfTheFilter() {
        var filter = AdvancedFilterState()
        XCTAssertTrue(filter.isEmpty)
        filter.owner = .mine(7)
        XCTAssertFalse(filter.isEmpty)
        XCTAssertTrue(filter.toFilterRules().contains(FilterRule(ruleType: FilterRuleID.owner, value: "7")))
    }

    func testDemoFollowsTheKindOfSearch() {
        let store = DemoStore()
        func count(_ text: String, _ kind: DocumentSearchKind) -> Int {
            store.filterDocuments(searchText: text, advancedFilter: AdvancedFilterState(searchKind: kind)).count
        }
        // A word of the contents that is in no title.
        XCTAssertGreaterThan(count("Chargennummer", .titleContent), 0)
        XCTAssertEqual(count("Chargennummer", .title), 0)
        XCTAssertGreaterThan(count("application/pdf", .mimeType), 0)
        XCTAssertEqual(count("image/heic", .mimeType), 0)
    }

    // MARK: Lists

    func testTagsAreLookedForOrLeftOut() {
        var filter = AdvancedFilterState()
        filter.toggleTag(1, exclude: false, matchesAny: false)
        filter.toggleTag(2, exclude: false, matchesAny: false)
        XCTAssertEqual(filter.tagsAll, [1, 2])
        XCTAssertEqual(filter.tagState(of: 1), .active)

        filter.toggleTag(1, exclude: true, matchesAny: false)
        XCTAssertEqual(filter.tagsAll, [2])
        XCTAssertEqual(filter.tagsNone, [1])
        XCTAssertEqual(filter.tagState(of: 1), .excluded)
        XCTAssertEqual(filter.tagCount, 2)

        // One of them is enough: the picked ones move, the excluded ones stay.
        filter.setTagsMatchAny(true)
        XCTAssertEqual(filter.tagsAll, [])
        XCTAssertEqual(filter.tagsAny, [2])
        XCTAssertEqual(filter.tagsNone, [1])

        filter.toggleTag(1, exclude: true, matchesAny: true)
        filter.toggleTag(2, exclude: false, matchesAny: true)
        XCTAssertTrue(filter.isEmpty)
    }

    func testStoragePathsAndFieldsToggle() {
        var filter = AdvancedFilterState()
        filter.toggleStoragePath(4, exclude: true)
        XCTAssertEqual(filter.storagePathState(of: 4), .excluded)
        // A plain click on something left out makes it normal again.
        filter.toggleStoragePath(4, exclude: false)
        XCTAssertEqual(filter.storagePathState(of: 4), .normal)
        filter.toggleCustomField(9)
        XCTAssertEqual(filter.customFieldState(of: 9), .active)
        filter.toggleCustomField(9)
        XCTAssertTrue(filter.isEmpty)
    }

    // MARK: Archive number and dates

    func testArchiveNumberWaitsForItsNumber() {
        var filter = AdvancedFilterState()
        filter.setASN(.greater, number: nil)
        XCTAssertTrue(filter.isEmpty)
        filter.setASN(.greater, number: 100)
        XCTAssertEqual(filter.asnComparison, .greater)
        XCTAssertEqual(filter.asnNumber, 100)
        filter.setASN(.isMissing, number: 100)
        XCTAssertNil(filter.asnNumber)
        XCTAssertEqual(filter.asnComparison, .isMissing)
        XCTAssertEqual(filter.asnIsNull, true)
        filter.setASN(nil, number: 5)
        XCTAssertTrue(filter.isEmpty)
    }

    func testDateRanges() throws {
        let today = try XCTUnwrap(StudiumLogic.parseDateKey("2026-03-05"))
        XCTAssertEqual(DateRangePreset.last7Days.range(today: today).from, "2026-02-26")
        XCTAssertEqual(DateRangePreset.last30Days.range(today: today).from, "2026-02-03")
        XCTAssertEqual(DateRangePreset.thisYear.range(today: today).from, "2026-01-01")
        XCTAssertEqual(DateRangePreset.thisYear.range(today: today).to, "2026-03-05")

        var filter = AdvancedFilterState(createdFrom: "2026-01-01")
        XCTAssertEqual(filter.dateCount, 1)
        filter.addedTo = "2026-02-01"
        XCTAssertEqual(filter.dateCount, 2)
    }

    // MARK: Loading (R8)

    func testGreyCardsFillTheViewAndLineUpWithTheRealOnes() throws {
        let size = CGSize(width: 1064, height: 700)
        let cards = LoadingPlaceholder.cards(in: size, margin: 20, top: 100, lineSpacing: 14)
        let layout = CardGridLayout(available: 1024)
        let first = try XCTUnwrap(cards.first), last = try XCTUnwrap(cards.last)
        XCTAssertEqual(cards.count % layout.columns, 0)
        XCTAssertEqual(first, CGRect(origin: CGPoint(x: 20, y: 100), size: layout.cardSize))
        XCTAssertLessThan(last.minY, size.height)
        XCTAssertGreaterThanOrEqual(last.maxY + 14, size.height)
        XCTAssertLessThanOrEqual(cards.map { $0.maxX }.max() ?? 0, size.width - 20)
        XCTAssertTrue(LoadingPlaceholder.cards(in: .zero, margin: 20, top: 0, lineSpacing: 14).isEmpty)
    }

    func testTheLightPassesThreeTimesAtMost() {
        XCTAssertEqual(LoadingPlaceholder.shimmerPasses(isMotionReduced: false), 3)
        XCTAssertEqual(LoadingPlaceholder.shimmerPasses(isMotionReduced: true), 0)
    }
}
