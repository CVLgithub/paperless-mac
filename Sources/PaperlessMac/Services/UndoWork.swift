import AppKit
import PaperlessCore

/// An action on documents from the click until the server is through with it.
final class UndoTicket {
    fileprivate let ids: [Int]
    /// Nothing for the trash.
    fileprivate let action: DocumentAction?
    /// Nothing if the action cannot be taken back.
    fileprivate(set) var step: Int?
    fileprivate var entry: Int?
    fileprivate var before: [Int: DocumentDetails] = [:]

    fileprivate init(ids: [Int], action: DocumentAction?, step: Int?) {
        self.ids = ids
        self.action = action
        self.step = step
    }
}

/// Remembers what is done to documents and takes it back. The actions themselves stay with `AppState`, which
/// hands every one of them through here. Main thread only.
final class UndoWork {
    private unowned let state: AppState
    private var history = UndoHistory()
    private var underWay = ChangesUnderWay()
    /// Steps to take back, one after the other. They stay in the history until it is done.
    private var queue: [Int] = []
    private var isRunning = false
    /// The documents something is being put back of. New actions on them wait for that.
    private var writing: Set<Int> = []
    private var waiting: [(go: () -> Void, cancel: () -> Void)] = []
    /// The step whose success is being told right now.
    private var offered: Int?

    /// More does not fit into the address of a request.
    private static let idsPerRequest = 200
    /// The server turns down all documents because of one. Looking for that one ends some time.
    private static let maximumRestores = 40

    init(state: AppState) {
        self.state = state
    }

    /// Another account, or none.
    func reset() {
        history.removeAll()
        underWay = ChangesUnderWay()
        queue = []
        isRunning = false
        writing = []
        offered = nil
        let left = waiting
        waiting = []
        left.forEach { $0.cancel() }
    }

    // MARK: - Remembering

    /// Notes an action the moment it is asked for: the next undo is meant for it.
    func begin(_ ids: [Int], _ action: DocumentAction, isUndoable: Bool = true) -> UndoTicket {
        let step = isUndoable && action.isUndoable ? history.begin(action.name(inbox: state.inboxTags)) : nil
        return UndoTicket(ids: ids, action: action, step: step)
    }

    func beginTrash(_ ids: [Int], isUndoable: Bool = true) -> UndoTicket {
        UndoTicket(ids: ids, action: nil, step: isUndoable ? history.begin("In den Papierkorb") : nil)
    }

    /// Looks up what the documents have now and then lets the action go out. If that cannot be found out, it goes
    /// out as well and only cannot be taken back.
    /// - Parameter cancelled: The account has changed. The action must not reach the next one.
    func prepare(_ ticket: UndoTicket, cancelled: @escaping () -> Void, send: @escaping () -> Void) {
        let ids = Set(ticket.ids)
        guard writing.isDisjoint(with: ids) else {
            waiting.append(({ self.prepare(ticket, cancelled: cancelled, send: send) }, cancelled))
            return
        }
        let entry = underWay.start(ids)
        ticket.entry = entry
        func go(_ work: UndoStep.Work?, _ changes: [DocumentChange]?) {
            underWay.send(entry, changes)
            if let step = ticket.step { history.sent(step, work) }
            send()
        }
        guard ticket.step != nil else { return go(nil, nil) }
        guard let action = ticket.action else {
            return chosenEvents(of: ids) { events in
                guard let events = events else { return cancelled() }
                go(.trash(ticket.ids.sorted(), events: events), [])
            }
        }
        let moment = underWay.now()
        load(ticket.ids, text: action.changesText) { result in
            if case .failure(.cancelled) = result { return cancelled() }
            let before = (try? result.get()) ?? [:]
            let changes = result.failure != nil ? nil : action.expectedChanges(
                to: ticket.ids.compactMap { before[$0] }, tree: self.tagTree(self.state.tags), inbox: self.state.inboxTags
            )
            guard let expected = changes, self.canBePutBack(expected),
                  !self.underWay.mayHaveDisturbed(expected, since: moment) else {
                self.drop(ticket)
                return go(nil, changes)
            }
            ticket.before = before
            if case .bulk = action {
                if expected.isEmpty { self.drop(ticket) }
                go(.details(expected), expected)
            } else {
                // Only the answer tells what has really changed.
                go(nil, expected)
            }
        }
    }

    /// A document was saved.
    func finish(_ ticket: UndoTicket, answer: PaperlessDocument) {
        guard let step = ticket.step, let before = ticket.before[answer.id],
              let after = DocumentDetails(answer),
              let change = ticket.action?.change(from: before, answer: after), canBePutBack([change]) else {
            drop(ticket)
            return end(ticket)
        }
        history.finish(step, .details([change]))
        end(ticket)
    }

    /// The server is through with an action, or nobody knows whether it is.
    func finish(_ ticket: UndoTicket, isConfirmed: Bool = true) {
        if let step = ticket.step { history.finish(step, isConfirmed: isConfirmed) }
        end(ticket)
    }

    /// Nothing was changed, and whoever asked has told so.
    func fail(_ ticket: UndoTicket) {
        if let step = ticket.step {
            history.remove(step)
            ticket.step = nil
        }
        end(ticket)
    }

    private func end(_ ticket: UndoTicket) {
        if let entry = ticket.entry { underWay.finish(entry) }
        goOn()
    }

    /// The action goes on, but there is no way back.
    private func drop(_ ticket: UndoTicket) {
        guard let step = ticket.step else { return }
        ticket.step = nil
        history.remove(step)
        if queue.contains(step) { state.showToast("Diese Änderung lässt sich nicht zurücksetzen.", isError: true) }
    }

    private func canBePutBack(_ changes: [DocumentChange]) -> Bool {
        changes.allSatisfy { $0.canBePutBack(fields: state.customFields) }
    }

    private func tagTree(_ tags: [Tag]) -> TagTree { TagTree(tags, isNested: !state.isDemoMode) }

    // MARK: - Offering

    /// The next step to take back.
    private var next: UndoStep? { history.steps.last { !queue.contains($0.id) } }

    /// For the menu, as in "Widerrufen: In den Papierkorb".
    var nextName: String? { next?.name }

    func canTakeBack(_ id: Int) -> Bool {
        guard let step = history.step(id), !queue.contains(id) else { return false }
        return step.state == .done || step.state == .unconfirmed
    }

    /// The message that is shown during `tell` gets the button.
    func offering(_ ticket: UndoTicket?, _ tell: () -> Void) {
        offered = ticket?.step
        tell()
        offered = nil
    }

    /// Only one message gets it.
    func takeOffer() -> Int? {
        defer { offered = nil }
        return offered
    }

    // MARK: - Taking Back

    func undoLast() {
        if let step = next { takeBack(step.id) }
    }

    func takeBack(_ id: Int) {
        guard history.step(id) != nil, !queue.contains(id) else { return }
        if state.toastStep == id { state.dismissToast() }
        queue.append(id)
        let account = state.sessionEpoch.current
        // Nobody should wonder whether anything happens, but a message for a moment only flickers.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self = self, self.state.sessionEpoch.isCurrent(account), self.queue.first == id else { return }
            self.state.showToast("Wird zurückgesetzt …")
        }
        goOn()
    }

    /// Later, because whoever calls this is not through yet.
    private func goOn() {
        guard !queue.isEmpty else { return }
        DispatchQueue.main.async { self.takeBackNext() }
    }

    private func takeBackNext() {
        guard !isRunning, let id = queue.first else { return }
        guard let step = history.step(id) else {
            // The action has failed, or there was no way back after all. Both were told.
            queue.removeFirst()
            return goOn()
        }
        // Whatever ends calls this again.
        guard let work = step.work, step.state == .done || step.state == .unconfirmed,
              !underWay.isWorking(on: step.documentIDs) else { return }
        isRunning = true
        writing = step.documentIDs
        let entry = underWay.start(writing)
        let run = UndoRun(step: step, entry: entry)
        switch work {
        case .details(let changes):
            underWay.send(entry, changes)
            putBack(changes, run)
        case .trash(let ids, let events):
            underWay.send(entry, [])
            restore(ids, events, run)
        }
    }

    private struct UndoRun {
        let step: UndoStep
        let entry: Int
        /// Something has gone out to the server.
        var isSent = false
        /// The first problem is the one to tell.
        var problem: PaperlessAPIError?

        mutating func note(_ error: PaperlessAPIError) { problem = problem ?? error }

        /// Without an answer nobody can say what the server has done. Another try finds out.
        var mayTryAgain: Bool {
            guard let problem = problem else { return false }
            if case .http(status: 408, message: _) = problem { return true }
            return problem.isTemporary || problem == .unauthorized
        }
    }

    private func end(_ run: UndoRun, _ report: UndoReport?) {
        let ids = run.step.documentIDs
        if run.mayTryAgain, report.map({ $0.backIDs != ids }) ?? true {
            // Whoever tries once more after all that time takes what is there.
            history.finish(run.step.id)
        } else {
            history.remove(run.step.id)
        }
        queue.removeAll { $0 == run.step.id }
        isRunning = false
        writing = []
        underWay.finish(run.entry)

        let isTrash: Bool
        if case .trash? = run.step.work { isTrash = true } else { isTrash = false }
        state.documentsCameBack(ids, fromTrash: isTrash)
        if let report = report {
            state.showToast(report.text, isError: report.isError)
        } else {
            let reason = run.problem.map { " \($0.userMessage)" } ?? ""
            let result = run.isSent ? "Ob alles zurückgesetzt ist, lässt sich gerade nicht feststellen."
                : "Das ließ sich gerade nicht zurücksetzen."
            state.showToast(result + reason, isError: true)
        }

        let left = waiting
        waiting = []
        left.forEach { $0.go() }
        goOn()
    }

    // MARK: - Details

    private func putBack(_ changes: [DocumentChange], _ run: UndoRun) {
        var run = run
        let ids = changes.map { $0.id }, text = changes.contains { $0.details.contains(.content) }
        func failed(_ error: PaperlessAPIError) {
            guard error != .cancelled else { return }
            run.note(error)
            end(run, nil)
        }
        loadTags(for: changes) { tags in
            guard case .success(let tree) = tags else { return failed(tags.failure ?? .cancelled) }
            self.load(ids, text: text) { now in
                guard case .success(let documents) = now else { return failed(now.failure ?? .cancelled) }
                let plan = UndoPlan(changes, now: documents, tree: tree, isConfirmed: run.step.state == .done)
                if plan.isTooEarly { run.note(.http(status: 408, message: "")) }
                guard !plan.requests.isEmpty else { return self.end(run, UndoReport(plan, after: documents)) }
                run.isSent = true
                self.send(plan.requests[...], run) { run in
                    // What counts is what the server has now, not what it has said.
                    self.load(ids, text: text) { after in
                        guard case .success(let documents) = after else {
                            var run = run
                            guard let error = after.failure, error != .cancelled else { return }
                            run.note(error)
                            return self.end(run, nil)
                        }
                        self.bringBackToInbox(changes, now: documents)
                        self.end(run, UndoReport(plan, after: documents, reason: run.problem?.userMessage))
                    }
                }
            }
        }
    }

    /// One after the other. The rest does not go out if the server cannot be reached.
    private func send(_ requests: ArraySlice<UndoRequest>, _ run: UndoRun, done: @escaping (UndoRun) -> Void) {
        guard let request = requests.first else { return done(run) }
        send(request) { problem in
            guard let problem = problem else { return self.send(requests.dropFirst(), run, done: done) }
            guard problem != .cancelled else { return }
            var run = run
            run.note(problem)
            if problem.isTemporary || problem == .unauthorized { done(run) } else { self.send(requests.dropFirst(), run, done: done) }
        }
    }

    private func send(_ request: UndoRequest, completion: @escaping (PaperlessAPIError?) -> Void) {
        if state.isDemoMode {
            switch request {
            case .patch(let id, let patch): _ = state.demoStore.patchDocument(id: id, patch: patch)
            case .bulk(let ids, let method, let parameters):
                _ = state.demoStore.bulkEdit(documentIds: ids, method: method, parameters: parameters)
            }
            return completion(nil)
        }
        switch request {
        case .patch(let id, let patch):
            state.apiClient.patchDocument(id: id, patch: patch, completion: state.deliver(to: { completion($0.failure) }))
        case .bulk(let ids, let method, let parameters):
            state.apiClient.bulkEdit(documentIds: ids, method: method, parameters: parameters, completion: state.deliver(to: { answer in
                guard case .success(let accepted) = answer else { return completion(answer.failure) }
                self.follow(accepted, completion: completion)
            }))
        }
    }

    private func follow(_ accepted: BulkOperationResponse, completion: @escaping (PaperlessAPIError?) -> Void) {
        guard let task = accepted.taskId, !task.isEmpty else { return completion(nil) }
        state.waitForServerTasks([task], maximumQuestions: BulkAction.maximumQuestions) { result in
            guard case .failure(.http(status: 403, message: _)) = result else { return completion(result.failure) }
            // Whoever may not look at tasks has to see from the documents what has become of it.
            let answer = self.state.deliver(to: { (_: Result<Void, PaperlessAPIError>) in completion(nil) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { answer(.success(())) }
        }
    }

    /// They come up again where somebody works through the inbox.
    private func bringBackToInbox(_ changes: [DocumentChange], now: [Int: DocumentDetails]) {
        for change in changes where state.inboxTags.ids.contains(where: { tag in
            change.details.contains(.tag(tag)) && now[change.id]?[.tag(tag)] != nil
        }) {
            state.inbox.reopen(change.id)
        }
    }

    // MARK: - Trash

    private func restore(_ ids: [Int], _ events: [Int: Int?], _ run: UndoRun) {
        var run = run
        findExisting(ids) { result in
            guard case .success(let present) = result else {
                guard let error = result.failure, error != .cancelled else { return }
                run.note(error)
                return self.end(run, nil)
            }
            let missing = ids.filter { !present.contains($0) }
            guard !missing.isEmpty else { return self.end(run, UndoReport(restoring: ids, alive: present)) }
            run.isSent = true
            self.takeOutOfTrash([missing], run, requests: 0) { run in
                self.findExisting(ids) { result in
                    var run = run
                    guard case .success(let alive) = result else {
                        guard let error = result.failure, error != .cancelled else { return }
                        run.note(error)
                        return self.end(run, nil)
                    }
                    let back = Set(missing).intersection(alive)
                    self.giveBack(events.filter { back.contains($0.key) }) { lost in
                        self.end(run, UndoReport(
                            restoring: ids, alive: alive, reason: run.problem?.userMessage, lostEvents: lost
                        ))
                    }
                }
            }
        }
    }

    /// One that is gone for good is enough for the server to turn down all of them, so they are divided until it is
    /// the only one left.
    private func takeOutOfTrash(_ groups: [[Int]], _ run: UndoRun, requests: Int, done: @escaping (UndoRun) -> Void) {
        guard let group = groups.first else { return done(run) }
        var rest = Array(groups.dropFirst())
        if state.isDemoMode {
            _ = state.demoStore.restoreFromTrash(documentIds: group)
            return takeOutOfTrash(rest, run, requests: requests + 1, done: done)
        }
        state.apiClient.restoreFromTrash(documentIds: group, completion: state.deliver(to: { result in
            guard let error = result.failure else { return self.takeOutOfTrash(rest, run, requests: requests + 1, done: done) }
            guard error != .cancelled else { return }
            var run = run
            guard case .http(status: let status, message: _) = error, [400, 403, 404].contains(status) else {
                run.note(error)
                return done(run)
            }
            if group.count > 1, requests < Self.maximumRestores {
                let half = group.count / 2
                rest = [Array(group[..<half]), Array(group[half...])] + rest
            } else {
                run.note(.http(status: status, message: "Nicht mehr im Papierkorb oder für dich gesperrt."))
            }
            self.takeOutOfTrash(rest, run, requests: requests + 1, done: done)
        }))
    }

    /// With a document that goes to the trash the server forgets the event somebody chose for it. An automatic one
    /// it finds again.
    /// - Parameter completion: Gets nothing if the account has changed, and what the list shows if the server does not tell.
    private func chosenEvents(of ids: Set<Int>, completion: @escaping ([Int: Int?]?) -> Void) {
        guard !state.isDemoMode else { return completion([:]) }
        state.fetchStudiumManualAssignments { result in
            var events: [Int: Int?] = [:]
            switch result {
            case .failure(.cancelled): return completion(nil)
            case .success(let assignments):
                for assignment in assignments where ids.contains(assignment.document.id) {
                    events.updateValue(assignment.event?.id, forKey: assignment.document.id)
                }
            case .failure:
                for id in ids {
                    if let badge = self.state.studiumBadgesByDocID[id], badge.source == .manual { events.updateValue(badge.event, forKey: id) }
                }
            }
            completion(events)
        }
    }

    /// - Parameter completion: Gets the number of documents that are without their event now.
    private func giveBack(_ events: [Int: Int?], completion: @escaping (Int) -> Void) {
        guard !events.isEmpty else { return completion(0) }
        chosenEvents(of: Set(events.keys)) { chosen in
            guard let chosen = chosen else { return }
            // Somebody may have been faster.
            var open = events.filter { chosen[$0.key] == nil }.map { ($0.key, $0.value) }
            var lost = 0
            func next() {
                guard let (document, event) = open.popLast() else { return completion(lost) }
                self.state.setStudiumDocumentAssignment(documentId: document, eventId: event, renameTitle: false) { result in
                    if case .failure(.cancelled) = result { return }
                    if result.failure != nil { lost += 1 }
                    next()
                }
            }
            next()
        }
    }

    // MARK: - What the Server Has

    /// Tags may have been moved or deleted since they were loaded for the sidebar.
    private func loadTags(for changes: [DocumentChange], completion: @escaping (Result<TagTree, PaperlessAPIError>) -> Void) {
        let hasTags = changes.contains { $0.details.contains { $0.kind == .tags } }
        guard hasTags, !state.isDemoMode else { return completion(.success(tagTree(state.tags))) }
        state.apiClient.fetchAllTags(completion: state.deliver(to: { completion($0.map(self.tagTree)) }))
    }

    /// Documents that do not exist any more, are in the trash or may not be seen are missing in the answer.
    private func load(_ ids: [Int], text: Bool, completion: @escaping (Result<[Int: DocumentDetails], PaperlessAPIError>) -> Void) {
        let incomplete = PaperlessAPIError.parse("Der Server hat nicht alle Angaben geschickt.")
        func byID(_ documents: [PaperlessDocument]) -> Result<[Int: DocumentDetails], PaperlessAPIError> {
            let known = documents.compactMap { DocumentDetails($0) }
            guard known.count == documents.count else { return .failure(incomplete) }
            return .success(Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { $1 }))
        }
        if state.isDemoMode { return completion(byID(ids.compactMap { state.demoStore.document(id: $0) })) }
        guard text else { return loadParts(ids[...], .details, []) { completion($0.flatMap(byID)) } }
        // Lists only have the beginning of a text. Only a single document can get another one.
        guard ids.count == 1 else { return completion(.failure(incomplete)) }
        state.apiClient.fetchDocument(id: ids[0], completion: state.deliver(to: { result in
            switch result {
            case .success(let document): completion(byID([document]))
            case .failure(.http(status: 404, message: _)): completion(.success([:]))
            case .failure(let error): completion(.failure(error))
            }
        }))
    }

    private func findExisting(_ ids: [Int], completion: @escaping (Result<Set<Int>, PaperlessAPIError>) -> Void) {
        if state.isDemoMode { return completion(.success(Set(ids.filter { state.demoStore.document(id: $0) != nil }))) }
        loadParts(ids[...], .ids, []) { completion($0.map { Set($0.map { $0.id }) }) }
    }

    private func loadParts(
        _ ids: ArraySlice<Int>, _ fields: DocumentFields, _ loaded: [PaperlessDocument],
        completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void
    ) {
        guard !ids.isEmpty else { return completion(.success(loaded)) }
        let part = ids.prefix(Self.idsPerRequest)
        state.apiClient.fetchDocuments(
            pageSize: part.count, extraQuery: ["id__in": part.map { String($0) }.joined(separator: ",")], fields: fields,
            completion: state.deliver(to: { result in
                switch result {
                case .success(let page): self.loadParts(ids.dropFirst(part.count), fields, loaded + page.results, completion: completion)
                case .failure(let error): completion(.failure(error))
                }
            })
        )
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
