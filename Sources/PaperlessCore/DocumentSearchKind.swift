import Foundation

/// What the text in the filter card is compared with (F6).
public enum DocumentSearchKind: Int, CaseIterable {
    case titleContent
    case title
    case asn
    case mimeType
    case duplicates
    case fulltext

    public var title: String {
        switch self {
        case .titleContent: return "Titel & Inhalt"
        case .title: return "Titel"
        case .asn: return "ASN"
        case .mimeType: return "Dateityp"
        case .duplicates: return "Duplikate"
        case .fulltext: return "Erweiterte Suche"
        }
    }

    public var placeholder: String {
        switch self {
        case .titleContent, .title: return "Suchbegriff eingeben …"
        case .asn: return "Nummer eingeben …"
        case .mimeType: return "Zum Beispiel application/pdf"
        case .duplicates: return "Zeigt Dokumente, die mehrfach vorhanden sind"
        case .fulltext: return "Zum Beispiel title:Rechnung AND created:2026"
        }
    }

    /// The rule for a text. A search from elsewhere, such as the top bar, looks at title and
    /// contents if the kind has no use for a text.
    public func rule(for text: String) -> FilterRule? {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        switch self {
        case .titleContent, .asn, .duplicates: return FilterRule(ruleType: FilterRuleID.simpleText, value: term)
        case .title: return FilterRule(ruleType: FilterRuleID.simpleTitle, value: term)
        case .mimeType: return FilterRule(ruleType: FilterRuleID.mimeType, value: term)
        case .fulltext: return FilterRule(ruleType: FilterRuleID.fulltextQuery, value: term)
        }
    }
}

public enum ASNComparison: Int, CaseIterable {
    case equals
    case greater
    case less
    case isSet
    case isMissing

    public var title: String {
        switch self {
        case .equals: return "ist gleich"
        case .greater: return "größer als"
        case .less: return "kleiner als"
        case .isSet: return "vergeben"
        case .isMissing: return "nicht vergeben"
        }
    }

    public var needsNumber: Bool { self != .isSet && self != .isMissing }
}

/// Whose documents are shown. The numbers are the user who asks.
public enum OwnerFilter: Equatable {
    case everyone
    case mine(Int)
    case sharedWithMe(Int)
    case sharedByMe(Int)
    case unowned

    public var rule: FilterRule? {
        switch self {
        case .everyone: return nil
        case .mine(let user): return FilterRule(ruleType: FilterRuleID.owner, value: String(user))
        case .sharedWithMe(let user): return FilterRule(ruleType: FilterRuleID.ownerDoesNotInclude, value: String(user))
        case .sharedByMe(let user): return FilterRule(ruleType: FilterRuleID.sharedByUser, value: String(user))
        case .unowned: return FilterRule(ruleType: FilterRuleID.ownerIsNull, value: "true")
        }
    }

    public var title: String {
        switch self {
        case .everyone: return "Alle"
        case .mine: return "Meine Dokumente"
        case .sharedWithMe: return "Mit mir geteilt"
        case .sharedByMe: return "Von mir geteilt"
        case .unowned: return "Ohne Besitzer"
        }
    }

    public static func all(user: Int) -> [OwnerFilter] {
        [.everyone, .mine(user), .sharedWithMe(user), .sharedByMe(user), .unowned]
    }
}

/// Ranges that are picked with one click.
public enum DateRangePreset: CaseIterable {
    case last7Days
    case last30Days
    case thisYear

    public var title: String {
        switch self {
        case .last7Days: return "Letzte 7 Tage"
        case .last30Days: return "Letzte 30 Tage"
        case .thisYear: return "Dieses Jahr"
        }
    }

    public func range(today: Date, calendar: Calendar = .current) -> (from: String, to: String) {
        let to = DateFormatting.formatISODateOnly(today)
        func daysAgo(_ days: Int) -> String {
            DateFormatting.formatISODateOnly(calendar.date(byAdding: .day, value: -days, to: today) ?? today)
        }
        switch self {
        case .last7Days: return (daysAgo(7), to)
        case .last30Days: return (daysAgo(30), to)
        case .thisYear: return (String(format: "%04d-01-01", calendar.component(.year, from: today)), to)
        }
    }
}

// MARK: - Changing the Filter

extension AdvancedFilterState {
    // MARK: Tags

    public func tagState(of id: Int) -> QuickFilter.PillState {
        Self.state(of: id, selected: tagsAll.union(tagsAny), excluded: tagsNone)
    }

    /// - Parameter matchesAny: Whether one of the picked tags is enough.
    public mutating func toggleTag(_ id: Int, exclude: Bool, matchesAny: Bool) {
        var selected = tagsAll.union(tagsAny)
        Self.toggle(id, exclude: exclude, selected: &selected, excluded: &tagsNone)
        setTags(selected, matchesAny: matchesAny)
    }

    public mutating func setTagsMatchAny(_ matchesAny: Bool) {
        setTags(tagsAll.union(tagsAny), matchesAny: matchesAny)
    }

    private mutating func setTags(_ selected: Set<Int>, matchesAny: Bool) {
        tagsAll = matchesAny ? [] : selected
        tagsAny = matchesAny ? selected : []
    }

    public var tagCount: Int { tagsAll.count + tagsAny.count + tagsNone.count }

    public mutating func clearTags() {
        tagsAll = []
        tagsAny = []
        tagsNone = []
    }

    // MARK: Storage Paths and Fields

    public func storagePathState(of id: Int) -> QuickFilter.PillState {
        Self.state(of: id, selected: storagePathIds, excluded: excludedStoragePathIds)
    }

    public mutating func toggleStoragePath(_ id: Int, exclude: Bool) {
        Self.toggle(id, exclude: exclude, selected: &storagePathIds, excluded: &excludedStoragePathIds)
    }

    public func customFieldState(of id: Int) -> QuickFilter.PillState {
        customFieldIds.contains(id) ? .active : .normal
    }

    public mutating func toggleCustomField(_ id: Int) {
        if customFieldIds.remove(id) == nil { customFieldIds.insert(id) }
    }

    private static func state(of id: Int, selected: Set<Int>, excluded: Set<Int>) -> QuickFilter.PillState {
        if excluded.contains(id) { return .excluded }
        return selected.contains(id) ? .active : .normal
    }

    /// Something is either looked for or left out, never both.
    private static func toggle(_ id: Int, exclude: Bool, selected: inout Set<Int>, excluded: inout Set<Int>) {
        let state = self.state(of: id, selected: selected, excluded: excluded)
        selected.remove(id)
        excluded.remove(id)
        if exclude, state != .excluded { excluded.insert(id) }
        if !exclude, state == .normal { selected.insert(id) }
    }

    // MARK: Dates

    /// How many of the two dates have a limit.
    public var dateCount: Int {
        func isSet(_ from: String?, _ to: String?) -> Int { from == nil && to == nil ? 0 : 1 }
        return isSet(createdFrom, createdTo) + isSet(addedFrom, addedTo)
    }

    // MARK: Archive Number

    public var asnComparison: ASNComparison? {
        if asnEquals != nil { return .equals }
        if asnGt != nil { return .greater }
        if asnLt != nil { return .less }
        return asnIsNull.map { $0 ? .isMissing : .isSet }
    }

    public var asnNumber: Int? { asnEquals ?? asnGt ?? asnLt }

    /// A comparison that waits for its number filters nothing yet.
    public mutating func setASN(_ comparison: ASNComparison?, number: Int?) {
        asnEquals = comparison == .equals ? number : nil
        asnGt = comparison == .greater ? number : nil
        asnLt = comparison == .less ? number : nil
        switch comparison {
        case .isSet?: asnIsNull = false
        case .isMissing?: asnIsNull = true
        default: asnIsNull = nil
        }
    }
}
