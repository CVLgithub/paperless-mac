import Foundation

// MARK: - Constants

public enum StudiumConstants {
    /// API level this app is built for.
    public static let apiLevel: Int = 2
    /// Upper bound of document IDs per badge request (URL length limit).
    public static let badgeBatchSize: Int = 200
    /// Calendar sync can take up to a minute on the server.
    public static let syncTimeoutSeconds: TimeInterval = 65
    /// Timeout for `GET /api/studium/meta/`.
    public static let metaTimeoutSeconds: TimeInterval = 15

    public static let previewMissingMessage =
        "Der Server hat keine Vorschau geliefert. Bitte neu laden und prüfen, ob die Änderung schon gespeichert ist."
    public static let outdatedMessage =
        "Der Server hat eine ältere Studium-Version. Vorschau, Hinweise ausblenden und „Manuell“ sind erst nach einem Update verfügbar."
    public static let unknownMessage =
        "Die Studium-Version des Servers ist unbekannt (keine Verbindung). Bitte erneut versuchen."

    /// Same palette and index rule as the Paperless Redesign web/mobile apps.
    public static let moduleColorPalette: [String] = [
        "#c92a2a",
        "#7c5a3c",
        "#1b7f4b",
        "#1c4e80",
        "#5c6670",
        "#7048e8",
        "#d9480f",
        "#0b7285"
    ]

    public static let neutralSeriesColor = "#6b7280"
    public static let noModuleLabel = "Ohne Modul"
    public static let oneOffGroupKey = "one-off"
    public static let oneOffGroupTitle = "Einmalige Termine"
}

// MARK: - API Level Gate State

public enum StudiumApiStatus: String, Codable, Equatable, Hashable, CaseIterable {
    case unknown
    case outdated
    case ok
}

public struct StudiumApiState: Codable, Equatable, Hashable {
    public let status: StudiumApiStatus
    /// `nil` while unknown; `1` for servers without `meta/`.
    public let apiLevel: Int?

    public static let unknown = StudiumApiState(status: .unknown, apiLevel: nil)

    public var isLevel2: Bool {
        status == .ok
    }

    public init(status: StudiumApiStatus, apiLevel: Int?) {
        self.status = status
        self.apiLevel = apiLevel
    }
}

// MARK: - Domain Enums

public enum StudiumSeriesKind: String, Codable, Equatable, Hashable, CaseIterable {
    case lecture
    case tutorial
    case centralExercise = "central_exercise"
    case exam
    case other

    public var germanLabel: String {
        switch self {
        case .lecture: return "Vorlesung"
        case .tutorial: return "Tutorium"
        case .centralExercise: return "Zentralübung"
        case .exam: return "Prüfung"
        case .other: return "Sonstiges"
        }
    }

    /// Lectures first: matches `KIND_ORDER` in the Paperless Redesign client.
    public var sortRank: Int {
        switch self {
        case .lecture: return 0
        case .centralExercise: return 1
        case .tutorial: return 2
        case .exam: return 3
        case .other: return 4
        }
    }
}

public enum StudiumAttendance: String, Codable, Equatable, Hashable, CaseIterable {
    case present
    case absent
    case excused
    case madeUp = "made_up"

    public var germanLabel: String {
        switch self {
        case .present: return "Anwesend"
        case .absent: return "Abwesend"
        case .excused: return "Entschuldigt"
        case .madeUp: return "Nachgeholt"
        }
    }

    public var iconName: String {
        switch self {
        case .present: return "person-check"
        case .absent: return "person-x"
        case .excused: return "info-circle"
        case .madeUp: return "arrow-counterclockwise"
        }
    }
}

public enum StudiumDefaultAttendance: String, Codable, Equatable, Hashable, CaseIterable {
    case present
    case absent

    public var germanLabel: String {
        switch self {
        case .present: return "Anwesend"
        case .absent: return "Abwesend"
        }
    }

    public var attendance: StudiumAttendance {
        switch self {
        case .present: return .present
        case .absent: return .absent
        }
    }
}

public enum StudiumAttendanceFilter: String, Codable, Equatable, Hashable, CaseIterable {
    case all = ""
    case open = "open"
    case present = "present"
    case absent = "absent"
    case excused = "excused"
    case madeUp = "made_up"

    public var germanLabel: String {
        switch self {
        case .all: return "Alle"
        case .open: return "Offen"
        case .present: return "Anwesend"
        case .absent: return "Abwesend"
        case .excused: return "Entschuldigt"
        case .madeUp: return "Nachgeholt"
        }
    }

    public var queryValue: String? {
        self == .all ? nil : rawValue
    }
}

public enum StudiumAttendanceSource: String, Codable, Equatable, Hashable, CaseIterable {
    case manual
    case auto

    public var germanLabel: String {
        switch self {
        case .manual: return "Manuell"
        case .auto: return "Automatisch"
        }
    }
}

public enum StudiumEventStatus: String, Codable, Equatable, Hashable, CaseIterable {
    case upcoming
    case documented
    case gap
    case cancelled
    case neutral
    case done
    case optional
    case pending

    public var germanLabel: String {
        switch self {
        case .upcoming: return "Bevorstehend"
        case .documented: return "Dokumentiert"
        case .gap: return "Lücke"
        case .cancelled: return "Ausgefallen"
        case .neutral: return "Einmaliger Termin"
        case .done: return "Erledigt (ohne Dokument)"
        case .optional: return "Kein Dokument nötig"
        case .pending: return "Nummer offen"
        }
    }

    public var iconName: String? {
        switch self {
        case .documented: return "check-circle-fill"
        case .gap: return "exclamation-triangle-fill"
        case .cancelled: return "slash-circle"
        case .neutral: return "calendar-event"
        case .pending: return "question-circle"
        case .upcoming, .done, .optional: return nil
        }
    }
}

public enum StudiumProblemType: String, Codable, Equatable, Hashable, CaseIterable {
    case noEvent = "no_event"
    case ambiguous = "ambiguous"
    case eventRemoved = "event_removed"

    public var germanLabel: String {
        switch self {
        case .noEvent: return "Kein Termin"
        case .ambiguous: return "Mehrdeutig"
        case .eventRemoved: return "Termin entfernt"
        }
    }

    public var explanation: String {
        switch self {
        case .noEvent:
            return "Mitschrift ohne Termin an ihrem Tag – Erstelldatum prüfen oder Termin manuell wählen."
        case .ambiguous:
            return "Mehrere Termine am selben Tag – die Titel-Nummer passt zu keinem, bitte Termin wählen."
        case .eventRemoved:
            return "Der zugeordnete Termin ist nicht mehr im Kalender vorhanden."
        }
    }
}

public enum StudiumHint: String, Codable, Equatable, Hashable, CaseIterable {
    case dateMismatch = "date_mismatch"
    case duplicate = "duplicate"
    case titleNumber = "title_number"

    public var shortLabel: String {
        switch self {
        case .dateMismatch: return "Datum weicht ab"
        case .duplicate: return "doppelt"
        case .titleNumber: return "Titel-Nr. veraltet"
        }
    }

    public var germanLabel: String {
        shortLabel
    }

    public var explanation: String {
        switch self {
        case .dateMismatch:
            return "Das Dokumentdatum weicht vom Termintag ab."
        case .duplicate:
            return "Ein weiteres Dokument mit gleicher Rolle hängt am selben Termin (ohne Teil-Suffix)."
        case .titleNumber:
            return "Die Nummer im Titel passt nicht mehr zur Nummer des Termins (z. B. nach einem nachgetragenen Termin)."
        }
    }
}

public enum StudiumAssignmentSource: String, Codable, Equatable, Hashable, CaseIterable {
    case title
    case manual
    case metadata

    public var germanLabel: String {
        switch self {
        case .metadata: return "automatisch (Korrespondent, Typ, Datum)"
        case .title: return "automatisch über Titel-Nummer"
        case .manual: return "manuell zugeordnet"
        }
    }
}

public enum StudiumAssignBy: String, Codable, Equatable, Hashable, CaseIterable {
    case note
    case title

    public var germanLabel: String {
        switch self {
        case .note: return "Mitschrift am Tag"
        case .title: return "Nummer im Titel"
        }
    }
}

public enum StudiumIndexAction: String, Codable, Equatable, Hashable, CaseIterable {
    case insert
    case append

    public var germanLabel: String {
        switch self {
        case .insert: return "Chronologisch einfügen"
        case .append: return "Hinten anhängen"
        }
    }
}

// MARK: - Hinted Protocol

public protocol StudiumHinted {
    var hints: [StudiumHint] { get }
    var dismissedHints: [StudiumHint]? { get }
}

public extension StudiumHinted {
    var activeHints: [StudiumHint] {
        StudiumLogic.activeHints(hints: hints, dismissed: dismissedHints)
    }
}

// MARK: - Series & Events

public struct StudiumSeriesRef: Codable, Equatable, Identifiable {
    public let id: Int
    public let shortName: String
    public let code: String
    public let name: String
    public let kind: StudiumSeriesKind
    public let color: String
    public let correspondent: Int
    public let correspondentName: String

    enum CodingKeys: String, CodingKey {
        case id
        case shortName = "short_name"
        case code
        case name
        case kind
        case color
        case correspondent
        case correspondentName = "correspondent_name"
    }

    public init(
        id: Int,
        shortName: String,
        code: String,
        name: String,
        kind: StudiumSeriesKind = .lecture,
        color: String = "",
        correspondent: Int,
        correspondentName: String
    ) {
        self.id = id
        self.shortName = shortName
        self.code = code
        self.name = name
        self.kind = kind
        self.color = color
        self.correspondent = correspondent
        self.correspondentName = correspondentName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName) ?? ""
        code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try container.decodeIfPresent(StudiumSeriesKind.self, forKey: .kind) ?? .other
        color = try container.decodeIfPresent(String.self, forKey: .color) ?? ""
        correspondent = try container.decode(Int.self, forKey: .correspondent)
        correspondentName = try container.decodeIfPresent(String.self, forKey: .correspondentName) ?? ""
    }
}

public struct StudiumEventDocument: Codable, Equatable, Identifiable, StudiumHinted {
    public let id: Int
    public let title: String
    public let documentType: Int?
    public let created: String
    public let isNote: Bool
    public let part: String
    public let hints: [StudiumHint]
    public let dismissedHints: [StudiumHint]?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case documentType = "document_type"
        case created
        case isNote = "is_note"
        case part
        case hints
        case dismissedHints = "dismissed_hints"
    }

    public init(
        id: Int,
        title: String,
        documentType: Int? = nil,
        created: String,
        isNote: Bool = true,
        part: String = "",
        hints: [StudiumHint] = [],
        dismissedHints: [StudiumHint]? = nil
    ) {
        self.id = id
        self.title = title
        self.documentType = documentType
        self.created = created
        self.isNote = isNote
        self.part = part
        self.hints = hints
        self.dismissedHints = dismissedHints
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        documentType = try container.decodeIfPresent(Int.self, forKey: .documentType)
        created = try container.decodeIfPresent(String.self, forKey: .created) ?? ""
        isNote = try container.decodeIfPresent(Bool.self, forKey: .isNote) ?? false
        part = try container.decodeIfPresent(String.self, forKey: .part) ?? ""
        hints = try container.decodeIfPresent([StudiumHint].self, forKey: .hints) ?? []
        dismissedHints = try container.decodeIfPresent([StudiumHint].self, forKey: .dismissedHints)
    }
}

public struct StudiumEvent: Codable, Equatable, Identifiable {
    public let id: Int
    public let series: StudiumSeriesRef?
    public let number: Int?
    public let label: String?
    public let summary: String
    public let start: String
    public let end: String
    public let location: String
    public let allDay: Bool
    public let frozen: Bool
    public let cancelled: Bool
    public let lectureFree: Bool
    public let status: StudiumEventStatus
    public let done: Bool
    public let attendance: StudiumAttendance?
    public let effectiveAttendance: StudiumAttendance?
    public let attendanceSource: StudiumAttendanceSource?
    public let documents: [StudiumEventDocument]
    public let duplicate: Bool
    public let indexPending: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case series
        case number
        case label
        case summary
        case start
        case end
        case location
        case allDay = "all_day"
        case frozen
        case cancelled
        case lectureFree = "lecture_free"
        case status
        case done
        case attendance
        case effectiveAttendance = "effective_attendance"
        case attendanceSource = "attendance_source"
        case documents
        case duplicate
        case indexPending = "index_pending"
    }

    public init(
        id: Int,
        series: StudiumSeriesRef? = nil,
        number: Int? = nil,
        label: String? = nil,
        summary: String,
        start: String,
        end: String,
        location: String = "",
        allDay: Bool = false,
        frozen: Bool = false,
        cancelled: Bool = false,
        lectureFree: Bool = false,
        status: StudiumEventStatus,
        done: Bool = false,
        attendance: StudiumAttendance? = nil,
        effectiveAttendance: StudiumAttendance? = nil,
        attendanceSource: StudiumAttendanceSource? = nil,
        documents: [StudiumEventDocument] = [],
        duplicate: Bool = false,
        indexPending: Bool = false
    ) {
        self.id = id
        self.series = series
        self.number = number
        self.label = label
        self.summary = summary
        self.start = start
        self.end = end
        self.location = location
        self.allDay = allDay
        self.frozen = frozen
        self.cancelled = cancelled
        self.lectureFree = lectureFree
        self.status = status
        self.done = done
        self.attendance = attendance
        self.effectiveAttendance = effectiveAttendance
        self.attendanceSource = attendanceSource
        self.documents = documents
        self.duplicate = duplicate
        self.indexPending = indexPending
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        series = try container.decodeIfPresent(StudiumSeriesRef.self, forKey: .series)
        number = try container.decodeIfPresent(Int.self, forKey: .number)
        label = try container.decodeIfPresent(String.self, forKey: .label)
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        start = try container.decode(String.self, forKey: .start)
        end = try container.decode(String.self, forKey: .end)
        location = try container.decodeIfPresent(String.self, forKey: .location) ?? ""
        allDay = try container.decodeIfPresent(Bool.self, forKey: .allDay) ?? false
        frozen = try container.decodeIfPresent(Bool.self, forKey: .frozen) ?? false
        cancelled = try container.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
        lectureFree = try container.decodeIfPresent(Bool.self, forKey: .lectureFree) ?? false
        status = try container.decode(StudiumEventStatus.self, forKey: .status)
        done = try container.decodeIfPresent(Bool.self, forKey: .done) ?? false
        attendance = try container.decodeIfPresent(StudiumAttendance.self, forKey: .attendance)
        effectiveAttendance = try container.decodeIfPresent(StudiumAttendance.self, forKey: .effectiveAttendance)
        attendanceSource = try container.decodeIfPresent(StudiumAttendanceSource.self, forKey: .attendanceSource)
        documents = try container.decodeIfPresent([StudiumEventDocument].self, forKey: .documents) ?? []
        duplicate = try container.decodeIfPresent(Bool.self, forKey: .duplicate) ?? false
        indexPending = try container.decodeIfPresent(Bool.self, forKey: .indexPending) ?? false
    }
}

public struct StudiumSeriesRule: Codable, Equatable {
    public let id: Int?
    public let summary: String
    /// 0 = Monday ... 6 = Sunday, `nil` = any.
    public let weekday: Int?
    /// `HH:MM` or `HH:MM:SS` local time, `nil` = any.
    public let startTime: String?

    enum CodingKeys: String, CodingKey {
        case id
        case summary
        case weekday
        case startTime = "start_time"
    }

    public init(id: Int? = nil, summary: String, weekday: Int? = nil, startTime: String? = nil) {
        self.id = id
        self.summary = summary
        self.weekday = weekday
        self.startTime = startTime
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let id = id {
            try container.encode(id, forKey: .id)
        }
        try container.encode(summary, forKey: .summary)
        try container.encode(weekday, forKey: .weekday)
        try container.encode(startTime, forKey: .startTime)
    }
}

public struct StudiumSeries: Codable, Equatable, Identifiable {
    public let id: Int
    public let correspondent: Int
    public let correspondentName: String?
    public let shortName: String
    public let code: String
    public let titleCodes: [String]
    public let name: String
    public let kind: StudiumSeriesKind
    public let noteDocumentTypes: [Int]
    public let noteTags: [Int]
    public let color: String
    public let order: Int
    public let rules: [StudiumSeriesRule]
    public let requiresDocument: Bool
    /// First event number: `0` or `1`.
    public let startNumber: Int
    public let defaultAttendance: StudiumDefaultAttendance?
    public let noteImpliesPresent: Bool
    public let assignBy: StudiumAssignBy

    enum CodingKeys: String, CodingKey {
        case id
        case correspondent
        case correspondentName = "correspondent_name"
        case shortName = "short_name"
        case code
        case titleCodes = "title_codes"
        case name
        case kind
        case noteDocumentTypes = "note_document_types"
        case noteTags = "note_tags"
        case color
        case order
        case rules
        case requiresDocument = "requires_document"
        case startNumber = "start_number"
        case defaultAttendance = "default_attendance"
        case noteImpliesPresent = "note_implies_present"
        case assignBy = "assign_by"
    }

    public init(
        id: Int,
        correspondent: Int,
        correspondentName: String? = nil,
        shortName: String = "",
        code: String = "",
        titleCodes: [String] = [],
        name: String,
        kind: StudiumSeriesKind = .lecture,
        noteDocumentTypes: [Int] = [],
        noteTags: [Int] = [],
        color: String = "",
        order: Int = 0,
        rules: [StudiumSeriesRule] = [],
        requiresDocument: Bool = true,
        startNumber: Int = 1,
        defaultAttendance: StudiumDefaultAttendance? = nil,
        noteImpliesPresent: Bool = true,
        assignBy: StudiumAssignBy = .note
    ) {
        self.id = id
        self.correspondent = correspondent
        self.correspondentName = correspondentName
        self.shortName = shortName
        self.code = code
        self.titleCodes = titleCodes
        self.name = name
        self.kind = kind
        self.noteDocumentTypes = noteDocumentTypes
        self.noteTags = noteTags
        self.color = color
        self.order = order
        self.rules = rules
        self.requiresDocument = requiresDocument
        self.startNumber = startNumber
        self.defaultAttendance = defaultAttendance
        self.noteImpliesPresent = noteImpliesPresent
        self.assignBy = assignBy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        correspondent = try container.decode(Int.self, forKey: .correspondent)
        correspondentName = try container.decodeIfPresent(String.self, forKey: .correspondentName)
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName) ?? ""
        code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        titleCodes = try container.decodeIfPresent([String].self, forKey: .titleCodes) ?? []
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try container.decodeIfPresent(StudiumSeriesKind.self, forKey: .kind) ?? .other
        noteDocumentTypes = try container.decodeIfPresent([Int].self, forKey: .noteDocumentTypes) ?? []
        noteTags = try container.decodeIfPresent([Int].self, forKey: .noteTags) ?? []
        color = try container.decodeIfPresent(String.self, forKey: .color) ?? ""
        order = try container.decodeIfPresent(Int.self, forKey: .order) ?? 0
        rules = try container.decodeIfPresent([StudiumSeriesRule].self, forKey: .rules) ?? []
        requiresDocument = try container.decodeIfPresent(Bool.self, forKey: .requiresDocument) ?? true
        startNumber = try container.decodeIfPresent(Int.self, forKey: .startNumber) ?? 1
        defaultAttendance = try container.decodeIfPresent(StudiumDefaultAttendance.self, forKey: .defaultAttendance)
        noteImpliesPresent = try container.decodeIfPresent(Bool.self, forKey: .noteImpliesPresent) ?? true
        assignBy = try container.decodeIfPresent(StudiumAssignBy.self, forKey: .assignBy) ?? .note
    }

    public var seriesRef: StudiumSeriesRef {
        StudiumSeriesRef(
            id: id,
            shortName: shortName,
            code: code,
            name: name,
            kind: kind,
            color: color,
            correspondent: correspondent,
            correspondentName: correspondentName ?? ""
        )
    }
}

public struct StudiumSeriesPayload: Codable, Equatable {
    public var correspondent: Int
    public var shortName: String
    public var code: String
    public var titleCodes: [String]
    public var name: String
    public var noteDocumentTypes: [Int]
    public var noteTags: [Int]
    public var color: String
    public var order: Int
    public var rules: [StudiumSeriesRule]
    public var requiresDocument: Bool
    public var startNumber: Int
    public var defaultAttendance: StudiumDefaultAttendance?
    public var noteImpliesPresent: Bool
    public var assignBy: StudiumAssignBy

    enum CodingKeys: String, CodingKey {
        case correspondent
        case shortName = "short_name"
        case code
        case titleCodes = "title_codes"
        case name
        case noteDocumentTypes = "note_document_types"
        case noteTags = "note_tags"
        case color
        case order
        case rules
        case requiresDocument = "requires_document"
        case startNumber = "start_number"
        case defaultAttendance = "default_attendance"
        case noteImpliesPresent = "note_implies_present"
        case assignBy = "assign_by"
    }

    public init(
        correspondent: Int,
        shortName: String = "",
        code: String = "",
        titleCodes: [String] = [],
        name: String,
        noteDocumentTypes: [Int] = [],
        noteTags: [Int] = [],
        color: String = "",
        order: Int = 0,
        rules: [StudiumSeriesRule] = [],
        requiresDocument: Bool = true,
        startNumber: Int = 1,
        defaultAttendance: StudiumDefaultAttendance? = nil,
        noteImpliesPresent: Bool = true,
        assignBy: StudiumAssignBy = .note
    ) {
        self.correspondent = correspondent
        self.shortName = shortName
        self.code = code
        self.titleCodes = titleCodes
        self.name = name
        self.noteDocumentTypes = noteDocumentTypes
        self.noteTags = noteTags
        self.color = color
        self.order = order
        self.rules = rules
        self.requiresDocument = requiresDocument
        self.startNumber = startNumber
        self.defaultAttendance = defaultAttendance
        self.noteImpliesPresent = noteImpliesPresent
        self.assignBy = assignBy
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(correspondent, forKey: .correspondent)
        try container.encode(shortName, forKey: .shortName)
        try container.encode(code, forKey: .code)
        try container.encode(titleCodes, forKey: .titleCodes)
        try container.encode(name, forKey: .name)
        try container.encode(noteDocumentTypes, forKey: .noteDocumentTypes)
        try container.encode(noteTags, forKey: .noteTags)
        try container.encode(color, forKey: .color)
        try container.encode(order, forKey: .order)
        try container.encode(rules, forKey: .rules)
        try container.encode(requiresDocument, forKey: .requiresDocument)
        try container.encode(startNumber, forKey: .startNumber)
        try container.encode(defaultAttendance, forKey: .defaultAttendance)
        try container.encode(noteImpliesPresent, forKey: .noteImpliesPresent)
        try container.encode(assignBy, forKey: .assignBy)
    }
}

/// Partial update payload for `PATCH /api/studium/series/{id}/`.
public struct StudiumSeriesPatch: Codable, Equatable {
    public enum DefaultAttendanceUpdate: Equatable {
        case unchanged
        case clear
        case value(StudiumDefaultAttendance)
    }

    public var correspondent: Int?
    public var shortName: String?
    public var code: String?
    public var titleCodes: [String]?
    public var name: String?
    public var noteDocumentTypes: [Int]?
    public var noteTags: [Int]?
    public var color: String?
    public var order: Int?
    public var rules: [StudiumSeriesRule]?
    public var requiresDocument: Bool?
    public var startNumber: Int?
    public var defaultAttendance: DefaultAttendanceUpdate
    public var noteImpliesPresent: Bool?
    public var assignBy: StudiumAssignBy?

    enum CodingKeys: String, CodingKey {
        case correspondent
        case shortName = "short_name"
        case code
        case titleCodes = "title_codes"
        case name
        case noteDocumentTypes = "note_document_types"
        case noteTags = "note_tags"
        case color
        case order
        case rules
        case requiresDocument = "requires_document"
        case startNumber = "start_number"
        case defaultAttendance = "default_attendance"
        case noteImpliesPresent = "note_implies_present"
        case assignBy = "assign_by"
    }

    public init(
        correspondent: Int? = nil,
        shortName: String? = nil,
        code: String? = nil,
        titleCodes: [String]? = nil,
        name: String? = nil,
        noteDocumentTypes: [Int]? = nil,
        noteTags: [Int]? = nil,
        color: String? = nil,
        order: Int? = nil,
        rules: [StudiumSeriesRule]? = nil,
        requiresDocument: Bool? = nil,
        startNumber: Int? = nil,
        defaultAttendance: DefaultAttendanceUpdate = .unchanged,
        noteImpliesPresent: Bool? = nil,
        assignBy: StudiumAssignBy? = nil
    ) {
        self.correspondent = correspondent
        self.shortName = shortName
        self.code = code
        self.titleCodes = titleCodes
        self.name = name
        self.noteDocumentTypes = noteDocumentTypes
        self.noteTags = noteTags
        self.color = color
        self.order = order
        self.rules = rules
        self.requiresDocument = requiresDocument
        self.startNumber = startNumber
        self.defaultAttendance = defaultAttendance
        self.noteImpliesPresent = noteImpliesPresent
        self.assignBy = assignBy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        correspondent = try container.decodeIfPresent(Int.self, forKey: .correspondent)
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName)
        code = try container.decodeIfPresent(String.self, forKey: .code)
        titleCodes = try container.decodeIfPresent([String].self, forKey: .titleCodes)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        noteDocumentTypes = try container.decodeIfPresent([Int].self, forKey: .noteDocumentTypes)
        noteTags = try container.decodeIfPresent([Int].self, forKey: .noteTags)
        color = try container.decodeIfPresent(String.self, forKey: .color)
        order = try container.decodeIfPresent(Int.self, forKey: .order)
        rules = try container.decodeIfPresent([StudiumSeriesRule].self, forKey: .rules)
        requiresDocument = try container.decodeIfPresent(Bool.self, forKey: .requiresDocument)
        startNumber = try container.decodeIfPresent(Int.self, forKey: .startNumber)
        if container.contains(.defaultAttendance) {
            if try container.decodeNil(forKey: .defaultAttendance) {
                defaultAttendance = .clear
            } else {
                defaultAttendance = .value(try container.decode(StudiumDefaultAttendance.self, forKey: .defaultAttendance))
            }
        } else {
            defaultAttendance = .unchanged
        }
        noteImpliesPresent = try container.decodeIfPresent(Bool.self, forKey: .noteImpliesPresent)
        assignBy = try container.decodeIfPresent(StudiumAssignBy.self, forKey: .assignBy)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(correspondent, forKey: .correspondent)
        try container.encodeIfPresent(shortName, forKey: .shortName)
        try container.encodeIfPresent(code, forKey: .code)
        try container.encodeIfPresent(titleCodes, forKey: .titleCodes)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(noteDocumentTypes, forKey: .noteDocumentTypes)
        try container.encodeIfPresent(noteTags, forKey: .noteTags)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(order, forKey: .order)
        try container.encodeIfPresent(rules, forKey: .rules)
        try container.encodeIfPresent(requiresDocument, forKey: .requiresDocument)
        try container.encodeIfPresent(startNumber, forKey: .startNumber)
        switch defaultAttendance {
        case .unchanged:
            break
        case .clear:
            try container.encodeNil(forKey: .defaultAttendance)
        case .value(let attendance):
            try container.encode(attendance, forKey: .defaultAttendance)
        }
        try container.encodeIfPresent(noteImpliesPresent, forKey: .noteImpliesPresent)
        try container.encodeIfPresent(assignBy, forKey: .assignBy)
    }
}

// MARK: - Lecture-Free Periods

public struct StudiumLectureFreePeriod: Codable, Equatable, Identifiable {
    public let id: Int
    /// ISO date (`YYYY-MM-DD`), inclusive.
    public let startDate: String
    /// ISO date (`YYYY-MM-DD`), inclusive.
    public let endDate: String
    public let label: String

    enum CodingKeys: String, CodingKey {
        case id
        case startDate = "start_date"
        case endDate = "end_date"
        case label
    }

    public init(id: Int, startDate: String, endDate: String, label: String) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
        self.label = label
    }
}

public struct StudiumLectureFreePeriodPayload: Codable, Equatable {
    public var startDate: String
    public var endDate: String
    public var label: String

    enum CodingKeys: String, CodingKey {
        case startDate = "start_date"
        case endDate = "end_date"
        case label
    }

    public init(startDate: String, endDate: String, label: String) {
        self.startDate = startDate
        self.endDate = endDate
        self.label = label
    }
}

public struct StudiumLectureFreePeriodPatch: Codable, Equatable {
    public var startDate: String?
    public var endDate: String?
    public var label: String?

    enum CodingKeys: String, CodingKey {
        case startDate = "start_date"
        case endDate = "end_date"
        case label
    }

    public init(startDate: String? = nil, endDate: String? = nil, label: String? = nil) {
        self.startDate = startDate
        self.endDate = endDate
        self.label = label
    }
}

// MARK: - Calendar, Queries & Event Patch

public struct StudiumUnassignedDocument: Codable, Equatable, Identifiable {
    public let id: Int
    public let title: String
    public let created: String
    public let correspondent: Int?
    public let correspondentName: String?
    public let documentType: Int?
    public let problem: StudiumProblemType?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case created
        case correspondent
        case correspondentName = "correspondent_name"
        case documentType = "document_type"
        case problem
    }

    public init(
        id: Int,
        title: String,
        created: String,
        correspondent: Int? = nil,
        correspondentName: String? = nil,
        documentType: Int? = nil,
        problem: StudiumProblemType? = nil
    ) {
        self.id = id
        self.title = title
        self.created = created
        self.correspondent = correspondent
        self.correspondentName = correspondentName
        self.documentType = documentType
        self.problem = problem
    }
}

public struct StudiumCalendarResponse: Codable, Equatable {
    public let events: [StudiumEvent]
    public let unassignedDocuments: [StudiumUnassignedDocument]

    enum CodingKeys: String, CodingKey {
        case events
        case unassignedDocuments = "unassigned_documents"
    }

    public init(events: [StudiumEvent], unassignedDocuments: [StudiumUnassignedDocument] = []) {
        self.events = events
        self.unassignedDocuments = unassignedDocuments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        events = try container.decodeIfPresent([StudiumEvent].self, forKey: .events) ?? []
        unassignedDocuments = try container.decodeIfPresent([StudiumUnassignedDocument].self, forKey: .unassignedDocuments) ?? []
    }
}

public struct StudiumEventQuery: Equatable {
    public var start: String?
    public var end: String?
    public var correspondent: Int?
    public var series: Int?
    public var status: StudiumEventStatus?
    public var attendance: StudiumAttendanceFilter?
    public var includeLectureFree: Bool?
    public var unmapped: Bool?
    public var pending: Bool?

    public init(
        start: String? = nil,
        end: String? = nil,
        correspondent: Int? = nil,
        series: Int? = nil,
        status: StudiumEventStatus? = nil,
        attendance: StudiumAttendanceFilter? = nil,
        includeLectureFree: Bool? = nil,
        unmapped: Bool? = nil,
        pending: Bool? = nil
    ) {
        self.start = start
        self.end = end
        self.correspondent = correspondent
        self.series = series
        self.status = status
        self.attendance = attendance
        self.includeLectureFree = includeLectureFree
        self.unmapped = unmapped
        self.pending = pending
    }

    public func toQueryParameters() -> [String: String] {
        var params: [String: String] = [:]
        if let start = start, !start.isEmpty {
            params["start"] = start
        }
        if let end = end, !end.isEmpty {
            params["end"] = end
        }
        if let correspondent = correspondent {
            params["correspondent"] = String(correspondent)
        }
        if let series = series {
            params["series"] = String(series)
        }
        if let status = status {
            params["status"] = status.rawValue
        }
        if let attendance = attendance?.queryValue {
            params["attendance"] = attendance
        }
        if let includeLectureFree = includeLectureFree {
            params["include_lecture_free"] = includeLectureFree ? "1" : "0"
        }
        if unmapped == true {
            params["unmapped"] = "1"
        }
        if pending == true {
            params["pending"] = "1"
        }
        return params
    }
}

/// Tri-state attendance patch to explicitly distinguish omitting `attendance`
/// from clearing it with `null` vs. setting a specific value.
public enum StudiumAttendancePatch: Equatable {
    case unchanged
    case clear
    case value(StudiumAttendance)
}

public struct StudiumEventPatch: Codable, Equatable {
    public var cancelled: Bool?
    public var done: Bool?
    public var attendance: StudiumAttendancePatch
    public var indexAction: StudiumIndexAction?

    enum CodingKeys: String, CodingKey {
        case cancelled
        case done
        case attendance
        case indexAction = "index_action"
    }

    public init(
        cancelled: Bool? = nil,
        done: Bool? = nil,
        attendance: StudiumAttendancePatch = .unchanged,
        indexAction: StudiumIndexAction? = nil
    ) {
        self.cancelled = cancelled
        self.done = done
        self.attendance = attendance
        self.indexAction = indexAction
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cancelled = try container.decodeIfPresent(Bool.self, forKey: .cancelled)
        done = try container.decodeIfPresent(Bool.self, forKey: .done)
        if container.contains(.attendance) {
            if try container.decodeNil(forKey: .attendance) {
                attendance = .clear
            } else {
                attendance = .value(try container.decode(StudiumAttendance.self, forKey: .attendance))
            }
        } else {
            attendance = .unchanged
        }
        indexAction = try container.decodeIfPresent(StudiumIndexAction.self, forKey: .indexAction)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let cancelled = cancelled {
            try container.encode(cancelled, forKey: .cancelled)
        }
        if let done = done {
            try container.encode(done, forKey: .done)
        }
        switch attendance {
        case .unchanged:
            break
        case .clear:
            try container.encodeNil(forKey: .attendance)
        case .value(let val):
            try container.encode(val, forKey: .attendance)
        }
        if let indexAction = indexAction {
            try container.encode(indexAction, forKey: .indexAction)
        }
    }
}

// MARK: - Assignments, Problems & Previews

public struct StudiumAssignmentBadge: Codable, Equatable, StudiumHinted {
    public let document: Int
    public let event: Int?
    public let label: String?
    public let number: Int?
    public let seriesCode: String?
    public let problem: StudiumProblemType?
    public let source: StudiumAssignmentSource?
    public let hints: [StudiumHint]
    public let dismissedHints: [StudiumHint]?

    enum CodingKeys: String, CodingKey {
        case document
        case event
        case label
        case number
        case seriesCode = "series_code"
        case problem
        case source
        case hints
        case dismissedHints = "dismissed_hints"
    }

    public init(
        document: Int,
        event: Int? = nil,
        label: String? = nil,
        number: Int? = nil,
        seriesCode: String? = nil,
        problem: StudiumProblemType? = nil,
        source: StudiumAssignmentSource? = nil,
        hints: [StudiumHint] = [],
        dismissedHints: [StudiumHint]? = nil
    ) {
        self.document = document
        self.event = event
        self.label = label
        self.number = number
        self.seriesCode = seriesCode
        self.problem = problem
        self.source = source
        self.hints = hints
        self.dismissedHints = dismissedHints
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        document = try container.decode(Int.self, forKey: .document)
        event = try container.decodeIfPresent(Int.self, forKey: .event)
        label = try container.decodeIfPresent(String.self, forKey: .label)
        number = try container.decodeIfPresent(Int.self, forKey: .number)
        seriesCode = try container.decodeIfPresent(String.self, forKey: .seriesCode)
        problem = try container.decodeIfPresent(StudiumProblemType.self, forKey: .problem)
        source = try container.decodeIfPresent(StudiumAssignmentSource.self, forKey: .source)
        hints = try container.decodeIfPresent([StudiumHint].self, forKey: .hints) ?? []
        dismissedHints = try container.decodeIfPresent([StudiumHint].self, forKey: .dismissedHints)
    }
}

public struct StudiumDocumentAssignment: Codable, Equatable, StudiumHinted {
    public let document: Int
    public let event: StudiumEvent?
    public let source: StudiumAssignmentSource?
    public let part: String
    public let problem: StudiumProblemType?
    public let candidatesURL: String?
    public let title: String?
    public let hints: [StudiumHint]
    public let dismissedHints: [StudiumHint]?

    enum CodingKeys: String, CodingKey {
        case document
        case event
        case source
        case part
        case problem
        case candidatesURL = "candidates_url"
        case title
        case hints
        case dismissedHints = "dismissed_hints"
    }

    public init(
        document: Int,
        event: StudiumEvent? = nil,
        source: StudiumAssignmentSource? = nil,
        part: String = "",
        problem: StudiumProblemType? = nil,
        candidatesURL: String? = nil,
        title: String? = nil,
        hints: [StudiumHint] = [],
        dismissedHints: [StudiumHint]? = nil
    ) {
        self.document = document
        self.event = event
        self.source = source
        self.part = part
        self.problem = problem
        self.candidatesURL = candidatesURL
        self.title = title
        self.hints = hints
        self.dismissedHints = dismissedHints
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        document = try container.decode(Int.self, forKey: .document)
        event = try container.decodeIfPresent(StudiumEvent.self, forKey: .event)
        source = try container.decodeIfPresent(StudiumAssignmentSource.self, forKey: .source)
        part = try container.decodeIfPresent(String.self, forKey: .part) ?? ""
        problem = try container.decodeIfPresent(StudiumProblemType.self, forKey: .problem)
        candidatesURL = try container.decodeIfPresent(String.self, forKey: .candidatesURL)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        hints = try container.decodeIfPresent([StudiumHint].self, forKey: .hints) ?? []
        dismissedHints = try container.decodeIfPresent([StudiumHint].self, forKey: .dismissedHints)
    }
}

public struct StudiumAssignmentPreview: Codable, Equatable {
    public let proposedTitle: String?

    enum CodingKeys: String, CodingKey {
        case proposedTitle = "proposed_title"
    }

    public init(proposedTitle: String?) {
        self.proposedTitle = proposedTitle
    }
}

public struct StudiumDocumentSummary: Codable, Equatable, Identifiable {
    public let id: Int
    public let title: String
    public let created: String
    public let correspondentName: String?
    public let documentType: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case created
        case correspondentName = "correspondent_name"
        case documentType = "document_type"
    }

    public init(
        id: Int,
        title: String,
        created: String,
        correspondentName: String? = nil,
        documentType: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.created = created
        self.correspondentName = correspondentName
        self.documentType = documentType
    }
}

public struct StudiumProblemItem: Codable, Equatable, StudiumHinted {
    public let document: StudiumDocumentSummary
    public let problem: StudiumProblemType?
    public let event: StudiumEvent?
    public let source: StudiumAssignmentSource?
    public let hints: [StudiumHint]
    public let dismissedHints: [StudiumHint]?

    enum CodingKeys: String, CodingKey {
        case document
        case problem
        case event
        case source
        case hints
        case dismissedHints = "dismissed_hints"
    }

    public init(
        document: StudiumDocumentSummary,
        problem: StudiumProblemType? = nil,
        event: StudiumEvent? = nil,
        source: StudiumAssignmentSource? = nil,
        hints: [StudiumHint] = [],
        dismissedHints: [StudiumHint]? = nil
    ) {
        self.document = document
        self.problem = problem
        self.event = event
        self.source = source
        self.hints = hints
        self.dismissedHints = dismissedHints
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        document = try container.decode(StudiumDocumentSummary.self, forKey: .document)
        problem = try container.decodeIfPresent(StudiumProblemType.self, forKey: .problem)
        event = try container.decodeIfPresent(StudiumEvent.self, forKey: .event)
        source = try container.decodeIfPresent(StudiumAssignmentSource.self, forKey: .source)
        hints = try container.decodeIfPresent([StudiumHint].self, forKey: .hints) ?? []
        dismissedHints = try container.decodeIfPresent([StudiumHint].self, forKey: .dismissedHints)
    }
}

public struct StudiumPreviewEvent: Codable, Equatable {
    public let event: Int
    public let start: String
    public let oldLabel: String?
    public let newLabel: String?

    enum CodingKeys: String, CodingKey {
        case event
        case start
        case oldLabel = "old_label"
        case newLabel = "new_label"
    }

    public init(event: Int, start: String, oldLabel: String? = nil, newLabel: String? = nil) {
        self.event = event
        self.start = start
        self.oldLabel = oldLabel
        self.newLabel = newLabel
    }
}

public struct StudiumPreview: Codable, Equatable {
    public let renumbered: [StudiumPreviewEvent]
    public let renumberedCount: Int
    public let unnumbered: [StudiumPreviewEvent]
    public let unnumberedCount: Int
    public let pending: [StudiumPreviewEvent]
    public let pendingCount: Int
    public let titleOutdated: Int

    enum CodingKeys: String, CodingKey {
        case renumbered
        case renumberedCount = "renumbered_count"
        case unnumbered
        case unnumberedCount = "unnumbered_count"
        case pending
        case pendingCount = "pending_count"
        case titleOutdated = "title_outdated"
    }

    public init(
        renumbered: [StudiumPreviewEvent] = [],
        renumberedCount: Int? = nil,
        unnumbered: [StudiumPreviewEvent] = [],
        unnumberedCount: Int? = nil,
        pending: [StudiumPreviewEvent] = [],
        pendingCount: Int? = nil,
        titleOutdated: Int = 0
    ) {
        self.renumbered = renumbered
        self.renumberedCount = renumberedCount ?? renumbered.count
        self.unnumbered = unnumbered
        self.unnumberedCount = unnumberedCount ?? unnumbered.count
        self.pending = pending
        self.pendingCount = pendingCount ?? pending.count
        self.titleOutdated = titleOutdated
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let renumbered = try container.decodeIfPresent([StudiumPreviewEvent].self, forKey: .renumbered) ?? []
        let unnumbered = try container.decodeIfPresent([StudiumPreviewEvent].self, forKey: .unnumbered) ?? []
        let pending = try container.decodeIfPresent([StudiumPreviewEvent].self, forKey: .pending) ?? []
        self.renumbered = renumbered
        self.renumberedCount = try container.decodeIfPresent(Int.self, forKey: .renumberedCount) ?? renumbered.count
        self.unnumbered = unnumbered
        self.unnumberedCount = try container.decodeIfPresent(Int.self, forKey: .unnumberedCount) ?? unnumbered.count
        self.pending = pending
        self.pendingCount = try container.decodeIfPresent(Int.self, forKey: .pendingCount) ?? pending.count
        self.titleOutdated = try container.decodeIfPresent(Int.self, forKey: .titleOutdated) ?? 0
    }
}

public struct StudiumPreviewResponse: Codable, Equatable {
    public let preview: StudiumPreview?

    public init(preview: StudiumPreview?) {
        self.preview = preview
    }
}

public struct StudiumManualAutomaticResult: Codable, Equatable {
    public let eventId: Int?
    public let label: String?
    public let problem: StudiumProblemType?

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case label
        case problem
    }

    public init(eventId: Int? = nil, label: String? = nil, problem: StudiumProblemType? = nil) {
        self.eventId = eventId
        self.label = label
        self.problem = problem
    }
}

public struct StudiumManualAssignment: Codable, Equatable, StudiumHinted {
    public let document: StudiumDocumentSummary
    public let event: StudiumEvent?
    public let problem: StudiumProblemType?
    public let automatic: StudiumManualAutomaticResult
    public let same: Bool
    public let hints: [StudiumHint]
    public let dismissedHints: [StudiumHint]?

    enum CodingKeys: String, CodingKey {
        case document
        case event
        case problem
        case automatic
        case same
        case hints
        case dismissedHints = "dismissed_hints"
    }

    public init(
        document: StudiumDocumentSummary,
        event: StudiumEvent? = nil,
        problem: StudiumProblemType? = nil,
        automatic: StudiumManualAutomaticResult,
        same: Bool = false,
        hints: [StudiumHint] = [],
        dismissedHints: [StudiumHint]? = nil
    ) {
        self.document = document
        self.event = event
        self.problem = problem
        self.automatic = automatic
        self.same = same
        self.hints = hints
        self.dismissedHints = dismissedHints
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        document = try container.decode(StudiumDocumentSummary.self, forKey: .document)
        event = try container.decodeIfPresent(StudiumEvent.self, forKey: .event)
        problem = try container.decodeIfPresent(StudiumProblemType.self, forKey: .problem)
        automatic = try container.decode(StudiumManualAutomaticResult.self, forKey: .automatic)
        same = try container.decodeIfPresent(Bool.self, forKey: .same) ?? false
        hints = try container.decodeIfPresent([StudiumHint].self, forKey: .hints) ?? []
        dismissedHints = try container.decodeIfPresent([StudiumHint].self, forKey: .dismissedHints)
    }
}

// MARK: - Sync & Meta

public struct StudiumUnmappedEvent: Codable, Equatable {
    public let summary: String
    public let weekday: Int?
    public let startTime: String?
    public let count: Int

    enum CodingKeys: String, CodingKey {
        case summary
        case weekday
        case startTime = "start_time"
        case count
    }

    public init(summary: String, weekday: Int? = nil, startTime: String? = nil, count: Int) {
        self.summary = summary
        self.weekday = weekday
        self.startTime = startTime
        self.count = count
    }
}

public struct StudiumSyncState: Codable, Equatable {
    public let lastAttempt: String?
    public let lastSuccess: String?
    public let lastError: String
    public let eventCount: Int
    public let unmapped: [StudiumUnmappedEvent]
    public let enabled: Bool

    enum CodingKeys: String, CodingKey {
        case lastAttempt = "last_attempt"
        case lastSuccess = "last_success"
        case lastError = "last_error"
        case eventCount = "event_count"
        case unmapped
        case enabled
    }

    public init(
        lastAttempt: String? = nil,
        lastSuccess: String? = nil,
        lastError: String = "",
        eventCount: Int = 0,
        unmapped: [StudiumUnmappedEvent] = [],
        enabled: Bool = false
    ) {
        self.lastAttempt = lastAttempt
        self.lastSuccess = lastSuccess
        self.lastError = lastError
        self.eventCount = eventCount
        self.unmapped = unmapped
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastAttempt = try container.decodeIfPresent(String.self, forKey: .lastAttempt)
        lastSuccess = try container.decodeIfPresent(String.self, forKey: .lastSuccess)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError) ?? ""
        eventCount = try container.decodeIfPresent(Int.self, forKey: .eventCount) ?? 0
        unmapped = try container.decodeIfPresent([StudiumUnmappedEvent].self, forKey: .unmapped) ?? []
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    }
}

public struct StudiumMeta: Codable, Equatable {
    public let apiLevel: Int

    enum CodingKeys: String, CodingKey {
        case apiLevel = "api_level"
    }

    public init(apiLevel: Int) {
        self.apiLevel = apiLevel
    }
}
