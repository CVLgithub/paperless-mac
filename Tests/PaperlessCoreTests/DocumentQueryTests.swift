import Foundation
import XCTest
@testable import PaperlessCore

final class DocumentQueryTests: XCTestCase {
    private func rule(_ type: Int, _ value: String?) -> FilterRule { FilterRule(ruleType: type, value: value) }

    private func view(_ rules: FilterRule...) -> DocumentQuery.Page {
        .savedView(SavedView(id: 9, name: "Ansicht", filterRules: rules))
    }

    private func parameters(_ query: DocumentQuery, line: UInt = #line) -> [String: String] {
        guard case .parameters(let parameters) = query.request else {
            XCTFail("Es sollte geladen werden, statt dessen: \(query.request)", line: line)
            return [:]
        }
        return parameters
    }

    private func isUnavailable(_ query: DocumentQuery) -> Bool {
        if case .unavailable(let reason) = query.request { return !reason.isEmpty }
        return false
    }

    // MARK: - Pages

    func testEveryPageAsksForItsDocuments() {
        XCTAssertEqual(DocumentQuery(page: .all).request, .parameters([:]))
        XCTAssertEqual(DocumentQuery(page: .inbox).request, .parameters(["is_in_inbox": "true"]))
        XCTAssertEqual(DocumentQuery(page: .tag(4)).request, .parameters(["tags__id__all": "4"]))
        XCTAssertEqual(DocumentQuery(page: .correspondent(5)).request, .parameters(["correspondent__id__in": "5"]))
        XCTAssertEqual(DocumentQuery(page: .documentType(6)).request, .parameters(["document_type__id__in": "6"]))
        XCTAssertEqual(
            DocumentQuery(page: view(rule(FilterRuleID.hasTagsAll, "2"), rule(FilterRuleID.isInInbox, "true"))).request,
            .parameters(["tags__id__all": "2", "is_in_inbox": "true"])
        )
        XCTAssertEqual(DocumentQuery(page: view()).request, .parameters([:]), "Eine Ansicht ohne Regeln zeigt alles.")
    }

    /// Whatever is added to a page, its own filter is still there.
    func testSearchAndQuickFiltersKeepTheFilterOfEveryPage() {
        let pages: [(page: DocumentQuery.Page, key: String, value: String)] = [
            (.inbox, "is_in_inbox", "true"),
            (.tag(4), "tags__id__all", "4"),
            (.correspondent(5), "correspondent__id__in", "5"),
            (.documentType(6), "document_type__id__in", "6"),
            (view(rule(FilterRuleID.storagePath, "7")), "storage_path__id", "7"),
            (view(rule(FilterRuleID.correspondent, nil)), "correspondent__isnull", "true"),
            (view(rule(FilterRuleID.content, "Miete")), "content__icontains", "Miete")
        ]
        for (page, key, value) in pages {
            for kind in DocumentSearchKind.allCases {
                let query = DocumentQuery(
                    page: page, tagIDs: [4, 8], correspondents: QuickFilter(selected: [5]),
                    documentTypes: QuickFilter(selected: [6]),
                    advanced: AdvancedFilterState(tagsNone: [3], searchKind: kind), searchText: " Strom "
                )
                let sent = parameters(query)
                let expected = key == "tags__id__all" ? "4,8" : value
                XCTAssertEqual(sent[key], expected, "\(page) mit \(kind)")
                XCTAssertEqual(sent["tags__id__all"], "4,8")
                XCTAssertEqual(sent["tags__id__none"], "3")
                XCTAssertEqual(sent["correspondent__id__in"], "5")
                XCTAssertEqual(sent["document_type__id__in"], "6")
                XCTAssertEqual(sent["has_duplicates"], kind == .duplicates ? "true" : nil)
                let searches = ["text", "title_search", "query", "mime_type"].filter { sent[$0] == "Strom" }
                XCTAssertEqual(searches.count, 1, "\(kind) sucht nach dem Text.")
            }
        }
    }

    // MARK: - Never everything by mistake (D8)

    func testMissingViewLoadsNothing() {
        XCTAssertTrue(isUnavailable(DocumentQuery(page: .savedView(nil))))
        XCTAssertTrue(isUnavailable(DocumentQuery(page: .savedView(nil), tagIDs: [1], searchText: "Strom")))
        XCTAssertNil(DocumentQuery(page: .savedView(nil)).filterRules)
    }

    func testUnclearRuleOfAViewLoadsNothing() {
        let unclear = [
            rule(9999, "1"),
            rule(FilterRuleID.hasTagsAll, ""), rule(FilterRuleID.hasTagsAll, nil), rule(FilterRuleID.hasTagsAny, "eins"),
            rule(FilterRuleID.doesNotHaveTag, "1,"), rule(FilterRuleID.hasCorrespondentAny, ""),
            rule(FilterRuleID.correspondent, ""), rule(FilterRuleID.documentType, "Rechnung"),
            rule(FilterRuleID.title, "  "), rule(FilterRuleID.simpleText, nil), rule(FilterRuleID.fulltextQuery, ""),
            rule(FilterRuleID.fulltextMoreLike, nil), rule(FilterRuleID.createdAfter, "gestern"),
            rule(FilterRuleID.asnGt, ""), rule(FilterRuleID.mimeType, ""), rule(FilterRuleID.owner, nil),
            rule(FilterRuleID.customFieldsQuery, ""), rule(FilterRuleID.customFieldsQuery, "{kaputt"),
            rule(FilterRuleID.hasCustomFieldsAll, "x")
        ]
        for one in unclear {
            XCTAssertTrue(isUnavailable(DocumentQuery(page: view(one))), "\(one)")
            XCTAssertTrue(isUnavailable(DocumentQuery(page: view(rule(FilterRuleID.asn, "5"), one))), "\(one)")
        }
    }

    /// All rules of the server with a sensible value arrive under the name the server knows.
    func testEveryKnownRuleIsSent() {
        for type in FilterRules.allRuleTypes {
            let value: String
            switch type.datatype {
            case "string": value = type.id == FilterRuleID.customFieldsQuery ? #"[1,"exists",true]"# : "Miete"
            case "date": value = "2026-01-02"
            case "boolean": value = "true"
            default: value = "3"
            }
            let sent = parameters(DocumentQuery(page: view(rule(type.id, value))))
            XCTAssertEqual(sent, FilterRules.queryParams(from: [rule(type.id, value)]), "Regel \(type.id)")
            XCTAssertFalse(sent.values.contains(""), "Regel \(type.id)")
            XCTAssertEqual(sent.count, 1)
            if let isNull = type.isNullFiltervar {
                XCTAssertEqual(parameters(DocumentQuery(page: view(rule(type.id, nil)))), [isNull: "true"])
                XCTAssertEqual(parameters(DocumentQuery(page: view(rule(type.id, "-1")))), [isNull: "false"])
            }
        }
    }

    // MARK: - Two filters for the same thing (D15)

    func testAnotherCorrespondentOnThePageOfOneShowsNothing() {
        let page = DocumentQuery(page: .correspondent(5), correspondents: QuickFilter(selected: [7]))
        XCTAssertEqual(page.request, .nothing)
        let type = DocumentQuery(page: .documentType(5), documentTypes: QuickFilter(selected: [7]))
        XCTAssertEqual(type.request, .nothing)
    }

    func testQuickFilterNarrowsTheListOfAView() {
        let page = view(
            rule(FilterRuleID.hasCorrespondentAny, "3"), rule(FilterRuleID.hasCorrespondentAny, "1"),
            rule(FilterRuleID.doesNotHaveDocumentType, "8")
        )
        XCTAssertEqual(parameters(DocumentQuery(page: page))["correspondent__id__in"], "3,1")
        let query = DocumentQuery(
            page: page, correspondents: QuickFilter(selected: [1, 2]), documentTypes: QuickFilter(excluded: [4])
        )
        XCTAssertEqual(parameters(query), ["correspondent__id__in": "1", "document_type__id__none": "4,8"])

        let storage = view(rule(FilterRuleID.hasStoragePathAny, "3"))
        XCTAssertEqual(DocumentQuery(page: storage, advanced: AdvancedFilterState(storagePathIds: [4])).request, .nothing)
    }

    func testOneOfTheseTagsIsAskedForOnlyOnce() {
        let page = view(rule(FilterRuleID.hasTagsAny, "1"), rule(FilterRuleID.hasTagsAny, "2"))
        func with(_ tags: Set<Int>) -> DocumentQuery {
            DocumentQuery(page: page, advanced: AdvancedFilterState(tagsAny: tags))
        }
        XCTAssertEqual(parameters(with([])), ["tags__id__in": "1,2"])
        XCTAssertEqual(parameters(with([1, 2, 3])), ["tags__id__in": "1,2"])
        XCTAssertEqual(parameters(with([2])), ["tags__id__in": "2"])
        XCTAssertEqual(parameters(with([5])), ["tags__id__in": "1,2", "tags__id__all": "5"])
        XCTAssertTrue(isUnavailable(with([2, 3])))

        let single = DocumentQuery(page: view(rule(FilterRuleID.hasTagsAny, "1")), tagIDs: [9], advanced: AdvancedFilterState(tagsAny: [2, 3]))
        XCTAssertEqual(parameters(single), ["tags__id__in": "2,3", "tags__id__all": "1,9"])
    }

    func testRangesAndNumbersOnlyGetNarrower() {
        let page = view(
            rule(FilterRuleID.createdFrom, "2026-02-01"), rule(FilterRuleID.createdTo, "2026-06-30"),
            rule(FilterRuleID.asnGt, "9"), rule(FilterRuleID.asnLt, "200")
        )
        let wide = AdvancedFilterState(createdFrom: "2025-01-01", createdTo: "2026-12-31", asnGt: 5, asnLt: 1000)
        XCTAssertEqual(parameters(DocumentQuery(page: page, advanced: wide)), parameters(DocumentQuery(page: page)))
        let narrow = AdvancedFilterState(createdFrom: "2026-03-01", createdTo: "2026-04-01", asnGt: 10, asnLt: 100)
        XCTAssertEqual(parameters(DocumentQuery(page: page, advanced: narrow)), [
            "created__date__gte": "2026-03-01", "created__date__lte": "2026-04-01",
            "archive_serial_number__gt": "10", "archive_serial_number__lt": "100"
        ])

        let number = view(rule(FilterRuleID.asn, "7"))
        XCTAssertEqual(DocumentQuery(page: number, advanced: AdvancedFilterState(asnEquals: 8)).request, .nothing)
        XCTAssertEqual(
            DocumentQuery(page: number, advanced: AdvancedFilterState(asnEquals: 7)).request,
            .parameters(["archive_serial_number": "7"])
        )
        let without = view(rule(FilterRuleID.asnIsNull, "true"))
        XCTAssertEqual(DocumentQuery(page: without, advanced: AdvancedFilterState(asnIsNull: false)).request, .nothing)
        let owner = view(rule(FilterRuleID.owner, "1"))
        XCTAssertEqual(DocumentQuery(page: owner, advanced: AdvancedFilterState(owner: .mine(2))).request, .nothing)
    }

    func testCustomFieldsOfViewAndFilterBothCount() throws {
        let page = view(rule(FilterRuleID.customFieldsQuery, #"["OR",[[1,"exists",true],[2,"gt",5]]]"#))
        let sent = parameters(DocumentQuery(page: page, advanced: AdvancedFilterState(customFieldIds: [3])))
        XCTAssertEqual(
            sent, ["custom_field_query": #"["AND",[["OR",[[1,"exists",true],[2,"gt",5]]],["AND",[[3,"exists",true]]]]]"#]
        )
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(sent["custom_field_query"]!.utf8)) as? [Any])

        let legacy = view(rule(FilterRuleID.hasCustomFieldsAny, "1"), rule(FilterRuleID.hasCustomFieldsAny, "2"))
        XCTAssertEqual(
            parameters(DocumentQuery(page: legacy)), ["custom_field_query": #"["OR",[[1,"exists",true],[2,"exists",true]]]"#]
        )
    }

    // MARK: - Search (D13)

    /// The server answers 400 to these combinations.
    private func isAccepted(_ sent: [String: String]) -> Bool {
        let used = Set(["text", "title_search", "query", "more_like_id"].filter { sent[$0] != nil })
        return used.count < 2 || used == ["text", "query"] || used == ["title_search", "query"]
    }

    func testNoCombinationOfSearchesIsRefusedByTheServer() {
        let rules = [
            rule(FilterRuleID.title, "Rechnung"), rule(FilterRuleID.simpleTitle, "Rechnung"),
            rule(FilterRuleID.titleContent, "Rechnung"), rule(FilterRuleID.simpleText, "Rechnung"),
            rule(FilterRuleID.fulltextQuery, "created:2026"), rule(FilterRuleID.fulltextMoreLike, "12")
        ]
        for first in rules {
            for second in rules + [rule(FilterRuleID.asn, "1")] {
                for kind in DocumentSearchKind.allCases {
                    let query = DocumentQuery(
                        page: view(first, second), advanced: AdvancedFilterState(searchKind: kind), searchText: "Strom Mai"
                    )
                    guard case .parameters(let sent) = query.request else { continue }
                    XCTAssertTrue(isAccepted(sent), "\(first) \(second) \(kind): \(sent)")
                    XCTAssertTrue(sent.values.contains { $0.contains("Strom") }, "Der getippte Text geht nicht verloren.")
                }
            }
        }
    }

    func testTypedSearchNarrowsTheSearchOfAView() {
        let title = view(rule(FilterRuleID.title, "Rechnung"))
        XCTAssertEqual(
            parameters(DocumentQuery(page: title, searchText: "Strom")),
            ["text": "Strom Rechnung", "title__icontains": "Rechnung"]
        )
        XCTAssertEqual(
            parameters(DocumentQuery(page: title, advanced: AdvancedFilterState(searchKind: .title), searchText: "Mai Rechnung")),
            ["title_search": "Rechnung Mai"]
        )
        let text = view(rule(FilterRuleID.titleContent, "Rechnung"))
        XCTAssertEqual(parameters(DocumentQuery(page: text, searchText: "Strom")), ["text": "Rechnung Strom"])
        let query = view(rule(FilterRuleID.fulltextQuery, "a OR b"))
        XCTAssertEqual(parameters(DocumentQuery(page: query, searchText: "Strom")), ["query": "a OR b", "text": "Strom"])
        XCTAssertEqual(
            parameters(DocumentQuery(page: query, advanced: AdvancedFilterState(searchKind: .fulltext), searchText: "c")),
            ["query": "(a OR b) AND (c)"]
        )
        let type = view(rule(FilterRuleID.mimeType, "application/pdf"))
        let mime = AdvancedFilterState(searchKind: .mimeType)
        XCTAssertEqual(parameters(DocumentQuery(page: type, advanced: mime, searchText: "pdf")), ["mime_type": "application/pdf"])
        XCTAssertTrue(isUnavailable(DocumentQuery(page: type, advanced: mime, searchText: "image")))
    }

    func testSimilarDocumentsAreNotSearchedForText() {
        XCTAssertEqual(DocumentQuery(page: .all, similarTo: 12).request, .parameters(["more_like_id": "12"]))
        XCTAssertTrue(isUnavailable(DocumentQuery(page: .all, searchText: "Strom", similarTo: 12)))
        XCTAssertTrue(isUnavailable(DocumentQuery(page: view(rule(FilterRuleID.fulltextMoreLike, "12")), searchText: "Strom")))
        XCTAssertTrue(isUnavailable(DocumentQuery(page: view(rule(FilterRuleID.fulltextMoreLike, "12")), similarTo: 13)))
    }

    func testEmptyAndVeryLongSearches() {
        XCTAssertEqual(DocumentQuery(page: .all, searchText: "  \n").request, .parameters([:]))
        XCTAssertTrue(isUnavailable(DocumentQuery(page: .all, searchText: String(repeating: "a", count: 4097))))
    }

    // MARK: - Saving what is shown

    func testSavedRulesShowTheSameDocuments() {
        let page = view(
            rule(FilterRuleID.hasCorrespondentAny, "1"), rule(FilterRuleID.hasCorrespondentAny, "2"),
            rule(FilterRuleID.documentType, nil), rule(FilterRuleID.createdFrom, "2026-01-01")
        )
        let queries = [
            DocumentQuery(page: page, tagIDs: [4], correspondents: QuickFilter(selected: [2]), searchText: "Strom"),
            DocumentQuery(page: view(rule(FilterRuleID.title, "Rechnung")), searchText: "Strom"),
            DocumentQuery(page: .inbox, advanced: AdvancedFilterState(tagsAny: [1, 2], customFieldIds: [3], owner: .unowned)),
            DocumentQuery(page: .tag(3), documentTypes: QuickFilter(excluded: [1, 5]), similarTo: 4)
        ]
        for query in queries {
            let rules = query.filterRules ?? []
            XCTAssertFalse(rules.isEmpty)
            let saved = SavedView(id: 1, name: "Neu", filterRules: rules)
            XCTAssertEqual(DocumentQuery(page: .savedView(saved)).request, query.request)
        }
        XCTAssertEqual(queries[0].filterRules?.filter { $0.ruleType == FilterRuleID.hasCorrespondentAny }.map { $0.value }, ["2"])
    }

    // MARK: - Sorting (D11)

    func testSortingOfAViewReachesTheServerUnchanged() {
        for field in ["correspondent__name", "archive_serial_number", "page_count", "custom_field_4", "title", "added"] {
            let sort = SortField(rawValue: field)
            XCTAssertEqual(sort?.rawValue, field)
            XCTAssertFalse(sort?.title.isEmpty ?? true)
            XCTAssertEqual(FilterRules.orderingParam(sortField: sort?.rawValue, sortReverse: false), field)
        }
        XCTAssertEqual(SortField(rawValue: "document_type__name"), .documentType)
        XCTAssertEqual(SortField(rawValue: "correspondent__name"), .other("correspondent__name"))
        XCTAssertNil(SortField(rawValue: ""))
        XCTAssertFalse(SortField.barCases.contains(.other("modified")))
    }
}
