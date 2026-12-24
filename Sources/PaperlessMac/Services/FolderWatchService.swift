import AppKit
import PaperlessCore

/// Uploads what shows up in a folder, also while no window is open. The app delegate keeps it. What is known about
/// the files is in `WatchMemory`; here it is read, sent, asked for and put aside. Used on the main thread only.
final class FolderWatchService {
    static let didChange = Notification.Name("de.cvl.paperless-mac.folderWatchDidChange")

    private let state: AppState
    private let follower: UploadFollower
    /// Gets everything worth telling about these files.
    var onNews: ((UploadNews) -> Void)?

    private(set) var memory = WatchMemory()
    private(set) var status = WatchStatus.noAccount

    private struct Account: Equatable {
        /// Nothing in the demo, where everything is forgotten at the end.
        let key: String?
        let login: SessionEpoch.Ticket
    }
    private var account: Account?
    /// The memory of this account is there.
    private var isLoaded = false
    /// Answers from before the last change of the account count for nothing.
    private var generation = 0

    private enum Place { case unknown, open, missing, closed }
    private var place = Place.unknown
    private var settling = SettlingFiles()
    /// Written completely, but not looked into yet.
    private var ready: [WatchedFile] = []
    /// They exist, but cannot be read. Tried again after the next start.
    private var unreadable: [WatchedFile] = []
    private var isLooking = false
    private var looksAgain = false
    private var nextLook: (at: TimeInterval, job: DispatchWorkItem)?
    /// One file at a time is read and sent.
    private var isBusy = false
    private var reading: WatchedFile?
    /// Files somebody takes care of at the moment, after they were sent or while they are put aside.
    private var inHand: Set<Int> = []
    private var questions: [Int: Int] = [:]
    private let askLimiter = JobLimiter(limit: 2)
    private(set) var ownUploads: Set<UUID> = []

    private var pause: WatchPause?
    private var failures = 0
    private var retry: DispatchWorkItem?
    private var wasExpired = false
    private var knownObstacle: WatchPause?
    private var activity: NSObjectProtocol?

    /// For looking at the folder, for long reading, and for the memory.
    private let folderQueue = DispatchQueue(label: "de.cvl.paperless-mac.watch.folder", qos: .utility)
    private let contentQueue = DispatchQueue(label: "de.cvl.paperless-mac.watch.content", qos: .utility)
    private let memoryQueue = DispatchQueue(label: "de.cvl.paperless-mac.watch.memory", qos: .utility)
    private lazy var events = FolderEvents(queue: folderQueue) { [weak self] in
        DispatchQueue.main.async {
            // While the folder is missing, somebody else's folder is observed.
            if let self = self { self.look(after: self.place == .missing ? 5 : 1) }
        }
    }
    private let store: WatchMemoryStore

    init(state: AppState, follower: UploadFollower) {
        self.state = state
        self.follower = follower
        // Not in the caches: whoever empties them would have everything uploaded once more.
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        store = WatchMemoryStore(directory: support.appendingPathComponent("de.cvl.paperless-mac/FolderWatch", isDirectory: true))

        let center = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sessionDidChange), name: .paperlessSessionDidChange, object: state)
        center.addObserver(self, selector: #selector(stateDidChange), name: .paperlessStateDidChange, object: state)
        center.addObserver(self, selector: #selector(stateDidChange), name: .paperlessUnauthorized, object: state)
        center.addObserver(self, selector: #selector(tryNow), name: NSApplication.didBecomeActiveNotification, object: nil)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            workspace.addObserver(self, selector: #selector(drivesDidChange), name: name, object: nil)
        }
        accountMayHaveChanged()
    }

    // MARK: - Account

    private var currentAccount: Account? {
        let login = state.sessionEpoch.current
        if state.isDemoMode { return Account(key: nil, login: login) }
        // Without a name two accounts could be taken for one.
        guard let session = state.session, let name = state.uiSettings?.user.username ?? session.username, !name.isEmpty else {
            return nil
        }
        return Account(key: VersionReadMarks.account(serverURL: session.serverURL, username: name), login: login)
    }

    /// Tells the accounts apart, also in notifications.
    var accountKey: String? { account.map { $0.key ?? VersionReadMarks.demoAccount } }
    var isDemo: Bool { account != nil && account?.key == nil }

    /// Comes before the new account is there. The old one ends at once.
    @objc private func sessionDidChange() {
        leaveAccount()
        DispatchQueue.main.async { self.accountMayHaveChanged() }
    }

    private func leaveAccount() {
        generation += 1
        account = nil
        isLoaded = false
        memory = WatchMemory()
        isBusy = false
        reading = nil
        inHand = []
        questions = [:]
        ownUploads = []
        endPause()
        failures = 0
        forgetFolder()
        updateStatus()
    }

    private func accountMayHaveChanged() {
        let new = currentAccount
        guard new != account else { return }
        leaveAccount()
        account = new
        guard let new = new else { return }
        guard let key = new.key else { return start(with: WatchMemory()) }
        let generation = self.generation
        memoryQueue.async { [store] in
            let saved = store.load(account: key)
            DispatchQueue.main.async {
                if generation == self.generation { self.start(with: saved ?? WatchMemory()) }
            }
        }
    }

    private func start(with memory: WatchMemory) {
        self.memory = memory
        isLoaded = true
        look()
        work()
    }

    // MARK: - Settings

    /// What the user is asked before a folder is watched.
    struct Offer {
        let folder: String
        let count: Int
        fileprivate let volume: String?
        fileprivate let listing: FolderListing
        fileprivate let generation: Int
    }

    enum Examination {
        case ready(Offer)
        case missing
        case closed
    }

    /// Looks into a folder before it is watched.
    /// - Parameter completion: Gets nothing if the account has changed in the meantime.
    func examine(_ folder: String, completion: @escaping (Examination?) -> Void) {
        let generation = self.generation
        folderQueue.async {
            // Which drive it is does not matter: the user is about to say that it is the right one.
            let found = FolderFiles.look(at: folder, volume: nil)
            DispatchQueue.main.async {
                guard generation == self.generation, self.isLoaded else { return completion(nil) }
                switch found {
                case .missing: completion(.missing)
                case .closed: completion(.closed)
                case .listing(let listing, let volume, _):
                    let count = self.memory.waitingFiles(in: listing, folder: folder).count
                    completion(.ready(Offer(
                        folder: folder, count: count, volume: volume, listing: listing, generation: generation
                    )))
                }
            }
        }
    }

    func switchOn(_ offer: Offer, uploadsExisting: Bool) {
        // The answer was meant for another account.
        guard offer.generation == generation, isLoaded else { return }
        memory.switchOn(
            folder: offer.folder, volume: offer.volume, listing: offer.listing, uploadsExisting: uploadsExisting, now: Date()
        )
        forgetFolder()
        save()
        look()
        updateStatus()
    }

    /// While watching is off.
    func choose(_ offer: Offer) {
        guard offer.generation == generation, isLoaded else { return }
        memory.choose(folder: offer.folder, volume: offer.volume)
        save()
        updateStatus()
    }

    func switchOff() {
        guard isLoaded else { return }
        memory.switchOff()
        forgetFolder()
        save()
        updateStatus()
    }

    func setTags(_ tags: [Int]) {
        guard isLoaded else { return }
        memory.setTags(tags)
        save()
        updateStatus()
    }

    func setAfterwards(_ afterwards: WatchSettings.Afterwards) {
        guard isLoaded else { return updateStatus() }
        memory.setAfterwards(afterwards)
        save()
        updateStatus()
    }

    // MARK: - Memory

    /// - Parameter completion: Gets whether it is on the disk now.
    private func save(then completion: ((Bool) -> Void)? = nil) {
        guard let key = account?.key else {
            completion?(isDemo)
            return
        }
        let memory = self.memory
        memoryQueue.async { [store] in
            let isSaved = (try? store.save(memory, account: key)) != nil
            DispatchQueue.main.async { completion?(isSaved) }
        }
    }

    // MARK: - Looking

    private func forgetFolder() {
        place = .unknown
        settling = SettlingFiles()
        ready = []
        unreadable = []
        nextLook?.job.cancel()
        nextLook = nil
        looksAgain = false
        folderQueue.async { self.events.stop() }
    }

    /// The earliest one counts: nobody looks more often than somebody asks for.
    private func look(after pause: TimeInterval) {
        let time = ProcessInfo.processInfo.systemUptime + pause
        if let next = nextLook, next.at <= time { return }
        nextLook?.job.cancel()
        let job = DispatchWorkItem { [weak self] in
            self?.nextLook = nil
            self?.look()
        }
        nextLook = (time, job)
        DispatchQueue.main.asyncAfter(deadline: .now() + pause, execute: job)
    }

    /// One look at a time, and one more if something has happened meanwhile.
    private func look() {
        guard isLoaded, memory.settings.isOn, let folder = memory.settings.folder else { return }
        guard !isLooking else {
            looksAgain = true
            return
        }
        isLooking = true
        let volume = memory.settings.volume, generation = self.generation
        folderQueue.async {
            // First this one, so that nothing gets lost in between.
            self.events.observe(folder)
            let found = FolderFiles.look(at: folder, volume: volume)
            DispatchQueue.main.async {
                self.isLooking = false
                let isCurrent = generation == self.generation && self.memory.settings.isOn && self.memory.settings.folder == folder
                if isCurrent { self.show(found, folder: folder) }
                if self.looksAgain || !isCurrent {
                    self.looksAgain = false
                    self.look()
                }
            }
        }
    }

    private func show(_ found: FolderFiles.Found, folder: String) {
        switch found {
        case .missing, .closed:
            if case .missing = found { place = .missing } else { place = .closed }
            settling = SettlingFiles()
            ready = []
        case .listing(let listing, _, let isLocal):
            place = .open
            if memory.update(with: listing, folder: folder) { save() }
            let new = memory.newFiles(in: listing, folder: folder).filter { !unreadable.contains($0) }
            let answer = settling.update(with: new, now: ProcessInfo.processInfo.systemUptime)
            ready = answer.ready.filter { $0 != reading }.sorted { ($0.modified, $0.name) < ($1.modified, $1.name) }
            if let pause = answer.pause { look(after: pause) }
            // Not every server tells what others put there.
            if !isLocal { look(after: 300) }
        }
        work()
    }

    // MARK: - Going On

    /// Why nothing can be sent now.
    private var obstacle: WatchPause? {
        if state.isSessionExpired { return .signedOut }
        return state.hasPermission("add_document") ? pause : .notAllowed
    }

    /// Goes on wherever it can go on.
    private func work() {
        defer { updateStatus() }
        guard isLoaded, obstacle == nil else { return }
        for record in memory.openRecords where !inHand.contains(record.id) {
            if case .processing(let task) = record.state { follow(task, for: record.id) } else { ask(record.id, after: 0) }
        }
        putAside()
        sendNext()
    }

    private func pause(for reason: WatchPause) {
        failures += 1
        pause = reason
        retry?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.tryNow() }
        retry = job
        DispatchQueue.main.asyncAfter(deadline: .now() + WatchPause.length(afterFailures: failures), execute: job)
        updateStatus()
    }

    private func endPause() {
        retry?.cancel()
        retry = nil
        pause = nil
    }

    @objc private func tryNow() {
        guard isLoaded else { return }
        endPause()
        look()
        work()
    }

    @objc private func drivesDidChange() {
        // What was observed may be gone without a word.
        folderQueue.async { self.events.stop() }
        look(after: 1)
        // After waking up the network takes a moment.
        if pause != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.tryNow() } }
    }

    @objc private func stateDidChange() {
        accountMayHaveChanged()
        if wasExpired, !state.isSessionExpired { endPause() }
        wasExpired = state.isSessionExpired
        // Nothing to do most of the time: this comes with every change in the app.
        guard memory.settings.isOn || !memory.openRecords.isEmpty else { return }
        if obstacle != knownObstacle { work() }
    }

    // MARK: - Sending

    private func sendNext() {
        guard !isBusy, obstacle == nil, memory.settings.isOn, place == .open,
              let folder = memory.settings.folder else { return }
        ready.removeAll { !memory.isNew($0, folder: folder) }
        guard !ready.isEmpty else { return }
        let file = ready.removeFirst(), generation = self.generation
        isBusy = true
        reading = file
        checkTags { isRight in
            guard generation == self.generation else { return }
            // It shows up again with the next look.
            guard isRight else { return self.goOn(looking: true) }
            let acceptsIncomplete = self.settling.wasHeldBack(file)
            self.contentQueue.async {
                let contents = FolderFiles.read(file, in: folder, acceptsIncomplete: acceptsIncomplete)
                DispatchQueue.main.async {
                    if generation == self.generation { self.handle(contents, of: file, in: folder) }
                }
            }
        }
    }

    private func goOn(looking: Bool = false) {
        isBusy = false
        reading = nil
        if looking { look(after: 0.5) }
        work()
    }

    /// With a tag that was deleted the server would turn every file down.
    private func checkTags(completion: @escaping (Bool) -> Void) {
        let wanted = memory.settings.tags
        func keep(_ known: [Tag]) {
            let left = memory.settings.tags.filter { id in known.contains { $0.id == id } }
            if left != memory.settings.tags { setTags(left) }
            completion(true)
        }
        if wanted.allSatisfy({ id in state.tags.contains { $0.id == id } }) { return completion(true) }
        guard !state.isDemoMode else { return keep(state.tags) }
        let generation = self.generation
        state.apiClient.fetchAllTags { result in
            DispatchQueue.main.async {
                guard generation == self.generation else { return }
                switch result {
                case .success(let tags): keep(tags)
                case .failure(let error):
                    self.pause(for: error == .unauthorized ? .signedOut : .serverAway)
                    completion(false)
                }
            }
        }
    }

    private func handle(_ contents: FolderFiles.Contents, of file: WatchedFile, in folder: String) {
        // Switched off or sent elsewhere while it was read.
        guard memory.settings.isOn, memory.settings.folder == folder else { return goOn() }
        switch contents {
        case .incomplete:
            settling.holdBack(file)
            goOn(looking: true)
        case .changed:
            goOn(looking: true)
        case .unreadable:
            unreadable.append(file)
            tell(.problem(name: file.name, reason: "Die Datei lässt sich nicht öffnen."))
            goOn()
        case .checksum(let checksum):
            if memory.isUnknown(file, folder: folder, checksum: checksum) {
                askFirst(about: file, in: folder, checksum: checksum)
            } else {
                begin(file, in: folder, checksum: checksum)
            }
        }
    }

    /// The memory only knows what went through a watched folder. What was uploaded by hand is found on the server.
    /// Nothing is noted before the answer, so there is nothing to take back if it comes too late.
    private func askFirst(about file: WatchedFile, in folder: String, checksum: String) {
        let generation = self.generation
        fetchDocuments(with: checksum) { result in
            guard generation == self.generation else { return }
            let first = WatchStep.beforeUpload(result, checksum: checksum)
            self.contentQueue.async {
                // The answer may have taken a while.
                let isUnchanged = FolderFiles.isUnchanged(file, in: folder)
                DispatchQueue.main.async {
                    guard generation == self.generation else { return }
                    guard self.memory.settings.isOn, self.memory.settings.folder == folder else { return self.goOn() }
                    guard isUnchanged else { return self.goOn(looking: true) }
                    switch first {
                    case .upload:
                        self.begin(file, in: folder, checksum: checksum)
                    case .isThere(let document):
                        self.failures = 0
                        self.begin(file, in: folder, checksum: checksum, document: document)
                    case .pause(let reason):
                        self.pause(for: reason)
                        self.goOn(looking: true)
                    }
                }
            }
        }
    }

    /// - Parameter document: Has the same contents already. Then nothing is sent.
    private func begin(_ file: WatchedFile, in folder: String, checksum: String, document: Int? = nil) {
        switch memory.begin(file, folder: folder, checksum: checksum, document: document, now: Date()) {
        case .known(let record, let isNews):
            save()
            if isNews { tellProblem(with: record) }
            goOn()
        case .upload(let record):
            inHand.insert(record.id)
            let generation = self.generation
            // If the app ends from here on, it knows at the next start that it has to ask first.
            save { isSaved in
                guard generation == self.generation else { return }
                self.send(record.id, isSaved: isSaved)
            }
        }
    }

    private func send(_ id: Int, isSaved: Bool) {
        guard isSaved, memory.settings.isOn, obstacle == nil, let record = memory.record(id), !record.isGone else {
            perform(.takeBack, for: id)
            if !isSaved { pause(for: .notSaved) }
            return goOn(looking: true)
        }
        let url = URL(fileURLWithPath: record.folder, isDirectory: true).appendingPathComponent(record.file.name)
        let tags = memory.settings.tags, generation = self.generation
        var upload: UUID?
        state.upload(
            .file(url), fileName: record.file.name, mimeType: nil,
            fields: PostDocumentFields(tags: tags.isEmpty ? nil : tags)
        ) { result in
            guard generation == self.generation else { return }
            let steps = WatchStep.afterUpload(result)
            // It is tried again without anybody doing something about it.
            if steps.contains(where: { if case .pause = $0 { return true } else { return false } }), let upload = upload {
                self.state.removeUploadItem(id: upload)
            }
            steps.forEach { self.perform($0, for: id) }
            self.goOn(looking: steps.contains(.takeBack))
        }
        // Listed at once, and nobody answers before.
        upload = state.activeUploads.first?.id
        if let upload = upload { ownUploads.insert(upload) }
    }

    // MARK: - After Sending

    private func perform(_ step: WatchStep, for id: Int) {
        switch step {
        case .set(let new):
            set(new, for: id)
        case .ask(let pause):
            ask(id, after: pause)
        case .takeBack:
            inHand.remove(id)
            memory.forget(id)
            save()
        case .pause(let reason):
            inHand.remove(id)
            pause(for: reason)
        case .nothing:
            inHand.remove(id)
        }
        updateStatus()
    }

    private func set(_ new: WatchRecord.State, for id: Int) {
        inHand.remove(id)
        failures = 0
        guard let record = memory.set(new, for: id, now: Date()) else { return }
        save()
        switch new {
        case .processing(let task):
            follow(task, for: id)
        case .done(let document):
            questions[id] = nil
            tell(.ready(name: record.file.name, document: document))
            putAside()
        case .rejected, .unconfirmed, .duplicate, .ignored, .sending:
            questions[id] = nil
            tellProblem(with: record)
        }
    }

    private func follow(_ task: String, for id: Int) {
        inHand.insert(id)
        let generation = self.generation
        follower.follow(task) { outcome in
            if generation == self.generation { self.perform(WatchStep.afterProcessing(outcome), for: id) }
        }
    }

    /// Finds out what became of a file nobody has heard of any more.
    private func ask(_ id: Int, after pause: TimeInterval) {
        inHand.insert(id)
        let generation = self.generation
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) {
            guard generation == self.generation else { return }
            self.askLimiter.add { done in
                guard generation == self.generation, self.obstacle == nil, let record = self.memory.record(id) else {
                    // The next `work` begins again.
                    if generation == self.generation { self.inHand.remove(id) }
                    return done()
                }
                self.answer(for: record) { answer in
                    done()
                    guard generation == self.generation else { return }
                    let count = self.questions[id, default: 0]
                    self.questions[id] = count + 1
                    let step = WatchStep.after(answer, for: record, questions: count)
                    self.perform(step, for: id)
                    if step == .takeBack { self.look(after: 0) }
                }
            }
        }
    }

    /// - Parameter completion: May get other documents as well if the server does not know the question.
    private func fetchDocuments(
        with checksum: String, completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void
    ) {
        guard !state.isDemoMode else { return completion(.success(state.demoStore.documents)) }
        state.apiClient.fetchDocuments(pageSize: 5, extraQuery: ["checksum__iexact": checksum], fields: .list) { result in
            DispatchQueue.main.async { completion(result.map { $0.results }) }
        }
    }

    private func answer(for record: WatchRecord, completion: @escaping (WatchStep.Answer) -> Void) {
        guard !state.isDemoMode, let checksum = record.checksum else { return completion(.missing) }
        fetchDocuments(with: checksum) { result in
            switch result {
            case .failure(let error):
                completion(.failed(error))
            case .success(let found):
                if let document = WatchStep.document(with: checksum, in: found) {
                    return completion(.found(document: document))
                }
                self.askForTask(of: record, completion: completion)
            }
        }
    }

    private func askForTask(of record: WatchRecord, completion: @escaping (WatchStep.Answer) -> Void) {
        func answer(_ result: Result<Results<PaperlessTask>, PaperlessAPIError>, _ read: ([PaperlessTask]) -> WatchStep.Answer) {
            switch result {
            case .success(let list): completion(read(list.results))
            case .failure(let error): completion(.failed(error))
            }
        }
        if case .processing(let id) = record.state {
            state.apiClient.fetchTasks(pageSize: 100, taskId: id) { result in
                DispatchQueue.main.async {
                    // If it is through by now, following it once more tells at once.
                    answer(result) { tasks in tasks.contains { $0.taskId == id } ? .running(task: id) : .missing }
                }
            }
        } else {
            // The answer with the number did not arrive, so only the name is left.
            state.apiClient.fetchTasks(pageSize: 100, statuses: [.pending, .started]) { result in
                DispatchQueue.main.async {
                    answer(result) { tasks in
                        tasks.first { TaskPresentation.fileName(for: $0) == record.file.name }.map { .running(task: $0.taskId) }
                            ?? .missing
                    }
                }
            }
        }
    }

    // MARK: - Putting Aside

    private func putAside() {
        // In the demo nothing was really uploaded.
        guard !isDemo else { return }
        let generation = self.generation
        for record in memory.recordsToMove where !inHand.contains(record.id) {
            inHand.insert(record.id)
            folderQueue.async {
                let outcome = FolderMove.move(record.file, in: URL(fileURLWithPath: record.folder, isDirectory: true))
                DispatchQueue.main.async {
                    guard generation == self.generation else { return }
                    self.inHand.remove(record.id)
                    self.memory.moved(record.id, outcome)
                    self.save()
                    // Said once, however often it is tried.
                    if outcome == .failed, record.move == .pending, let now = self.memory.record(record.id) {
                        self.tellProblem(with: now)
                    }
                    self.updateStatus()
                }
            }
        }
    }

    // MARK: - Telling

    private func tellProblem(with record: WatchRecord) {
        guard let reason = WatchText.problem(record) else { return }
        tell(.problem(name: record.file.name, reason: reason))
    }

    private func tell(_ news: UploadNews) {
        onNews?(news)
        if NSApp.isActive, case .problem(let name, let reason) = news {
            state.showToast("\(name): \(reason)", isError: true)
        }
    }

    private func updateStatus() {
        let open = memory.openRecords.count + ready.count + (isBusy && !memory.openRecords.contains { $0.state == .sending } ? 1 : 0)
        let obstacle = self.obstacle
        knownObstacle = obstacle
        if !isLoaded {
            status = .noAccount
        } else if !memory.settings.isOn {
            status = .off
        } else {
            switch (obstacle, place) {
            case (.signedOut?, _), (.notAllowed?, _): status = .paused(obstacle ?? .signedOut)
            // A drive that is gone also makes an upload fail.
            case (_, .missing): status = .folderMissing
            case (_, .closed): status = .folderClosed
            case (let reason?, _): status = .paused(reason)
            case (nil, _): status = .watching(open: open)
            }
        }
        keepAwake(open > 0 && obstacle == nil)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Without a window macOS would slow the app down in the middle of an upload.
    private func keepAwake(_ isWorking: Bool) {
        if isWorking, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Dateien aus dem überwachten Ordner hochladen"
            )
        } else if !isWorking, let old = activity {
            ProcessInfo.processInfo.endActivity(old)
            activity = nil
        }
    }
}
