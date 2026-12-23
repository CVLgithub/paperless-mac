import XCTest
@testable import PaperlessCore

final class FilterRulesTests: XCTestCase {
    func testMultiValueTagsAndTaxonomiesJoinWithCommas() {
        let rules: [FilterRule] = [
            FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "2"),
            FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "5"),
            FilterRule(ruleType: FilterRuleID.doesNotHaveTag, value: "9"),
            FilterRule(ruleType: FilterRuleID.hasDocumentTypeAny, value: "3"),
            FilterRule(ruleType: FilterRuleID.hasDocumentTypeAny, value: "4"),
            FilterRule(ruleType: FilterRuleID.doesNotHaveCorrespondent, value: "7")
        ]

        let params = FilterRules.queryParams(from: rules)
        XCTAssertEqual(params["tags__id__all"], "2,5")
        XCTAssertEqual(params["tags__id__none"], "9")
        XCTAssertEqual(params["document_type__id__in"], "3,4")
        XCTAssertEqual(params["correspondent__id__none"], "7")
    }

    func testNullAndNegativeNullCorrespondentFilters() {
        let nullParams = FilterRules.queryParams(from: [
            FilterRule(ruleType: FilterRuleID.correspondent, value: nil)
        ])
        XCTAssertEqual(nullParams["correspondent__isnull"], "true")

        let notNullParams = FilterRules.queryParams(from: [
            FilterRule(ruleType: FilterRuleID.correspondent, value: "-1")
        ])
        XCTAssertEqual(notNullParams["correspondent__isnull"], "false")

        let specificParams = FilterRules.queryParams(from: [
            FilterRule(ruleType: FilterRuleID.correspondent, value: "12")
        ])
        XCTAssertEqual(specificParams["correspondent__id"], "12")
    }

    func testBooleanAndTextRuleTranslation() {
        let rules: [FilterRule] = [
            FilterRule(ruleType: FilterRuleID.isInInbox, value: "true"),
            FilterRule(ruleType: FilterRuleID.hasAnyTag, value: "false"),
            FilterRule(ruleType: FilterRuleID.titleContent, value: "Strom"),
            FilterRule(ruleType: FilterRuleID.title, value: "Abrechnung")
        ]

        let params = FilterRules.queryParams(from: rules)
        XCTAssertEqual(params["is_in_inbox"], "true")
        XCTAssertEqual(params["is_tagged"], "false")
        XCTAssertEqual(params["text"], "Strom")
        XCTAssertEqual(params["title_search"], "Abrechnung")
    }

    func testLegacyCustomFieldsTransformToQueryExpression() {
        let rules: [FilterRule] = [
            FilterRule(ruleType: FilterRuleID.hasCustomFieldsAll, value: "3"),
            FilterRule(ruleType: FilterRuleID.hasCustomFieldsAll, value: "8")
        ]

        let params = FilterRules.queryParams(from: rules)
        XCTAssertNil(params["custom_fields__id__all"])
        let query = params["custom_field_query"]
        XCTAssertEqual(query, #"["AND",[[3,"exists",true],[8,"exists",true]]]"#)
    }

    func testSavedViewIsAskedForWithItsOrderingAndFilters() {
        let view = SavedView(
            id: 42,
            name: "Steuer",
            showOnDashboard: false,
            showInSidebar: true,
            sortField: "added",
            sortReverse: true,
            filterRules: [
                FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "2"),
                FilterRule(ruleType: FilterRuleID.createdYear, value: "2026")
            ]
        )

        XCTAssertEqual(
            DocumentQuery(page: .savedView(view)).request, .parameters(["tags__id__all": "2", "created__year": "2026"])
        )
        XCTAssertEqual(FilterRules.orderingParam(sortField: view.sortField, sortReverse: view.sortReverse), "-added")

        XCTAssertEqual(FilterRules.orderingParam(sortField: nil, sortReverse: false), "created")
        XCTAssertEqual(FilterRules.orderingParam(sortField: "title", sortReverse: false), "title")
    }

    func testFilterRulesFromQueryParamsParsesMultiNullBooleanAndLegacyCustomFields() {
        let params: [String: String] = [
            "tags__id__all": "2,5",
            "correspondent__isnull": "1",
            "storage_path__isnull": "0",
            "is_in_inbox": "1",
            "is_tagged": "0",
            "created__date__gte": "2026-01-01",
            "custom_fields__id__all": "1,4"
        ]

        let parsed = FilterRules.filterRules(fromQueryParams: params)
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "2")))
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "5")))
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.correspondent, value: nil)))
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.storagePath, value: "-1")))
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.isInInbox, value: "true")))
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.hasAnyTag, value: "false")))
        XCTAssertTrue(parsed.contains(FilterRule(ruleType: FilterRuleID.createdFrom, value: "2026-01-01")))
        XCTAssertTrue(parsed.contains(FilterRule(
            ruleType: FilterRuleID.customFieldsQuery,
            value: #"["AND",[[1,"exists",true],[4,"exists",true]]]"#
        )))
    }

    /// Every filter that is on or off, there and back again.
    func testYesAndNoSurviveTheWayThroughTheQueryString() {
        let onOrOff = FilterRules.allRuleTypes.filter { $0.datatype == "boolean" }
        XCTAssertEqual(onOrOff.count, 6)
        for type in onOrOff {
            for word in ["true", "false"] {
                let rule = FilterRule(ruleType: type.id, value: word)
                let params = FilterRules.queryParams(from: [rule])
                XCTAssertEqual(params, [type.filtervar: word])
                XCTAssertEqual(FilterRules.filterRules(fromQueryParams: params), [rule])
            }
        }
        for type in FilterRules.allRuleTypes where type.isNullFiltervar != nil {
            for value in [nil, String(FilterRuleID.negativeNullFilterValue)] {
                let rule = FilterRule(ruleType: type.id, value: value)
                let params = FilterRules.queryParams(from: [rule])
                XCTAssertEqual(params, [type.isNullFiltervar!: value == nil ? "true" : "false"])
                XCTAssertEqual(FilterRules.filterRules(fromQueryParams: params), [rule])
            }
        }
    }

    func testAdvancedFilterStateBuildsRulesAndQueryParams() {
        var state = AdvancedFilterState()
        XCTAssertTrue(state.isEmpty)

        state.createdFrom = "2026-01-01"
        state.createdTo = "2026-12-31"
        state.addedFrom = "2026-02-01"
        state.addedTo = "2026-11-30"
        state.tagsAll = [2, 3]
        state.tagsAny = [5]
        state.tagsNone = [6]
        state.storagePathIds = [1, 2]
        state.excludedStoragePathIds = [4]
        state.asnEquals = 412
        state.asnGt = 400
        state.asnLt = 500
        state.asnIsNull = false
        state.customFieldIds = [1, 2]

        XCTAssertFalse(state.isEmpty)

        let rules = state.toFilterRules()
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.createdFrom, value: "2026-01-01")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.createdTo, value: "2026-12-31")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "2")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.hasTagsAny, value: "5")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.doesNotHaveTag, value: "6")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.hasStoragePathAny, value: "1")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.doesNotHaveStoragePath, value: "4")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.asn, value: "412")))
        XCTAssertTrue(rules.contains(FilterRule(ruleType: FilterRuleID.asnIsNull, value: "false")))

        let params = state.queryParams()
        XCTAssertEqual(params["created__date__gte"], "2026-01-01")
        XCTAssertEqual(params["created__date__lte"], "2026-12-31")
        XCTAssertEqual(params["added__date__gte"], "2026-02-01")
        XCTAssertEqual(params["added__date__lte"], "2026-11-30")
        XCTAssertEqual(params["tags__id__all"], "2,3")
        XCTAssertEqual(params["tags__id__in"], "5")
        XCTAssertEqual(params["tags__id__none"], "6")
        XCTAssertEqual(params["storage_path__id__in"], "1,2")
        XCTAssertEqual(params["storage_path__id__none"], "4")
        XCTAssertEqual(params["archive_serial_number"], "412")
        XCTAssertEqual(params["archive_serial_number__gt"], "400")
        XCTAssertEqual(params["archive_serial_number__lt"], "500")
        XCTAssertEqual(params["archive_serial_number__isnull"], "false")
        XCTAssertEqual(params["custom_field_query"], #"["AND",[[1,"exists",true],[2,"exists",true]]]"#)
    }
}
