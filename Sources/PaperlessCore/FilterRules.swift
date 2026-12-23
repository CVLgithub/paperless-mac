import Foundation

/// Port of `mobile/src/lib/filterRules.ts` for translating Paperless-ngx
/// saved view filter rules into API v10 query parameters and back.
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

public struct AdvancedFilterState: Equatable {
    public var createdFrom: String?
    public var createdTo: String?
    public var addedFrom: String?
    public var addedTo: String?
    public var tagsAll: Set<Int>
    public var tagsAny: Set<Int>
    public var tagsNone: Set<Int>
    public var storagePathIds: Set<Int>
    public var excludedStoragePathIds: Set<Int>
    public var asnEquals: Int?
    public var asnGt: Int?
    public var asnLt: Int?
    public var asnIsNull: Bool?
    public var customFieldIds: Set<Int>
    /// What the text of the search is compared with. Alone it filters nothing, except for duplicates.
    public var searchKind: DocumentSearchKind
    public var owner: OwnerFilter

    public init(
        createdFrom: String? = nil,
        createdTo: String? = nil,
        addedFrom: String? = nil,
        addedTo: String? = nil,
        tagsAll: Set<Int> = [],
        tagsAny: Set<Int> = [],
        tagsNone: Set<Int> = [],
        storagePathIds: Set<Int> = [],
        excludedStoragePathIds: Set<Int> = [],
        asnEquals: Int? = nil,
        asnGt: Int? = nil,
        asnLt: Int? = nil,
        asnIsNull: Bool? = nil,
        customFieldIds: Set<Int> = [],
        searchKind: DocumentSearchKind = .titleContent,
        owner: OwnerFilter = .everyone
    ) {
        self.createdFrom = createdFrom
        self.createdTo = createdTo
        self.addedFrom = addedFrom
        self.addedTo = addedTo
        self.tagsAll = tagsAll
        self.tagsAny = tagsAny
        self.tagsNone = tagsNone
        self.storagePathIds = storagePathIds
        self.excludedStoragePathIds = excludedStoragePathIds
        self.asnEquals = asnEquals
        self.asnGt = asnGt
        self.asnLt = asnLt
        self.asnIsNull = asnIsNull
        self.customFieldIds = customFieldIds
        self.searchKind = searchKind
        self.owner = owner
    }

    public var isEmpty: Bool {
        let noDates = (createdFrom?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && (createdTo?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && (addedFrom?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && (addedTo?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return noDates
            && tagsAll.isEmpty
            && tagsAny.isEmpty
            && tagsNone.isEmpty
            && storagePathIds.isEmpty
            && excludedStoragePathIds.isEmpty
            && asnEquals == nil
            && asnGt == nil
            && asnLt == nil
            && asnIsNull == nil
            && customFieldIds.isEmpty
            && searchKind != .duplicates
            && owner == .everyone
    }

    public func toFilterRules() -> [FilterRule] {
        var rules: [FilterRule] = []

        if let v = createdFrom?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
            rules.append(FilterRule(ruleType: FilterRuleID.createdFrom, value: v))
        }
        if let v = createdTo?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
            rules.append(FilterRule(ruleType: FilterRuleID.createdTo, value: v))
        }
        if let v = addedFrom?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
            rules.append(FilterRule(ruleType: FilterRuleID.addedFrom, value: v))
        }
        if let v = addedTo?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
            rules.append(FilterRule(ruleType: FilterRuleID.addedTo, value: v))
        }

        for id in tagsAll.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasTagsAll, value: String(id)))
        }
        for id in tagsAny.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasTagsAny, value: String(id)))
        }
        for id in tagsNone.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.doesNotHaveTag, value: String(id)))
        }

        for id in storagePathIds.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasStoragePathAny, value: String(id)))
        }
        for id in excludedStoragePathIds.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.doesNotHaveStoragePath, value: String(id)))
        }

        if let asn = asnEquals {
            rules.append(FilterRule(ruleType: FilterRuleID.asn, value: String(asn)))
        }
        if let gt = asnGt {
            rules.append(FilterRule(ruleType: FilterRuleID.asnGt, value: String(gt)))
        }
        if let lt = asnLt {
            rules.append(FilterRule(ruleType: FilterRuleID.asnLt, value: String(lt)))
        }
        if let isNull = asnIsNull {
            rules.append(FilterRule(ruleType: FilterRuleID.asnIsNull, value: isNull ? "true" : "false"))
        }

        for id in customFieldIds.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasCustomFieldsAll, value: String(id)))
        }

        if searchKind == .duplicates {
            rules.append(FilterRule(ruleType: FilterRuleID.hasDuplicates, value: "true"))
        }
        if let rule = owner.rule { rules.append(rule) }

        return rules
    }

    public func queryParams() -> [String: String] {
        return FilterRules.queryParams(from: toFilterRules())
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

    /// Parses API query parameters back into `FilterRule` values (port of `filterRulesFromQueryParams` in `mobile/src/lib/filterRules.ts`).
    public static func filterRules(fromQueryParams queryParams: [String: String]) -> [FilterRule] {
        var result: [FilterRule] = []
        let names = allRuleTypes.map { $0.filtervar }
            + allRuleTypes.compactMap { $0.isNullFiltervar }.filter { !$0.isEmpty }

        for name in names where queryParams[name] != nil {
            guard let ruleType = allRuleTypes.first(where: { $0.filtervar == name || $0.isNullFiltervar == name }) else {
                continue
            }
            let isNullRuleType = (ruleType.isNullFiltervar == name)
            let raw = queryParams[name] ?? ""
            let nullRuleValue: String? = isTrue(raw) ? nil : String(FilterRuleID.negativeNullFilterValue)
            let values: [String] = ruleType.multi
                ? raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                : [raw]

            for val in values {
                var normalized = val
                if ruleType.datatype == "boolean" {
                    if normalized == "1" {
                        normalized = "true"
                    } else if normalized == "0" {
                        normalized = "false"
                    }
                }
                result.append(FilterRule(
                    ruleType: ruleType.id,
                    value: isNullRuleType ? nullRuleValue : normalized
                ))
            }
        }

        return transformLegacyFilterRules(result)
    }

    /// Yes and no in a query string. The words are the only spelling every filter of the server knows:
    /// `is_in_inbox` ignores "1" and "0" and then lists all documents.
    public static func queryValue(_ isOn: Bool) -> String { isOn ? "true" : "false" }

    private static func isTrue(_ value: String?) -> Bool {
        value == "1" || value?.lowercased() == "true"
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
                params[isNullVar] = queryValue(true)
            } else if let isNullVar = descriptor.isNullFiltervar,
                      rule.value == String(FilterRuleID.negativeNullFilterValue) {
                params[isNullVar] = queryValue(false)
            } else if descriptor.multi {
                let value = rule.value ?? ""
                if let existing = params[descriptor.filtervar], !existing.isEmpty {
                    params[descriptor.filtervar] = "\(existing),\(value)"
                } else {
                    params[descriptor.filtervar] = value
                }
            } else if descriptor.datatype == "boolean" {
                params[descriptor.filtervar] = queryValue(isTrue(rule.value))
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
