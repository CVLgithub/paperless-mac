import Foundation

/// What the item in the menu bar tells at a glance: only words and choices, no controls.
public enum MenuBarContent {
    public static let longestTitle = 52
    public static let mostEvents = 5
    /// How far the search for the next day with events goes.
    public static let daysAhead = 7

    /// The number next to the icon. An empty inbox shows none.
    public static func badge(inboxCount: Int) -> String {
        guard inboxCount > 0 else { return "" }
        return inboxCount > 99 ? "99+" : "\(inboxCount)"
    }

    public static func inboxTitle(count: Int) -> String {
        switch count {
        case ..<1: return "Posteingang ist leer"
        case 1: return "1 Dokument im Posteingang"
        default: return "\(count) Dokumente im Posteingang"
        }
    }

    // MARK: - Open Points

    public enum OpenPoint: Equatable {
        case tasks(Int)
        case problems(Int)
        case pendingEvents(Int)

        public var title: String {
            switch self {
            case .tasks(let count): return count == 1 ? "1 Aufgabe fehlgeschlagen" : "\(count) Aufgaben fehlgeschlagen"
            case .problems(let count): return count == 1 ? "1 Dokument mit Problem" : "\(count) Dokumente mit Problemen"
            case .pendingEvents(let count): return count == 1 ? "1 Termin ohne Nummer" : "\(count) Termine ohne Nummer"
            }
        }
    }

    /// Only what there is to do, the most urgent first.
    public static func openPoints(failedTasks: Int, problems: Int, pendingEvents: Int) -> [OpenPoint] {
        var points: [OpenPoint] = []
        if failedTasks > 0 { points.append(.tasks(failedTasks)) }
        if problems > 0 { points.append(.problems(problems)) }
        if pendingEvents > 0 { points.append(.pendingEvents(pendingEvents)) }
        return points
    }

    // MARK: - Uploads

    /// - Parameter progress: One value from 0 to 1 for each upload that is still running.
    public static func uploadTitle(progress: [Double]) -> String? {
        guard let share = uploadShare(progress: progress) else { return nil }
        let percent = Int((share * 100).rounded(.down))
        return progress.count == 1 ? "Upload läuft … \(percent) %" : "\(progress.count) Uploads laufen … \(percent) %"
    }

    /// How much of all running uploads is done, or nil if there is none.
    public static func uploadShare(progress: [Double]) -> Double? {
        guard !progress.isEmpty else { return nil }
        return progress.map { min(1, max(0, $0)) }.reduce(0, +) / Double(progress.count)
    }

    public static func failedUploadTitle(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 Upload fehlgeschlagen" : "\(count) Uploads fehlgeschlagen"
    }

    // MARK: - Events

    public struct Schedule: Equatable {
        /// "Heute", "Morgen" or the day.
        public let heading: String
        public let events: [StudiumEvent]
        /// Events of that day that found no room.
        public let more: Int
    }

    /// What is still to come today, otherwise the next day on which something takes place.
    public static func schedule(
        events: [StudiumEvent], now: Date, limit: Int = mostEvents, calendar: Calendar = .current
    ) -> Schedule? {
        let today = calendar.startOfDay(for: now)
        let coming = events.filter { event in
            guard !event.cancelled, !event.lectureFree else { return false }
            let day = calendar.startOfDay(for: StudiumLogic.eventDate(event, calendar: calendar))
            guard day == today, !event.allDay, let end = DateFormatting.parsePaperlessDate(event.end) else { return day >= today }
            return end > now
        }
        func day(of event: StudiumEvent) -> Date {
            calendar.startOfDay(for: StudiumLogic.eventDate(event, calendar: calendar))
        }
        guard let next = coming.map(day).min() else { return nil }
        let ofDay = coming.filter { day(of: $0) == next }.sorted { first, second in
            if first.allDay != second.allDay { return first.allDay }
            let dates = (StudiumLogic.eventDate(first, calendar: calendar), StudiumLogic.eventDate(second, calendar: calendar))
            return dates.0 == dates.1 ? first.id < second.id : dates.0 < dates.1
        }
        return Schedule(
            heading: heading(for: next, today: today, calendar: calendar),
            events: Array(ofDay.prefix(limit)),
            more: max(0, ofDay.count - limit)
        )
    }

    private static func heading(for day: Date, today: Date, calendar: Calendar) -> String {
        switch calendar.dateComponents([.day], from: today, to: day).day ?? 0 {
        case 0: return "Heute"
        case 1: return "Morgen"
        default: return StudiumLogic.formatWeekdayDayMonth(day, calendar: calendar)
        }
    }

    /// "10:15–11:45  Analysis 5 · Hörsaal 3"
    public static func eventTitle(_ event: StudiumEvent, now: Date, calendar: Calendar = .current) -> String {
        let place = event.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = shortened([StudiumLogic.eventTitle(event), place].filter { !$0.isEmpty }.joined(separator: " · "))
        return "\(isRunning(event, now: now) ? "Jetzt" : StudiumLogic.formatTimeRange(event, calendar: calendar))  \(name)"
    }

    private static func isRunning(_ event: StudiumEvent, now: Date) -> Bool {
        guard !event.allDay, let start = DateFormatting.parsePaperlessDate(event.start),
              let end = DateFormatting.parsePaperlessDate(event.end) else { return false }
        return start <= now && now < end
    }

    // MARK: - Words

    /// A menu is as wide as its longest line.
    public static func shortened(_ text: String, to limit: Int = longestTitle) -> String {
        let line = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard line.count > limit else { return line }
        return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
