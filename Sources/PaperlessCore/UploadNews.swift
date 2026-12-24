import Foundation

/// What is worth telling about an upload while the user is busy with something else.
public enum UploadNews: Equatable {
    case ready(name: String, document: Int?)
    case problem(name: String, reason: String)
}

/// Whether macOS shows what the app has to tell.
public enum NoticePermission: Equatable {
    /// macOS has not said yet.
    case unknown
    /// macOS is asking the user at the moment.
    case asking
    case allowed
    /// Turned off in the settings of macOS.
    case denied
    /// Neither allowed nor turned off. Happens if nobody has answered macOS, and with an app macOS does not trust.
    case missing

    public init(isAllowed: Bool, isDenied: Bool, isAsking: Bool) {
        self = isAllowed ? .allowed : isDenied ? .denied : isAsking ? .asking : .missing
    }

    /// Nothing would ever be shown.
    public var isProblem: Bool { self == .denied || self == .missing }

    /// - Parameter isOn: Whether the user wants to be told.
    public func text(isOn: Bool) -> String {
        switch self {
        case .denied where isOn: return "In den Systemeinstellungen ausgeschaltet"
        case .missing where isOn: return "macOS hat sie noch nicht erlaubt"
        case .asking where isOn: return "macOS fragt dich gerade, ob Paperless das darf"
        case .unknown, .allowed, .denied, .missing, .asking:
            return "Wenn ein Upload fertig ist oder nicht klappt, während du woanders bist"
        }
    }
}

/// One notification. A later one of the same kind takes its place and tells everything again that nobody has
/// seen yet.
public struct UploadNotice: Equatable {
    public enum Kind: String, CaseIterable {
        case ready, problem
    }

    public let kind: Kind
    public let title: String
    public let body: String
    /// Only if it is about a single one.
    public let document: Int?
}

/// Collects news, so that ten documents do not become ten notifications.
public struct UploadNewsBox {
    /// Files that are dropped together are ready within a moment.
    static let firstPause: TimeInterval = 3
    static let nextPause: TimeInterval = 60

    private var ready: [(name: String, document: Int?)] = []
    private var problems: [(name: String, reason: String)] = []
    private var untold: Set<UploadNotice.Kind> = []
    private var due: TimeInterval?
    private var lastTold: TimeInterval?

    public init() {}

    /// - Parameter now: Seconds of a clock nobody sets.
    public mutating func add(_ news: UploadNews, at now: TimeInterval) {
        switch news {
        case .ready(let name, let document):
            ready.append((name, document))
            untold.insert(.ready)
        case .problem(let name, let reason):
            problems.append((name, reason))
            untold.insert(.problem)
        }
        if due == nil { due = max(now + Self.firstPause, (lastTold ?? -.infinity) + Self.nextPause) }
    }

    /// - Returns: Seconds until there is something to tell, or nothing if there is no news.
    public func pause(at now: TimeInterval) -> TimeInterval? { due.map { max(0, $0 - now) } }

    /// To be called when the pause is over.
    public mutating func notices(at now: TimeInterval) -> [UploadNotice] {
        // Timers may be a little early.
        guard let due = due, now >= due - 0.05 else { return [] }
        self.due = nil
        lastTold = now
        let notices = UploadNotice.Kind.allCases.filter { untold.contains($0) }.map { notice(of: $0) }
        untold = []
        return notices
    }

    /// The user is in the app and sees for themselves.
    public mutating func clear() { self = UploadNewsBox() }

    private func notice(of kind: UploadNotice.Kind) -> UploadNotice {
        switch kind {
        case .ready:
            guard ready.count == 1 else {
                return UploadNotice(
                    kind: kind, title: "\(ready.count) Dokumente sind fertig",
                    body: ImportText.list(ready.map { $0.name }), document: nil
                )
            }
            let one = ready[0]
            return UploadNotice(
                kind: kind, title: "\(one.name) ist fertig",
                body: one.document == nil ? "" : "Klicke hier, um das Dokument zu öffnen.", document: one.document
            )
        case .problem:
            guard problems.count == 1 else {
                let shown = problems.count == 2 ? problems : Array(problems.prefix(1))
                var lines = shown.map { "\($0.name): \($0.reason)" }
                if problems.count > shown.count { lines.append("Dazu \(problems.count - shown.count) weitere") }
                return UploadNotice(
                    kind: kind, title: "Bei \(problems.count) Dateien gibt es ein Problem",
                    body: lines.joined(separator: "\n"), document: nil
                )
            }
            return UploadNotice(
                kind: kind, title: "Problem mit \(problems[0].name)", body: problems[0].reason, document: nil
            )
        }
    }
}
