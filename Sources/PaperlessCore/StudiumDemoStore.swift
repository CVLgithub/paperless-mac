import Foundation

/// Thread-safe, completely fictional German university Studium store for Demo mode.
/// Contains 3 modules, 5 series, 1 lecture-free period, 19 events across all statuses,
/// linked demo documents (IDs 1001–1012), problems, hints, manual assignments, and
/// local mutation methods mirroring the REST API.
public final class StudiumDemoStore {
    private struct DemoDocumentRecord {
        var id: Int
        var title: String
        var created: String
        var correspondentId: Int?
        var correspondentName: String?
        var documentType: Int?
        var isNote: Bool
        var part: String
        var eventId: Int?
        var source: StudiumAssignmentSource?
        var problem: StudiumProblemType?
        var hints: [StudiumHint]
        var dismissedHints: [StudiumHint]
        var automaticEventId: Int?
        var automaticProblem: StudiumProblemType?
    }

    private let lock = NSLock()
    private let referenceDate: Date
    private let cal: Calendar

    public let demoModules: [Correspondent]
    public let apiState = StudiumApiState(status: .ok, apiLevel: StudiumConstants.apiLevel)

    private var seriesList: [StudiumSeries]
    private var lectureFreePeriods: [StudiumLectureFreePeriod]
    private var eventList: [StudiumEvent]
    private var documentRecords: [Int: DemoDocumentRecord]
    private var sync: StudiumSyncState
    private var nextSeriesId: Int
    private var nextLectureFreePeriodId: Int

    public init(referenceDate: Date = Date(), calendar: Calendar = .current) {
        self.referenceDate = referenceDate
        self.cal = calendar

        let moduleAuD = Correspondent(id: 101, name: "Algorithmen & Datenstrukturen", documentCount: 5)
        let moduleLA2 = Correspondent(id: 102, name: "Lineare Algebra II", documentCount: 4)
        let moduleBS = Correspondent(id: 103, name: "Betriebssysteme", documentCount: 3)
        self.demoModules = [moduleAuD, moduleLA2, moduleBS]

        let s1 = StudiumSeries(
            id: 1,
            correspondent: moduleAuD.id,
            correspondentName: moduleAuD.name,
            shortName: "VL",
            code: "VL",
            titleCodes: ["S"],
            name: "Vorlesung",
            kind: .lecture,
            noteDocumentTypes: [1, 2],
            noteTags: [],
            color: "#1c4e80",
            order: 1,
            rules: [StudiumSeriesRule(id: 1, summary: "AuD Vorlesung", weekday: 0, startTime: "10:00")],
            requiresDocument: true,
            startNumber: 1,
            defaultAttendance: .present,
            noteImpliesPresent: true,
            assignBy: .note
        )
        let s2 = StudiumSeries(
            id: 2,
            correspondent: moduleAuD.id,
            correspondentName: moduleAuD.name,
            shortName: "ÜB",
            code: "UE",
            titleCodes: [],
            name: "Übung",
            kind: .centralExercise,
            noteDocumentTypes: [1, 2],
            noteTags: [],
            color: "#0b7285",
            order: 2,
            rules: [StudiumSeriesRule(id: 2, summary: "AuD Zentralübung", weekday: 2, startTime: "14:00")],
            requiresDocument: true,
            startNumber: 1,
            defaultAttendance: nil,
            noteImpliesPresent: true,
            assignBy: .note
        )
        let s3 = StudiumSeries(
            id: 3,
            correspondent: moduleLA2.id,
            correspondentName: moduleLA2.name,
            shortName: "VL",
            code: "VL",
            titleCodes: [],
            name: "Vorlesung",
            kind: .lecture,
            noteDocumentTypes: [1, 2, 4],
            noteTags: [],
            color: "#7048e8",
            order: 3,
            rules: [StudiumSeriesRule(id: 3, summary: "LA2 Vorlesung", weekday: 1, startTime: "08:15")],
            requiresDocument: true,
            startNumber: 1,
            defaultAttendance: .present,
            noteImpliesPresent: true,
            assignBy: .note
        )
        let s4 = StudiumSeries(
            id: 4,
            correspondent: moduleLA2.id,
            correspondentName: moduleLA2.name,
            shortName: "TUT",
            code: "TUT",
            titleCodes: [],
            name: "Tutorium",
            kind: .tutorial,
            noteDocumentTypes: [1, 2],
            noteTags: [],
            color: "#d9480f",
            order: 4,
            rules: [StudiumSeriesRule(id: 4, summary: "LA2 Tutorium", weekday: 3, startTime: "12:15")],
            requiresDocument: false,
            startNumber: 1,
            defaultAttendance: nil,
            noteImpliesPresent: true,
            assignBy: .note
        )
        let s5 = StudiumSeries(
            id: 5,
            correspondent: moduleBS.id,
            correspondentName: moduleBS.name,
            shortName: "VL",
            code: "VL",
            titleCodes: [],
            name: "Vorlesung",
            kind: .lecture,
            noteDocumentTypes: [1, 2, 3],
            noteTags: [],
            color: "#1b7f4b",
            order: 5,
            rules: [StudiumSeriesRule(id: 5, summary: "BS Vorlesung", weekday: 4, startTime: "10:00")],
            requiresDocument: true,
            startNumber: 1,
            defaultAttendance: .present,
            noteImpliesPresent: true,
            assignBy: .note
        )
        self.seriesList = [s1, s2, s3, s4, s5]
        self.nextSeriesId = 6

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        isoFormatter.timeZone = calendar.timeZone

        func dayKey(offsetDays: Int) -> String {
            let d = StudiumLogic.addDays(referenceDate, days: offsetDays, calendar: calendar)
            return StudiumLogic.toDateKey(d, calendar: calendar)
        }

        func isoDateTime(offsetDays: Int, hour: Int, minute: Int) -> String {
            let base = StudiumLogic.addDays(referenceDate, days: offsetDays, calendar: calendar)
            let comps = calendar.dateComponents([.year, .month, .day], from: base)
            var full = DateComponents()
            full.year = comps.year
            full.month = comps.month
            full.day = comps.day
            full.hour = hour
            full.minute = minute
            full.second = 0
            let date = calendar.date(from: full) ?? base
            return isoFormatter.string(from: date)
        }

        let period1 = StudiumLectureFreePeriod(
            id: 1,
            startDate: dayKey(offsetDays: 14),
            endDate: dayKey(offsetDays: 24),
            label: "Vorlesungsfreie Zeit (Semesterpause)"
        )
        self.lectureFreePeriods = [period1]
        self.nextLectureFreePeriodId = 2

        // Build 12 linked demo document records matching DemoDataset IDs 1001–1012
        let records: [DemoDocumentRecord] = [
            DemoDocumentRecord(
                id: 1001,
                title: "AuD-VL08 Balancierte Suchbäume",
                created: dayKey(offsetDays: -2),
                correspondentId: moduleAuD.id,
                correspondentName: moduleAuD.name,
                documentType: 1,
                isNote: true,
                part: "",
                eventId: 201,
                source: .metadata,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: 201,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1002,
                title: "LA2-VL06 Eigenwerte & Diagonalisierung",
                created: dayKey(offsetDays: -3),
                correspondentId: moduleLA2.id,
                correspondentName: moduleLA2.name,
                documentType: 1,
                isNote: true,
                part: "",
                eventId: 202,
                source: .metadata,
                problem: nil,
                hints: [.dateMismatch],
                dismissedHints: [],
                automaticEventId: 202,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1003,
                title: "BS-VL04 Virtueller Speicher & Paging",
                created: dayKey(offsetDays: -4),
                correspondentId: moduleBS.id,
                correspondentName: moduleBS.name,
                documentType: 4,
                isNote: true,
                part: "",
                eventId: 203,
                source: .title,
                problem: nil,
                hints: [.titleNumber],
                dismissedHints: [],
                automaticEventId: 203,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1004,
                title: "AuD-UE04 Übungsblatt Graphen",
                created: dayKey(offsetDays: -5),
                correspondentId: moduleAuD.id,
                correspondentName: moduleAuD.name,
                documentType: 2,
                isNote: true,
                part: "",
                eventId: 204,
                source: .manual,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: 204,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1005,
                title: "AuD-VL07 Hashing & Kollisionsbehandlung",
                created: dayKey(offsetDays: -9),
                correspondentId: moduleAuD.id,
                correspondentName: moduleAuD.name,
                documentType: 1,
                isNote: true,
                part: "",
                eventId: 205,
                source: .metadata,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: 205,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1006,
                title: "LA2-VL05 Determinanten & Spur",
                created: dayKey(offsetDays: -11),
                correspondentId: moduleLA2.id,
                correspondentName: moduleLA2.name,
                documentType: 2,
                isNote: true,
                part: "",
                eventId: 206,
                source: .metadata,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: 206,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1007,
                title: "BS-VL04 Scheduling-Verfahren",
                created: dayKey(offsetDays: -12),
                correspondentId: moduleBS.id,
                correspondentName: moduleBS.name,
                documentType: 3,
                isNote: true,
                part: "",
                eventId: 207,
                source: .manual,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: nil,
                automaticProblem: .noEvent
            ),
            DemoDocumentRecord(
                id: 1008,
                title: "AuD-UE03 Dynamische Programmierung",
                created: dayKey(offsetDays: -14),
                correspondentId: moduleAuD.id,
                correspondentName: moduleAuD.name,
                documentType: 1,
                isNote: true,
                part: "",
                eventId: 208,
                source: .metadata,
                problem: nil,
                hints: [.duplicate],
                dismissedHints: [.duplicate],
                automaticEventId: 208,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1009,
                title: "LA2 Mitschrift Zusatztermin",
                created: dayKey(offsetDays: -6),
                correspondentId: moduleLA2.id,
                correspondentName: moduleLA2.name,
                // No series of the module takes this type, so there is no event to offer.
                documentType: 3,
                isNote: true,
                part: "",
                eventId: nil,
                source: nil,
                problem: .noEvent,
                hints: [],
                dismissedHints: [],
                automaticEventId: nil,
                automaticProblem: .noEvent
            ),
            DemoDocumentRecord(
                id: 1010,
                title: "AuD Mitschrift Doppeltermin",
                created: dayKey(offsetDays: -7),
                correspondentId: moduleAuD.id,
                correspondentName: moduleAuD.name,
                documentType: 1,
                isNote: true,
                part: "",
                eventId: nil,
                source: nil,
                problem: .ambiguous,
                hints: [],
                dismissedHints: [],
                automaticEventId: nil,
                automaticProblem: .ambiguous
            ),
            DemoDocumentRecord(
                id: 1011,
                title: "BS Literaturliste & Skriptübersicht",
                created: dayKey(offsetDays: -15),
                correspondentId: moduleBS.id,
                correspondentName: moduleBS.name,
                documentType: 2,
                isNote: false,
                part: "",
                eventId: nil,
                source: .manual,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: nil,
                automaticProblem: nil
            ),
            DemoDocumentRecord(
                id: 1012,
                title: "AuD-VL06 Sortierverfahren in O(n log n)",
                created: dayKey(offsetDays: -16),
                correspondentId: moduleAuD.id,
                correspondentName: moduleAuD.name,
                documentType: 1,
                isNote: true,
                part: "",
                eventId: 209,
                source: .metadata,
                problem: nil,
                hints: [],
                dismissedHints: [],
                automaticEventId: 209,
                automaticProblem: nil
            )
        ]

        var recMap: [Int: DemoDocumentRecord] = [:]
        for rec in records {
            recMap[rec.id] = rec
        }
        self.documentRecords = recMap

        func docItem(_ id: Int) -> StudiumEventDocument {
            let rec = recMap[id]!
            return StudiumEventDocument(
                id: rec.id,
                title: rec.title,
                documentType: rec.documentType,
                created: rec.created,
                isNote: rec.isNote,
                part: rec.part,
                hints: rec.hints,
                dismissedHints: rec.dismissedHints
            )
        }

        // 19 events covering all 8 statuses: documented, gap, upcoming, cancelled, done, optional, pending, neutral
        let events: [StudiumEvent] = [
            // Documented events
            StudiumEvent(
                id: 201,
                series: s1.seriesRef,
                number: 8,
                label: "AuD · VL 08",
                summary: "AuD Vorlesung",
                start: isoDateTime(offsetDays: -2, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -2, hour: 11, minute: 30),
                location: "Hörsaal H1",
                status: .documented,
                attendance: .present,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1001)]
            ),
            StudiumEvent(
                id: 202,
                series: s3.seriesRef,
                number: 6,
                label: "LA2 · VL 06",
                summary: "LA2 Vorlesung",
                start: isoDateTime(offsetDays: -4, hour: 8, minute: 15),
                end: isoDateTime(offsetDays: -4, hour: 9, minute: 45),
                location: "Hörsaal M2",
                status: .documented,
                attendance: nil,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1002)]
            ),
            StudiumEvent(
                id: 203,
                series: s5.seriesRef,
                number: 5,
                label: "BS · VL 05",
                summary: "BS Vorlesung",
                start: isoDateTime(offsetDays: -4, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -4, hour: 11, minute: 30),
                location: "Hörsaal I3",
                status: .documented,
                attendance: nil,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1003)]
            ),
            StudiumEvent(
                id: 204,
                series: s2.seriesRef,
                number: 4,
                label: "AuD · ÜB 04",
                summary: "AuD Zentralübung",
                start: isoDateTime(offsetDays: -5, hour: 14, minute: 0),
                end: isoDateTime(offsetDays: -5, hour: 15, minute: 30),
                location: "Seminarraum S12",
                status: .documented,
                attendance: .present,
                effectiveAttendance: .present,
                attendanceSource: .manual,
                documents: [docItem(1004)]
            ),
            StudiumEvent(
                id: 205,
                series: s1.seriesRef,
                number: 7,
                label: "AuD · VL 07",
                summary: "AuD Vorlesung",
                start: isoDateTime(offsetDays: -9, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -9, hour: 11, minute: 30),
                location: "Hörsaal H1",
                status: .documented,
                attendance: nil,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1005)]
            ),
            StudiumEvent(
                id: 206,
                series: s3.seriesRef,
                number: 5,
                label: "LA2 · VL 05",
                summary: "LA2 Vorlesung",
                start: isoDateTime(offsetDays: -11, hour: 8, minute: 15),
                end: isoDateTime(offsetDays: -11, hour: 9, minute: 45),
                location: "Hörsaal M2",
                status: .documented,
                attendance: nil,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1006)]
            ),
            StudiumEvent(
                id: 207,
                series: s5.seriesRef,
                number: 4,
                label: "BS · VL 04",
                summary: "BS Vorlesung",
                start: isoDateTime(offsetDays: -11, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -11, hour: 11, minute: 30),
                location: "Hörsaal I3",
                status: .documented,
                attendance: .madeUp,
                effectiveAttendance: .madeUp,
                attendanceSource: .manual,
                documents: [docItem(1007)]
            ),
            StudiumEvent(
                id: 208,
                series: s2.seriesRef,
                number: 3,
                label: "AuD · ÜB 03",
                summary: "AuD Zentralübung",
                start: isoDateTime(offsetDays: -14, hour: 14, minute: 0),
                end: isoDateTime(offsetDays: -14, hour: 15, minute: 30),
                location: "Seminarraum S12",
                status: .documented,
                attendance: nil,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1008)]
            ),
            StudiumEvent(
                id: 209,
                series: s1.seriesRef,
                number: 6,
                label: "AuD · VL 06",
                summary: "AuD Vorlesung",
                start: isoDateTime(offsetDays: -16, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -16, hour: 11, minute: 30),
                location: "Hörsaal H1",
                status: .documented,
                attendance: nil,
                effectiveAttendance: .present,
                attendanceSource: .auto,
                documents: [docItem(1012)]
            ),

            // Gap events (past without document)
            StudiumEvent(
                id: 210,
                series: s1.seriesRef,
                number: 9,
                label: "AuD · VL 09",
                summary: "AuD Vorlesung",
                start: isoDateTime(offsetDays: -1, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -1, hour: 11, minute: 30),
                location: "Hörsaal H1",
                status: .gap,
                attendance: .absent,
                effectiveAttendance: .absent,
                attendanceSource: .manual,
                documents: []
            ),
            StudiumEvent(
                id: 211,
                series: s5.seriesRef,
                number: 6,
                label: "BS · VL 06",
                summary: "BS Vorlesung",
                start: isoDateTime(offsetDays: -3, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: -3, hour: 11, minute: 30),
                location: "Hörsaal I3",
                status: .gap,
                attendance: nil,
                effectiveAttendance: nil,
                attendanceSource: nil,
                documents: []
            ),

            // Cancelled event
            StudiumEvent(
                id: 212,
                series: s3.seriesRef,
                number: nil,
                label: nil,
                summary: "LA2 Vorlesung",
                start: isoDateTime(offsetDays: -7, hour: 8, minute: 15),
                end: isoDateTime(offsetDays: -7, hour: 9, minute: 45),
                location: "Hörsaal M2",
                cancelled: true,
                status: .cancelled,
                attendance: nil,
                effectiveAttendance: nil,
                attendanceSource: nil,
                documents: []
            ),

            // Done event (past without document, marked done)
            StudiumEvent(
                id: 213,
                series: s2.seriesRef,
                number: 5,
                label: "AuD · ÜB 05",
                summary: "AuD Zentralübung",
                start: isoDateTime(offsetDays: -7, hour: 14, minute: 0),
                end: isoDateTime(offsetDays: -7, hour: 15, minute: 30),
                location: "Seminarraum S12",
                status: .done,
                done: true,
                attendance: .excused,
                effectiveAttendance: .excused,
                attendanceSource: .manual,
                documents: []
            ),

            // Optional event (series requires_document = false)
            StudiumEvent(
                id: 214,
                series: s4.seriesRef,
                number: 4,
                label: "LA2 · TUT 04",
                summary: "LA2 Tutorium",
                start: isoDateTime(offsetDays: -3, hour: 12, minute: 15),
                end: isoDateTime(offsetDays: -3, hour: 13, minute: 45),
                location: "Übungsraum U4",
                status: .optional,
                attendance: .present,
                effectiveAttendance: .present,
                attendanceSource: .manual,
                documents: []
            ),

            // Pending event (waiting for index_action)
            StudiumEvent(
                id: 215,
                series: s1.seriesRef,
                number: nil,
                label: nil,
                summary: "AuD Nachholvorlesung",
                start: isoDateTime(offsetDays: -7, hour: 16, minute: 0),
                end: isoDateTime(offsetDays: -7, hour: 17, minute: 30),
                location: "Hörsaal H2",
                status: .pending,
                attendance: nil,
                effectiveAttendance: nil,
                attendanceSource: nil,
                documents: [],
                indexPending: true
            ),

            // Neutral one-off event (no series)
            StudiumEvent(
                id: 216,
                series: nil,
                number: nil,
                label: nil,
                summary: "Gastvortrag Verteilte Systeme",
                start: isoDateTime(offsetDays: 0, hour: 16, minute: 15),
                end: isoDateTime(offsetDays: 0, hour: 17, minute: 45),
                location: "Audimax",
                status: .neutral,
                attendance: nil,
                effectiveAttendance: nil,
                attendanceSource: nil,
                documents: []
            ),

            // Upcoming events
            StudiumEvent(
                id: 217,
                series: s1.seriesRef,
                number: 10,
                label: "AuD · VL 10",
                summary: "AuD Vorlesung",
                start: isoDateTime(offsetDays: 1, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: 1, hour: 11, minute: 30),
                location: "Hörsaal H1",
                status: .upcoming,
                documents: []
            ),
            StudiumEvent(
                id: 218,
                series: s3.seriesRef,
                number: 7,
                label: "LA2 · VL 07",
                summary: "LA2 Vorlesung",
                start: isoDateTime(offsetDays: 2, hour: 8, minute: 15),
                end: isoDateTime(offsetDays: 2, hour: 9, minute: 45),
                location: "Hörsaal M2",
                status: .upcoming,
                documents: []
            ),
            StudiumEvent(
                id: 219,
                series: s5.seriesRef,
                number: 7,
                label: "BS · VL 07",
                summary: "BS Vorlesung",
                start: isoDateTime(offsetDays: 3, hour: 10, minute: 0),
                end: isoDateTime(offsetDays: 3, hour: 11, minute: 30),
                location: "Hörsaal I3",
                status: .upcoming,
                documents: []
            )
        ]
        self.eventList = events

        let syncedAt = isoFormatter.string(from: referenceDate.addingTimeInterval(-15 * 60))
        self.sync = StudiumSyncState(
            lastAttempt: syncedAt,
            lastSuccess: syncedAt,
            lastError: "",
            eventCount: events.count,
            unmapped: [
                StudiumUnmappedEvent(
                    summary: "Fachschaftsvollversammlung Informatik",
                    weekday: 2,
                    startTime: "18:00",
                    count: 1
                )
            ],
            enabled: true
        )
    }

    // MARK: - Queries

    public func calendar(start: String, end: String) -> StudiumCalendarResponse {
        lock.lock()
        defer { lock.unlock() }

        let matchingEvents = eventList.filter { event in
            let day = StudiumLogic.eventDayKey(event)
            if !start.isEmpty && day < start { return false }
            if !end.isEmpty && day > end { return false }
            return true
        }.sorted { $0.start < $1.start || ($0.start == $1.start && $0.id < $1.id) }

        let unassigned = documentRecords.values.compactMap { rec -> StudiumUnassignedDocument? in
            guard rec.eventId == nil else { return nil }
            let day = String(rec.created.prefix(10))
            if !start.isEmpty && day < start { return nil }
            if !end.isEmpty && day > end { return nil }
            return StudiumUnassignedDocument(
                id: rec.id,
                title: rec.title,
                created: rec.created,
                correspondent: rec.correspondentId,
                correspondentName: rec.correspondentName,
                documentType: rec.documentType,
                problem: rec.problem
            )
        }.sorted { $0.created < $1.created || ($0.created == $1.created && $0.id < $1.id) }

        return StudiumCalendarResponse(events: matchingEvents, unassignedDocuments: unassigned)
    }

    public func events(query: StudiumEventQuery = StudiumEventQuery()) -> [StudiumEvent] {
        lock.lock()
        defer { lock.unlock() }

        return eventList.filter { event in
            if query.pending == true && !event.indexPending {
                return false
            }
            if query.includeLectureFree == false && event.lectureFree {
                return false
            }
            if query.unmapped == false && event.series == nil {
                return false
            }
            let day = StudiumLogic.eventDayKey(event)
            if let start = query.start, !start.isEmpty, day < start { return false }
            if let end = query.end, !end.isEmpty, day > end { return false }
            if let correspondent = query.correspondent, event.series?.correspondent != correspondent { return false }
            if let series = query.series, event.series?.id != series { return false }
            if let status = query.status, event.status != status { return false }
            if let attendance = query.attendance {
                switch attendance {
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
            }
            return true
        }.sorted { $0.start < $1.start || ($0.start == $1.start && $0.id < $1.id) }
    }

    public func event(id: Int) -> StudiumEvent? {
        lock.lock()
        defer { lock.unlock() }
        return eventList.first { $0.id == id }
    }

    public func pendingEvents() -> [StudiumEvent] {
        events(query: StudiumEventQuery(pending: true))
    }

    public func badges(for documentIds: [Int]) -> [StudiumAssignmentBadge] {
        lock.lock()
        defer { lock.unlock() }

        var seen = Set<Int>()
        var result: [StudiumAssignmentBadge] = []
        for id in documentIds where seen.insert(id).inserted {
            guard let rec = documentRecords[id] else { continue }
            let linkedEvent = rec.eventId.flatMap { eid in eventList.first { $0.id == eid } }
            result.append(StudiumAssignmentBadge(
                document: rec.id,
                event: linkedEvent?.id,
                label: linkedEvent?.label,
                number: linkedEvent?.number,
                seriesCode: linkedEvent?.series?.code,
                problem: rec.problem,
                source: rec.source,
                hints: rec.hints,
                dismissedHints: rec.dismissedHints
            ))
        }
        return result
    }

    public func documentAssignment(for documentId: Int) -> StudiumDocumentAssignment {
        lock.lock()
        defer { lock.unlock() }
        return buildDocumentAssignmentUnlocked(documentId: documentId)
    }

    public func problems() -> [StudiumProblemItem] {
        lock.lock()
        defer { lock.unlock() }

        return documentRecords.values.compactMap { rec -> StudiumProblemItem? in
            let active = StudiumLogic.activeHints(hints: rec.hints, dismissed: rec.dismissedHints)
            guard rec.problem != nil || !active.isEmpty else { return nil }
            let linkedEvent = rec.eventId.flatMap { eid in eventList.first { $0.id == eid } }
            return StudiumProblemItem(
                document: StudiumDocumentSummary(
                    id: rec.id,
                    title: rec.title,
                    created: rec.created,
                    correspondentName: rec.correspondentName,
                    documentType: rec.documentType
                ),
                problem: rec.problem,
                event: linkedEvent,
                source: rec.source,
                hints: rec.hints,
                dismissedHints: rec.dismissedHints
            )
        }.sorted { $0.document.id < $1.document.id }
    }

    public func dismissedHints() -> [StudiumProblemItem] {
        lock.lock()
        defer { lock.unlock() }

        return documentRecords.values.compactMap { rec -> StudiumProblemItem? in
            guard !rec.dismissedHints.isEmpty else { return nil }
            let linkedEvent = rec.eventId.flatMap { eid in eventList.first { $0.id == eid } }
            return StudiumProblemItem(
                document: StudiumDocumentSummary(
                    id: rec.id,
                    title: rec.title,
                    created: rec.created,
                    correspondentName: rec.correspondentName,
                    documentType: rec.documentType
                ),
                problem: rec.problem,
                event: linkedEvent,
                source: rec.source,
                hints: rec.hints,
                dismissedHints: rec.dismissedHints
            )
        }.sorted { $0.document.id < $1.document.id }
    }

    public func manualAssignments() -> [StudiumManualAssignment] {
        lock.lock()
        defer { lock.unlock() }

        return documentRecords.values.compactMap { rec -> StudiumManualAssignment? in
            guard rec.source == .manual else { return nil }
            let linkedEvent = rec.eventId.flatMap { eid in eventList.first { $0.id == eid } }
            let autoEvent = rec.automaticEventId.flatMap { eid in eventList.first { $0.id == eid } }
            let automatic = StudiumManualAutomaticResult(
                eventId: autoEvent?.id,
                label: autoEvent?.label,
                problem: rec.automaticProblem
            )
            let same = (rec.eventId == rec.automaticEventId) && (rec.problem == nil) && (rec.automaticProblem == nil)
            return StudiumManualAssignment(
                document: StudiumDocumentSummary(
                    id: rec.id,
                    title: rec.title,
                    created: rec.created,
                    correspondentName: rec.correspondentName,
                    documentType: rec.documentType
                ),
                event: linkedEvent,
                problem: rec.problem,
                automatic: automatic,
                same: same,
                hints: rec.hints,
                dismissedHints: rec.dismissedHints
            )
        }.sorted { $0.document.id < $1.document.id }
    }

    public func allSeries() -> [StudiumSeries] {
        lock.lock()
        defer { lock.unlock() }
        return seriesList.sorted { $0.order < $1.order || ($0.order == $1.order && $0.id < $1.id) }
    }

    public func allLectureFreePeriods() -> [StudiumLectureFreePeriod] {
        lock.lock()
        defer { lock.unlock() }
        return lectureFreePeriods.sorted { $0.startDate < $1.startDate || ($0.startDate == $1.startDate && $0.id < $1.id) }
    }

    public func syncState() -> StudiumSyncState {
        lock.lock()
        defer { lock.unlock() }
        return sync
    }

    // MARK: - Event Mutations

    @discardableResult
    public func patchEvent(id: Int, patch: StudiumEventPatch) -> StudiumEvent? {
        lock.lock()
        defer { lock.unlock() }

        guard let index = eventList.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let current = eventList[index]

        let cancelled = patch.cancelled ?? current.cancelled
        let done = patch.done ?? current.done

        let manualAttendance: StudiumAttendance?
        switch patch.attendance {
        case .unchanged:
            manualAttendance = current.attendance
        case .clear:
            manualAttendance = nil
        case .value(let val):
            manualAttendance = val
        }

        var number = current.number
        var label = current.label
        var indexPending = current.indexPending

        if let action = patch.indexAction, current.indexPending, let ref = current.series {
            indexPending = false
            let existingNumbers = eventList
                .filter { $0.series?.id == ref.id }
                .compactMap { $0.number }
            let nextNum = (existingNumbers.max() ?? 0) + 1
            let assignedNumber: Int
            switch action {
            case .append:
                assignedNumber = nextNum
            case .insert:
                assignedNumber = max(1, nextNum - 1)
            }
            number = assignedNumber
            let prefix = moduleAbbreviation(for: ref.correspondent)
            label = "\(prefix) · \(StudiumLogic.seriesDisplayShortName(ref)) \(StudiumLogic.pad2(assignedNumber))"
        }

        let updated = rebuildEventStateUnlocked(
            base: current,
            number: number,
            label: label,
            cancelled: cancelled,
            done: done,
            manualAttendance: manualAttendance,
            documents: current.documents,
            indexPending: indexPending
        )
        eventList[index] = updated
        return updated
    }

    // MARK: - Assignment Mutations

    @discardableResult
    public func setDocumentAssignment(
        documentId: Int,
        eventId: Int?,
        renameTitle: Bool
    ) -> StudiumDocumentAssignment {
        lock.lock()
        defer { lock.unlock() }

        var rec = documentRecords[documentId] ?? DemoDocumentRecord(
            id: documentId,
            title: "Demo-Dokument \(documentId)",
            created: StudiumLogic.toDateKey(referenceDate, calendar: cal),
            correspondentId: nil,
            correspondentName: nil,
            documentType: 1,
            isNote: true,
            part: "",
            eventId: nil,
            source: nil,
            problem: nil,
            hints: [],
            dismissedHints: [],
            automaticEventId: nil,
            automaticProblem: nil
        )

        let previousEventId = rec.eventId
        if let prevId = previousEventId, prevId != eventId {
            detachDocumentUnlocked(documentId: documentId, fromEventId: prevId)
        }

        rec.eventId = eventId
        rec.source = .manual
        rec.problem = nil

        if renameTitle, let proposed = proposedTitleUnlocked(record: rec, eventId: eventId) {
            rec.title = proposed
            rec.hints.removeAll { $0 == .titleNumber }
        }

        documentRecords[documentId] = rec

        if let targetId = eventId {
            attachDocumentUnlocked(record: rec, toEventId: targetId)
        }

        return buildDocumentAssignmentUnlocked(documentId: documentId)
    }

    @discardableResult
    public func resetDocumentAssignment(documentId: Int) -> StudiumDocumentAssignment {
        lock.lock()
        defer { lock.unlock() }

        guard var rec = documentRecords[documentId] else {
            return StudiumDocumentAssignment(document: documentId)
        }

        if let prevId = rec.eventId, prevId != rec.automaticEventId {
            detachDocumentUnlocked(documentId: documentId, fromEventId: prevId)
        }

        rec.eventId = rec.automaticEventId
        rec.problem = rec.automaticProblem
        rec.source = rec.automaticEventId != nil ? .metadata : nil
        documentRecords[documentId] = rec

        if let autoId = rec.automaticEventId {
            attachDocumentUnlocked(record: rec, toEventId: autoId)
        }

        return buildDocumentAssignmentUnlocked(documentId: documentId)
    }

    @discardableResult
    public func setDismissedHints(
        documentId: Int,
        hints: [StudiumHint]
    ) -> StudiumDocumentAssignment {
        lock.lock()
        defer { lock.unlock() }

        guard var rec = documentRecords[documentId] else {
            return StudiumDocumentAssignment(document: documentId, dismissedHints: hints)
        }
        rec.dismissedHints = hints
        documentRecords[documentId] = rec

        if let eventId = rec.eventId {
            attachDocumentUnlocked(record: rec, toEventId: eventId)
        }
        return buildDocumentAssignmentUnlocked(documentId: documentId)
    }

    public func previewAssignment(documentId: Int, eventId: Int?) -> StudiumAssignmentPreview {
        lock.lock()
        defer { lock.unlock() }

        guard let rec = documentRecords[documentId] else {
            return StudiumAssignmentPreview(proposedTitle: nil)
        }
        return StudiumAssignmentPreview(proposedTitle: proposedTitleUnlocked(record: rec, eventId: eventId))
    }

    @discardableResult
    public func renameDocument(documentId: Int) -> StudiumDocumentAssignment {
        lock.lock()
        defer { lock.unlock() }

        guard var rec = documentRecords[documentId] else {
            return StudiumDocumentAssignment(document: documentId)
        }
        if let proposed = proposedTitleUnlocked(record: rec, eventId: rec.eventId) {
            rec.title = proposed
            rec.hints.removeAll { $0 == .titleNumber }
            documentRecords[documentId] = rec
            if let eventId = rec.eventId {
                attachDocumentUnlocked(record: rec, toEventId: eventId)
            }
        }
        return buildDocumentAssignmentUnlocked(documentId: documentId)
    }

    // MARK: - Series CRUD & Previews

    @discardableResult
    public func createSeries(_ payload: StudiumSeriesPayload) -> StudiumSeries {
        lock.lock()
        defer { lock.unlock() }

        let id = nextSeriesId
        nextSeriesId += 1
        let moduleName = demoModules.first { $0.id == payload.correspondent }?.name
        let series = StudiumSeries(
            id: id,
            correspondent: payload.correspondent,
            correspondentName: moduleName,
            shortName: payload.shortName,
            code: payload.code,
            titleCodes: payload.titleCodes,
            name: payload.name,
            kind: .lecture,
            noteDocumentTypes: payload.noteDocumentTypes,
            noteTags: payload.noteTags,
            color: payload.color,
            order: payload.order,
            rules: payload.rules,
            requiresDocument: payload.requiresDocument,
            startNumber: payload.startNumber,
            defaultAttendance: payload.defaultAttendance,
            noteImpliesPresent: payload.noteImpliesPresent,
            assignBy: payload.assignBy
        )
        seriesList.append(series)
        return series
    }

    @discardableResult
    public func updateSeries(id: Int, _ payload: StudiumSeriesPayload) -> StudiumSeries? {
        lock.lock()
        defer { lock.unlock() }

        guard let index = seriesList.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let existing = seriesList[index]
        let moduleName = demoModules.first { $0.id == payload.correspondent }?.name ?? existing.correspondentName
        let updated = StudiumSeries(
            id: id,
            correspondent: payload.correspondent,
            correspondentName: moduleName,
            shortName: payload.shortName,
            code: payload.code,
            titleCodes: payload.titleCodes,
            name: payload.name,
            kind: existing.kind,
            noteDocumentTypes: payload.noteDocumentTypes,
            noteTags: payload.noteTags,
            color: payload.color,
            order: payload.order,
            rules: payload.rules,
            requiresDocument: payload.requiresDocument,
            startNumber: payload.startNumber,
            defaultAttendance: payload.defaultAttendance,
            noteImpliesPresent: payload.noteImpliesPresent,
            assignBy: payload.assignBy
        )
        seriesList[index] = updated
        refreshSeriesRefOnEventsUnlocked(updated)
        return updated
    }

    @discardableResult
    public func updateSeries(id: Int, patch: StudiumSeriesPatch) -> StudiumSeries? {
        lock.lock()
        defer { lock.unlock() }

        guard let index = seriesList.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let existing = seriesList[index]
        let resolvedDefaultAttendance: StudiumDefaultAttendance?
        switch patch.defaultAttendance {
        case .unchanged:
            resolvedDefaultAttendance = existing.defaultAttendance
        case .clear:
            resolvedDefaultAttendance = nil
        case .value(let val):
            resolvedDefaultAttendance = val
        }
        let merged = StudiumSeriesPayload(
            correspondent: patch.correspondent ?? existing.correspondent,
            shortName: patch.shortName ?? existing.shortName,
            code: patch.code ?? existing.code,
            titleCodes: patch.titleCodes ?? existing.titleCodes,
            name: patch.name ?? existing.name,
            noteDocumentTypes: patch.noteDocumentTypes ?? existing.noteDocumentTypes,
            noteTags: patch.noteTags ?? existing.noteTags,
            color: patch.color ?? existing.color,
            order: patch.order ?? existing.order,
            rules: patch.rules ?? existing.rules,
            requiresDocument: patch.requiresDocument ?? existing.requiresDocument,
            startNumber: patch.startNumber ?? existing.startNumber,
            defaultAttendance: resolvedDefaultAttendance,
            noteImpliesPresent: patch.noteImpliesPresent ?? existing.noteImpliesPresent,
            assignBy: patch.assignBy ?? existing.assignBy
        )
        let moduleName = demoModules.first { $0.id == merged.correspondent }?.name ?? existing.correspondentName
        let updated = StudiumSeries(
            id: id,
            correspondent: merged.correspondent,
            correspondentName: moduleName,
            shortName: merged.shortName,
            code: merged.code,
            titleCodes: merged.titleCodes,
            name: merged.name,
            kind: existing.kind,
            noteDocumentTypes: merged.noteDocumentTypes,
            noteTags: merged.noteTags,
            color: merged.color,
            order: merged.order,
            rules: merged.rules,
            requiresDocument: merged.requiresDocument,
            startNumber: merged.startNumber,
            defaultAttendance: merged.defaultAttendance,
            noteImpliesPresent: merged.noteImpliesPresent,
            assignBy: merged.assignBy
        )
        seriesList[index] = updated
        refreshSeriesRefOnEventsUnlocked(updated)
        return updated
    }

    @discardableResult
    public func deleteSeries(id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let index = seriesList.firstIndex(where: { $0.id == id }) else {
            return false
        }
        seriesList.remove(at: index)
        eventList = eventList.map { event in
            guard event.series?.id == id else { return event }
            return StudiumEvent(
                id: event.id,
                series: nil,
                number: nil,
                label: nil,
                summary: event.summary,
                start: event.start,
                end: event.end,
                location: event.location,
                allDay: event.allDay,
                frozen: event.frozen,
                cancelled: event.cancelled,
                lectureFree: event.lectureFree,
                status: .neutral,
                done: false,
                attendance: nil,
                effectiveAttendance: nil,
                attendanceSource: nil,
                documents: event.documents,
                duplicate: event.duplicate,
                indexPending: false
            )
        }
        return true
    }

    public func previewCreateSeries(_ payload: StudiumSeriesPayload) -> StudiumPreview {
        lock.lock()
        defer { lock.unlock() }
        return StudiumPreview()
    }

    public func previewUpdateSeries(id: Int, _ payload: StudiumSeriesPayload) -> StudiumPreview {
        lock.lock()
        defer { lock.unlock() }

        guard let existing = seriesList.first(where: { $0.id == id }) else {
            return StudiumPreview()
        }
        if existing.startNumber != payload.startNumber {
            let delta = payload.startNumber - existing.startNumber
            let affected = eventList.filter { $0.series?.id == id && $0.number != nil }
            let renumbered = affected.map { event -> StudiumPreviewEvent in
                let newNum = (event.number ?? 1) + delta
                let prefix = moduleAbbreviation(for: payload.correspondent)
                let short = payload.shortName.isEmpty ? payload.code : payload.shortName
                let newLabel = "\(prefix) · \(short) \(StudiumLogic.pad2(newNum))"
                return StudiumPreviewEvent(
                    event: event.id,
                    start: event.start,
                    oldLabel: event.label,
                    newLabel: newLabel
                )
            }
            let docsAffected = affected.reduce(0) { $0 + $1.documents.count }
            return StudiumPreview(
                renumbered: renumbered,
                renumberedCount: renumbered.count,
                titleOutdated: docsAffected
            )
        }
        return StudiumPreview()
    }

    public func previewDeleteSeries(id: Int) -> StudiumPreview {
        lock.lock()
        defer { lock.unlock() }

        let affected = eventList.filter { $0.series?.id == id && $0.number != nil }
        let unnumbered = affected.map { event in
            StudiumPreviewEvent(event: event.id, start: event.start, oldLabel: event.label, newLabel: nil)
        }
        return StudiumPreview(unnumbered: unnumbered, unnumberedCount: unnumbered.count)
    }

    // MARK: - Lecture-Free Period CRUD & Previews

    @discardableResult
    public func createLectureFreePeriod(_ payload: StudiumLectureFreePeriodPayload) -> StudiumLectureFreePeriod {
        lock.lock()
        defer { lock.unlock() }

        let period = StudiumLectureFreePeriod(
            id: nextLectureFreePeriodId,
            startDate: payload.startDate,
            endDate: payload.endDate,
            label: payload.label
        )
        nextLectureFreePeriodId += 1
        lectureFreePeriods.append(period)
        return period
    }

    @discardableResult
    public func updateLectureFreePeriod(
        id: Int,
        _ payload: StudiumLectureFreePeriodPayload
    ) -> StudiumLectureFreePeriod? {
        lock.lock()
        defer { lock.unlock() }

        guard let index = lectureFreePeriods.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let updated = StudiumLectureFreePeriod(
            id: id,
            startDate: payload.startDate,
            endDate: payload.endDate,
            label: payload.label
        )
        lectureFreePeriods[index] = updated
        return updated
    }

    @discardableResult
    public func updateLectureFreePeriod(
        id: Int,
        patch: StudiumLectureFreePeriodPatch
    ) -> StudiumLectureFreePeriod? {
        lock.lock()
        defer { lock.unlock() }

        guard let index = lectureFreePeriods.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let existing = lectureFreePeriods[index]
        let updated = StudiumLectureFreePeriod(
            id: id,
            startDate: patch.startDate ?? existing.startDate,
            endDate: patch.endDate ?? existing.endDate,
            label: patch.label ?? existing.label
        )
        lectureFreePeriods[index] = updated
        return updated
    }

    @discardableResult
    public func deleteLectureFreePeriod(id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let index = lectureFreePeriods.firstIndex(where: { $0.id == id }) else {
            return false
        }
        lectureFreePeriods.remove(at: index)
        return true
    }

    public func previewCreateLectureFreePeriod(_ payload: StudiumLectureFreePeriodPayload) -> StudiumPreview {
        lock.lock()
        defer { lock.unlock() }
        return previewLectureFreeRangeUnlocked(startDate: payload.startDate, endDate: payload.endDate)
    }

    public func previewUpdateLectureFreePeriod(id: Int, _ payload: StudiumLectureFreePeriodPayload) -> StudiumPreview {
        lock.lock()
        defer { lock.unlock() }
        return previewLectureFreeRangeUnlocked(startDate: payload.startDate, endDate: payload.endDate)
    }

    public func previewDeleteLectureFreePeriod(id: Int) -> StudiumPreview {
        lock.lock()
        defer { lock.unlock() }
        return StudiumPreview()
    }

    // MARK: - Sync

    @discardableResult
    public func runSync(now: Date = Date()) -> StudiumSyncState {
        lock.lock()
        defer { lock.unlock() }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = cal.timeZone
        let stamp = iso.string(from: now)

        sync = StudiumSyncState(
            lastAttempt: stamp,
            lastSuccess: stamp,
            lastError: "",
            eventCount: eventList.count,
            unmapped: sync.unmapped,
            enabled: true
        )
        return sync
    }

    // MARK: - Private Helpers (must be called under `lock`)

    private func moduleAbbreviation(for correspondentId: Int) -> String {
        switch correspondentId {
        case 101: return "AuD"
        case 102: return "LA2"
        case 103: return "BS"
        default:
            if let name = demoModules.first(where: { $0.id == correspondentId })?.name {
                return String(name.prefix(3)).uppercased()
            }
            return "MOD"
        }
    }

    private func buildDocumentAssignmentUnlocked(documentId: Int) -> StudiumDocumentAssignment {
        guard let rec = documentRecords[documentId] else {
            return StudiumDocumentAssignment(document: documentId)
        }
        let linkedEvent = rec.eventId.flatMap { eid in eventList.first { $0.id == eid } }
        return StudiumDocumentAssignment(
            document: rec.id,
            event: linkedEvent,
            source: rec.source,
            part: rec.part,
            problem: rec.problem,
            candidatesURL: nil,
            title: rec.title,
            hints: rec.hints,
            dismissedHints: rec.dismissedHints
        )
    }

    private func proposedTitleUnlocked(record: DemoDocumentRecord, eventId: Int?) -> String? {
        guard let eventId = eventId,
              let event = eventList.first(where: { $0.id == eventId }),
              let ref = event.series,
              let number = event.number else {
            return nil
        }
        let prefix = moduleAbbreviation(for: ref.correspondent)
        let code = ref.code.isEmpty ? StudiumLogic.seriesDisplayShortName(ref) : ref.code
        let token = "\(prefix)-\(code)\(StudiumLogic.pad2(number))"
        let suffix: String
        if let firstSpace = record.title.firstIndex(of: " ") {
            suffix = String(record.title[firstSpace...])
        } else {
            suffix = " Mitschrift"
        }
        let proposed = token + suffix
        return proposed == record.title ? nil : proposed
    }

    private func detachDocumentUnlocked(documentId: Int, fromEventId eventId: Int) {
        guard let idx = eventList.firstIndex(where: { $0.id == eventId }) else { return }
        let current = eventList[idx]
        let remaining = current.documents.filter { $0.id != documentId }
        eventList[idx] = rebuildEventStateUnlocked(
            base: current,
            number: current.number,
            label: current.label,
            cancelled: current.cancelled,
            done: current.done,
            manualAttendance: current.attendance,
            documents: remaining,
            indexPending: current.indexPending
        )
    }

    private func attachDocumentUnlocked(record: DemoDocumentRecord, toEventId eventId: Int) {
        guard let idx = eventList.firstIndex(where: { $0.id == eventId }) else { return }
        let current = eventList[idx]
        var docs = current.documents.filter { $0.id != record.id }
        docs.append(StudiumEventDocument(
            id: record.id,
            title: record.title,
            documentType: record.documentType,
            created: record.created,
            isNote: record.isNote,
            part: record.part,
            hints: record.hints,
            dismissedHints: record.dismissedHints
        ))
        eventList[idx] = rebuildEventStateUnlocked(
            base: current,
            number: current.number,
            label: current.label,
            cancelled: current.cancelled,
            done: current.done,
            manualAttendance: current.attendance,
            documents: docs,
            indexPending: current.indexPending
        )
    }

    private func rebuildEventStateUnlocked(
        base: StudiumEvent,
        number: Int?,
        label: String?,
        cancelled: Bool,
        done: Bool,
        manualAttendance: StudiumAttendance?,
        documents: [StudiumEventDocument],
        indexPending: Bool
    ) -> StudiumEvent {
        let seriesModel = base.series.flatMap { ref in seriesList.first { $0.id == ref.id } }
        let startDate = DateFormatting.parsePaperlessDate(base.start) ?? referenceDate
        let isFuture = startDate > referenceDate
        let hasNote = documents.contains { $0.isNote }

        let status: StudiumEventStatus
        if cancelled {
            status = .cancelled
        } else if base.series == nil {
            status = .neutral
        } else if indexPending {
            status = .pending
        } else if isFuture {
            status = .upcoming
        } else if hasNote {
            status = .documented
        } else if done {
            status = .done
        } else if seriesModel?.requiresDocument == false {
            status = .optional
        } else {
            status = .gap
        }

        let effectiveAttendance: StudiumAttendance?
        let attendanceSource: StudiumAttendanceSource?
        if cancelled || base.series == nil || base.allDay || isFuture {
            effectiveAttendance = nil
            attendanceSource = nil
        } else if let manual = manualAttendance {
            effectiveAttendance = manual
            attendanceSource = .manual
        } else if hasNote && (seriesModel?.noteImpliesPresent ?? true) {
            effectiveAttendance = .present
            attendanceSource = .auto
        } else if let defaultAtt = seriesModel?.defaultAttendance {
            effectiveAttendance = defaultAtt.attendance
            attendanceSource = .auto
        } else {
            effectiveAttendance = nil
            attendanceSource = nil
        }

        return StudiumEvent(
            id: base.id,
            series: base.series,
            number: number,
            label: label,
            summary: base.summary,
            start: base.start,
            end: base.end,
            location: base.location,
            allDay: base.allDay,
            frozen: base.frozen,
            cancelled: cancelled,
            lectureFree: base.lectureFree,
            status: status,
            done: done,
            attendance: manualAttendance,
            effectiveAttendance: effectiveAttendance,
            attendanceSource: attendanceSource,
            documents: documents,
            duplicate: base.duplicate,
            indexPending: indexPending
        )
    }

    private func refreshSeriesRefOnEventsUnlocked(_ series: StudiumSeries) {
        let ref = series.seriesRef
        eventList = eventList.map { event in
            guard event.series?.id == series.id else { return event }
            return StudiumEvent(
                id: event.id,
                series: ref,
                number: event.number,
                label: event.label,
                summary: event.summary,
                start: event.start,
                end: event.end,
                location: event.location,
                allDay: event.allDay,
                frozen: event.frozen,
                cancelled: event.cancelled,
                lectureFree: event.lectureFree,
                status: event.status,
                done: event.done,
                attendance: event.attendance,
                effectiveAttendance: event.effectiveAttendance,
                attendanceSource: event.attendanceSource,
                documents: event.documents,
                duplicate: event.duplicate,
                indexPending: event.indexPending
            )
        }
    }

    private func previewLectureFreeRangeUnlocked(startDate: String, endDate: String) -> StudiumPreview {
        let affected = eventList.filter { event in
            let day = StudiumLogic.eventDayKey(event)
            return event.series != nil && event.number != nil && day >= startDate && day <= endDate
        }
        let unnumbered = affected.map { event in
            StudiumPreviewEvent(event: event.id, start: event.start, oldLabel: event.label, newLabel: nil)
        }
        return StudiumPreview(unnumbered: unnumbered, unnumberedCount: unnumbered.count)
    }
}
