import Foundation
import XCTest
@testable import PaperlessCore

final class MenuBarTests: XCTestCase {
    private let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    /// A Tuesday in winter.
    private func at(_ time: String, day: String = "2026-11-17") -> Date {
        DateFormatting.parsePaperlessDate("\(day)T\(time):00+01:00")!
    }

    private func event(
        _ id: Int, _ start: String, _ end: String, day: String = "2026-11-17", label: String = "Analysis 5",
        location: String = "", allDay: Bool = false, cancelled: Bool = false, lectureFree: Bool = false
    ) -> StudiumEvent {
        StudiumEvent(
            id: id, label: label, summary: "", start: "\(day)T\(start):00+01:00", end: "\(day)T\(end):00+01:00",
            location: location, allDay: allDay, cancelled: cancelled, lectureFree: lectureFree, status: .upcoming
        )
    }

    // MARK: - Words

    func testBadgeStaysShort() {
        XCTAssertEqual(MenuBarContent.badge(inboxCount: 0), "")
        XCTAssertEqual(MenuBarContent.badge(inboxCount: -1), "")
        XCTAssertEqual(MenuBarContent.badge(inboxCount: 7), "7")
        XCTAssertEqual(MenuBarContent.badge(inboxCount: 99), "99")
        XCTAssertEqual(MenuBarContent.badge(inboxCount: 100), "99+")
    }

    func testInboxTitle() {
        XCTAssertEqual(MenuBarContent.inboxTitle(count: 0), "Posteingang ist leer")
        XCTAssertEqual(MenuBarContent.inboxTitle(count: 1), "1 Dokument im Posteingang")
        XCTAssertEqual(MenuBarContent.inboxTitle(count: 12), "12 Dokumente im Posteingang")
    }

    func testOpenPointsLeaveOutWhatIsDone() {
        XCTAssertEqual(MenuBarContent.openPoints(failedTasks: 0, problems: 0, pendingEvents: 0), [])
        XCTAssertEqual(
            MenuBarContent.openPoints(failedTasks: 1, problems: 3, pendingEvents: 1).map { $0.title },
            ["1 Aufgabe fehlgeschlagen", "3 Dokumente mit Problemen", "1 Termin ohne Nummer"]
        )
        XCTAssertEqual(
            MenuBarContent.openPoints(failedTasks: 0, problems: 1, pendingEvents: 2).map { $0.title },
            ["1 Dokument mit Problem", "2 Termine ohne Nummer"]
        )
    }

    func testUploads() {
        XCTAssertNil(MenuBarContent.uploadTitle(progress: []))
        XCTAssertNil(MenuBarContent.uploadShare(progress: []))
        XCTAssertEqual(MenuBarContent.uploadTitle(progress: [0.456]), "Upload läuft … 45 %")
        XCTAssertEqual(MenuBarContent.uploadTitle(progress: [1, 0.5]), "2 Uploads laufen … 75 %")
        XCTAssertEqual(MenuBarContent.uploadShare(progress: [2, -1]), 0.5)
        XCTAssertNil(MenuBarContent.failedUploadTitle(count: 0))
        XCTAssertEqual(MenuBarContent.failedUploadTitle(count: 1), "1 Upload fehlgeschlagen")
        XCTAssertEqual(MenuBarContent.failedUploadTitle(count: 2), "2 Uploads fehlgeschlagen")
    }

    func testLongTitlesAreShortened() {
        XCTAssertEqual(MenuBarContent.shortened("Rechnung"), "Rechnung")
        XCTAssertEqual(MenuBarContent.shortened("Zwei\nZeilen"), "Zwei Zeilen")
        XCTAssertEqual(MenuBarContent.shortened("Rechnung März", to: 13), "Rechnung März")
        XCTAssertEqual(MenuBarContent.shortened("Rechnung März 2026", to: 10), "Rechnung…", "Kein Leerzeichen vor den Punkten.")
        XCTAssertEqual(MenuBarContent.shortened(String(repeating: "ü", count: 200)).count, MenuBarContent.longestTitle)
    }

    // MARK: - Events

    func testShowsWhatIsStillToComeToday() {
        let events = [
            event(3, "16:00", "17:30"), event(1, "08:15", "09:45"), event(2, "10:15", "11:45"),
            event(4, "00:00", "00:00", allDay: true), event(5, "14:00", "15:00", cancelled: true),
            event(6, "14:00", "15:00", lectureFree: true), event(7, "09:00", "10:00", day: "2026-11-18")
        ]
        let schedule = MenuBarContent.schedule(events: events, now: at("11:00"), calendar: berlin)
        XCTAssertEqual(schedule?.heading, "Heute")
        XCTAssertEqual(schedule?.events.map { $0.id }, [4, 2, 3], "Ganztägiges zuerst, Laufendes bleibt, Vergangenes nicht.")
        XCTAssertEqual(schedule?.more, 0)
    }

    func testShowsTheNextDayOnceTodayIsOver() {
        let tomorrow = [event(1, "08:15", "09:45"), event(2, "09:00", "10:00", day: "2026-11-18")]
        XCTAssertEqual(MenuBarContent.schedule(events: tomorrow, now: at("09:45"), calendar: berlin)?.heading, "Morgen")

        let friday = [event(3, "09:00", "10:00", day: "2026-11-20"), event(4, "09:00", "10:00", day: "2026-11-16")]
        let schedule = MenuBarContent.schedule(events: friday, now: at("12:00"), calendar: berlin)
        XCTAssertEqual(schedule?.heading, "Fr 20.11.")
        XCTAssertEqual(schedule?.events.map { $0.id }, [3])
    }

    func testNoEventsNoSchedule() {
        XCTAssertNil(MenuBarContent.schedule(events: [], now: at("12:00"), calendar: berlin))
        XCTAssertNil(MenuBarContent.schedule(events: [event(1, "08:15", "09:45")], now: at("12:00"), calendar: berlin))
        XCTAssertNil(MenuBarContent.schedule(
            events: [event(1, "13:00", "14:00", cancelled: true)], now: at("12:00"), calendar: berlin
        ))
    }

    func testOnlySomeEventsOfAFullDay() {
        let events = (1...7).map { event($0, "1\($0):00", "1\($0):30") }
        let schedule = MenuBarContent.schedule(events: events, now: at("08:00"), limit: 5, calendar: berlin)
        XCTAssertEqual(schedule?.events.map { $0.id }, [1, 2, 3, 4, 5])
        XCTAssertEqual(schedule?.more, 2)
    }

    func testEventTitle() {
        let lecture = event(1, "10:15", "11:45", location: " Hörsaal 3 ")
        XCTAssertEqual(
            MenuBarContent.eventTitle(lecture, now: at("10:14"), calendar: berlin), "10:15–11:45  Analysis 5 · Hörsaal 3"
        )
        XCTAssertEqual(MenuBarContent.eventTitle(lecture, now: at("10:15"), calendar: berlin), "Jetzt  Analysis 5 · Hörsaal 3")
        XCTAssertEqual(
            MenuBarContent.eventTitle(event(2, "00:00", "00:00", allDay: true), now: at("10:15"), calendar: berlin),
            "ganztägig  Analysis 5"
        )
    }

    // MARK: - Asking the Server Again

    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func after(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func testCountersEveryFiveMinutesStudyDataLessOften() {
        var plan = MenuBarRefreshPlan()
        XCTAssertEqual(plan.begin(.demanded, at: after(0), day: "a"), .everything)
        XCTAssertNil(plan.begin(.timer, at: after(20), day: "a"), "Die erste Anfrage läuft noch.")
        plan.finished(hasAnswer: true)

        XCTAssertNil(plan.begin(.timer, at: after(4), day: "a"))
        for minute in stride(from: 5.0, through: 25, by: 5) {
            XCTAssertEqual(plan.begin(.timer, at: after(minute), day: "a"), .counters, "\(minute)")
            plan.finished(hasAnswer: true)
        }
        XCTAssertEqual(plan.begin(.timer, at: after(30), day: "a"), .everything)
    }

    func testANewDayBringsNewEvents() {
        var plan = MenuBarRefreshPlan()
        XCTAssertEqual(plan.begin(.timer, at: after(0), day: "a"), .everything)
        plan.finished(hasAnswer: true)
        XCTAssertEqual(plan.begin(.timer, at: after(5), day: "b"), .everything)
    }

    func testTheOpenedMenuAsksUnlessItJustDid() {
        var plan = MenuBarRefreshPlan()
        XCTAssertNotNil(plan.begin(.menuOpened, at: after(0), day: "a"))
        plan.finished(hasAnswer: true)
        XCTAssertNil(plan.begin(.menuOpened, at: after(0.5), day: "a"))
        XCTAssertEqual(plan.begin(.menuOpened, at: after(1), day: "a"), .counters)
        plan.finished(hasAnswer: true)
        XCTAssertEqual(plan.begin(.demanded, at: after(1.1), day: "a"), .everything, "Ein Klick fragt immer.")
    }

    func testAMissingServerIsAskedLessAndLessOften() {
        var plan = MenuBarRefreshPlan(), now = 0.0
        XCTAssertNotNil(plan.begin(.timer, at: after(now), day: "a"))
        plan.finished(hasAnswer: false)
        for pause in [10.0, 20, 30, 30, 30] {
            XCTAssertNil(plan.begin(.timer, at: after(now + pause - 5), day: "a"), "\(pause)")
            now += pause
            XCTAssertEqual(plan.begin(.timer, at: after(now), day: "a"), .everything, "Noch ist nichts bekannt.")
            plan.finished(hasAnswer: false)
        }
        XCTAssertNotNil(plan.begin(.menuOpened, at: after(now + 1), day: "a"), "Wer das Menü öffnet, wartet nicht.")
        plan.finished(hasAnswer: true)
        XCTAssertNotNil(plan.begin(.timer, at: after(now + 6), day: "a"), "Wieder im alten Takt.")
    }

    func testAClockSetBackDoesNotStopIt() {
        var plan = MenuBarRefreshPlan()
        XCTAssertNotNil(plan.begin(.timer, at: after(600), day: "a"))
        plan.finished(hasAnswer: true)
        XCTAssertNotNil(plan.begin(.timer, at: after(0), day: "a"))
    }

    // MARK: - Recent Documents

    func testRecentTitlesFollowTheListOfOpenedDocuments() {
        var titles = RecentTitles()
        for id in 1...12 { titles.note(id: id, title: "Dokument \(id)") }
        titles.note(id: 5, title: "Neuer Titel")
        XCTAssertEqual(
            titles.entries(for: [5, 99, 2]), [.init(id: 5, title: "Neuer Titel"), .init(id: 2, title: "Dokument 2")],
            "Die Reihenfolge kommt von außen, und ohne Titel fehlt ein Dokument."
        )
        XCTAssertEqual(titles.entries(for: Array(1...12)).count, ReadingHistory.recentLimit)
        XCTAssertEqual(titles.entries(for: Array(1...12), limit: 3).map { $0.id }, [1, 2, 3])
        XCTAssertEqual(titles.entries(for: []), [])

        titles.keep(only: [2, 5, 99])
        XCTAssertEqual(titles.entries(for: Array(1...12)).map { $0.id }, [2, 5])
    }

    func testEarlierTitlesDoNotReplaceNewerOnes() {
        var titles = RecentTitles(), earlier = RecentTitles()
        titles.note(id: 1, title: "Neu")
        earlier.note(id: 1, title: "Alt")
        earlier.note(id: 2, title: "Zwei")
        titles.add(earlier: earlier)
        XCTAssertEqual(titles.entries(for: [1, 2]).map { $0.title }, ["Neu", "Zwei"])
    }

    func testSnapshotKeepsRecentTitlesAndReadsOlderFiles() throws {
        var recent = RecentTitles()
        recent.note(id: 7, title: "Mietvertrag")
        let data = try JSONEncoder().encode(ServerSnapshot(recentTitles: recent))
        XCTAssertEqual(try JSONDecoder().decode(ServerSnapshot.self, from: data).recentTitles, recent)

        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(fields.removeValue(forKey: "recentTitles"))
        let older = try JSONSerialization.data(withJSONObject: fields)
        XCTAssertNil(try JSONDecoder().decode(ServerSnapshot.self, from: older).recentTitles)
    }

    // MARK: - Setting

    func testTheItemIsShownUntilItIsTurnedOff() throws {
        let name = "MenuBarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.menuBarItemShown)
        preferences.menuBarItemShown = false
        XCTAssertFalse(AppPreferences(defaults: defaults).menuBarItemShown)
        preferences.menuBarItemShown = true
        XCTAssertTrue(preferences.menuBarItemShown)
    }
}
