import Foundation

// MARK: - Supporting Logic Types

public enum StudiumCalendarView: String, Equatable, Hashable, CaseIterable {
    case week
    case month
}

public struct StudiumPositionedEvent: Equatable {
    public let event: StudiumEvent
    /// Minutes from `StudiumLogic.gridStartHour`.
    public let top: Int
    /// Duration in minutes (at least `StudiumLogic.gridMinEventMinutes`).
    public let height: Int
    /// 0-based column inside the overlap cluster.
    public let column: Int
    /// Total number of columns in the overlap cluster.
    public let columns: Int

    public init(event: StudiumEvent, top: Int, height: Int, column: Int, columns: Int) {
        self.event = event
        self.top = top
        self.height = height
        self.column = column
        self.columns = columns
    }
}

public struct StudiumCalendarHeading: Equatable {
    /// Big heading: the month(s) shown, e.g. `"November / Dezember 2026"`.
    public let main: String
    /// The same for narrow windows, longest first, e.g. `"Nov. / Dez. 2026"`.
    public let shorter: [String]
    /// Week view only: `"KW 49"`.
    public let week: String
    /// Week view only: `"30. Nov. – 6. Dez."`.
    public let days: String
    /// Relative position to today: `"diese Woche"`, `"vor 2 Monaten"`, etc.
    public let relative: String
    public let isCurrent: Bool

    public init(
        main: String, shorter: [String] = [], week: String, days: String, relative: String, isCurrent: Bool
    ) {
        self.main = main
        self.shorter = shorter
        self.week = week
        self.days = days
        self.relative = relative
        self.isCurrent = isCurrent
    }
}

public struct StudiumAttendanceCounts: Equatable {
    public let attended: Int
    public let absent: Int
    public let excused: Int
    public let open: Int

    public init(attended: Int, absent: Int, excused: Int, open: Int) {
        self.attended = attended
        self.absent = absent
        self.excused = excused
        self.open = open
    }
}

public struct StudiumSeriesSummary: Equatable, Identifiable {
    public var id: Int { seriesId }
    public let seriesId: Int
    public let series: StudiumSeriesRef
    public let label: String
    public let total: Int
    public let held: Int
    public let documented: Int
    public let gaps: Int
    public let attended: Int
    public let absent: Int
    public let excused: Int
    public let open: Int
    public let settled: Int
    public let cancelled: Int
    public let upcoming: Int
    public let quota: Double?

    public init(
        seriesId: Int,
        series: StudiumSeriesRef,
        label: String,
        total: Int,
        held: Int,
        documented: Int,
        gaps: Int,
        attended: Int,
        absent: Int,
        excused: Int,
        open: Int,
        settled: Int,
        cancelled: Int,
        upcoming: Int,
        quota: Double?
    ) {
        self.seriesId = seriesId
        self.series = series
        self.label = label
        self.total = total
        self.held = held
        self.documented = documented
        self.gaps = gaps
        self.attended = attended
        self.absent = absent
        self.excused = excused
        self.open = open
        self.settled = settled
        self.cancelled = cancelled
        self.upcoming = upcoming
        self.quota = quota
    }
}

public struct StudiumCandidateDocument: Equatable {
    public let id: Int
    public let documentType: Int?
    public let tags: [Int]?
    /// ISO date (`YYYY-MM-DD`).
    public let created: String?
    public let correspondent: Int?

    public init(
        id: Int,
        documentType: Int? = nil,
        tags: [Int]? = nil,
        created: String? = nil,
        correspondent: Int? = nil
    ) {
        self.id = id
        self.documentType = documentType
        self.tags = tags
        self.created = created
        self.correspondent = correspondent
    }
}

public struct StudiumEventGroup: Equatable, Identifiable {
    public var id: String { key }
    public let key: String
    public let title: String
    public let events: [StudiumEvent]

    public init(key: String, title: String, events: [StudiumEvent]) {
        self.key = key
        self.title = title
        self.events = events
    }
}

public enum StudiumAssignmentSelection: Equatable {
    case none
    case unassigned
    case event(Int)
}

public enum StudiumEventSort: String, Equatable, Hashable, CaseIterable {
    case asc
    case desc
}

public enum StudiumQuickFilterId: String, Equatable, Hashable, CaseIterable {
    case all
    case gaps
    case absent
    case attendanceOpen = "attendance_open"
    case upcoming
}

public struct StudiumQuickFilter: Equatable, Identifiable {
    public let id: StudiumQuickFilterId
    public let label: String
    public let statuses: [StudiumEventStatus]
    public let attendance: StudiumAttendanceFilter

    public init(
        id: StudiumQuickFilterId,
        label: String,
        statuses: [StudiumEventStatus],
        attendance: StudiumAttendanceFilter
    ) {
        self.id = id
        self.label = label
        self.statuses = statuses
        self.attendance = attendance
    }
}

public struct StudiumEventFilterState: Equatable {
    public var correspondent: Int?
    public var series: Int?
    /// Empty means every status.
    public var statuses: Set<StudiumEventStatus>
    public var attendance: StudiumAttendanceFilter
    /// `YYYY-MM-DD`, empty = open start.
    public var from: String
    /// `YYYY-MM-DD`, empty = open end.
    public var to: String
    public var onlyPast: Bool
    public var showUnmapped: Bool
    public var sort: StudiumEventSort

    public init(
        correspondent: Int? = nil,
        series: Int? = nil,
        statuses: Set<StudiumEventStatus> = [],
        attendance: StudiumAttendanceFilter = .all,
        from: String = "",
        to: String = "",
        onlyPast: Bool = false,
        showUnmapped: Bool = false,
        sort: StudiumEventSort = .desc
    ) {
        self.correspondent = correspondent
        self.series = series
        self.statuses = statuses
        self.attendance = attendance
        self.from = from
        self.to = to
        self.onlyPast = onlyPast
        self.showUnmapped = showUnmapped
        self.sort = sort
    }
}

public struct StudiumProblemGroup<T: Equatable>: Equatable {
    public let key: String
    public let title: String
    public let items: [T]

    public init(key: String, title: String, items: [T]) {
        self.key = key
        self.title = title
        self.items = items
    }
}

public struct StudiumPreviewSummary: Equatable {
    public let hasChanges: Bool
    public let totalAffected: Int
    public let headline: String
    public let details: [String]
    public let summaryText: String

    public init(
        hasChanges: Bool,
        totalAffected: Int,
        headline: String,
        details: [String],
        summaryText: String
    ) {
        self.hasChanges = hasChanges
        self.totalAffected = totalAffected
        self.headline = headline
        self.details = details
        self.summaryText = summaryText
    }
}

// MARK: - Pure Business Logic

public enum StudiumLogic {
    public static let gridStartHour = 7
    public static let gridEndHour = 20
    public static let gridMinEventMinutes = 30
    public static let gridStartMinutes = gridStartHour * 60
    public static let gridEndMinutes = gridEndHour * 60
    public static let gridMinutes = gridEndMinutes - gridStartMinutes

    public static let dateCandidateWindowDays = 7
    public static let dateCandidateLimit = 3
    public static let gapDocumentWindowDays = 3

    public static let weekdaysShort = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    public static let weekdaysLong = [
        "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"
    ]
    public static let monthNames = [
        "Januar", "Februar", "März", "April", "Mai", "Juni",
        "Juli", "August", "September", "Oktober", "November", "Dezember"
    ]

    public static let quickFilters: [StudiumQuickFilter] = [
        StudiumQuickFilter(id: .all, label: "Alle", statuses: [], attendance: .all),
        StudiumQuickFilter(id: .gaps, label: "Lücken", statuses: [.gap], attendance: .all),
        StudiumQuickFilter(id: .absent, label: "Abwesend", statuses: [], attendance: .absent),
        StudiumQuickFilter(
            id: .attendanceOpen,
            label: "Anwesenheit offen",
            statuses: [.documented, .gap, .done, .optional, .pending],
            attendance: .open
        ),
        StudiumQuickFilter(id: .upcoming, label: "Bevorstehend", statuses: [.upcoming], attendance: .all)
    ]

    private static let germanLocale = Locale(identifier: "de_DE")
    private static let boolNSNumberType = type(of: NSNumber(value: true))

    // MARK: - API Level Gate & Core Helpers

    /// Evaluates the response of `GET /api/studium/meta/`.
    /// Network, 401, and 5xx errors stay `.unknown`; only 2xx `application/json`
    /// with a numeric `api_level` counts as `.ok` (if >= 2) or `.outdated`.
    /// Everything else (e.g. HTML 200 or 404) is treated as an outdated level-1 server.
    public static func apiStateFromMeta(
        ok: Bool,
        status: Int,
        contentType: String,
        body: Any?
    ) -> StudiumApiState {
        if status == 0 || status == 401 || status >= 500 {
            return .unknown
        }
        if ok && contentType.lowercased().contains("application/json"),
           let level = extractNumericAPILevel(from: body) {
            return StudiumApiState(
                status: level >= StudiumConstants.apiLevel ? .ok : .outdated,
                apiLevel: level
            )
        }
        return StudiumApiState(status: .outdated, apiLevel: 1)
    }

    private static func extractNumericAPILevel(from body: Any?) -> Int? {
        guard let dict = body as? [String: Any], let raw = dict["api_level"] else {
            return nil
        }
        if raw is Bool || raw is String {
            return nil
        }
        if let num = raw as? NSNumber {
            if type(of: num) == boolNSNumberType {
                return nil
            }
            let doubleVal = num.doubleValue
            guard doubleVal.isFinite else { return nil }
            return Int(doubleVal)
        }
        if let intVal = raw as? Int {
            return intVal
        }
        if let doubleVal = raw as? Double, doubleVal.isFinite {
            return Int(doubleVal)
        }
        return nil
    }

    /// Returns hints that have not been dismissed.
    public static func activeHints(
        hints: [StudiumHint],
        dismissed: [StudiumHint]?
    ) -> [StudiumHint] {
        guard let dismissed = dismissed, !dismissed.isEmpty else {
            return hints
        }
        let dismissedSet = Set(dismissed)
        return hints.filter { !dismissedSet.contains($0) }
    }

    /// Number of real assignment problems (items that only carry hints are excluded).
    public static func countProblems(_ items: [StudiumProblemItem]) -> Int {
        items.reduce(0) { $0 + ($1.problem != nil ? 1 : 0) }
    }

    /// Splits `items` into consecutive chunks of at most `size` elements.
    public static func chunk<T>(_ items: [T], size: Int) -> [[T]] {
        guard size > 0, !items.isEmpty else { return [] }
        var result: [[T]] = []
        result.reserveCapacity((items.count + size - 1) / size)
        var index = 0
        while index < items.count {
            let end = min(index + size, items.count)
            result.append(Array(items[index..<end]))
            index = end
        }
        return result
    }

    // MARK: - Series & Display Helpers

    public static func moduleColor(correspondentId: Int) -> String {
        let palette = StudiumConstants.moduleColorPalette
        guard !palette.isEmpty else { return StudiumConstants.neutralSeriesColor }
        return palette[abs(correspondentId) % palette.count]
    }

    public static func seriesDisplayShortName(_ series: StudiumSeriesRef) -> String {
        seriesDisplayShortName(shortName: series.shortName, code: series.code, name: series.name)
    }

    public static func seriesDisplayShortName(shortName: String?, code: String?, name: String?) -> String {
        if let short = shortName, !short.isEmpty { return short }
        if let code = code, !code.isEmpty { return code }
        if let name = name, !name.isEmpty { return name }
        return ""
    }

    public static func seriesColor(_ series: StudiumSeriesRef?) -> String {
        guard let series = series else {
            return StudiumConstants.neutralSeriesColor
        }
        return series.color.isEmpty ? moduleColor(correspondentId: series.correspondent) : series.color
    }

    public static func eventTitle(_ event: StudiumEvent) -> String {
        if let label = event.label, !label.isEmpty {
            return label
        }
        let trimmed = event.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Termin" : trimmed
    }

    public static func eventLongLabel(_ event: StudiumEvent, calendar: Calendar = .current) -> String {
        "\(eventTitle(event)) · \(formatWeekdayDate(eventDate(event, calendar: calendar), calendar: calendar))"
    }

    // MARK: - Date / Week / Month Calendar Helpers

    public static func pad2(_ value: Int) -> String {
        value < 10 && value >= 0 ? "0\(value)" : "\(value)"
    }

    /// Local date as `YYYY-MM-DD`.
    public static func toDateKey(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Parses `YYYY-MM-DD` into local midnight, returning `nil` if invalid.
    public static func parseDateKey(_ key: String?, calendar: Calendar = .current) -> Date? {
        guard let key = key, key.count == 10 else { return nil }
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = calendar.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        guard let date = calendar.date(from: comps) else { return nil }
        return toDateKey(date, calendar: calendar) == key ? date : nil
    }

    /// Calendar day of an event as `YYYY-MM-DD` in the server's offset string.
    public static func eventDayKey(_ event: StudiumEvent) -> String {
        String(event.start.prefix(10))
    }

    /// The local day an event is shown on. All-day events keep their server calendar day.
    public static func eventDate(_ event: StudiumEvent, calendar: Calendar = .current) -> Date {
        if event.allDay, let day = parseDateKey(eventDayKey(event), calendar: calendar) {
            return day
        }
        return DateFormatting.parsePaperlessDate(event.start)
            ?? parseDateKey(eventDayKey(event), calendar: calendar)
            ?? Date(timeIntervalSince1970: 0)
    }

    public static func addDays(_ date: Date, days: Int, calendar: Calendar = .current) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: days, to: startOfDay) ?? startOfDay
    }

    /// 0 = Monday ... 6 = Sunday.
    public static func weekdayIndex(_ date: Date, calendar: Calendar = .current) -> Int {
        // Foundation weekday: 1 = Sunday, 2 = Monday ... 7 = Saturday
        let foundationWeekday = calendar.component(.weekday, from: date)
        return (foundationWeekday + 5) % 7
    }

    /// Monday (00:00 local) of the week containing `date`.
    public static func startOfWeek(_ date: Date, calendar: Calendar = .current) -> Date {
        addDays(date, days: -weekdayIndex(date, calendar: calendar), calendar: calendar)
    }

    /// Seven dates (Monday through Sunday) of the week containing `date`.
    public static func weekDays(_ date: Date, calendar: Calendar = .current) -> [Date] {
        let monday = startOfWeek(date, calendar: calendar)
        return (0..<7).map { addDays(monday, days: $0, calendar: calendar) }
    }

    /// Weeks (Monday first) covering the month of `date`, including leading/trailing days.
    public static func monthGrid(_ date: Date, calendar: Calendar = .current) -> [[Date]] {
        let comps = calendar.dateComponents([.year, .month], from: date)
        guard let first = calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)),
              let nextMonth = calendar.date(byAdding: .month, value: 1, to: first),
              let last = calendar.date(byAdding: .day, value: -1, to: nextMonth) else {
            return []
        }
        var weeks: [[Date]] = []
        var cursor = startOfWeek(first, calendar: calendar)
        while cursor <= last {
            weeks.append(weekDays(cursor, calendar: calendar))
            cursor = addDays(cursor, days: 7, calendar: calendar)
        }
        return weeks
    }

    public static func visibleRange(
        view: StudiumCalendarView,
        date: Date,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date) {
        switch view {
        case .week:
            let days = weekDays(date, calendar: calendar)
            return (days[0], days[6])
        case .month:
            let weeks = monthGrid(date, calendar: calendar)
            guard let first = weeks.first?.first, let last = weeks.last?.last else {
                let day = calendar.startOfDay(for: date)
                return (day, day)
            }
            return (first, last)
        }
    }

    public static func shiftDate(
        view: StudiumCalendarView,
        date: Date,
        direction: Int,
        calendar: Calendar = .current
    ) -> Date {
        switch view {
        case .week:
            return addDays(date, days: direction * 7, calendar: calendar)
        case .month:
            let comps = calendar.dateComponents([.year, .month], from: date)
            let firstOfMonth = calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)) ?? date
            return calendar.date(byAdding: .month, value: direction, to: firstOfMonth) ?? firstOfMonth
        }
    }

    /// ISO 8601 calendar week (KW) of `date`.
    public static func isoWeek(_ date: Date, calendar: Calendar = .current) -> Int {
        let thursday = addDays(startOfWeek(date, calendar: calendar), days: 3, calendar: calendar)
        let year = calendar.component(.year, from: thursday)
        guard let firstJan = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else {
            return 1
        }
        let days = calendar.dateComponents([.day], from: firstJan, to: thursday).day ?? 0
        return (days / 7) + 1
    }

    public static func formatTime(_ iso: String, calendar: Calendar = .current) -> String {
        if let date = DateFormatting.parsePaperlessDate(iso) {
            let comps = calendar.dateComponents([.hour, .minute], from: date)
            return "\(pad2(comps.hour ?? 0)):\(pad2(comps.minute ?? 0))"
        }
        if iso.count >= 16 {
            let startIdx = iso.index(iso.startIndex, offsetBy: 11)
            let endIdx = iso.index(iso.startIndex, offsetBy: 16)
            return String(iso[startIdx..<endIdx])
        }
        return ""
    }

    public static func formatTimeRange(_ event: StudiumEvent, calendar: Calendar = .current) -> String {
        if event.allDay {
            return "ganztägig"
        }
        return "\(formatTime(event.start, calendar: calendar))–\(formatTime(event.end, calendar: calendar))"
    }

    /// Formats a date as `17.11.2026`.
    public static func formatDate(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(pad2(comps.day ?? 1)).\(pad2(comps.month ?? 1)).\(comps.year ?? 1970)"
    }

    /// Formats a date as `Di 17.11.2026`.
    public static func formatWeekdayDate(_ date: Date, calendar: Calendar = .current) -> String {
        "\(weekdaysShort[weekdayIndex(date, calendar: calendar)]) \(formatDate(date, calendar: calendar))"
    }

    /// Formats a date as `Di 17.11.`.
    public static func formatWeekdayDayMonth(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.month, .day], from: date)
        return "\(weekdaysShort[weekdayIndex(date, calendar: calendar)]) \(pad2(comps.day ?? 1)).\(pad2(comps.month ?? 1))."
    }

    public static func shortMonth(_ monthIndex: Int) -> String {
        guard monthIndex >= 0 && monthIndex < monthNames.count else { return "" }
        let name = monthNames[monthIndex]
        return name.count <= 4 ? name : "\(name.prefix(3))."
    }

    public static func rangeTitle(
        view: StudiumCalendarView,
        date: Date,
        range: (start: Date, end: Date),
        calendar: Calendar = .current
    ) -> String {
        if view == .month {
            let comps = calendar.dateComponents([.year, .month], from: date)
            let m = max(0, min(11, (comps.month ?? 1) - 1))
            return "\(monthNames[m]) \(comps.year ?? 1970)"
        }
        let sComps = calendar.dateComponents([.year, .month, .day], from: range.start)
        let eComps = calendar.dateComponents([.year, .month, .day], from: range.end)
        let sm = max(0, min(11, (sComps.month ?? 1) - 1))
        let em = max(0, min(11, (eComps.month ?? 1) - 1))
        if sm == em {
            return "\(sComps.day ?? 1).–\(eComps.day ?? 1). \(monthNames[em]) \(eComps.year ?? 1970)"
        }
        return "\(sComps.day ?? 1). \(monthNames[sm]) – \(eComps.day ?? 1). \(monthNames[em]) \(eComps.year ?? 1970)"
    }

    public static func calendarHeading(
        view: StudiumCalendarView,
        date: Date,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> StudiumCalendarHeading {
        func relativeLabel(_ diff: Int, _ labels: (String, String, String, String)) -> String {
            if diff == 0 { return labels.0 }
            if diff == 1 { return labels.1 }
            if diff == -1 { return labels.2 }
            return diff > 0 ? "in \(diff) \(labels.3)" : "vor \(-diff) \(labels.3)"
        }

        if view == .month {
            let dComps = calendar.dateComponents([.year, .month], from: date)
            let tComps = calendar.dateComponents([.year, .month], from: today)
            let diff = ((dComps.year ?? 0) - (tComps.year ?? 0)) * 12 + ((dComps.month ?? 1) - (tComps.month ?? 1))
            let m = max(0, min(11, (dComps.month ?? 1) - 1))
            return StudiumCalendarHeading(
                main: "\(monthNames[m]) \(dComps.year ?? 1970)",
                week: "",
                days: "",
                relative: relativeLabel(diff, ("dieser Monat", "nächster Monat", "letzter Monat", "Monaten")),
                isCurrent: diff == 0
            )
        }

        let start = startOfWeek(date, calendar: calendar)
        let end = addDays(start, days: 6, calendar: calendar)
        let sComps = calendar.dateComponents([.year, .month, .day], from: start)
        let eComps = calendar.dateComponents([.year, .month, .day], from: end)
        let sm = max(0, min(11, (sComps.month ?? 1) - 1))
        let em = max(0, min(11, (eComps.month ?? 1) - 1))
        let sy = sComps.year ?? 1970
        let ey = eComps.year ?? 1970

        let main: String
        var shorter: [String] = []
        if sm == em && sy == ey {
            main = "\(monthNames[sm]) \(sy)"
        } else {
            let brief = "\(shortMonth(sm)) / \(shortMonth(em)) \(ey)"
            if sy == ey {
                main = "\(monthNames[sm]) / \(monthNames[em]) \(ey)"
                shorter = [brief]
            } else {
                main = "\(monthNames[sm]) \(sy) / \(monthNames[em]) \(ey)"
                shorter = ["\(shortMonth(sm)) \(sy) / \(shortMonth(em)) \(ey)", brief]
            }
        }

        let days: String
        if sm == em {
            days = "\(sComps.day ?? 1).–\(eComps.day ?? 1). \(shortMonth(em))"
        } else {
            days = "\(sComps.day ?? 1). \(shortMonth(sm)) – \(eComps.day ?? 1). \(shortMonth(em))"
        }

        let todayWeekStart = startOfWeek(today, calendar: calendar)
        let dayDiff = calendar.dateComponents([.day], from: todayWeekStart, to: start).day ?? 0
        let weekDiff = Int((Double(dayDiff) / 7.0).rounded())

        return StudiumCalendarHeading(
            main: main,
            shorter: shorter,
            week: "KW \(isoWeek(date, calendar: calendar))",
            days: days,
            relative: relativeLabel(weekDiff, ("diese Woche", "nächste Woche", "letzte Woche", "Wochen")),
            isCurrent: weekDiff == 0
        )
    }

    // MARK: - Day Grid Layout & Grouping

    public static func clampEventToGrid(
        _ event: StudiumEvent,
        calendar: Calendar = .current
    ) -> (startMin: Int, endMin: Int) {
        let startDate = DateFormatting.parsePaperlessDate(event.start) ?? Date(timeIntervalSince1970: 0)
        let endDate = DateFormatting.parsePaperlessDate(event.end) ?? startDate
        let sComps = calendar.dateComponents([.hour, .minute], from: startDate)
        let eComps = calendar.dateComponents([.hour, .minute], from: endDate)
        let startMinutes = (sComps.hour ?? 0) * 60 + (sComps.minute ?? 0)
        let sameDay = toDateKey(startDate, calendar: calendar) == toDateKey(endDate, calendar: calendar)
        let endMinutes = sameDay ? ((eComps.hour ?? 0) * 60 + (eComps.minute ?? 0)) : 24 * 60

        var startMin = min(max(startMinutes, gridStartMinutes), gridEndMinutes)
        var endMin = min(max(endMinutes, gridStartMinutes), gridEndMinutes)
        if endMin - startMin < gridMinEventMinutes {
            if startMin + gridMinEventMinutes <= gridEndMinutes {
                endMin = startMin + gridMinEventMinutes
            } else {
                endMin = gridEndMinutes
                startMin = gridEndMinutes - gridMinEventMinutes
            }
        }
        return (startMin, endMin)
    }

    public static func layoutDayEvents(
        _ events: [StudiumEvent],
        calendar: Calendar = .current
    ) -> [StudiumPositionedEvent] {
        let items = events.map { event -> (event: StudiumEvent, startMin: Int, endMin: Int) in
            let clamped = clampEventToGrid(event, calendar: calendar)
            return (event, clamped.startMin, clamped.endMin)
        }.sorted { lhs, rhs in
            if lhs.startMin != rhs.startMin { return lhs.startMin < rhs.startMin }
            if lhs.endMin != rhs.endMin { return lhs.endMin > rhs.endMin }
            return lhs.event.id < rhs.event.id
        }

        var result: [StudiumPositionedEvent] = []
        var cluster: [(event: StudiumEvent, top: Int, height: Int, column: Int)] = []
        var columnEnds: [Int] = []
        var clusterEnd = -1

        func flush() {
            let totalCols = max(1, columnEnds.count)
            for item in cluster {
                result.append(StudiumPositionedEvent(
                    event: item.event,
                    top: item.top,
                    height: item.height,
                    column: item.column,
                    columns: totalCols
                ))
            }
            cluster.removeAll()
            columnEnds.removeAll()
            clusterEnd = -1
        }

        for item in items {
            if !cluster.isEmpty && item.startMin >= clusterEnd {
                flush()
            }
            let column: Int
            if let existing = columnEnds.firstIndex(where: { $0 <= item.startMin }) {
                column = existing
                columnEnds[existing] = item.endMin
            } else {
                column = columnEnds.count
                columnEnds.append(item.endMin)
            }
            clusterEnd = max(clusterEnd, item.endMin)
            cluster.append((
                event: item.event,
                top: item.startMin - gridStartMinutes,
                height: item.endMin - item.startMin,
                column: column
            ))
        }
        flush()
        return result
    }

    public static func groupEventsByDay(
        _ events: [StudiumEvent],
        calendar: Calendar = .current
    ) -> [String: [StudiumEvent]] {
        var map: [String: [StudiumEvent]] = [:]
        for event in events {
            let key = toDateKey(eventDate(event, calendar: calendar), calendar: calendar)
            map[key, default: []].append(event)
        }
        for key in map.keys {
            map[key]?.sort { lhs, rhs in
                let l = eventStartTimestamp(lhs)
                let r = eventStartTimestamp(rhs)
                if l != r { return l < r }
                return lhs.id < rhs.id
            }
        }
        return map
    }

    public static func groupDocumentsByDay(
        _ documents: [StudiumUnassignedDocument]
    ) -> [String: [StudiumUnassignedDocument]] {
        var map: [String: [StudiumUnassignedDocument]] = [:]
        for doc in documents {
            let key = String(doc.created.prefix(10))
            map[key, default: []].append(doc)
        }
        return map
    }

    // MARK: - Attendance & Series Statistics

    public static func isHeld(_ event: StudiumEvent) -> Bool {
        switch event.status {
        case .documented, .gap, .done, .optional, .pending:
            return true
        case .upcoming, .cancelled, .neutral:
            return false
        }
    }

    public static func isAttended(_ attendance: StudiumAttendance?) -> Bool {
        attendance == .present || attendance == .madeUp
    }

    public static func isSettled(_ status: StudiumEventStatus) -> Bool {
        status == .done || status == .optional
    }

    public static func attendanceCounts(_ events: [StudiumEvent]) -> StudiumAttendanceCounts {
        var attended = 0
        var absent = 0
        var excused = 0
        var open = 0
        for event in events {
            if !isHeld(event) || event.allDay { continue }
            switch event.effectiveAttendance {
            case .present, .madeUp: attended += 1
            case .absent: absent += 1
            case .excused: excused += 1
            case .none: open += 1
            }
        }
        return StudiumAttendanceCounts(attended: attended, absent: absent, excused: excused, open: open)
    }

    public static func attendanceQuota(_ events: [StudiumEvent]) -> Double? {
        let counts = attendanceCounts(events)
        let known = counts.attended + counts.absent
        return known > 0 ? Double(counts.attended) / Double(known) : nil
    }

    public static func formatQuota(_ quota: Double?) -> String {
        guard let quota = quota else { return "–" }
        return "\(Int((quota * 100.0).rounded())) %"
    }

    public static func summarizeSeries(_ events: [StudiumEvent]) -> [StudiumSeriesSummary] {
        var groups: [Int: [StudiumEvent]] = [:]
        for event in events {
            guard let series = event.series else { continue }
            groups[series.id, default: []].append(event)
        }

        var summaries: [StudiumSeriesSummary] = []
        for list in groups.values {
            guard let series = list.first?.series else { continue }
            let held = list.filter { isHeld($0) }
            let documented = held.filter { $0.status == .documented }.count
            let gaps = held.filter { $0.status == .gap }.count
            let cancelled = list.filter { $0.status == .cancelled }.count
            let counts = attendanceCounts(list)
            summaries.append(StudiumSeriesSummary(
                seriesId: series.id,
                series: series,
                label: "\(series.correspondentName) · \(seriesDisplayShortName(series))",
                total: list.count,
                held: held.count,
                documented: documented,
                gaps: gaps,
                attended: counts.attended,
                absent: counts.absent,
                excused: counts.excused,
                open: counts.open,
                settled: held.count - documented - gaps,
                cancelled: cancelled,
                upcoming: list.count - held.count - cancelled,
                quota: attendanceQuota(list)
            ))
        }

        return summaries.sorted { lhs, rhs in
            lhs.label.compare(rhs.label, options: [.caseInsensitive, .diacriticInsensitive], locale: germanLocale) == .orderedAscending
        }
    }

    // MARK: - Event Filters & Grouping

    public static func activeQuickFilter(
        statuses: Set<StudiumEventStatus>,
        attendance: StudiumAttendanceFilter,
        onlyPast: Bool
    ) -> StudiumQuickFilterId? {
        if onlyPast { return nil }
        return quickFilters.first { filter in
            filter.attendance == attendance && Set(filter.statuses) == statuses
        }?.id
    }

    public static func defaultPeriod(
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> (from: String, to: String) {
        let fromDate = calendar.date(byAdding: .month, value: -6, to: today) ?? today
        let toDate = calendar.date(byAdding: .day, value: 14, to: today) ?? today
        return (toDateKey(fromDate, calendar: calendar), toDateKey(toDate, calendar: calendar))
    }

    public static func filterEvents(
        _ events: [StudiumEvent],
        state: StudiumEventFilterState,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [StudiumEvent] {
        let nowTimestamp = now.timeIntervalSince1970
        let filtered = events.filter { event in
            if !state.showUnmapped && !state.statuses.contains(.neutral) && event.series == nil {
                return false
            }
            if let correspondent = state.correspondent, event.series?.correspondent != correspondent {
                return false
            }
            if let series = state.series, event.series?.id != series {
                return false
            }
            if !state.statuses.isEmpty && !state.statuses.contains(event.status) {
                return false
            }
            switch state.attendance {
            case .all:
                break
            case .open:
                if event.allDay || event.effectiveAttendance != nil { return false }
            case .present:
                if event.effectiveAttendance != .present { return false }
            case .absent:
                if event.effectiveAttendance != .absent { return false }
            case .excused:
                if event.effectiveAttendance != .excused { return false }
            case .madeUp:
                if event.effectiveAttendance != .madeUp { return false }
            }
            let day = eventDayKey(event)
            if !state.from.isEmpty && day < state.from {
                return false
            }
            if !state.to.isEmpty && day > state.to {
                return false
            }
            if state.onlyPast {
                let ts = eventStartTimestamp(event)
                if ts >= nowTimestamp { return false }
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            let l = eventStartTimestamp(lhs)
            let r = eventStartTimestamp(rhs)
            if l != r {
                return state.sort == .asc ? (l < r) : (l > r)
            }
            return state.sort == .asc ? (lhs.id < rhs.id) : (lhs.id > rhs.id)
        }
    }

    public static func filterEventsBySearch(
        _ events: [StudiumEvent],
        query: String,
        calendar: Calendar = .current
    ) -> [StudiumEvent] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return events }
        return events.filter { event in
            let haystack = [
                eventTitle(event),
                event.summary,
                formatWeekdayDate(eventDate(event, calendar: calendar), calendar: calendar)
            ].joined(separator: " ").lowercased()
            return haystack.contains(needle)
        }
    }

    public static func groupEventsBySeries(_ events: [StudiumEvent]) -> [StudiumEventGroup] {
        var groups: [String: (title: String, kind: StudiumSeriesKind, events: [StudiumEvent])] = [:]
        var oneOff: [StudiumEvent] = []

        for event in events {
            guard let series = event.series else {
                oneOff.append(event)
                continue
            }
            let key = String(series.id)
            if var existing = groups[key] {
                existing.events.append(event)
                groups[key] = existing
            } else {
                let title = "\(series.correspondentName) · \(seriesDisplayShortName(series)) – \(series.name)"
                groups[key] = (title: title, kind: series.kind, events: [event])
            }
        }

        func sortChronologically(_ list: [StudiumEvent]) -> [StudiumEvent] {
            list.sorted { lhs, rhs in
                let l = eventStartTimestamp(lhs)
                let r = eventStartTimestamp(rhs)
                if l != r { return l < r }
                return lhs.id < rhs.id
            }
        }

        var result = groups.map { key, value in
            (
                kind: value.kind,
                group: StudiumEventGroup(key: key, title: value.title, events: sortChronologically(value.events))
            )
        }.sorted { lhs, rhs in
            if lhs.kind.sortRank != rhs.kind.sortRank {
                return lhs.kind.sortRank < rhs.kind.sortRank
            }
            return lhs.group.title.compare(rhs.group.title, options: [.caseInsensitive, .diacriticInsensitive], locale: germanLocale) == .orderedAscending
        }.map { $0.group }

        if !oneOff.isEmpty {
            result.append(StudiumEventGroup(
                key: StudiumConstants.oneOffGroupKey,
                title: StudiumConstants.oneOffGroupTitle,
                events: sortChronologically(oneOff)
            ))
        }
        return result
    }

    public static func closestEvent(
        in events: [StudiumEvent],
        to isoDate: String?,
        calendar: Calendar = .current
    ) -> StudiumEvent? {
        guard !events.isEmpty, let isoDate = isoDate, isoDate.count >= 10 else { return nil }
        let dayKey = String(isoDate.prefix(10))
        guard let midnight = parseDateKey(dayKey, calendar: calendar) else { return nil }
        let target = midnight.addingTimeInterval(12 * 3600).timeIntervalSince1970

        var best: StudiumEvent?
        var bestDistance = Double.infinity
        for event in events {
            let distance = abs(eventStartTimestamp(event) - target)
            if distance < bestDistance {
                bestDistance = distance
                best = event
            }
        }
        return best
    }

    public static func isCurrentlyUnassigned(
        eventId: Int?,
        source: StudiumAssignmentSource?
    ) -> Bool {
        eventId == nil && source == .manual
    }

    public static func canConfirmAssignment(
        selected: StudiumAssignmentSelection,
        currentEventId: Int?,
        currentSource: StudiumAssignmentSource?
    ) -> Bool {
        switch selected {
        case .none:
            return false
        case .unassigned:
            return !isCurrentlyUnassigned(eventId: currentEventId, source: currentSource)
        case .event(let eventId):
            return eventId != currentEventId
        }
    }

    // MARK: - Candidates Ranking & Assignment Helpers

    public static func shiftDayKey(
        _ key: String,
        days: Int,
        calendar: Calendar = .current
    ) -> String {
        guard let date = parseDateKey(key, calendar: calendar) else { return key }
        return toDateKey(addDays(date, days: days, calendar: calendar), calendar: calendar)
    }

    /// Absolute number of calendar days between two `YYYY-MM-DD` keys.
    public static func dayDistance(from a: String, to b: String) -> Int {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let dateA = parseDateKey(String(a.prefix(10)), calendar: utcCal),
              let dateB = parseDateKey(String(b.prefix(10)), calendar: utcCal) else {
            return Int.max
        }
        let seconds = abs(dateA.timeIntervalSince(dateB))
        return Int((seconds / 86400.0).rounded())
    }

    public static func isNoteOfSeries(
        _ series: StudiumSeries?,
        document: StudiumCandidateDocument
    ) -> Bool {
        guard let series = series, series.assignBy != .title else { return false }
        guard let docType = document.documentType else { return false }
        guard series.noteDocumentTypes.contains(docType) else { return false }
        if series.noteTags.isEmpty { return true }
        let docTags = Set(document.tags ?? [])
        return series.noteTags.contains { docTags.contains($0) }
    }

    /// Events whose day a document's `created` date could be moved to (nearest first, 1 per day).
    public static func dateCandidates(
        events: [StudiumEvent],
        series: [StudiumSeries],
        document: StudiumCandidateDocument,
        limit: Int = dateCandidateLimit
    ) -> [StudiumEvent] {
        let created = String((document.created ?? "").prefix(10))
        guard parseDateKey(created) != nil else { return [] }
        let byId = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        let matching = events.filter { event in
            guard !event.cancelled, let ref = event.series else { return false }
            guard isNoteOfSeries(byId[ref.id], document: document) else { return false }
            let dist = dayDistance(from: eventDayKey(event), to: created)
            return dist > 0 && dist <= dateCandidateWindowDays
        }.sorted { lhs, rhs in
            let dL = dayDistance(from: eventDayKey(lhs), to: created)
            let dR = dayDistance(from: eventDayKey(rhs), to: created)
            if dL != dR { return dL < dR }
            let tL = eventStartTimestamp(lhs)
            let tR = eventStartTimestamp(rhs)
            if tL != tR { return tL < tR }
            return lhs.id < rhs.id
        }

        var seenDays = Set<String>()
        var result: [StudiumEvent] = []
        for event in matching {
            let day = eventDayKey(event)
            if seenDays.insert(day).inserted {
                result.append(event)
                if result.count >= limit { break }
            }
        }
        return result
    }

    public static func hasSeveralNoteEvents(
        events: [StudiumEvent],
        series: [StudiumSeries],
        document: StudiumCandidateDocument,
        day: String
    ) -> Bool {
        let byId = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let count = events.filter { event in
            guard eventDayKey(event) == day, let ref = event.series else { return false }
            return isNoteOfSeries(byId[ref.id], document: document)
        }.count
        return count > 1
    }

    /// Events on the document's day (`ambiguous`): note-matching series first, then chronological.
    public static func dayCandidates(
        events: [StudiumEvent],
        series: [StudiumSeries],
        document: StudiumCandidateDocument
    ) -> [StudiumEvent] {
        let created = String((document.created ?? "").prefix(10))
        let byId = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        func rank(_ event: StudiumEvent) -> Int {
            guard let ref = event.series else { return 1 }
            return isNoteOfSeries(byId[ref.id], document: document) ? 0 : 1
        }

        return events.filter { event in
            event.series != nil && eventDayKey(event) == created
        }.sorted { lhs, rhs in
            let rL = rank(lhs)
            let rR = rank(rhs)
            if rL != rR { return rL < rR }
            let tL = eventStartTimestamp(lhs)
            let tR = eventStartTimestamp(rhs)
            if tL != tR { return tL < tR }
            return lhs.id < rhs.id
        }
    }

    /// Ranks candidate events for manual document-to-event assignment by module match,
    /// note-series compatibility, proximity to the document date, and start time.
    public static func rankAssignmentCandidates(
        events: [StudiumEvent],
        document: StudiumCandidateDocument,
        series: [StudiumSeries] = []
    ) -> [StudiumEvent] {
        let created = String((document.created ?? "").prefix(10))
        let hasCreatedDate = parseDateKey(created) != nil
        let byId = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        func moduleRank(_ event: StudiumEvent) -> Int {
            guard let docCorr = document.correspondent else { return 0 }
            return event.series?.correspondent == docCorr ? 0 : 1
        }

        func noteRank(_ event: StudiumEvent) -> Int {
            guard !series.isEmpty, let ref = event.series else { return 0 }
            return isNoteOfSeries(byId[ref.id], document: document) ? 0 : 1
        }

        return events.sorted { lhs, rhs in
            let mL = moduleRank(lhs)
            let mR = moduleRank(rhs)
            if mL != mR { return mL < mR }

            let nL = noteRank(lhs)
            let nR = noteRank(rhs)
            if nL != nR { return nL < nR }

            if hasCreatedDate {
                let dL = dayDistance(from: eventDayKey(lhs), to: created)
                let dR = dayDistance(from: eventDayKey(rhs), to: created)
                if dL != dR { return dL < dR }
            }

            let tL = eventStartTimestamp(lhs)
            let tR = eventStartTimestamp(rhs)
            if tL != tR { return tL < tR }
            return lhs.id < rhs.id
        }
    }

    /// Problems that can be solved by picking an event close to the document's date.
    public static func offersEvents(_ problem: StudiumProblemType?) -> Bool {
        problem == .noEvent || problem == .ambiguous
    }

    /// Days whose events are needed to offer some for these problems.
    public static func suggestionPeriod(for items: [StudiumProblemItem]) -> (start: String, end: String)? {
        let days = items.filter { offersEvents($0.problem) }
            .map { String($0.document.created.prefix(10)) }
            .filter { parseDateKey($0) != nil }
            .sorted()
        guard let first = days.first, let last = days.last else { return nil }
        return (
            shiftDayKey(first, days: -dateCandidateWindowDays), shiftDayKey(last, days: dateCandidateWindowDays)
        )
    }

    /// Events of the document's module to offer in the list of problems, by document: those of the same
    /// day if there are several, otherwise the nearest ones up to a week away.
    public static func problemSuggestions(
        items: [StudiumProblemItem],
        documents: [StudiumCandidateDocument],
        events: [StudiumEvent],
        series: [StudiumSeries]
    ) -> [Int: [StudiumEvent]] {
        let documentsByID = Dictionary(documents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var result: [Int: [StudiumEvent]] = [:]
        for item in items where offersEvents(item.problem) {
            guard let known = documentsByID[item.document.id], let module = known.correspondent else { continue }
            let candidate = StudiumCandidateDocument(
                id: known.id, documentType: known.documentType, tags: known.tags,
                created: item.document.created, correspondent: module
            )
            let ofModule = events.filter { $0.series?.correspondent == module }
            result[known.id] = item.problem == .ambiguous
                ? dayCandidates(events: ofModule, series: series, document: candidate)
                : dateCandidates(events: ofModule, series: series, document: candidate)
        }
        return result
    }

    /// `AuD · ÜB 05 · 14:00–15:30`; with the day if the event is on another one.
    public static func suggestionTitle(
        _ event: StudiumEvent, for problem: StudiumProblemType?, calendar: Calendar = .current
    ) -> String {
        let parts = [
            eventTitle(event),
            problem == .ambiguous ? "" : eventDayLabel(event, calendar: calendar),
            formatTimeRange(event, calendar: calendar)
        ]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What speaks against an offered event.
    public static func suggestionNote(_ event: StudiumEvent, documentId: Int) -> String? {
        if event.cancelled { return "ausgefallen" }
        return hasOtherNote(in: event, excludingDocumentId: documentId) ? "hat schon Mitschrift" : nil
    }

    public static func hasOtherNote(in event: StudiumEvent, excludingDocumentId: Int) -> Bool {
        event.documents.contains { $0.isNote && $0.id != excludingDocumentId }
    }

    public static func eventDayLabel(_ event: StudiumEvent, calendar: Calendar = .current) -> String {
        guard let date = parseDateKey(eventDayKey(event), calendar: calendar) else { return "" }
        return formatWeekdayDayMonth(date, calendar: calendar)
    }

    public static func dateActionLabel(_ event: StudiumEvent, calendar: Calendar = .current) -> String {
        "Datum auf \(eventDayLabel(event, calendar: calendar)) setzen · \(eventTitle(event))"
    }

    // MARK: - Problems & Settings Helpers

    public static func splitProblemItems(
        _ items: [StudiumProblemItem]
    ) -> (problems: [StudiumProblemItem], hints: [StudiumProblemItem]) {
        var problems: [StudiumProblemItem] = []
        var hints: [StudiumProblemItem] = []
        for item in items {
            if item.problem != nil {
                problems.append(item)
            } else if !item.activeHints.isEmpty {
                hints.append(item)
            }
        }
        return (problems, hints)
    }

    public static func groupProblemsByModule(
        _ items: [StudiumProblemItem]
    ) -> [StudiumProblemGroup<StudiumProblemItem>] {
        groupByModule(items) { $0.document }
    }

    public static func groupManualAssignmentsByModule(
        _ items: [StudiumManualAssignment]
    ) -> [StudiumProblemGroup<StudiumManualAssignment>] {
        groupByModule(items) { $0.document }
    }

    private static func groupByModule<T: Equatable>(
        _ items: [T],
        documentOf: (T) -> StudiumDocumentSummary
    ) -> [StudiumProblemGroup<T>] {
        var buckets: [String: (title: String, items: [T])] = [:]
        for item in items {
            let name = documentOf(item).correspondentName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = name.isEmpty ? "\u{0000}" : name
            if var bucket = buckets[key] {
                bucket.items.append(item)
                buckets[key] = bucket
            } else {
                buckets[key] = (title: name.isEmpty ? StudiumConstants.noModuleLabel : name, items: [item])
            }
        }

        return buckets.map { key, value in
            let sortedItems = value.items.sorted { lhs, rhs in
                let dL = documentOf(lhs)
                let dR = documentOf(rhs)
                if dL.created != dR.created { return dL.created < dR.created }
                return dL.id < dR.id
            }
            return StudiumProblemGroup(key: key, title: value.title, items: sortedItems)
        }.sorted { lhs, rhs in
            if lhs.key == "\u{0000}" { return false }
            if rhs.key == "\u{0000}" { return true }
            return lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: germanLocale) == .orderedAscending
        }
    }

    public static func automaticText(for item: StudiumManualAssignment) -> String {
        let problemText: String
        switch item.automatic.problem {
        case .noEvent:
            problemText = "kein Termin am Tag (Problem)"
        case .ambiguous:
            problemText = "mehrere Termine am Tag (Problem)"
        case .eventRemoved, .none:
            problemText = ""
        }

        if item.automatic.eventId != nil {
            let eventLabel = item.automatic.label ?? "ein Termin ohne Nummer"
            return problemText.isEmpty ? eventLabel : "\(eventLabel), \(problemText)"
        }
        return problemText.isEmpty ? "kein Termin" : problemText
    }

    /// Parses comma/whitespace/semicolon-separated title codes into unique values (case-insensitive deduplication).
    public static func parseTitleCodes(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines)
        var codes: [String] = []
        var lowerSeen = Set<String>()
        for rawPart in text.components(separatedBy: separators) {
            let code = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { continue }
            let lower = code.lowercased()
            if lowerSeen.insert(lower).inserted {
                codes.append(code)
            }
        }
        return codes
    }

    public static func numberPreview(code: String, startNumber: Int) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed.isEmpty ? "VL" : trimmed
        return "\(label) \(pad2(startNumber)), \(label) \(pad2(startNumber + 1)), …"
    }

    /// The time of a rule as the server wants it (`HH:MM`), from what people type: "8", "8:15", "8.15 Uhr".
    /// Returns `nil` if it is no time.
    public static func ruleTime(from text: String) -> String? {
        var typed = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.hasSuffix("uhr") { typed = String(typed.dropLast(3)).trimmingCharacters(in: .whitespaces) }
        let parts = typed.split(omittingEmptySubsequences: false) { $0 == ":" || $0 == "." }.map(String.init)
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts.count == 1 || parts[1].count == 2,
              let hour = Int(parts[0]), (0...23).contains(hour),
              let minute = parts.count == 2 ? Int(parts[1]) : 0, (0...59).contains(minute) else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    public static func describeRuleSlot(weekday: Int?, startTime: String?) -> String {
        var parts: [String] = []
        if let weekday = weekday, weekday >= 0 && weekday < weekdaysLong.count {
            parts.append(weekdaysLong[weekday])
        }
        if let startTime = startTime, !startTime.isEmpty {
            parts.append("\(String(startTime.prefix(5))) Uhr")
        }
        return parts.isEmpty ? "jeder Termin" : parts.joined(separator: ", ")
    }

    public static func firstLabel(moduleName: String, code: String, startNumber: Int) -> String {
        let prefix = moduleName.isEmpty ? "" : "\(moduleName)-"
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(prefix)\(trimmedCode.isEmpty ? "…" : trimmedCode)\(pad2(startNumber))"
    }

    // MARK: - Preview Summary

    /// Summarizes a `?dry_run=1` `StudiumPreview` for confirmation dialogs.
    public static func summarizePreview(_ preview: StudiumPreview) -> StudiumPreviewSummary {
        var details: [String] = []

        if preview.renumberedCount > 0 {
            let n = preview.renumberedCount
            details.append("\(n) \(n == 1 ? "Termin wird" : "Termine werden") neu nummeriert.")
        }
        if preview.unnumberedCount > 0 {
            let n = preview.unnumberedCount
            details.append("\(n) \(n == 1 ? "Termin verliert" : "Termine verlieren") die Nummer.")
        }
        if preview.pendingCount > 0 {
            let n = preview.pendingCount
            details.append("\(n) \(n == 1 ? "Termin wartet" : "Termine warten") danach auf eine Nummer.")
        }
        if preview.titleOutdated > 0 {
            let n = preview.titleOutdated
            details.append("\(n) \(n == 1 ? "Dokumenttitel passt" : "Dokumenttitel passen") danach nicht mehr zur Termin-Nummer.")
        }

        let total = preview.renumberedCount + preview.unnumberedCount + preview.pendingCount + preview.titleOutdated
        let hasChanges = total > 0
        let headline: String
        if !hasChanges {
            headline = "Keine Auswirkungen auf bestehende Termine."
        } else {
            headline = "Diese Änderung wirkt sich auf bestehende Termine aus:"
        }

        let summaryText = details.isEmpty ? headline : ([headline] + details).joined(separator: "\n")
        return StudiumPreviewSummary(
            hasChanges: hasChanges,
            totalAffected: total,
            headline: headline,
            details: details,
            summaryText: summaryText
        )
    }

    // MARK: - Internal Timestamp Helper

    private static func eventStartTimestamp(_ event: StudiumEvent) -> TimeInterval {
        if let date = DateFormatting.parsePaperlessDate(event.start) {
            return date.timeIntervalSince1970
        }
        if let date = parseDateKey(eventDayKey(event)) {
            return date.timeIntervalSince1970
        }
        return 0
    }
}
