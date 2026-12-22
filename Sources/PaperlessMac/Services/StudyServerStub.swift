import Foundation
import Network
import PaperlessCore

/// Invented server for `--benchmark-editor`: answers the study pages on this computer only and
/// writes down what was asked. Nothing leaves the machine, no account is involved.
final class StudyServerStub {
    private let queue = DispatchQueue(label: "de.cvl.paperless-mac.study-stub")
    private let listener: NWListener
    private let store = StudiumDemoStore()
    private let lock = NSLock()
    private var problems: [StudiumProblemItem]
    private var log: [String] = []
    private var lastRequest = Date()
    private var problemsDelay: TimeInterval = 0
    private var areProblemsBroken = false

    init?(problemCount: Int) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.listener = listener
        problems = (1...problemCount).map { number in
            StudiumProblemItem(
                document: StudiumDocumentSummary(
                    id: 50_000 + number, title: "Erfundene Mitschrift \(number)",
                    created: String(format: "2026-%02d-%02d", 4 + number % 3, 1 + number % 28),
                    correspondentName: "Musterfach \(number % 5 + 1)", documentType: 1
                ),
                problem: number % 2 == 0 ? .noEvent : .ambiguous
            )
        }
    }

    /// Returns the address, or nothing if it could not be opened.
    func start() -> String? {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self = self else { return }
            connection.start(queue: self.queue)
            self.receive(on: connection, Data())
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port, port.rawValue > 0 else { return nil }
        return "http://127.0.0.1:\(port.rawValue)"
    }

    private func locked<Value>(_ work: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    /// What was asked since the last call, as "GET problems/".
    func takeLog() -> [String] {
        locked {
            defer { log = [] }
            return log
        }
    }

    var secondsSinceLastRequest: TimeInterval { locked { Date().timeIntervalSince(lastRequest) } }
    var problemCount: Int { locked { problems.count } }

    /// Slow answers still show the state from when the request came in.
    func setProblems(delay: TimeInterval, broken: Bool) {
        locked {
            problemsDelay = delay
            areProblemsBroken = broken
        }
    }

    // MARK: - HTTP

    private func receive(on connection: NWConnection, _ known: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            var all = known
            if let data = data { all.append(data) }
            if self.answer(all, on: connection) { return }
            if isComplete || error != nil { connection.cancel() } else { self.receive(on: connection, all) }
        }
    }

    /// `false` as long as the request is not complete.
    private func answer(_ data: Data, on connection: NWConnection) -> Bool {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data.subdata(in: data.startIndex..<end.lowerBound), encoding: .utf8) else { return false }
        let lines = head.components(separatedBy: "\r\n")
        let length = lines.first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        guard data.distance(from: end.upperBound, to: data.endIndex) >= length else { return false }

        let request = (lines.first ?? "").components(separatedBy: " ")
        guard request.count >= 2 else {
            connection.cancel()
            return true
        }
        let answer = respond(method: request[0], target: request[1])
        let header = "HTTP/1.1 \(answer.status) Antwort\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(answer.body.count)\r\nConnection: close\r\n\r\n"
        queue.asyncAfter(deadline: .now() + answer.delay) {
            connection.send(content: Data(header.utf8) + answer.body, completion: .contentProcessed { _ in connection.cancel() })
        }
        return true
    }

    private func respond(method: String, target: String) -> (status: Int, body: Data, delay: TimeInterval) {
        let parts = target.components(separatedBy: "?")
        let path = parts[0], query = parts.count > 1 ? parts[1] : ""
        let prefix = "/api/studium/"
        guard path.hasPrefix(prefix) else {
            if query.contains("id__in") { note("GET documents/") }
            // An empty list suits every other page.
            return (200, Data(#"{"count":0,"next":null,"previous":null,"results":[]}"#.utf8), 0)
        }
        let name = String(path.dropFirst(prefix.count))
        let isDismissed = query.contains("dismissed=1"), isPending = query.contains("pending=1")
        note("\(method) \(name)\(isDismissed ? "?dismissed" : "")\(isPending ? "?pending" : "")")

        switch (method, name) {
        case ("GET", "meta/"):
            return (200, Data(#"{"api_level":\#(StudiumConstants.apiLevel)}"#.utf8), 0)
        case ("GET", "problems/"):
            if isDismissed { return (200, json([StudiumProblemItem]()), 0) }
            let state = locked { (problems, problemsDelay, areProblemsBroken) }
            return state.2 ? (500, Data("{}".utf8), state.1) : (200, json(state.0), state.1)
        case ("GET", "events/"):
            return (200, isPending ? json([StudiumEvent]()) : json(store.events(query: StudiumEventQuery(unmapped: true))), 0)
        case ("PATCH", _) where name.hasPrefix("events/"):
            guard let id = Int(name.components(separatedBy: "/")[1]),
                  let event = store.patchEvent(id: id, patch: StudiumEventPatch(cancelled: true)) else { return (404, Data("{}".utf8), 0) }
            return (200, json(event), 0)
        case ("GET", "calendar/"):
            return (200, json(store.calendar(start: "2000-01-01", end: "2100-01-01")), 0)
        case ("GET", "series/"):
            return (200, json(store.allSeries()), 0)
        case ("GET", "lecture_free_periods/"):
            return (200, json(store.allLectureFreePeriods()), 0)
        case ("GET", "sync/"):
            return (200, json(store.syncState()), 0)
        case ("POST", "sync/"):
            return (200, json(store.runSync()), 0)
        case ("PUT", _) where name.hasSuffix("/assignment/"):
            let id = Int(name.components(separatedBy: "/")[1]) ?? 0
            locked { problems.removeAll { $0.document.id == id } }
            return (200, json(store.setDocumentAssignment(documentId: id, eventId: nil, renameTitle: false)), 0)
        default:
            return (200, Data("[]".utf8), 0)
        }
    }

    private func note(_ request: String) {
        locked {
            log.append(request)
            lastRequest = Date()
        }
    }

    private func json<Value: Encodable>(_ value: Value) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }
}
