import AppKit
import PaperlessCore

/// What the menu of a card or a row, dragging onto the sidebar and the bar below the list do with documents.
/// Changes only go through `AppState`, like all others. Main thread only.
final class DocumentActions {
    /// Told when something goes out to the server and when the answer is there.
    typealias BusyHandler = (Bool) -> Void

    private unowned let state: AppState
    /// What is on its way to the server already: a second click asks for nothing new.
    private var running: Set<String> = []
    private var drag: (targets: DocumentTargets, account: SessionEpoch.Ticket)?
    private var sharingPicker: NSSharingServicePicker?

    /// The same as on the page of a document.
    private static let shareDays = 7

    init(state: AppState) {
        self.state = state
    }

    // MARK: - Which Documents

    func targets(for document: PaperlessDocument) -> DocumentTargets {
        DocumentTargets(clicked: document, selection: state.selectedDocumentsInListOrder)
    }

    var selection: DocumentTargets { DocumentTargets(state.selectedDocumentsInListOrder) }

    /// As the page knows them now; a menu can stay open for a while.
    private func current(_ targets: DocumentTargets) -> DocumentTargets {
        let ids = Set(targets.ids)
        let known = Dictionary(state.documentsOnPage.filter { ids.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        return DocumentTargets(targets.documents.map { known[$0.id] ?? $0 })
    }

    // MARK: - Dragging

    /// Wherever the drag has ended, also outside of the app.
    var onDragEnd: (() -> Void)?

    /// The documents that are being dragged at the moment, however few of them the pasteboard names. Nothing if
    /// the account has changed on the way.
    var dragged: DocumentTargets? {
        drag.flatMap { state.sessionEpoch.isCurrent($0.account) ? $0.targets : nil }
    }

    func beginDragging(_ document: PaperlessDocument) { drag = (targets(for: document), state.sessionEpoch.current) }

    func endDragging() {
        drag = nil
        onDragEnd?()
    }

    // MARK: - Tag, Correspondent, Type, Path and Inbox

    var canChangeDocuments: Bool { state.hasPermission("change_document") }

    private func name(of assignment: DocumentAssignment) -> String? {
        switch assignment {
        case .addTag(let id), .removeTag(let id): return state.tag(for: id)?.name
        case .correspondent(let id): return id.map { state.correspondentName(for: $0) } ?? ""
        case .documentType(let id): return id.map { state.documentTypeName(for: $0) } ?? ""
        case .storagePath(let id): return id.map { state.storagePathName(for: $0) } ?? ""
        case .leaveInbox: return ""
        }
    }

    func assign(_ assignment: DocumentAssignment, to targets: DocumentTargets, onBusy: BusyHandler? = nil) {
        let targets = current(targets)
        guard targets.count > 0 else { return }
        guard let name = name(of: assignment) else {
            state.showToast("Diesen Eintrag gibt es nicht mehr.", isError: true)
            return
        }
        let documents = canChangeDocuments ? assignment.pending(in: targets) : []
        guard !documents.isEmpty else {
            let reason = canChangeDocuments
                ? assignment.nothingToDo(for: targets, name: name) : (DocumentText.onlyReadable(targets.count), true)
            state.showToast(reason.0, isError: reason.1)
            return
        }
        let done = assignment.doneMessage(name: name, count: documents.count, readOnly: assignment.lockedCount(in: targets))
        let ids = documents.map { $0.id }
        guard let end = begin("\(assignment) \(ids)", onBusy) else { return }
        if documents.count == 1, let patch = assignment.patch {
            state.patchDocument(id: ids[0], patch: patch) { [weak self] result in
                end()
                switch result {
                case .success: self?.state.showToast(done)
                case .failure(let error): self?.state.inbox.report(error)
                }
            }
            return
        }
        edit(ids, assignment.method, assignment.parameters, done: done) { [weak self] error in
            end()
            if let error = error { self?.report(error, several: ids.count > 1) }
        }
    }

    /// - Returns: To be called when it is over; nothing if the same is running already.
    private func begin(_ key: String, _ onBusy: BusyHandler? = nil) -> (() -> Void)? {
        guard running.insert(key).inserted else { return nil }
        onBusy?(true)
        return { [weak self] in
            self?.running.remove(key)
            onBusy?(false)
        }
    }

    /// - Parameter completion: Gets what went wrong; that is not told yet.
    private func edit(
        _ ids: [Int], _ method: DocumentBulkEditMethod, _ parameters: [String: AnyCodableValue], done: String,
        completion: @escaping (PaperlessAPIError?) -> Void
    ) {
        state.performBulkEdit(of: ids, method: method, parameters: parameters, done: done) { [weak self] result in
            switch result {
            case .success:
                self?.tellAccepted("Die Änderung wird übernommen …", done: done)
                completion(nil)
            case .failure(let error): completion(error)
            }
        }
    }

    /// The server has only accepted it so far; `AppState` tells when it is done.
    func tellAccepted(_ running: String, done: String) {
        state.showToast(state.isDemoMode ? done : running)
    }

    /// One document that is gone or locked is enough for the server to turn down all of them.
    private func isRefusal(_ error: PaperlessAPIError) -> Bool {
        guard case .http(status: let status, message: _) = error else { return false }
        return [400, 403, 404].contains(status)
    }

    private static let refusal = "Der Server hat das abgelehnt. Vielleicht ist ein Dokument inzwischen gelöscht oder für dich gesperrt."

    private func report(_ error: PaperlessAPIError, several: Bool) {
        guard several, isRefusal(error) else { return state.inbox.report(error) }
        state.showToast(Self.refusal, isError: true)
        state.refreshDocuments(isSilent: true)
    }

    // MARK: - Own Fields

    /// Which documents an own field can be changed of, as they are known now.
    func changeable(_ targets: DocumentTargets) -> [PaperlessDocument] { current(targets).changeable }

    /// - Parameter completion: Gets the reason if the server has not taken it.
    func change(_ change: CustomFieldChange, of targets: DocumentTargets, completion: @escaping (_ problem: String?) -> Void) {
        let documents = changeable(targets)
        guard canChangeDocuments, !documents.isEmpty else { return completion(DocumentText.onlyReadable(targets.count)) }
        guard !change.isEmpty, let end = begin("fields") else { return completion("Die letzte Änderung läuft noch.") }
        let done = change.doneMessage(count: documents.count, readOnly: targets.count - documents.count)
        edit(documents.map { $0.id }, .modifyCustomFields, change.parameters, done: done) { [weak self] error in
            end()
            guard let self = self, let error = error else { return completion(nil) }
            // A 400 can also be about a value, and only the server knows which one.
            if case .http(status: 400, message: let text) = error, !text.isEmpty {
                return completion("\(Self.refusal) Antwort des Servers: \(text)")
            }
            completion(self.isRefusal(error) ? Self.refusal : error.userMessage)
        }
    }

    // MARK: - Inbox

    func canTakeOutOfInbox(_ targets: DocumentTargets) -> Bool {
        canChangeDocuments && !DocumentAssignment.leaveInbox(state.inboxTags).pending(in: targets).isEmpty
    }

    func takeOutOfInbox(_ targets: DocumentTargets, onBusy: BusyHandler? = nil) {
        assign(.leaveInbox(state.inboxTags), to: targets, onBusy: onBusy)
    }

    // MARK: - Trash

    /// Asks before several documents go.
    /// - Parameter asksForOne: The bar below the list also asks for a single one: nobody clicked on the document itself.
    func moveToTrash(_ targets: DocumentTargets, in host: NSWindow?, asksForOne: Bool = false, onBusy: BusyHandler? = nil) {
        let targets = current(targets)
        guard targets.count > 0 else { return }
        let documents = state.hasPermission("delete_document") ? targets.deletable(by: state.deletingUserID) : []
        guard let first = documents.first else {
            state.showToast(
                targets.isSeveral ? "Du darfst diese Dokumente nicht löschen." : "Du darfst dieses Dokument nicht löschen.", isError: true
            )
            return
        }
        let isSeveral = targets.isSeveral
        guard isSeveral || asksForOne else { return moveToTrash(first, onBusy) }

        let account = state.sessionEpoch.current
        ConfirmDialog.ask(ConfirmDialog.Question(
            title: "In den Papierkorb verschieben?",
            message: DocumentText.trashQuestion(documents.count, notDeletable: targets.count - documents.count),
            confirmTitle: "In den Papierkorb", isDestructive: true
        ), in: host) { [weak self] answer in
            guard let self = self, answer == .confirm, self.state.sessionEpoch.isCurrent(account) else { return }
            if isSeveral { self.moveToTrash(documents, onBusy) } else { self.moveToTrash(first, onBusy) }
        }
    }

    private func moveToTrash(_ documents: [PaperlessDocument], _ onBusy: BusyHandler?) {
        let ids = documents.map { $0.id }, text = DocumentText.count(ids.count)
        guard let end = begin("trash \(ids)", onBusy) else { return }
        let done = "\(text) in den Papierkorb verschoben."
        state.performBulkDelete(of: ids, done: done) { [weak self] result in
            end()
            switch result {
            case .success:
                self?.tellAccepted("\(text) \(ids.count == 1 ? "wird" : "werden") in den Papierkorb verschoben …", done: done)
            case .failure(let error): self?.report(error, several: true)
            }
        }
    }

    private func moveToTrash(_ document: PaperlessDocument, _ onBusy: BusyHandler?) {
        guard let end = begin("trash \(document.id)", onBusy) else { return }
        let wasChecked = state.selectedDocumentIDs.contains(document.id)
        state.deleteDocument(id: document.id) { [weak self] result in
            end()
            guard let self = self else { return }
            switch result {
            case .success:
                self.state.showToast("„\(document.displayTitle)“ in den Papierkorb verschoben.")
                // With the last checked document the selection is over, as after moving several.
                if wasChecked, self.state.selectedDocumentIDs.isEmpty { self.state.setSelectionMode(false) }
            case .failure(let error): self.state.inbox.report(error)
            }
        }
    }

    // MARK: - Links and Sharing

    var canCreateShareLinks: Bool { state.hasPermission("add_sharelink") }

    func copyShareLinks(for targets: DocumentTargets, in host: NSWindow?) {
        guard targets.isSeveral else { return createShareLinks(for: targets) }
        let account = state.sessionEpoch.current
        ConfirmDialog.ask(ConfirmDialog.Question(
            title: "\(targets.count) Freigabelinks erstellen?",
            message: "Wer einen Link hat, kann das Dokument \(Self.shareDays) Tage lang ohne Anmeldung ansehen.",
            confirmTitle: "Erstellen und kopieren", icon: .link
        ), in: host) { [weak self] answer in
            guard let self = self, answer == .confirm, self.state.sessionEpoch.isCurrent(account) else { return }
            self.createShareLinks(for: targets)
        }
    }

    /// One after the other. Those that were made are copied, whatever happens to the rest.
    private func createShareLinks(for targets: DocumentTargets) {
        guard let end = begin("links \(targets.ids)") else { return }
        let expiration = Calendar.current.date(byAdding: .day, value: Self.shareDays, to: Date())
        var links: [String] = [], problem: PaperlessAPIError?
        func create(_ index: Int) {
            guard index < targets.count else { return finish() }
            state.createShareLink(documentId: targets.ids[index], expiration: expiration) { [weak self] result in
                switch result {
                case .success(let link):
                    guard let self = self else { return }
                    links.append(self.state.publicShareURL(for: link.slug))
                case .failure(.cancelled): return end()
                case .failure(let error): problem = error
                }
                create(index + 1)
            }
        }
        func finish() {
            end()
            guard !links.isEmpty else { return problem.map(state.inbox.report) ?? () }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
            if links.count < targets.count {
                state.showToast("Nur \(links.count) von \(targets.count) Freigabelinks ließen sich erstellen. Sie sind kopiert.", isError: true)
            } else {
                state.showToast(
                    links.count == 1
                        ? "Freigabelink kopiert. Er gilt \(Self.shareDays) Tage."
                        : "\(links.count) Freigabelinks kopiert. Sie gelten \(Self.shareDays) Tage."
                )
            }
        }
        create(0)
    }

    /// Loads the files first and then offers what the Mac can do with them.
    func share(_ targets: DocumentTargets, from anchor: NSView) {
        guard let end = begin("share") else { return }
        let account = state.sessionEpoch.current
        if targets.documents.contains(where: { !DragFileManager.shared.isCached($0) }) {
            state.showToast("\(DocumentText.count(targets.count)) \(targets.isSeveral ? "werden" : "wird") geladen …")
        }
        var files: [URL] = [], failed = 0
        func load(_ index: Int) {
            guard state.sessionEpoch.isCurrent(account) else { return end() }
            guard index < targets.count else { return finish() }
            DragFileManager.shared.ensureLocalFile(for: targets.documents[index], state: state) { [weak self] result in
                switch result {
                case .success(let file): files.append(file)
                case .failure(let error):
                    failed += 1
                    if !targets.isSeveral { self?.state.inbox.report(error) }
                }
                load(index + 1)
            }
        }
        func finish() {
            end()
            if failed > 0, targets.isSeveral {
                state.showToast("\(DocumentText.count(failed)) \(failed == 1 ? "ließ" : "ließen") sich nicht laden.", isError: true)
            }
            // The card may be gone by now, with another page in its place.
            guard !files.isEmpty, let place = anchor.window == nil ? NSApp.mainWindow?.contentView : anchor else { return }
            let picker = NSSharingServicePicker(items: files)
            sharingPicker = picker
            let rect = place === anchor ? anchor.bounds : NSRect(x: place.bounds.midX, y: place.bounds.midY, width: 1, height: 1)
            picker.show(relativeTo: rect, of: place, preferredEdge: .minY)
        }
        load(0)
    }

    // MARK: - Dialogs

    @discardableResult
    func download(_ targets: DocumentTargets, in host: NSWindow?) -> SelectionDownloadDialogController? {
        guard targets.count > 0 else { return nil }
        return SelectionDownloadDialogController.open(targets.documents, state: state, in: host)
    }

    @discardableResult
    func editCustomFields(of targets: DocumentTargets, in host: NSWindow?) -> CustomFieldsDialogController? {
        guard !state.customFields.isEmpty else {
            state.showToast("Es gibt noch keine eigenen Felder. Lege sie in den Stammdaten an.")
            return nil
        }
        guard canChangeDocuments, !targets.changeable.isEmpty else {
            state.showToast(DocumentText.onlyReadable(targets.count), isError: true)
            return nil
        }
        return CustomFieldsDialogController.open(targets, state: state, in: host)
    }
}
