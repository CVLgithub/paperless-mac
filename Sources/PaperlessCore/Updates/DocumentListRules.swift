import Foundation

/// What filters and sorting look at and what can be changed in the app. A list entry leaves some of it
/// out, see `DocumentFields.list`; that is `nil` here and equal to nothing.
public struct DocumentTraits: Equatable {
    public var title: String
    public var created: String
    public var correspondent: Int?
    public var documentType: Int?
    public var storagePath: Int?
    public var archiveSerialNumber: Int?
    public var tags: Set<Int>
    public var customFields: [Int: AnyCodableValue]?
    public var owner: Int?
    public var noteCount: Int?

    public init(_ document: PaperlessDocument) {
        title = document.displayTitle
        created = String((document.effectiveCreatedDateString ?? "").prefix(10))
        correspondent = document.correspondent
        documentType = document.documentType
        storagePath = document.storagePath
        archiveSerialNumber = document.archiveSerialNumber
        tags = Set(document.tags ?? [])
        customFields = document.customFields.map { fields in
            Dictionary(fields.map { ($0.field, $0.value) }, uniquingKeysWith: { $1 })
        }
        owner = document.owner
        noteCount = document.notes?.count
    }

    private var isComplete: Bool { customFields != nil && noteCount != nil }

    /// Whether both are known to be the same.
    func equals(_ other: DocumentTraits) -> Bool { isComplete && self == other }

    func hasCustomFields(of other: DocumentTraits) -> Bool { customFields != nil && customFields == other.customFields }

    /// What a bulk action makes of it, as far as that is known beforehand.
    public func applying(_ method: DocumentBulkEditMethod, _ parameters: [String: AnyCodableValue]) -> DocumentTraits {
        var result = self
        func id(_ name: String) -> Int? {
            if case .int(let id)? = parameters[name] { return id }
            return nil
        }
        func ids(_ name: String) -> [Int] { (parameters[name]?.arrayValue ?? []).compactMap { $0.intValue } }
        switch method {
        case .setCorrespondent: result.correspondent = id("correspondent")
        case .setDocumentType: result.documentType = id("document_type")
        case .setStoragePath: result.storagePath = id("storage_path")
        case .addTag: id("tag").map { _ = result.tags.insert($0) }
        case .removeTag: id("tag").map { _ = result.tags.remove($0) }
        case .modifyTags: result.tags = result.tags.union(ids("add_tags")).subtracting(ids("remove_tags"))
        case .modifyCustomFields:
            let values = parameters["add_custom_fields"]?.objectValue ?? [:]
            for (key, value) in values {
                if let id = Int(key) { result.customFields?[id] = value }
            }
            for id in ids("add_custom_fields") { result.customFields?[id] = AnyCodableValue.null }
            for id in ids("remove_custom_fields") { result.customFields?.removeValue(forKey: id) }
        case .setPermissions, .runWorkflow: break
        }
        return result
    }
}

/// Filter and sorting of the shown list. Tells what a change of one document means for it, so that
/// not every saved title loads all documents again.
public struct DocumentListRules {
    public enum Effect: Equatable {
        /// Same place in the list; showing the new values is enough.
        case stays
        /// It does not match the filter any more.
        case leaves
        /// Only the server can tell.
        case uncertain
    }

    private let request: DocumentQuery.Request
    private let sortField: SortField
    private let inboxTagIDs: Set<Int>

    public init(request: DocumentQuery.Request, sortField: SortField, inboxTagIDs: Set<Int>) {
        self.request = request
        self.sortField = sortField
        self.inboxTagIDs = inboxTagIDs
    }

    public func effect(from old: DocumentTraits, to new: DocumentTraits, textChanged: Bool = false) -> Effect {
        guard case .parameters(let parameters) = request else { return .stays }
        var isUncertain = isMoved(from: old, to: new)
        for (name, value) in parameters {
            switch check(name, value, from: old, to: new, textChanged: textChanged) {
            case .stays: continue
            case .leaves: return .leaves
            case .uncertain: isUncertain = true
            }
        }
        return isUncertain ? .uncertain : .stays
    }

    // MARK: - Sorting

    private func isMoved(from old: DocumentTraits, to new: DocumentTraits) -> Bool {
        switch sortField {
        case .created: return old.created != new.created
        case .title: return old.title != new.title
        case .documentType: return old.documentType != new.documentType
        case .added, .other("id"), .other("page_count"): return false
        case .other("correspondent__name"): return old.correspondent != new.correspondent
        case .other("storage_path__name"): return old.storagePath != new.storagePath
        case .other("archive_serial_number"): return old.archiveSerialNumber != new.archiveSerialNumber
        case .other("num_notes"): return old.noteCount == nil || old.noteCount != new.noteCount
        case .other("owner"): return old.owner != new.owner
        case .other(let field) where field.hasPrefix("custom_field_"): return !old.hasCustomFields(of: new)
        // Among them the date of the last change, which is a new one now.
        case .other: return true
        }
    }

    // MARK: - Filters

    private func check(
        _ name: String, _ value: String, from old: DocumentTraits, to new: DocumentTraits, textChanged: Bool
    ) -> Effect {
        func matches(_ isMatching: Bool) -> Effect { isMatching ? .stays : .leaves }
        func unlessChanged<Value: Equatable>(_ field: KeyPath<DocumentTraits, Value>) -> Effect {
            old[keyPath: field] == new[keyPath: field] ? .stays : .uncertain
        }

        switch name {
        case "is_in_inbox":
            guard old.tags != new.tags else { return .stays }
            guard !inboxTagIDs.isEmpty else { return .uncertain }
            return matches(!new.tags.isDisjoint(with: inboxTagIDs) == (value == FilterRules.queryValue(true)))
        case "is_tagged":
            return old.tags == new.tags ? .stays : matches(!new.tags.isEmpty == (value == FilterRules.queryValue(true)))
        case "tags__id__all": return old.tags == new.tags ? .stays : matches(new.tags.isSuperset(of: ids(value)))
        case "tags__id__in": return old.tags == new.tags ? .stays : matches(!new.tags.isDisjoint(with: ids(value)))
        case "tags__id__none": return old.tags == new.tags ? .stays : matches(new.tags.isDisjoint(with: ids(value)))
        case "title__icontains":
            return old.title == new.title ? .stays : matches(new.title.localizedCaseInsensitiveContains(value))
        case "archive_serial_number", "archive_serial_number__isnull", "archive_serial_number__gt", "archive_serial_number__lt":
            guard old.archiveSerialNumber != new.archiveSerialNumber else { return .stays }
            return matches(isMatching(new.archiveSerialNumber, name, value))
        case FilterRuleID.simpleTitleParameter: return unlessChanged(\.title)
        case FilterRuleID.simpleTextParameter: return textChanged ? .uncertain : unlessChanged(\.title)
        case "content__icontains": return textChanged ? .uncertain : .stays
        // Can name every field.
        case "query": return old.equals(new) && !textChanged ? .stays : .uncertain
        case "custom_field_query", "custom_fields__icontains", "has_custom_fields", "custom_fields__id__none":
            return old.hasCustomFields(of: new) ? .stays : .uncertain
        // Nothing that is saved here.
        case "mime_type", "has_duplicates", "more_like_id": return .stays
        case _ where name.hasPrefix("added__"): return .stays
        case _ where name.hasPrefix("created__"):
            return old.created == new.created ? .stays : matches(isMatching(day: new.created, name, value))
        case _ where name.hasPrefix("correspondent__"):
            return old.correspondent == new.correspondent ? .stays : matches(isMatching(new.correspondent, name, value))
        case _ where name.hasPrefix("document_type__"):
            return old.documentType == new.documentType ? .stays : matches(isMatching(new.documentType, name, value))
        case _ where name.hasPrefix("storage_path__"):
            return old.storagePath == new.storagePath ? .stays : matches(isMatching(new.storagePath, name, value))
        case _ where name.hasPrefix("owner__") || name.hasPrefix("shared_by__"): return unlessChanged(\.owner)
        default: return .uncertain
        }
    }

    private func isMatching(_ id: Int?, _ name: String, _ value: String) -> Bool {
        if name.hasSuffix("__isnull") { return (id == nil) == (value == FilterRules.queryValue(true)) }
        if name.hasSuffix("__none") { return id.map { !ids(value).contains($0) } ?? true }
        guard let id = id else { return false }
        if name.hasSuffix("__gt") { return Int(value).map { id > $0 } ?? false }
        if name.hasSuffix("__lt") { return Int(value).map { id < $0 } ?? false }
        return ids(value).contains(id)
    }

    /// Days are written as year, month and day, so they compare like numbers.
    private func isMatching(day: String, _ name: String, _ value: String) -> Bool {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        switch name {
        case "created__date__lt": return day < value
        case "created__date__gt": return day > value
        case "created__date__lte": return day <= value
        case "created__date__gte": return day >= value
        case "created__year": return parts[0] == Int(value)
        case "created__month": return parts[1] == Int(value)
        case "created__day": return parts[2] == Int(value)
        default: return true
        }
    }

    private func ids(_ value: String) -> Set<Int> {
        Set(value.split(separator: ",").compactMap { Int($0) })
    }
}
