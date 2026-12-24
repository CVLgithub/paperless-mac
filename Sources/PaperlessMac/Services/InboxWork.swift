import AppKit
import PaperlessCore

/// Works through the inbox: looks for the next document, opens it and tells how it ended. Saving belongs to the
/// page of the document, loading the list to `AppState`. Main thread only.
final class InboxWork {
    private unowned let state: AppState
    private var run = InboxRun()
    /// Set as long as the next document is looked for.
    private var search: InboxPlace?
    /// How it ended, what had been done until then, and the list that was shown.
    private var last: (ending: InboxEnding, run: InboxRun, list: Int)?
    private var openedAt: TimeInterval = 0
    /// Documents that are on their way out of the inbox without being open.
    private var leavingIDs: Set<Int> = []

    /// The search has begun or ended.
    var onSearchChange: (() -> Void)?
    /// No document is left to go on with, and the page behind does not tell so itself.
    var onEnding: ((InboxEnding) -> Void)?

    init(state: AppState) {
        self.state = state
    }

    // MARK: - What is Shown

    /// The next document is looked for, starting from this one.
    func isLooking(from id: Int) -> Bool { search?.documentID == id }

    func progress(for document: PaperlessDocument) -> String {
        InboxProgress.text(count: state.inboxCount, skipped: run.skippedIDs.subtracting([document.id]).count)
    }

    /// For the empty list the inbox was finished with.
    var endingOfShownList: InboxEnding? {
        guard let last = last, last.list == state.listIdentity else { return nil }
        return last.ending
    }

    /// Whether a click or a key can hardly be meant for the document in view: a key held down, or the second
    /// click of two that came after the next document did.
    var isTooSoon: Bool {
        isKeyRepeating || ProcessInfo.processInfo.systemUptime - openedAt < 0.5
    }

    var isKeyRepeating: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }

    // MARK: - Going On

    /// Noted before something changes: the document is gone from the list once it is done.
    func place(of id: Int) -> InboxPlace { InboxPlace(of: id, in: shownDocuments) }

    /// From the start page: begins with the first document.
    func start() {
        run = InboxRun()
        openFirst()
    }

    /// The open document was saved and is out of the inbox.
    func finish(_ id: Int, from place: InboxPlace) {
        run.finish(id)
        guard state.openDocument?.id == id else { return }
        look(from: place)
    }

    func skip(_ id: Int) {
        run.skip(id)
        look(from: place(of: id))
    }

    func accept(_ offer: InboxEnding.Offer) {
        run = offer == .restOfInbox ? last?.run ?? InboxRun() : InboxRun()
        openFirst()
    }

    /// Whoever closes the document has had enough for now.
    func documentClosed() {
        run = InboxRun()
        endSearch()
    }

    func reset() {
        run = InboxRun()
        search = nil
        last = nil
        leavingIDs = []
    }

    /// As it is seen, from top to bottom.
    private var shownDocuments: [PaperlessDocument] { state.groupedDocuments.flatMap { $0.documents } }

    private func openFirst() {
        let kept = run
        state.selectDestination(.inbox)
        guard state.destination == .inbox, state.openDocument == nil else { return endSearch() }
        run = kept
        look(from: .start)
    }

    private func look(from place: InboxPlace, isListFresh: Bool = false) {
        search = place
        onSearchChange?()
        state.afterList { [weak self] in self?.goOn(from: place, isListFresh: isListFresh) }
    }

    private func endSearch() {
        guard search != nil else { return }
        search = nil
        onSearchChange?()
    }

    /// Ends the search if somebody has opened another document or another page in the meantime.
    private func isStillMeant(_ place: InboxPlace) -> Bool {
        guard search == place else { return false }
        if state.openDocument?.id == place.documentID, place != .start || state.destination == .inbox { return true }
        endSearch()
        return false
    }

    private func goOn(from place: InboxPlace, isListFresh: Bool) {
        guard isStillMeant(place) else { return }
        let list = shownDocuments, scope = InboxScope(state.listRequest, inbox: state.inboxTags)
        let hasMore = state.hasMorePages && scope.isWorthLoadingMore
        switch run.next(after: place, in: list, inbox: state.inboxTags, hasMore: hasMore) {
        case .open(let id):
            if let document = list.first(where: { $0.id == id }) { state.openDocumentDetail(document) }
            if state.openDocument?.id == id { openedAt = ProcessInfo.processInfo.systemUptime }
            endSearch()
        case .loadMore:
            let page = state.currentPage
            state.afterNextPage { [weak self] in
                guard let self = self, self.isStillMeant(place) else { return }
                // Asking again and again for a page that does not come would never end.
                guard self.state.currentPage != page || self.shownDocuments.count != list.count else { return self.fail(at: place) }
                self.goOn(from: place, isListFresh: isListFresh)
            }
        case .end where scope == .everything:
            openFirst()
        case .end where state.errorMessage != nil:
            fail(at: place)
        case .end where scope == .inbox && !isListFresh:
            // Something new may have come in since the list was loaded.
            state.refreshDocuments(isSilent: true)
            look(from: place, isListFresh: true)
        case .end:
            end(scope, list)
        }
    }

    private func end(_ scope: InboxScope, _ list: [PaperlessDocument]) {
        let listed = list.filter(state.inboxTags.contain).count
        let ending = InboxEnding(
            run: run, left: scope == .inbox ? listed : max(listed, state.inboxCount), isWholeInbox: scope == .inbox
        )
        let finished = run
        state.closeDocumentDetail()
        endSearch()
        guard state.openDocument == nil else { return }
        run = InboxRun()
        last = (ending, finished, state.listIdentity)
        let isToldByPage = scope == .inbox && state.documents.isEmpty
        if !isToldByPage { onEnding?(ending) }
    }

    /// What was done is saved. Only the way to the next document is missing.
    private func fail(at place: InboxPlace) {
        defer { endSearch() }
        // An empty page tells the reason itself.
        guard state.openDocument != nil || !state.documents.isEmpty else { return }
        state.showToast("Das nächste Dokument lässt sich gerade nicht laden. Versuche es gleich noch einmal.", isError: true)
        if let document = state.openDocument, !state.inboxTags.contain(document) { state.closeDocumentDetail() }
    }

    // MARK: - Without Opening

    func canTakeOut(_ document: PaperlessDocument) -> Bool {
        state.inboxTags.contain(document) && !document.isReadOnly
    }

    /// From the menu of a card or a row.
    func takeOut(_ document: PaperlessDocument) {
        guard canTakeOut(document), leavingIDs.insert(document.id).inserted else { return }
        state.patchDocument(id: document.id, patch: state.inboxTags.finishing(DocumentPatch())) { [weak self] result in
            guard let self = self else { return }
            self.leavingIDs.remove(document.id)
            switch result {
            case .success: self.state.showToast("„\(document.displayTitle)“ ist nicht mehr im Posteingang.")
            case .failure(let error): self.report(error)
            }
        }
    }

    func report(_ error: PaperlessAPIError) {
        switch error {
        case .cancelled: break
        case .http(status: 404, message: _):
            state.showToast("Dieses Dokument gibt es nicht mehr.", isError: true)
            state.refreshDocuments(isSilent: true)
        default: state.showToast(error.userMessage, isError: true)
        }
    }
}

extension NSMenuItem {
    /// For the menu of a card or a row, only if `InboxWork.canTakeOut` says so.
    static func takeOutOfInbox(target: AnyObject, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: "Aus dem Posteingang nehmen", action: action, keyEquivalent: "")
        item.target = target
        return item
    }
}
