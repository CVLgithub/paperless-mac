import AppKit
import PaperlessCore

extension Notification.Name {
    /// A document was opened, a page turned or the list of opened documents emptied.
    static let paperlessReadingDidChange = Notification.Name("de.cvl.paperless-mac.readingDidChange")
    static let paperlessTwoPagesDidChange = Notification.Name("de.cvl.paperless-mac.twoPagesDidChange")
}

extension ReadingMemory {
    /// Also writes what is left when the app ends.
    static func forApp() -> ReadingMemory {
        let memory = ReadingMemory()
        memory.onChange = { [weak memory] in
            NotificationCenter.default.post(name: .paperlessReadingDidChange, object: memory)
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak memory] _ in memory?.save() }
        return memory
    }
}

/// Going on where reading stopped, and the documents opened last.
extension AppState {
    /// The marks of whoever is signed in right now. In the demo they only live in memory.
    var reading: ReadingMemory {
        readingMemory.select(isDemoMode ? .demo : session == nil ? .nobody : .user(versionReadAccount))
        return readingMemory
    }

    /// For signing out, as long as the session is still there.
    func forgetReading() {
        guard let session = session else { return }
        let names = Set([preferences.username, session.username])
        readingMemory.forget(accounts: Set(names.map {
            VersionReadMarks.account(serverURL: session.serverURL, username: $0)
        }))
    }

    /// Two pages side by side, for every document.
    var showsTwoPages: Bool {
        get { preferences.pdfTwoPages }
        set {
            guard newValue != preferences.pdfTwoPages else { return }
            preferences.pdfTwoPages = newValue
            NotificationCenter.default.post(name: .paperlessTwoPagesDidChange, object: self)
        }
    }

    /// Some more than are shown, in case a few of them are gone.
    static let recentRequestLimit = 3 * ReadingHistory.recentLimit

    /// The documents opened last, all with one request. Those that are deleted or not visible any more
    /// leave the list without a word.
    func fetchRecentDocuments(completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void) {
        let ids = Array(reading.history.recentIDs.prefix(Self.recentRequestLimit))
        let show: ([PaperlessDocument]) -> Void = { [weak self] documents in
            guard let self = self else { return }
            let known = Dictionary(documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.reading.removeFromList(Set(ids.filter { known[$0] == nil }))
            let shown = ids.compactMap { known[$0] }
            shown.forEach(self.noteTitle)
            self.loadStudiumBadges(forPreviews: Array(shown.prefix(ReadingHistory.recentLimit)))
            completion(.success(shown))
        }
        if isDemoMode || ids.isEmpty {
            let epoch = sessionEpoch.current
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return completion(.failure(.cancelled)) }
                show(ids.compactMap { self.demoStore.document(id: $0) })
            }
            return
        }
        _ = apiClient.fetchDocuments(
            page: 1, pageSize: ids.count,
            extraQuery: ["id__in": ids.map(String.init).joined(separator: ",")],
            fields: .list,
            completion: deliver(to: { (result: Result<Results<PaperlessDocument>, PaperlessAPIError>) in
                switch result {
                case .success(let answer): show(answer.results)
                case .failure(let error): completion(.failure(error))
                }
            })
        )
    }
}
