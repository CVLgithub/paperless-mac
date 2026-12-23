import Foundation

/// Page, filters and search of the document list as one request.
///
/// All parts have to hold at once, so a filter only ever makes the list shorter. The server ignores
/// what it does not understand and then delivers everything. A filter that is unclear or has lost
/// its basis is therefore never sent, and nothing is loaded.
public struct DocumentQuery: Equatable {
    public enum Page: Equatable {
        case all
        case inbox
        /// `nil` if the view is not there, or not any more.
        case savedView(SavedView?)
        case tag(Int)
        case correspondent(Int)
        case documentType(Int)
    }

    public enum Request: Equatable {
        case parameters([String: String])
        /// The filters exclude each other, so there is nothing to ask for.
        case nothing
        /// Must not be loaded, with the reason for the user.
        case unavailable(String)
    }

    public var page: Page
    public var tagIDs: Set<Int>
    public var correspondents: QuickFilter
    public var documentTypes: QuickFilter
    public var advanced: AdvancedFilterState
    public var searchText: String
    public var similarTo: Int?

    public init(
        page: Page,
        tagIDs: Set<Int> = [],
        correspondents: QuickFilter = QuickFilter(),
        documentTypes: QuickFilter = QuickFilter(),
        advanced: AdvancedFilterState = AdvancedFilterState(),
        searchText: String = "",
        similarTo: Int? = nil
    ) {
        self.page = page
        self.tagIDs = tagIDs
        self.correspondents = correspondents
        self.documentTypes = documentTypes
        self.advanced = advanced
        self.searchText = searchText
        self.similarTo = similarTo
    }

    public var request: Request {
        do {
            var parameters = Parameters()
            for rules in try [pageRules(), quickRules, advanced.toFilterRules(), searchRules] {
                try parameters.add(rules)
            }
            return .parameters(try parameters.finished())
        } catch Problem.contradiction {
            return .nothing
        } catch Problem.unclear(let reason) {
            return .unavailable(reason)
        } catch {
            return .unavailable(Problem.unknownFilter)
        }
    }

    /// Rules that show the same documents, for saving them as a view. `nil` if there are none.
    public var filterRules: [FilterRule]? {
        guard case .parameters(let parameters) = request else { return nil }
        return FilterRules.filterRules(fromQueryParams: parameters)
    }

    // MARK: - Parts

    private func pageRules() throws -> [FilterRule] {
        switch page {
        case .all: return []
        case .inbox: return [FilterRule(ruleType: FilterRuleID.isInInbox, value: "true")]
        case .savedView(let view?): return view.filterRules
        case .savedView(nil): throw Problem.unclear("Diese Ansicht gibt es nicht mehr oder du darfst sie nicht sehen.")
        case .tag(let id): return Self.rules(FilterRuleID.hasTagsAll, [id])
        case .correspondent(let id): return Self.rules(FilterRuleID.hasCorrespondentAny, [id])
        case .documentType(let id): return Self.rules(FilterRuleID.hasDocumentTypeAny, [id])
        }
    }

    private var quickRules: [FilterRule] {
        Self.rules(FilterRuleID.hasTagsAll, tagIDs)
            + Self.rules(FilterRuleID.hasCorrespondentAny, correspondents.selected)
            + Self.rules(FilterRuleID.doesNotHaveCorrespondent, correspondents.excluded)
            + Self.rules(FilterRuleID.hasDocumentTypeAny, documentTypes.selected)
            + Self.rules(FilterRuleID.doesNotHaveDocumentType, documentTypes.excluded)
    }

    private var searchRules: [FilterRule] {
        [advanced.searchKind.rule(for: searchText)].compactMap { $0 }
            + Self.rules(FilterRuleID.fulltextMoreLike, similarTo.map { [$0] } ?? [])
    }

    private static func rules(_ type: Int, _ ids: Set<Int>) -> [FilterRule] {
        ids.sorted().map { FilterRule(ruleType: type, value: String($0)) }
    }
}

extension DocumentQuery {
    enum Problem: Error {
        case contradiction
        case unclear(String)

        static let unknownFilter = "Diese Ansicht nutzt einen Filter, den die App nicht versteht. "
            + "Damit nicht zu viel angezeigt wird, bleibt die Liste leer."
        static let notCombinable = "Diese Filter lassen sich nicht zusammen anwenden. Entferne einen davon."
        static let similarWithText = "In ähnlichen Dokumenten kann der Server nicht zusätzlich nach Text suchen."
        static let tooLong = "Der Suchtext ist zu lang."
    }

    /// Collects parameters so that every rule added holds along with those before it.
    struct Parameters {
        private var values: [String: String] = [:]

        private static let text = FilterRuleID.simpleTextParameter
        private static let title = FilterRuleID.simpleTitleParameter
        private static let query = "query"
        private static let similar = "more_like_id"
        private static let customFields = "custom_field_query"
        private static let anyTag = "tags__id__in"
        private static let allTags = "tags__id__all"
        /// Compared by the server with "contains", not with "is equal to".
        private static let partsOfText: Set<String> = [
            "title__icontains", "content__icontains", "custom_fields__icontains", "mime_type"
        ]
        private static let maximumSearchLength = 4096

        /// Rules that belong together, such as those of one view: of several values for "one of
        /// these" a single one is enough.
        mutating func add(_ rules: [FilterRule]) throws {
            var lists: [(type: Int, ids: [Int])] = []
            for rule in rules {
                guard let type = FilterRules.descriptor(for: rule.ruleType) else {
                    throw Problem.unclear(Problem.unknownFilter)
                }
                guard type.multi else {
                    let parameter = try Self.parameter(for: rule, of: type)
                    try add(parameter.value, for: parameter.name)
                    continue
                }
                let ids = try Self.ids(in: rule.value)
                if let index = lists.firstIndex(where: { $0.type == rule.ruleType }) {
                    lists[index].ids += ids.filter { !lists[index].ids.contains($0) }
                } else {
                    lists.append((rule.ruleType, ids))
                }
            }
            for list in lists { try add(list.ids, ofType: list.type) }
        }

        private mutating func add(_ ids: [Int], ofType type: Int) throws {
            if type == FilterRuleID.hasCustomFieldsAll || type == FilterRuleID.hasCustomFieldsAny {
                let legacy = ids.map { FilterRule(ruleType: type, value: String($0)) }
                for rule in FilterRules.transformLegacyFilterRules(legacy) {
                    try add(rule.value ?? "", for: Self.customFields)
                }
                return
            }
            guard let name = FilterRules.descriptor(for: type)?.filtervar else { return }
            // Documents have one owner, and the server takes only one.
            if type == FilterRuleID.sharedByUser, ids.count > 1 { throw Problem.unclear(Problem.unknownFilter) }
            try add(Self.joined(ids), for: name)
        }

        private mutating func add(_ value: String, for name: String) throws {
            guard let known = values[name], known != value else {
                values[name] = value
                return
            }
            if name == Self.anyTag {
                try narrowAnyTag(known, value)
            } else {
                values[name] = try Self.combined(known, value, for: name)
            }
        }

        /// The server knows "one of these tags" only once per request.
        private mutating func narrowAnyTag(_ known: String, _ added: String) throws {
            let first = Set(try Self.ids(in: known)), second = Set(try Self.ids(in: added))
            if first.isSubset(of: second) { return }
            if second.isSubset(of: first) {
                values[Self.anyTag] = added
            } else if second.count == 1 {
                try add(added, for: Self.allTags)
            } else if first.count == 1 {
                values[Self.anyTag] = added
                try add(known, for: Self.allTags)
            } else {
                throw Problem.unclear(Problem.notCombinable)
            }
        }

        // MARK: Search

        /// Everything collected, in a form the server accepts: it takes only one kind of search at
        /// a time, apart from `query`, which goes along with a text or a title.
        func finished() throws -> [String: String] {
            var result = values
            if let title = result[Self.title], let text = result[Self.text] {
                // Every word has to be found somewhere, and the longest one of the title in the title.
                let words = title.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard let word = words.filter({ $0.allSatisfy { $0.isASCII } }).max(by: { $0.count < $1.count }) else {
                    throw Problem.unclear(Problem.notCombinable)
                }
                result[Self.title] = nil
                result[Self.text] = Self.joinedWords(text, title)
                let part = "title__icontains"
                result[part] = try result[part].map { try Self.combined($0, word, for: part) } ?? word
            }
            let searches = [Self.text, Self.title, Self.query].compactMap { result[$0] }
            if result[Self.similar] != nil, !searches.isEmpty { throw Problem.unclear(Problem.similarWithText) }
            guard searches.allSatisfy({ $0.unicodeScalars.count <= Self.maximumSearchLength }) else {
                throw Problem.unclear(Problem.tooLong)
            }
            return result
        }

        private static func joinedWords(_ first: String, _ second: String) -> String {
            let known = first.split(whereSeparator: { $0.isWhitespace })
            let added = second.split(whereSeparator: { $0.isWhitespace }).filter { !known.contains($0) }
            return (known + added).joined(separator: " ")
        }

        // MARK: Two values for one parameter

        private static func combined(_ first: String, _ second: String, for name: String) throws -> String {
            switch name {
            case text, title:
                return joinedWords(first, second)
            case query:
                return "(\(first)) AND (\(second))"
            case customFields:
                return "[\"AND\",[\(first),\(second)]]"
            case similar:
                throw Problem.unclear(Problem.notCombinable)
            case _ where partsOfText.contains(name):
                if first.localizedCaseInsensitiveContains(second) { return first }
                if second.localizedCaseInsensitiveContains(first) { return second }
                throw Problem.unclear(Problem.notCombinable)
            case _ where name.hasSuffix("__id__all") || name.hasSuffix("__id__none"):
                return joined(Set(try ids(in: first)).union(try ids(in: second)).sorted())
            case _ where name.hasSuffix("__id__in"):
                let common = Set(try ids(in: first)).intersection(try ids(in: second))
                guard !common.isEmpty else { throw Problem.contradiction }
                return joined(common.sorted())
            case _ where name.hasSuffix("__gt") || name.hasSuffix("__gte"):
                return isSmaller(first, second) ? second : first
            case _ where name.hasSuffix("__lt") || name.hasSuffix("__lte"):
                return isSmaller(first, second) ? first : second
            default:
                // Nothing can have two different values at once.
                throw Problem.contradiction
            }
        }

        private static func isSmaller(_ first: String, _ second: String) -> Bool {
            if let one = Int(first), let other = Int(second) { return one < other }
            return first < second
        }

        // MARK: Reading a rule

        private static func parameter(
            for rule: FilterRule, of type: FilterRuleTypeDescriptor
        ) throws -> (name: String, value: String) {
            if let isNull = type.isNullFiltervar {
                if rule.value == nil { return (isNull, FilterRules.queryValue(true)) }
                if rule.value == String(FilterRuleID.negativeNullFilterValue) { return (isNull, FilterRules.queryValue(false)) }
            }
            let value = rule.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if type.datatype != "boolean", !isClear(value, for: type) { throw Problem.unclear(Problem.unknownFilter) }
            // Names and spellings are the same as for a view without anything else.
            guard let parameter = FilterRules.queryParams(from: [FilterRule(ruleType: rule.ruleType, value: value)]).first else {
                throw Problem.unclear(Problem.unknownFilter)
            }
            return (parameter.key, parameter.value)
        }

        private static func isClear(_ value: String, for type: FilterRuleTypeDescriptor) -> Bool {
            if type.id == FilterRuleID.customFieldsQuery {
                return (try? JSONSerialization.jsonObject(with: Data(value.utf8))) is [Any]
            }
            switch type.datatype {
            case "string": return !value.isEmpty
            case "date": return value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
            default: return Int(value) != nil
            }
        }

        private static func ids(in value: String?) throws -> [Int] {
            let parts = (value ?? "").split(separator: ",", omittingEmptySubsequences: false)
            let ids = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard ids.count == parts.count else { throw Problem.unclear(Problem.unknownFilter) }
            return ids
        }

        private static func joined(_ ids: [Int]) -> String {
            ids.map(String.init).joined(separator: ",")
        }
    }
}
