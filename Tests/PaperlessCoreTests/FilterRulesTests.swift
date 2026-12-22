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
        XCTAssertEqual(nullParams["correspondent__isnull"], "1")

        let notNullParams = FilterRules.queryParams(from: [
            FilterRule(ruleType: FilterRuleID.correspondent, value: "-1")
        ])
        XCTAssertEqual(notNullParams["correspondent__isnull"], "0")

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
        XCTAssertEqual(params["is_in_inbox"], "1")
        XCTAssertEqual(params["is_tagged"], "0")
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

    func testSavedViewListParamsIncludeOrderingAndFilters() {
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

        let params = FilterRules.savedViewListParams(for: view)
        XCTAssertEqual(params["ordering"], "-added")
        XCTAssertEqual(params["tags__id__all"], "2")
        XCTAssertEqual(params["created__year"], "2026")

        XCTAssertEqual(FilterRules.orderingParam(sortField: nil, sortReverse: false), "created")
        XCTAssertEqual(FilterRules.orderingParam(sortField: "title", sortReverse: false), "title")
    }
}
