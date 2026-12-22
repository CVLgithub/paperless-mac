import Foundation

/// Port of `mobile/src/lib/filterRules.ts` for translating Paperless-ngx
/// saved view filter rules into API v10 query parameters.
public enum FilterRuleID {
    public static let negativeNullFilterValue = -1

    public static let title = 0
    public static let content = 1
    public static let asn = 2
    public static let correspondent = 3
    public static let documentType = 4
    public static let isInInbox = 5
    public static let hasTagsAll = 6
    public static let hasAnyTag = 7
    public static let createdBefore = 8
    public static let createdAfter = 9
    public static let createdYear = 10
    public static let createdMonth = 11
    public static let createdDay = 12
    public static let addedBefore = 13
    public static let addedAfter = 14
    public static let modifiedBefore = 15
    public static let modifiedAfter = 16
    public static let doesNotHaveTag = 17
    public static let asnIsNull = 18
    public static let titleContent = 19
    public static let fulltextQuery = 20
    public static let fulltextMoreLike = 21
    public static let hasTagsAny = 22
    public static let asnGt = 23
    public static let asnLt = 24
    public static let storagePath = 25
    public static let hasCorrespondentAny = 26
    public static let doesNotHaveCorrespondent = 27
    public static let hasDocumentTypeAny = 28
    public static let doesNotHaveDocumentType = 29
    public static let hasStoragePathAny = 30
    public static let doesNotHaveStoragePath = 31
    public static let owner = 32
    public static let ownerAny = 33
    public static let ownerIsNull = 34
    public static let ownerDoesNotInclude = 35
    public static let customFieldsText = 36
    public static let sharedByUser = 37
    public static let hasCustomFieldsAll = 38
    public static let hasCustomFieldsAny = 39
    public static let doesNotHaveCustomFields = 40
    public static let hasAnyCustomFields = 41
    public static let customFieldsQuery = 42
    public static let createdTo = 43
    public static let createdFrom = 44
    public static let addedTo = 45
    public static let addedFrom = 46
    public static let mimeType = 47
    public static let simpleTitle = 48
    public static let simpleText = 49
    public static let hasDuplicates = 50

    public static let simpleTextParameter = "text"
    public static let simpleTitleParameter = "title_search"
}

public struct FilterRuleTypeDescriptor: Equatable {
    public let id: Int
    public let filtervar: String
    public let isNullFiltervar: String?
    public let datatype: String
    public let multi: Bool

    public init(
        id: Int,
        filtervar: String,
        isNullFiltervar: String? = nil,
        datatype: String,
        multi: Bool
    ) {
        self.id = id
        self.filtervar = filtervar
        self.isNullFiltervar = isNullFiltervar
        self.datatype = datatype
        self.multi = multi
    }
}

public enum FilterRules {
    public static let allRuleTypes: [FilterRuleTypeDescriptor] = [
        FilterRuleTypeDescriptor(id: FilterRuleID.title, filtervar: "title__icontains", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.simpleTitle, filtervar: FilterRuleID.simpleTitleParameter, datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.content, filtervar: "content__icontains", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.asn, filtervar: "archive_serial_number", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.correspondent, filtervar: "correspondent__id", isNullFiltervar: "correspondent__isnull", datatype: "correspondent", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasCorrespondentAny, filtervar: "correspondent__id__in", datatype: "correspondent", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.doesNotHaveCorrespondent, filtervar: "correspondent__id__none", datatype: "correspondent", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.storagePath, filtervar: "storage_path__id", isNullFiltervar: "storage_path__isnull", datatype: "storage_path", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasStoragePathAny, filtervar: "storage_path__id__in", datatype: "storage_path", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.doesNotHaveStoragePath, filtervar: "storage_path__id__none", datatype: "storage_path", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.documentType, filtervar: "document_type__id", isNullFiltervar: "document_type__isnull", datatype: "document_type", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasDocumentTypeAny, filtervar: "document_type__id__in", datatype: "document_type", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.doesNotHaveDocumentType, filtervar: "document_type__id__none", datatype: "document_type", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.isInInbox, filtervar: "is_in_inbox", datatype: "boolean", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasTagsAll, filtervar: "tags__id__all", datatype: "tag", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasTagsAny, filtervar: "tags__id__in", datatype: "tag", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.doesNotHaveTag, filtervar: "tags__id__none", datatype: "tag", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasAnyTag, filtervar: "is_tagged", datatype: "boolean", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdBefore, filtervar: "created__date__lt", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdAfter, filtervar: "created__date__gt", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdTo, filtervar: "created__date__lte", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdFrom, filtervar: "created__date__gte", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdYear, filtervar: "created__year", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdMonth, filtervar: "created__month", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.createdDay, filtervar: "created__day", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.addedBefore, filtervar: "added__date__lt", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.addedAfter, filtervar: "added__date__gt", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.addedTo, filtervar: "added__date__lte", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.addedFrom, filtervar: "added__date__gte", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.modifiedBefore, filtervar: "modified__date__lt", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.modifiedAfter, filtervar: "modified__date__gt", datatype: "date", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.asnIsNull, filtervar: "archive_serial_number__isnull", datatype: "boolean", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.asnGt, filtervar: "archive_serial_number__gt", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.asnLt, filtervar: "archive_serial_number__lt", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.titleContent, filtervar: "title_content", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.simpleText, filtervar: FilterRuleID.simpleTextParameter, datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.fulltextQuery, filtervar: "query", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.fulltextMoreLike, filtervar: "more_like_id", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.owner, filtervar: "owner__id", datatype: "number", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.ownerAny, filtervar: "owner__id__in", datatype: "number", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.ownerIsNull, filtervar: "owner__isnull", datatype: "boolean", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.ownerDoesNotInclude, filtervar: "owner__id__none", datatype: "number", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.sharedByUser, filtervar: "shared_by__id", datatype: "number", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.customFieldsText, filtervar: "custom_fields__icontains", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasCustomFieldsAll, filtervar: "custom_fields__id__all", datatype: "number", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasCustomFieldsAny, filtervar: "custom_fields__id__in", datatype: "number", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.doesNotHaveCustomFields, filtervar: "custom_fields__id__none", datatype: "number", multi: true),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasAnyCustomFields, filtervar: "has_custom_fields", datatype: "boolean", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.customFieldsQuery, filtervar: "custom_field_query", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.mimeType, filtervar: "mime_type", datatype: "string", multi: false),
        FilterRuleTypeDescriptor(id: FilterRuleID.hasDuplicates, filtervar: "has_duplicates", datatype: "boolean", multi: false)
    ]

    private static let byId: [Int: FilterRuleTypeDescriptor] = {
        Dictionary(uniqueKeysWithValues: allRuleTypes.map { ($0.id, $0) })
    }()

    public static func descriptor(for ruleType: Int) -> FilterRuleTypeDescriptor? {
        byId[ruleType]
    }

    /// Converts legacy `hasCustomFieldsAny` / `hasCustomFieldsAll` into `custom_field_query`.
    public static func transformLegacyFilterRules(_ filterRules: [FilterRule]) -> [FilterRule] {
        let legacyIDs: Set<Int> = [FilterRuleID.hasCustomFieldsAny, FilterRuleID.hasCustomFieldsAll]
        guard filterRules.contains(where: { legacyIDs.contains($0.ruleType) }) else {
            return filterRules
        }

        let anyRules = filterRules.filter { $0.ruleType == FilterRuleID.hasCustomFieldsAny }
        let allRules = filterRules.filter { $0.ruleType == FilterRuleID.hasCustomFieldsAll }
        let op = allRules.isEmpty ? "OR" : "AND"
        let valueRules = allRules.isEmpty ? anyRules : allRules

        let clauses: [[Any]] = valueRules.compactMap { rule in
            guard let raw = rule.value, let id = Int(raw) else { return nil }
            return [id, "exists", true]
        }

        var result = filterRules.filter { !legacyIDs.contains($0.ruleType) }
        let expression: [Any] = [op, clauses]
        if let data = try? JSONSerialization.data(withJSONObject: expression, options: []),
           let json = String(data: data, encoding: .utf8) {
            result.append(FilterRule(ruleType: FilterRuleID.customFieldsQuery, value: json))
        }
        return result
    }

    /// Translates `FilterRule` array into query parameters for `GET /api/documents/`.
    public static func queryParams(from filterRules: [FilterRule]) -> [String: String] {
        let normalized = transformLegacyFilterRules(filterRules)
        var params: [String: String] = [:]

        for rule in normalized {
            if rule.ruleType == FilterRuleID.titleContent || rule.ruleType == FilterRuleID.simpleText {
                params[FilterRuleID.simpleTextParameter] = rule.value ?? ""
                continue
            }
            if rule.ruleType == FilterRuleID.title || rule.ruleType == FilterRuleID.simpleTitle {
                params[FilterRuleID.simpleTitleParameter] = rule.value ?? ""
                continue
            }
            guard let descriptor = descriptor(for: rule.ruleType) else {
                continue
            }

            if let isNullVar = descriptor.isNullFiltervar, rule.value == nil {
                params[isNullVar] = "1"
            } else if let isNullVar = descriptor.isNullFiltervar,
                      rule.value == String(FilterRuleID.negativeNullFilterValue) {
                params[isNullVar] = "0"
            } else if descriptor.multi {
                let value = rule.value ?? ""
                if let existing = params[descriptor.filtervar], !existing.isEmpty {
                    params[descriptor.filtervar] = "\(existing),\(value)"
                } else {
                    params[descriptor.filtervar] = value
                }
            } else if descriptor.datatype == "boolean" {
                let truthy = (rule.value == "true" || rule.value == "1")
                params[descriptor.filtervar] = truthy ? "1" : "0"
            } else {
                params[descriptor.filtervar] = rule.value ?? ""
            }
        }

        return params
    }

    public static func orderingParam(sortField: String?, sortReverse: Bool) -> String {
        let field = (sortField?.isEmpty == false) ? sortField! : "created"
        return sortReverse ? "-\(field)" : field
    }

    public static func savedViewListParams(for view: SavedView) -> [String: String] {
        var params = queryParams(from: view.filterRules)
        params["ordering"] = orderingParam(sortField: view.sortField, sortReverse: view.sortReverse)
        return params
    }
}
