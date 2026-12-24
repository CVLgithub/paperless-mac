import Foundation

/// The days of the study calendar that were loaded before, so another week or the month can be shown
/// without waiting for the server. Days are `YYYY-MM-DD`, ranges include both ends.
public struct CalendarMemory {
    public struct Days: Equatable {
        public let start: String
        public let end: String

        public init(start: String, end: String) {
            self.start = start
            self.end = end
        }

        public func contains(_ day: String) -> Bool { day >= start && day <= end }
        public func contains(_ other: Days) -> Bool { other.start >= start && other.end <= end }
    }

    /// One stretch without gaps.
    private var known: Days?
    /// The part of it that was loaded since the last change.
    private var fresh: Days?
    private var events: [String: [StudiumEvent]] = [:]
    private var documents: [String: [StudiumUnassignedDocument]] = [:]
    private let calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    /// Whether every day was loaded, even if something may have changed since then.
    public func knows(_ days: Days) -> Bool { known?.contains(days) ?? false }

    /// What is known of these days, always in the same order.
    public func content(of days: Days) -> StudiumCalendarResponse {
        func inOrder<Item>(_ items: [String: [Item]]) -> [Item] {
            items.keys.filter(days.contains).sorted().flatMap { items[$0] ?? [] }
        }
        return StudiumCalendarResponse(events: inOrder(events), unassignedDocuments: inOrder(documents))
    }

    /// The answer of the server for these days replaces what was known of them.
    public mutating func store(_ response: StudiumCalendarResponse, for days: Days) {
        if let former = known, let all = joined(former, days) {
            events = events.filter { !days.contains($0.key) }
            documents = documents.filter { !days.contains($0.key) }
            known = all
        } else {
            events = [:]
            documents = [:]
            known = days
        }
        fresh = fresh.flatMap { joined($0, days) } ?? days
        // The page shows nothing outside of the days it has asked for.
        for (day, items) in StudiumLogic.groupEventsByDay(response.events, calendar: calendar) where days.contains(day) {
            events[day] = items
        }
        for (day, items) in StudiumLogic.groupDocumentsByDay(response.unassignedDocuments) where days.contains(day) {
            documents[day] = items
        }
    }

    /// An event the user has just changed.
    public mutating func replace(_ event: StudiumEvent) {
        for (day, items) in events {
            guard let index = items.firstIndex(where: { $0.id == event.id }) else { continue }
            events[day]?[index] = event
        }
    }

    /// Something has changed: what is known may still be shown, but has to be loaded again.
    public mutating func expire() {
        fresh = nil
    }

    /// The part of `days` that has to be loaded, in one stretch.
    public func missing(of days: Days) -> Days? {
        guard let fresh = fresh, joined(fresh, days) != nil else { return days }
        if fresh.contains(days) { return nil }
        if days.start < fresh.start, days.end > fresh.end { return days }
        return days.start < fresh.start
            ? Days(start: days.start, end: StudiumLogic.shiftDayKey(fresh.start, days: -1, calendar: calendar))
            : Days(start: StudiumLogic.shiftDayKey(fresh.end, days: 1, calendar: calendar), end: days.end)
    }

    /// Both together, or `nil` if there are days in between.
    private func joined(_ one: Days, _ other: Days) -> Days? {
        let earlier = one.start <= other.start ? one : other
        let later = one.start <= other.start ? other : one
        guard later.start <= StudiumLogic.shiftDayKey(earlier.end, days: 1, calendar: calendar) else { return nil }
        return Days(start: earlier.start, end: max(one.end, other.end))
    }
}

public extension StudiumLogic {
    /// The days on screen.
    static func visibleDays(
        view: StudiumCalendarView, date: Date, calendar: Calendar = .current
    ) -> CalendarMemory.Days {
        let range = visibleRange(view: view, date: date, calendar: calendar)
        return CalendarMemory.Days(
            start: toDateKey(range.start, calendar: calendar), end: toDateKey(range.end, calendar: calendar)
        )
    }

    /// Everything the next click can lead to: the month of `date`, the one before and the one after,
    /// with all weeks they touch.
    static func daysAround(_ date: Date, calendar: Calendar = .current) -> CalendarMemory.Days {
        func month(_ direction: Int) -> CalendarMemory.Days {
            visibleDays(
                view: .month,
                date: shiftDate(view: .month, date: date, direction: direction, calendar: calendar),
                calendar: calendar
            )
        }
        return CalendarMemory.Days(start: month(-1).start, end: month(1).end)
    }
}
