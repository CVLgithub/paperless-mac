import Foundation
import XCTest
@testable import PaperlessCore

final class CalendarMemoryTests: XCTestCase {
    private typealias Days = CalendarMemory.Days

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }()

    private func event(_ id: Int, _ day: String, hour: Int = 10, status: StudiumEventStatus = .upcoming) -> StudiumEvent {
        StudiumEvent(
            id: id, summary: "Termin \(id)", start: "\(day)T\(StudiumLogic.pad2(hour)):00:00+01:00",
            end: "\(day)T\(StudiumLogic.pad2(hour + 1)):00:00+01:00", status: status
        )
    }

    private func document(_ id: Int, _ day: String) -> StudiumUnassignedDocument {
        StudiumUnassignedDocument(id: id, title: "Dokument \(id)", created: day)
    }

    private func date(_ key: String) throws -> Date {
        try XCTUnwrap(StudiumLogic.parseDateKey(key, calendar: calendar))
    }

    private func ids(_ memory: CalendarMemory, _ start: String, _ end: String) -> [Int] {
        memory.content(of: Days(start: start, end: end)).events.map { $0.id }
    }

    func testWeekComesOutOfTheLoadedMonth() {
        var memory = CalendarMemory(calendar: calendar)
        let month = Days(start: "2026-11-30", end: "2027-01-03")
        let week = Days(start: "2026-12-07", end: "2026-12-13")
        XCTAssertFalse(memory.knows(week))
        memory.store(StudiumCalendarResponse(
            events: [event(3, "2026-12-14"), event(2, "2026-12-13"), event(1, "2026-12-07")],
            unassignedDocuments: [document(8, "2026-12-09"), document(9, "2026-12-20")]
        ), for: month)

        XCTAssertTrue(memory.knows(week))
        let content = memory.content(of: week)
        XCTAssertEqual(content.events.map { $0.id }, [1, 2])
        XCTAssertEqual(content.unassignedDocuments.map { $0.id }, [8])
    }

    func testNewAnswerReplacesOnlyItsOwnDays() {
        var memory = CalendarMemory(calendar: calendar)
        memory.store(StudiumCalendarResponse(
            events: [event(1, "2026-12-07"), event(2, "2026-12-08"), event(3, "2026-12-14")],
            unassignedDocuments: [document(8, "2026-12-09"), document(9, "2026-12-14")]
        ), for: Days(start: "2026-12-01", end: "2026-12-31"))
        memory.store(
            StudiumCalendarResponse(events: [event(1, "2026-12-07", status: .documented)]),
            for: Days(start: "2026-12-07", end: "2026-12-13")
        )

        let content = memory.content(of: Days(start: "2026-12-01", end: "2026-12-31"))
        XCTAssertEqual(content.events.map { $0.id }, [1, 3])
        XCTAssertEqual(content.events.first?.status, .documented)
        XCTAssertEqual(content.unassignedDocuments.map { $0.id }, [9])
    }

    /// The grid is only built again if its content differs, so the order must not depend on the way
    /// the days came in.
    func testSameContentWhateverTheOrderOfTheAnswers() {
        let first = StudiumCalendarResponse(events: [event(2, "2026-12-07", hour: 12), event(1, "2026-12-07", hour: 8)])
        let second = StudiumCalendarResponse(events: [event(3, "2026-12-14")])
        let weeks = [Days(start: "2026-12-07", end: "2026-12-13"), Days(start: "2026-12-14", end: "2026-12-20")]
        var one = CalendarMemory(calendar: calendar), other = one, together = one
        one.store(first, for: weeks[0])
        one.store(second, for: weeks[1])
        other.store(second, for: weeks[1])
        other.store(first, for: weeks[0])
        let both = Days(start: weeks[0].start, end: weeks[1].end)
        together.store(StudiumCalendarResponse(events: second.events + first.events), for: both)

        XCTAssertTrue(one.knows(both), "Zwei Wochen ohne Lücke gelten als ein Zeitraum.")
        XCTAssertEqual(one.content(of: both).events.map { $0.id }, [1, 2, 3])
        XCTAssertEqual(one.content(of: both), other.content(of: both))
        XCTAssertEqual(one.content(of: both), together.content(of: both))
    }

    func testDaysInBetweenAreNeverTakenForEmptyOnes() {
        var memory = CalendarMemory(calendar: calendar)
        memory.store(StudiumCalendarResponse(events: [event(1, "2026-12-07")]), for: Days(start: "2026-12-07", end: "2026-12-13"))
        memory.store(StudiumCalendarResponse(events: [event(2, "2027-02-01")]), for: Days(start: "2027-02-01", end: "2027-02-07"))
        XCTAssertFalse(memory.knows(Days(start: "2026-12-07", end: "2027-02-07")))
        XCTAssertFalse(memory.knows(Days(start: "2026-12-07", end: "2026-12-13")))
        XCTAssertEqual(ids(memory, "2026-12-07", "2027-02-07"), [2])
    }

    /// The calendar page stores a late answer in a copy first and keeps it only if the days on screen stay.
    func testALateAnswerFarAwayIsNoticedInACopy() {
        var memory = CalendarMemory(calendar: calendar)
        let onScreen = Days(start: "2026-12-21", end: "2026-12-27")
        memory.store(StudiumCalendarResponse(events: [event(1, "2026-12-21")]), for: onScreen)
        var extended = memory
        extended.store(StudiumCalendarResponse(events: []), for: Days(start: "2025-03-01", end: "2025-05-31"))
        XCTAssertFalse(extended.knows(onScreen))
        XCTAssertTrue(memory.knows(onScreen))
        XCTAssertEqual(ids(memory, onScreen.start, onScreen.end), [1])
        extended = memory
        extended.store(StudiumCalendarResponse(events: []), for: Days(start: "2026-12-28", end: "2027-01-31"))
        XCTAssertTrue(extended.knows(onScreen))
    }

    func testOnlyMissingDaysAreLoaded() {
        var memory = CalendarMemory(calendar: calendar)
        let december = Days(start: "2026-12-01", end: "2026-12-31")
        XCTAssertEqual(memory.missing(of: december), december)
        memory.store(StudiumCalendarResponse(events: []), for: december)
        XCTAssertNil(memory.missing(of: Days(start: "2026-12-07", end: "2026-12-13")))
        XCTAssertEqual(
            memory.missing(of: Days(start: "2026-12-07", end: "2027-01-31")), Days(start: "2027-01-01", end: "2027-01-31")
        )
        XCTAssertEqual(
            memory.missing(of: Days(start: "2026-11-01", end: "2026-12-31")), Days(start: "2026-11-01", end: "2026-11-30")
        )
        let around = Days(start: "2026-11-01", end: "2027-01-31")
        XCTAssertEqual(memory.missing(of: around), around)
        let farAway = Days(start: "2027-03-01", end: "2027-03-31")
        XCTAssertEqual(memory.missing(of: farAway), farAway)
    }

    func testAfterAChangeOldDaysStayVisibleButAreLoadedAgain() {
        var memory = CalendarMemory(calendar: calendar)
        let month = Days(start: "2026-12-01", end: "2026-12-31"), week = Days(start: "2026-12-07", end: "2026-12-13")
        memory.store(StudiumCalendarResponse(events: [event(1, "2026-12-07"), event(2, "2026-12-20")]), for: month)
        memory.expire()
        memory.replace(event(1, "2026-12-07", status: .cancelled))

        XCTAssertTrue(memory.knows(month))
        XCTAssertEqual(memory.content(of: week).events.map { $0.status }, [.cancelled])
        XCTAssertEqual(memory.missing(of: month), month)

        memory.store(StudiumCalendarResponse(events: [event(1, "2026-12-07")]), for: week)
        XCTAssertEqual(ids(memory, month.start, month.end), [1, 2])
        XCTAssertNil(memory.missing(of: week))
        XCTAssertEqual(memory.missing(of: month), month)
    }

    func testDaysAroundCoverEveryNextStep() throws {
        // The 31st must not skip the shorter month after it.
        for key in ["2026-12-24", "2027-01-31", "2026-03-29", "2026-02-01"] {
            let day = try date(key)
            let around = StudiumLogic.daysAround(day, calendar: calendar)
            for view in [StudiumCalendarView.week, .month] {
                for direction in -1...1 {
                    let next = direction == 0
                        ? day
                        : StudiumLogic.shiftDate(view: view, date: day, direction: direction, calendar: calendar)
                    let days = StudiumLogic.visibleDays(view: view, date: next, calendar: calendar)
                    XCTAssertTrue(around.contains(days), "\(key) \(view) \(direction)")
                }
            }
        }
        XCTAssertEqual(
            StudiumLogic.daysAround(try date("2026-12-24"), calendar: calendar), Days(start: "2026-10-26", end: "2027-01-31")
        )
    }
}
