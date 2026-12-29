import Foundation
import PaperlessCore

enum DisplayMode: String {
    case grid
    case list
}

enum ManageSection: String, CaseIterable, Hashable {
    case tags
    case correspondents
    case documentTypes
    case storagePaths
    case customFields
    case savedViews
    case shareLinks

    var title: String {
        switch self {
        case .tags: return "Tags"
        case .correspondents: return "Korrespondenten"
        case .documentTypes: return "Dokumenttypen"
        case .storagePaths: return "Speicherpfade"
        case .customFields: return "Benutzerdefinierte Felder"
        case .savedViews: return "Gespeicherte Ansichten"
        case .shareLinks: return "Freigabelinks"
        }
    }

    /// Short enough for a search field.
    var searchName: String {
        switch self {
        case .customFields: return "Felder"
        case .savedViews: return "Ansichten"
        default: return title
        }
    }

    var taxonomyKind: TaxonomyKind? {
        switch self {
        case .tags: return .tags
        case .correspondents: return .correspondents
        case .documentTypes: return .documentTypes
        case .storagePaths: return .storagePaths
        case .customFields: return .customFields
        case .savedViews, .shareLinks: return nil
        }
    }
}

enum AppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return "Automatisch"
        case .light: return "Hell"
        case .dark: return "Dunkel"
        }
    }
}

enum SidebarDestination: Hashable {
    case dashboard
    case allDocuments
    case inbox
    case savedView(Int)
    case tag(Int)
    case correspondent(Int)
    case documentType(Int)
    case tasks
    case trash
    case manage(ManageSection)
    case studiumCalendar
    case studiumEvents
    case studiumProblems
    case studiumSettings
    case settings

    var isDocumentListDestination: Bool {
        switch self {
        case .allDocuments, .inbox, .savedView, .tag, .correspondent, .documentType:
            return true
        default:
            return false
        }
    }

    /// These load their own data.
    var isStudyPage: Bool {
        switch self {
        case .studiumCalendar, .studiumEvents, .studiumProblems, .studiumSettings: return true
        default: return false
        }
    }
}

enum UploadQueueStatus: Equatable {
    case uploading
    case processing
    case succeeded
    case failed(String)
}

struct UploadQueueItem: Equatable, Identifiable {
    let id: UUID
    let fileName: String
    var progress: Double
    var status: UploadQueueStatus
    var taskId: String?
}

extension Notification.Name {
    /// Posted once per pass of the main run loop. `stateChange` tells what changed.
    static let paperlessStateDidChange = Notification.Name("de.cvl.paperless-mac.stateDidChange")
    static let paperlessAppearanceDidChange = Notification.Name("de.cvl.paperless-mac.appearanceDidChange")
    static let paperlessGlassSettingDidChange = Notification.Name("de.cvl.paperless-mac.glassDidChange")
    static let paperlessMenuBarSettingDidChange = Notification.Name("de.cvl.paperless-mac.menuBarDidChange")
    static let paperlessUnauthorized = Notification.Name("de.cvl.paperless-mac.unauthorized")
    static let paperlessToastDidChange = Notification.Name("de.cvl.paperless-mac.toastDidChange")
    /// Login, logout or change to the demo: nothing shown before may stay.
    static let paperlessSessionDidChange = Notification.Name("de.cvl.paperless-mac.sessionDidChange")
    static let paperlessStudiumDidChange = Notification.Name("de.cvl.paperless-mac.studiumDidChange")
    static let paperlessDocumentFileDidChange = Notification.Name("de.cvl.paperless-mac.documentFileDidChange")
    static let paperlessOfflineDidChange = Notification.Name("de.cvl.paperless-mac.offlineDidChange")
}

extension Notification {
    /// What changed. A notification without details means everything may have changed.
    var stateChange: StateChange {
        (userInfo?[AppState.changeKey] as? StateChange) ?? .all
    }
}

/// The view is saved; `visibilityError` tells why it could not be shown or hidden as chosen.
struct SavedViewSaveResult {
    let view: SavedView
    var visibilityError: String?
}

/// Central application store for documents, filters, taxonomies, uploads, bulk ops,
/// versions, tasks, trash, global search, Studium, and Demo/Live mode.
final class AppState {
    static let changeKey = "change"

    let preferences: AppPreferences
    let tokenStore: TokenStoreProtocol
    private(set) var apiClient: PaperlessAPIClient!
    private(set) var studiumClient: StudiumAPIClient!

    private(set) var session: PaperlessSession? {
        didSet { sessionBox.session = session }
    }
    /// Requests start on several queues, the rest of the state belongs to the main thread.
    private let sessionBox = SessionBox()
    /// The server turned the current login down. Nothing can be saved there until there is a new one.
    private(set) var isSessionExpired = false
    /// Originals that go to the trash once the server is through with their parts. Only this app knows
    /// about it: they stay if it is quit or the account changes before.
    var pendingOriginalDeletions = 0
    private(set) var isDemoMode: Bool = false
    private(set) var demoStore: DemoStore = DemoStore()
    private(set) var studiumDemoStore: StudiumDemoStore = StudiumDemoStore()

    var demoDataset: DemoDataset { demoStore.dataset }

    // Taxonomies, Statistics & Settings
    private(set) var tags: [Tag] = []
    private(set) var correspondents: [Correspondent] = []
    private(set) var documentTypes: [DocumentType] = []
    private(set) var storagePaths: [StoragePath] = []
    private(set) var customFields: [CustomField] = []
    private(set) var savedViews: [SavedView] = []
    /// `nil` until the server has told where the user wants to see which views.
    private(set) var savedViewSettings: SavedViewSettings?
    private var savedViewsLoadError: String?
    private var uiSettingsLoadError: String?
    private var savedViewsGeneration = 0
    private var uiSettingsGeneration = 0
    private(set) var statistics: Statistics?
    private(set) var uiSettings: UiSettings?
    private(set) var inboxCount: Int = 0
    private(set) var displayUsername: String = "Demo-Modus"

    // Tasks & Trash
    private(set) var taskCounts: PaperlessTaskStatusCounts = PaperlessTaskStatusCounts(all: 0, needsAttention: 0, inProgress: 0, completed: 0)
    private(set) var activeTasks: [PaperlessTask] = []
    private(set) var allTasks: [PaperlessTask] = []
    /// All tasks on the server; `allTasks` may hold fewer.
    private(set) var tasksTotalCount: Int = 0
    private(set) var trashedDocuments: [PaperlessDocument] = []
    private(set) var trashedTotalCount: Int = 0
    private(set) var isLoadingTasks: Bool = false
    private(set) var isLoadingTrash: Bool = false

    // Uploads
    private(set) var activeUploads: [UploadQueueItem] = []

    // Inbox of the bell: new versions and merged documents
    private(set) var versionInboxItems: [VersionInboxItem] = [] {
        didSet {
            versionInboxByDocID = Dictionary(uniqueKeysWithValues: versionInboxItems.map { ($0.documentId, $0) })
        }
    }
    private var versionInboxByDocID: [Int: VersionInboxItem] = [:]
    private(set) var isLoadingVersionInbox: Bool = false
    private(set) var versionInboxError: String?

    // Studium
    private(set) var studiumApiState: StudiumApiState = .unknown
    /// Documents with a real problem and events that wait for their number, as on the page itself.
    var studiumProblemCount: Int { studiumDocumentProblemCount + studiumPendingEventCount }
    private(set) var studiumDocumentProblemCount = 0
    private(set) var studiumPendingEventCount = 0
    private(set) var studiumBadgesByDocID: [Int: StudiumAssignmentBadge] = [:]

    // Toast feedback
    private(set) var toastMessage: String?
    private(set) var toastIsError: Bool = false
    /// The action the message tells about, if it can be taken back.
    private(set) var toastStep: Int?
    private var toastClearWorkItem: DispatchWorkItem?

    private var tagByID: [Int: Tag] = [:]
    private var correspondentByID: [Int: Correspondent] = [:]
    private var documentTypeByID: [Int: DocumentType] = [:]
    private var storagePathByID: [Int: StoragePath] = [:]
    private var customFieldByID: [Int: CustomField] = [:]
    private var savedViewByID: [Int: SavedView] = [:]
    private(set) var inboxTags = InboxTags([])
    private(set) lazy var inbox = InboxWork(state: self)
    private(set) lazy var undo = UndoWork(state: self)
    private(set) lazy var documentActions = DocumentActions(state: self)
    private(set) lazy var offline = OfflineSyncService(state: self)

    // Active Navigation & Filters
    private(set) var destination: SidebarDestination = .allDocuments
    private(set) var searchText: String = ""
    private(set) var sortField: SortField = .created
    private(set) var sortReverse: Bool = true
    private(set) var selectedTagIDs: Set<Int> = []
    private(set) var correspondentFilter = QuickFilter()
    private(set) var documentTypeFilter = QuickFilter()
    private(set) var advancedFilter: AdvancedFilterState = AdvancedFilterState()
    private(set) var moreLikeDocumentID: Int?
    var isAdvancedFilterOpen: Bool = false {
        didSet {
            if isAdvancedFilterOpen != oldValue { notifyChange([.layout, .filters]) }
        }
    }

    // Selection / Bulk Mode
    private(set) var isSelectionMode: Bool = false
    private(set) var selectedDocumentIDs: Set<Int> = []
    /// Begun by picking a document, not by „Auswählen“: then it is over with the last one that is taken back.
    private var selectionEndsWhenEmpty = false
    /// The start page has several rows instead of one list. From top to bottom, each document once.
    private var dashboardDocuments: [PaperlessDocument] = []

    // UI Preferences
    var displayMode: DisplayMode {
        didSet {
            guard displayMode != oldValue else { return }
            preferences.displayMode = displayMode.rawValue
            notifyChange(.navigation)
        }
    }

    var appearanceMode: AppearanceMode {
        didSet {
            guard appearanceMode != oldValue else { return }
            preferences.appearance = appearanceMode.rawValue
            NotificationCenter.default.post(name: .paperlessAppearanceDidChange, object: self)
            notifyChange()
        }
    }

    var isGlassEnabled: Bool {
        didSet {
            guard isGlassEnabled != oldValue else { return }
            preferences.glassEnabled = isGlassEnabled
            GlassEnvironment.shared.isWanted = isGlassEnabled
            NotificationCenter.default.post(name: .paperlessGlassSettingDidChange, object: self)
        }
    }

    /// An item at the right of the menu bar. As long as it is there, the app goes on without a window.
    var isMenuBarItemShown: Bool {
        didSet {
            guard isMenuBarItemShown != oldValue else { return }
            preferences.menuBarItemShown = isMenuBarItemShown
            NotificationCenter.default.post(name: .paperlessMenuBarSettingDidChange, object: self)
            notifyChange(.layout)
        }
    }

    /// How long documents are kept locally automatically for offline access.
    var offlineRetention: OfflineRetention {
        get { preferences.offlineRetention }
        set {
            guard newValue != preferences.offlineRetention else { return }
            preferences.offlineRetention = newValue
            offline.retentionDidChange(to: newValue)
            NotificationCenter.default.post(name: .paperlessOfflineDidChange, object: self)
        }
    }

    func isDocumentPinnedOffline(_ documentID: Int) -> Bool {
        offline.isPinned(documentID)
    }

    func isDocumentLocallyAvailable(_ documentID: Int) -> Bool {
        offline.isLocallyAvailable(documentID)
    }

    func setDocumentsPinnedOffline(_ pinned: Bool, documents: [PaperlessDocument]) {
        guard !documents.isEmpty else { return }
        offline.setPinned(pinned, documents: documents)
        if documents.count == 1, let doc = documents.first {
            showToast(
                pinned
                    ? "„\(doc.displayTitle)“ bleibt dauerhaft lokal verfügbar."
                    : "„\(doc.displayTitle)“ wird nicht mehr dauerhaft lokal behalten."
            )
        } else {
            showToast(
                pinned
                    ? "\(documents.count) Dokumente bleiben dauerhaft lokal verfügbar."
                    : "\(documents.count) Dokumente werden nicht mehr dauerhaft lokal behalten."
            )
        }
    }

    func toggleDocumentPinnedOffline(_ document: PaperlessDocument) {
        setDocumentsPinnedOffline(!isDocumentPinnedOffline(document.id), documents: [document])
    }

    func notifyOfflineDidChange(affectsBadges: Bool) {
        NotificationCenter.default.post(name: .paperlessOfflineDidChange, object: self)
        if affectsBadges {
            notifyChange(.badges)
        }
    }

    var isSidebarCollapsed: Bool = false {
        didSet {
            if isSidebarCollapsed != oldValue { notifyChange(.layout) }
        }
    }

    /// D10: a column of its own in wide windows, floating and closed at first in narrow ones.
    private var inspector = InspectorVisibility() {
        didSet {
            if inspector != oldValue { notifyChange(.layout) }
        }
    }

    var isInspectorOpen: Bool {
        get { inspector.isOpen }
        set { inspector.setOpen(newValue) }
    }

    var isInspectorFloating: Bool { inspector.isFloating }

    func setWindowWidth(_ width: CGFloat) {
        inspector.setWindowWidth(width)
    }

    // Documents & Pagination
    private(set) var documents: [PaperlessDocument] = []
    private(set) var groupedDocuments: [DocumentTimeGroup] = []
    private var groupCache = DocumentGroupCache()
    /// Changes with every new list (page, filter, sorting), not when the same list is refreshed.
    private(set) var listIdentity = 0
    private(set) var totalCount: Int = 0
    private var loadedDocuments = LoadedDocuments<ListScope>()
    /// Which list it is. With another filter a page shows another one.
    private struct ListScope: Hashable {
        let destination: SidebarDestination
        let request: DocumentQuery.Request?
    }

    private var listScope: ListScope { ListScope(destination: destination, request: documentQuery?.request) }
    private(set) var currentPage: Int = 1
    private(set) var hasMorePages: Bool = false
    private(set) var isLoading: Bool = false
    private(set) var isLoadingMore: Bool = false
    /// Page 1 is on its way, visibly or not.
    private var isRefreshingList = false
    /// Waits for the answer of the list that is on its way, or of the one that replaces it.
    private var listWaiters: [() -> Void] = []
    /// What a start or a refresh still has to load, see `loadInitialServerData`.
    private var initialLoad: LoadSteps?
    private(set) var errorMessage: String?
    // Why the last attempt to load these lists failed. What was there before stays.
    private(set) var tasksError: String?
    private(set) var trashError: String?

    // Detail View
    private(set) var openDocument: PaperlessDocument? {
        didSet {
            guard let document = openDocument else {
                inspector.documentClosed()
                inbox.documentClosed()
                return
            }
            if document.id != oldValue?.id || document.displayTitle != oldValue?.displayTitle { noteTitle(of: document) }
        }
    }

    private var recentTitles = RecentTitles()

    /// The documents opened last, as on the start page, but without asking the server.
    var recentDocuments: [RecentTitles.Entry] { recentTitles.entries(for: reading.history.recentIDs) }

    /// For the menus with the documents opened last.
    func noteTitle(of document: PaperlessDocument) {
        recentTitles.note(id: document.id, title: document.displayTitle)
        scheduleSnapshotSave()
    }

    // Navigation History (T1)
    private struct NavigationSnapshot: Equatable {
        let destination: SidebarDestination
        let openDocumentID: Int?
        let searchText: String
        let sortField: SortField
        let sortReverse: Bool
        let selectedTagIDs: Set<Int>
        let correspondentFilter: QuickFilter
        let documentTypeFilter: QuickFilter
        let advancedFilter: AdvancedFilterState
        let moreLikeDocumentID: Int?
    }

    private var navigationHistory = NavigationHistory<NavigationSnapshot>()
    private var isRestoringHistory = false

    var canGoBack: Bool { navigationHistory.canGoBack }
    var canGoForward: Bool { navigationHistory.canGoForward }

    private var activeListTask: URLSessionDataTask?
    /// Incremented per list load; late responses of superseded loads are dropped.
    private var listGeneration = 0
    /// Incremented on every login/logout/demo switch; late responses of the previous session are dropped.
    let sessionEpoch = SessionEpoch()
    /// Incremented whenever Studium data may have changed; the Studium page in view then loads again.
    /// An answer to a request from before the change must not be shown any more.
    private(set) var studiumDataVersion = 0
    private var taskPollItem: DispatchWorkItem?
    private var loadMoreRetry = RetryDelay()
    /// The first page of lists shown before, so going back to one has content at once.
    private var listMemory: [SidebarDestination: (documents: [PaperlessDocument], count: Int)] = [:]
    /// Documents whose study badge was already asked for.
    private var badgeRequestedIDs: Set<Int> = []
    private var badgeGeneration = 0
    /// Documents on the dashboard that need not be on the current list.
    private var previewDocumentIDs: Set<Int> = []
    private var previewBadgesItem: DispatchWorkItem?
    private var savedViewCounts = SavedViewCounts()
    private var lastStudiumProblems: [StudiumProblemItem]?
    private let tasksGate = RefreshGate()
    /// The window of the uploads lists the running tasks.
    var isUploadWindowOpen = false {
        didSet { if isUploadWindowOpen, !oldValue { refreshTasks() } }
    }
    private let versionInboxGate = RefreshGate()
    private var isLoadingStudiumSummary = false
    /// The study page in view began to load at the same time as the summary or later.
    private var isStudiumPageUpToDate = false
    /// The summary and the page "Probleme" need the same two lists.
    private var studiumProblemsLoad = SharedLoad<Result<[StudiumProblemItem], PaperlessAPIError>>()
    private var studiumPendingLoad = SharedLoad<Result<[StudiumEvent], PaperlessAPIError>>()
    private var tasksCompletions: [() -> Void] = []
    private var trashGeneration = 0
    private let uploadLimiter = JobLimiter(limit: 2)
    /// Documents turned or read anew by the server; their previews are outdated once it is done.
    private var changingFileIDs: Set<Int> = []
    private var fileChanges = FileChangeLog()
    private lazy var changes = ChangeCoalescer(
        schedule: { work in
            RunLoop.main.perform(inModes: [.common], block: work)
            CFRunLoopWakeUp(CFRunLoopGetMain())
        },
        deliver: { [weak self] change in
            NotificationCenter.default.post(
                name: .paperlessStateDidChange,
                object: self,
                userInfo: [AppState.changeKey: change]
            )
        }
    )
    private let snapshotQueue = DispatchQueue(label: "de.cvl.paperless-mac.snapshot", qos: .utility)
    private let snapshotStore = ServerSnapshotStore(directory: AppState.snapshotDirectory)
    private var snapshotSaveItem: DispatchWorkItem?
    /// First page of all documents in the default order, as it goes into the snapshot.
    private var snapshotDocuments: (documents: [PaperlessDocument], count: Int)?
    private var taskPolling = TaskPollPlan()
    /// Asks the detail editor whether the open document may be left (unsaved changes).
    var confirmLeavingDocument: (() -> Bool)?
    private var searchDebounceItem: DispatchWorkItem?
    private let pageSize = 40
    /// The start page shows six documents.
    private let dashboardPageSize = 12
    private let trashPageSize = 100
    private let taskPageSize = 50
    /// More finished tasks than this are only counted, not listed.
    static let maximumListedTasks = 500
    private let versionReadMarks = VersionReadMarks()
    /// Use `reading`, which looks after the account.
    let readingMemory = ReadingMemory.forApp()

    init(
        preferences: AppPreferences = AppPreferences(),
        tokenStore: TokenStoreProtocol = KeychainTokenStore()
    ) {
        self.preferences = preferences
        self.tokenStore = tokenStore
        self.displayMode = DisplayMode(rawValue: preferences.displayMode) ?? .grid
        self.isGlassEnabled = preferences.glassEnabled
        GlassEnvironment.shared.isWanted = preferences.glassEnabled
        self.appearanceMode = AppearanceMode(rawValue: preferences.appearance) ?? .system
        self.isMenuBarItemShown = preferences.menuBarItemShown

        let unauthorizedHandler: () -> Void = { [weak self, sessionBox] in
            let refused = sessionBox.session
            DispatchQueue.main.async {
                guard let self = self, !self.isDemoMode, self.session == refused else { return }
                self.isSessionExpired = true
                NotificationCenter.default.post(name: .paperlessUnauthorized, object: self)
            }
        }

        self.apiClient = PaperlessAPIClient(
            readOnlyMode: false,
            sessionProvider: { [sessionBox] in sessionBox.session },
            onUnauthorized: unauthorizedHandler
        )

        self.studiumClient = StudiumAPIClient(
            sessionProvider: { [sessionBox] in sessionBox.session },
            onUnauthorized: unauthorizedHandler,
            onApiStateChange: { [weak self] newState in
                DispatchQueue.main.async {
                    guard let self = self, !self.isDemoMode else { return }
                    guard self.studiumApiState != newState else { return }
                    self.studiumApiState = newState
                    // A page that is already open may have left out what the server can do after all.
                    self.studiumDataVersion += 1
                    NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
                    self.notifyChange(.studium)
                }
            }
        )
        DragFileManager.shared.offlineProvider = offline
    }

    // MARK: - Lookup Helpers

    func tag(for id: Int) -> Tag? { tagByID[id] }
    func correspondent(for id: Int) -> Correspondent? { correspondentByID[id] }
    func documentType(for id: Int) -> DocumentType? { documentTypeByID[id] }
    func storagePath(for id: Int) -> StoragePath? { storagePathByID[id] }
    func customField(for id: Int) -> CustomField? { customFieldByID[id] }
    func savedView(for id: Int) -> SavedView? { savedViewByID[id] }

    func correspondentName(for id: Int?) -> String? {
        guard let id = id else { return nil }
        return correspondentByID[id]?.name
    }

    func documentTypeName(for id: Int?) -> String? {
        guard let id = id else { return nil }
        return documentTypeByID[id]?.name
    }

    func storagePathName(for id: Int?) -> String? {
        guard let id = id else { return nil }
        return storagePathByID[id]?.name
    }

    func studiumBadge(for documentId: Int) -> StudiumAssignmentBadge? {
        studiumBadgesByDocID[documentId]
    }

    var studiumModules: [Correspondent] {
        if isDemoMode {
            return studiumDemoStore.demoModules
        }
        return correspondents
    }

    func resolvedNonInboxTags(for document: PaperlessDocument, limit: Int = 5) -> [Tag] {
        var result: [Tag] = []
        for id in document.tags ?? [] {
            if let tag = tagByID[id], tag.isInboxTag != true {
                result.append(tag)
                if result.count == limit { break }
            }
        }
        return result
    }

    func tagNames(for ids: [Int]) -> [String] {
        ids.compactMap { tagByID[$0]?.name }
    }

    /// The demo has no settings of a user; there the views themselves say where they are shown.
    private var savedViewPlaces: SavedViewSettings? {
        savedViewSettings ?? SavedViewSettings(flagsOf: savedViews)
    }

    var sidebarSavedViews: [SavedView] {
        savedViewPlaces?.sidebarViews(from: savedViews) ?? []
    }

    /// Number of documents of a view, if it is known without asking the server for it (N7).
    func documentCount(for view: SavedView) -> Int? {
        isDemoMode ? demoStore.documentCount(for: view) : savedViewCounts.count(for: view)
    }

    /// Grows when documents were changed here; previews of views are outdated then.
    var documentGeneration: Int { savedViewCounts.generation }

    var dashboardSavedViews: [SavedView] {
        savedViewPlaces?.dashboardViews(from: savedViews) ?? []
    }

    func isShownInSidebar(_ view: SavedView) -> Bool {
        savedViewPlaces?.sidebarVisibleIDs.contains(view.id) ?? false
    }

    func isShownOnDashboard(_ view: SavedView) -> Bool {
        savedViewPlaces?.dashboardVisibleIDs.contains(view.id) ?? false
    }

    /// `false` while nobody has told yet where the views are shown.
    var knowsSavedViewPlaces: Bool { savedViewPlaces != nil }

    /// Nothing to show yet, but nothing went wrong either.
    var isLoadingSavedViews: Bool {
        !isDemoMode && session != nil && savedViewsError == nil && savedViewSettings == nil
    }

    /// Why the saved views, or the places where they are shown, could not be loaded.
    var savedViewsError: String? { savedViewsLoadError ?? uiSettingsLoadError }

    var unreadVersionInboxCount: Int {
        versionInboxItems.filter { $0.unread }.count
    }

    /// O(1) version badge summary for document cards and list rows (R7).
    func versionBadge(for document: PaperlessDocument) -> DocumentVersionBadge? {
        let docVersions = document.versions
        let inboxItem = versionInboxByDocID[document.id]
        let count = max(docVersions?.count ?? 0, inboxItem?.versionCount ?? 0)
        guard count > 1 else { return nil }
        let latestLabel: String?
        if let inboxLabel = inboxItem?.latestVersionLabel {
            latestLabel = inboxLabel
        } else if let versions = docVersions, !versions.isEmpty {
            latestLabel = versions.max { ($0.added ?? "") < ($1.added ?? "") }?.versionLabel
        } else {
            latestLabel = nil
        }
        return DocumentVersionBadge(
            count: count,
            hasUnread: inboxItem?.unread ?? false,
            latestLabel: latestLabel
        )
    }

    var activeUploadCount: Int {
        activeUploads.filter {
            switch $0.status {
            case .uploading, .processing: return true
            case .succeeded, .failed: return false
            }
        }.count
    }

    /// New versions sent from the main window. The PDF windows look after theirs.
    private var runningVersionUploads = 0
    /// What would be missing on the server if the app ended now.
    var unfinishedUploadCount: Int { activeUploadCount + runningVersionUploads }

    var pageTitle: String {
        switch destination {
        case .dashboard:
            return "Startseite"
        case .allDocuments:
            return "Alle Dokumente"
        case .inbox:
            return "Posteingang"
        case .savedView(let id):
            return savedViewByID[id]?.name ?? "Gespeicherte Ansicht"
        case .tag(let id):
            return tagByID[id]?.name ?? "Tag"
        case .correspondent(let id):
            return correspondentByID[id]?.name ?? "Korrespondent"
        case .documentType(let id):
            return documentTypeByID[id]?.name ?? "Dokumenttyp"
        case .tasks:
            return "Aufgaben"
        case .trash:
            return "Papierkorb"
        case .manage(let section):
            return section.title
        case .studiumCalendar:
            return "Studium · Kalender"
        case .studiumEvents:
            return "Studium · Termine"
        case .studiumProblems:
            return "Studium · Probleme"
        case .studiumSettings:
            return "Studium · Einstellungen"
        case .settings:
            return "Einstellungen"
        }
    }

    var isServerAdmin: Bool {
        guard let user = uiSettings?.user else { return true }
        return user.isSuperuser == true || user.isStaff == true
    }

    /// `codename` without app prefix, e.g. `view_workflow`. Unknown rights count as granted; the server decides.
    func hasPermission(_ codename: String) -> Bool {
        guard let settings = uiSettings, settings.user.isSuperuser != true else { return true }
        return settings.permissions.contains { $0 == codename || $0.hasSuffix("." + codename) }
    }

    /// Whose documents several can be moved to the trash of at once; nothing if there is no limit.
    var deletingUserID: Int? {
        guard !isDemoMode, let user = uiSettings?.user, user.isSuperuser != true else { return nil }
        return user.id
    }

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !selectedTagIDs.isEmpty
            || !correspondentFilter.isEmpty
            || !documentTypeFilter.isEmpty
            || !advancedFilter.isEmpty
            || moreLikeDocumentID != nil
    }

    var currentDocumentIndex: Int? {
        guard let open = openDocument else { return nil }
        return documents.firstIndex(where: { $0.id == open.id })
    }

    var canNavigatePreviousDocument: Bool {
        guard let idx = currentDocumentIndex else { return false }
        return idx > 0
    }

    var canNavigateNextDocument: Bool {
        guard let idx = currentDocumentIndex else { return false }
        return idx + 1 < documents.count
    }

    // MARK: - Toast Notifications

    func showToast(_ message: String, isError: Bool = false) {
        let step = !isError && Thread.isMainThread ? undo.takeOffer() : nil
        DispatchQueue.main.async {
            self.toastMessage = message
            self.toastIsError = isError
            self.toastStep = step.flatMap { self.undo.canTakeBack($0) ? $0 : nil }
            NotificationCenter.default.post(name: .paperlessToastDidChange, object: self)
            // What went wrong takes longer to read, and nobody waits for it. A button takes its time as well.
            self.clearToast(after: isError || self.toastStep != nil ? 8 : 3.5)
        }
    }

    private func clearToast(after delay: TimeInterval) {
        toastClearWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.toastStep != nil, ToastBannerView.isAnyInUse { return self.clearToast(after: 1) }
            self.dismissToast()
        }
        toastClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func dismissToast() {
        toastClearWorkItem?.cancel()
        toastMessage = nil
        toastStep = nil
        NotificationCenter.default.post(name: .paperlessToastDidChange, object: self)
    }

    /// The button in the message.
    func undoToastStep() {
        if let step = toastStep { undo.takeBack(step) }
    }

    // MARK: - Session & Mode Switching

    func restoreSavedSessionIfAvailable() -> Bool {
        let serverURL = preferences.serverURL
        guard let token = tokenStore.loadToken(forServer: serverURL), !token.isEmpty else {
            return false
        }
        let savedSession = PaperlessSession(serverURL: serverURL, token: token, username: preferences.username)
        activateLiveSession(savedSession)
        return true
    }

    func activateLiveSession(_ newSession: PaperlessSession) {
        activeListTask?.cancel()
        studiumClient.resetApiState()
        clearLoadedData()
        isDemoMode = false
        session = newSession
        DragFileManager.shared.setCacheNamespace(newSession.serverURL)
        ThumbnailCache.shared.setServer(newSession.serverURL)
        if let user = newSession.username, !user.isEmpty {
            preferences.rememberAccount(serverURL: newSession.serverURL, username: user)
            displayUsername = preferences.displayName ?? user
        } else {
            preferences.serverURL = newSession.serverURL
            displayUsername = "Angemeldet"
        }
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        studiumApiState = .unknown
        studiumDocumentProblemCount = 0
        studiumPendingEventCount = 0
        studiumBadgesByDocID = [:]
        activeUploads = []
        resetFiltersInternal()
        destination = .allDocuments
        errorMessage = nil
        resetNavigationHistory()
        ThumbnailCache.shared.clearMemoryCache()
        isLoading = true
        notifyChange()
        offline.activateLive(session: snapshotSession ?? newSession)
        loadSnapshot()
        loadInitialServerData()
    }

    /// The same account signs in once more, for example because its login has expired: everything open
    /// and typed stays as it is. Returns `false` if this is another account or nobody can tell.
    func renewSession(_ newSession: PaperlessSession) -> Bool {
        guard !isDemoMode, let current = session,
              current.isRenewed(by: newSession, username: uiSettings?.user.username) else { return false }
        session = newSession
        isSessionExpired = false
        refreshAll()
        return true
    }

    func activateDemoMode(dataset: DemoDataset? = nil) {
        activeListTask?.cancel()
        studiumClient.resetApiState()
        clearLoadedData()
        isDemoMode = true
        session = nil
        DragFileManager.shared.setCacheNamespace("demo")
        DemoPDFGenerator.shared.clearCustomData()
        ThumbnailCache.shared.setServer(nil)
        demoStore = dataset.map { DemoStore(seed: $0) } ?? DemoStore()
        studiumDemoStore = StudiumDemoStore()
        displayUsername = "Demo-Ansicht"
        syncFromDemoStore()
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        activeUploads = []
        resetFiltersInternal()
        destination = .allDocuments
        errorMessage = nil
        resetNavigationHistory()
        reloadDocuments()
        offline.activateDemo()
        refreshVersionInbox()
        refreshStudiumSummary(dataChanged: true)
    }

    func logout() {
        offline.clearCurrentAccount()
        if let current = session {
            tokenStore.deleteToken(forServer: current.serverURL)
        }
        activeListTask?.cancel()
        studiumClient.resetApiState()
        clearLoadedData()
        forgetReading()
        isDemoMode = false
        session = nil
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        errorMessage = nil
        navigationHistory.reset()
        DragFileManager.shared.setCacheNamespace("")
        DragFileManager.shared.clearCache()
        DemoPDFGenerator.shared.clearCustomData()
        ThumbnailCache.shared.clearAll()
        URLCache.shared.removeAllCachedResponses()
        removeSnapshots()
        notifyChange()
    }

    /// Drops everything loaded for the previous session so no data leaks into the next one.
    private func clearLoadedData() {
        sessionEpoch.advance()
        // Whoever leaves was told that they end.
        apiClient?.cancelUploads()
        offline.cancelSync()
        initialLoad = nil
        listWaiters = []
        inbox.reset()
        undo.reset()
        if toastStep != nil { dismissToast() }
        isRefreshingList = false
        isSessionExpired = false
        pendingOriginalDeletions = 0
        listGeneration += 1
        trashGeneration += 1
        listIdentity += 1
        tasksGate.reset()
        versionInboxGate.reset()
        isLoadingStudiumSummary = false
        isStudiumPageUpToDate = false
        studiumProblemsLoad = SharedLoad()
        studiumPendingLoad = SharedLoad()
        tasksCompletions = []
        isLoadingTasks = false
        isLoadingTrash = false
        isLoadingVersionInbox = false
        versionInboxError = nil
        tasksError = nil
        trashError = nil
        listMemory = [:]
        dashboardDocuments = []
        forgetStudiumBadges()
        previewDocumentIDs = []
        previewBadgesItem?.cancel()
        previewBadgesItem = nil
        savedViewCounts.removeAll()
        lastStudiumProblems = nil
        changingFileIDs = []
        fileChanges = FileChangeLog()
        loadMoreRetry.reset()
        snapshotSaveItem?.cancel()
        snapshotSaveItem = nil
        snapshotDocuments = nil
        taskPollItem?.cancel()
        taskPollItem = nil
        taskPolling.stop()
        loadedDocuments.removeAll()
        showDocuments([], count: 0)
        hasMorePages = false
        isLoading = false
        isLoadingMore = false
        tags = []
        correspondents = []
        documentTypes = []
        storagePaths = []
        customFields = []
        savedViews = []
        savedViewSettings = nil
        savedViewsLoadError = nil
        uiSettingsLoadError = nil
        savedViewsGeneration += 1
        uiSettingsGeneration += 1
        statistics = nil
        uiSettings = nil
        inboxCount = 0
        recentTitles = RecentTitles()
        taskCounts = PaperlessTaskStatusCounts(all: 0, needsAttention: 0, inProgress: 0, completed: 0)
        activeTasks = []
        allTasks = []
        tasksTotalCount = 0
        trashedDocuments = []
        trashedTotalCount = 0
        versionInboxItems = []
        studiumDocumentProblemCount = 0
        studiumPendingEventCount = 0
        studiumBadgesByDocID = [:]
        rebuildLookupTables()
        NotificationCenter.default.post(name: .paperlessSessionDidChange, object: self)
        // Whatever is still open belongs to the former account.
        readingMemory.select(.nobody)
    }

    private func syncFromDemoStore() {
        let lookupsChanged = [
            assign(\.tags, demoStore.tags),
            assign(\.correspondents, demoStore.correspondents),
            assign(\.documentTypes, demoStore.documentTypes),
            assign(\.storagePaths, demoStore.storagePaths),
            assign(\.customFields, demoStore.customFields),
            assign(\.savedViews, demoStore.savedViews)
        ].contains(true)
        if lookupsChanged { rebuildLookupTables() }
        statistics = demoStore.statistics()
        uiSettings = demoStore.uiSettings
        inboxCount = statistics?.documentsInbox ?? 0
        trashedDocuments = demoStore.trashedDocuments
        trashedTotalCount = trashedDocuments.count
        allTasks = demoStore.tasks
        tasksTotalCount = allTasks.count
        activeTasks = allTasks.filter { $0.status == .pending || $0.status == .started }
        taskCounts = demoStore.taskStatusCounts()
        studiumApiState = studiumDemoStore.apiState
    }

    /// Sets a value only if it differs and tells whether it did.
    @discardableResult
    private func assign<Value: Equatable>(_ path: ReferenceWritableKeyPath<AppState, Value>, _ value: Value) -> Bool {
        guard self[keyPath: path] != value else { return false }
        self[keyPath: path] = value
        return true
    }

    private func showDocuments(_ list: [PaperlessDocument], count: Int) {
        loadedDocuments.show(list, count: count, in: listScope)
        showLoadedDocuments()
    }

    /// The only place where the document list and its groups change.
    private func showLoadedDocuments() {
        documents = loadedDocuments.documents
        totalCount = loadedDocuments.count
        groupedDocuments = groupCache.grouped(documents: documents, sortField: sortField.rawValue)
    }

    // MARK: - Local Snapshot

    private static var snapshotDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return caches
            .appendingPathComponent("de.cvl.paperless-mac", isDirectory: true)
            .appendingPathComponent("Snapshots", isDirectory: true)
    }

    /// The name shown for the user is what the next start knows about them.
    private var snapshotSession: PaperlessSession? {
        guard let session = session else { return nil }
        return PaperlessSession(
            serverURL: session.serverURL,
            token: session.token,
            username: preferences.username ?? session.username
        )
    }

    /// Shows the last known state until the server has answered.
    private func loadSnapshot() {
        guard let owner = snapshotSession else { return }
        let epoch = sessionEpoch.current
        let store = snapshotStore
        snapshotQueue.async { [weak self] in
            guard let snapshot = store.load(for: owner) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return }
                self.applySnapshot(snapshot)
            }
        }
    }

    /// Fills only what the server has not delivered yet.
    private func applySnapshot(_ snapshot: ServerSnapshot) {
        if tags.isEmpty { tags = snapshot.tags }
        if correspondents.isEmpty { correspondents = snapshot.correspondents }
        if documentTypes.isEmpty { documentTypes = snapshot.documentTypes }
        if storagePaths.isEmpty { storagePaths = snapshot.storagePaths }
        if customFields.isEmpty { customFields = snapshot.customFields }
        if savedViews.isEmpty { savedViews = snapshot.savedViews }
        if savedViewSettings == nil { savedViewSettings = snapshot.savedViewSettings }
        if statistics == nil, let known = snapshot.statistics {
            statistics = known
            inboxCount = known.documentsInbox ?? 0
        }
        if let earlier = snapshot.recentTitles { recentTitles.add(earlier: earlier) }
        if documents.isEmpty, isLoading, destination == .allDocuments, !hasActiveFilters, hasDefaultSorting {
            showDocuments(snapshot.documents, count: snapshot.documentCount)
        }
        rebuildLookupTables()
        notifyChange()
    }

    private var hasDefaultSorting: Bool { sortField == .created && sortReverse }

    /// Writes the current state a little later, so a burst of answers is written once.
    private func scheduleSnapshotSave() {
        guard !isDemoMode, session != nil else { return }
        snapshotSaveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let owner = self.snapshotSession, let list = self.snapshotDocuments else { return }
            var titles = self.recentTitles
            titles.keep(only: Array(self.reading.history.recentIDs.prefix(Self.recentRequestLimit)))
            let content = (
                self.tags, self.correspondents, self.documentTypes, self.storagePaths,
                self.customFields, self.savedViews, self.savedViewSettings, self.statistics, titles
            )
            let store = self.snapshotStore
            self.snapshotQueue.async {
                let snapshot = ServerSnapshot(
                    documents: list.documents,
                    documentCount: list.count,
                    tags: content.0,
                    correspondents: content.1,
                    documentTypes: content.2,
                    storagePaths: content.3,
                    customFields: content.4,
                    savedViews: content.5,
                    savedViewSettings: content.6,
                    statistics: content.7,
                    recentTitles: content.8
                )
                try? store.save(snapshot, for: owner)
            }
        }
        snapshotSaveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: item)
    }

    /// Runs on the queue that also writes, so a write in progress cannot survive the removal.
    func removeSnapshots() {
        snapshotSaveItem?.cancel()
        snapshotSaveItem = nil
        let store = snapshotStore
        snapshotQueue.async { store.removeAll() }
    }

    /// Bytes on disk; call off the main thread.
    func snapshotDiskUsage() -> Int64 {
        FileManager.default.totalFileSize(in: AppState.snapshotDirectory)
    }

    // MARK: - Session-Bound Answers

    /// Hands an answer over on the main thread. Answers that arrive after a login, logout or
    /// server change belong to another account: nothing is stored and the caller sees a
    /// cancelled request.
    func deliver<Value>(
        to completion: @escaping (Result<Value, PaperlessAPIError>) -> Void,
        onSuccess: ((AppState, Value) -> Void)? = nil
    ) -> (Result<Value, PaperlessAPIError>) -> Void {
        let epoch = sessionEpoch.current
        return { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else {
                    completion(.failure(.cancelled))
                    return
                }
                if case .success(let value) = result { onSuccess?(self, value) }
                completion(result)
            }
        }
    }

    /// Like `deliver`, for answers nobody else waits for.
    private func receive<Value>(
        _ handler: @escaping (AppState, Result<Value, PaperlessAPIError>) -> Void
    ) -> (Result<Value, PaperlessAPIError>) -> Void {
        let epoch = sessionEpoch.current
        return { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return }
                handler(self, result)
            }
        }
    }

    // MARK: - Navigation & Filter Mutations

    func selectDestination(_ newDestination: SidebarDestination) {
        guard mayLeaveDocument() else { return }
        // Dashboard and saved views bring their own sorting; don't leak it into other lists.
        switch destination {
        case .dashboard, .savedView:
            sortField = .created
            sortReverse = true
        default:
            break
        }
        if newDestination == .dashboard {
            sortField = .added
            sortReverse = true
        }
        let isOtherPage = destination != newDestination || openDocument != nil
        destination = newDestination
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        resetFiltersInternal()
        errorMessage = nil

        if case .savedView(let viewId) = newDestination, let view = savedViewByID[viewId] {
            (sortField, sortReverse) = Self.sorting(of: view)
        }

        switch newDestination {
        case .dashboard:
            showRememberedDocuments()
            reloadDocuments()
            refreshShownTasks()
        case .tasks:
            refreshTasks()
            notifyChange()
        case .trash:
            refreshTrash()
            notifyChange()
        case .manage, .settings:
            notifyChange()
        case .studiumCalendar, .studiumEvents, .studiumProblems, .studiumSettings:
            refreshStudiumSummary(opensPage: isOtherPage)
            notifyChange()
        default:
            showRememberedDocuments()
            reloadDocuments()
        }
        recordNavigationHistory()
    }

    private static func sorting(of view: SavedView) -> (SortField, Bool) {
        (view.sortField.flatMap { SortField(rawValue: $0) } ?? .created, view.sortReverse)
    }

    /// Documents of the page left behind must not stand under the new title.
    private func showRememberedDocuments() {
        guard !isDemoMode else { return }
        let known = listMemory[destination]
        showDocuments(known?.documents ?? [], count: known?.count ?? 0)
        hasMorePages = false
    }

    func setSearchText(_ text: String, immediate: Bool = false) {
        searchDebounceItem?.cancel()
        searchText = text
        leaveSimilarDocumentsIfSearching()
        if immediate {
            recordNavigationHistory()
            reloadDocuments()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.recordNavigationHistory()
            self?.reloadDocuments()
        }
        searchDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: item)
    }

    func selectSort(_ field: SortField) {
        sort(by: field, descending: sortField == field ? !sortReverse : field.defaultDescending)
    }

    func sort(by field: SortField, descending: Bool) {
        guard field != sortField || descending != sortReverse else { return }
        sortField = field
        sortReverse = descending
        recordNavigationHistory()
        reloadDocuments()
    }

    func clearDocumentTypeFilters() {
        documentTypeFilter.clear()
        recordNavigationHistory()
        reloadDocuments()
    }

    /// `exclude` leaves the type out right away; a plain click follows the rules of `QuickFilter`.
    func toggleDocumentType(_ id: Int, exclude: Bool = false) {
        if exclude { documentTypeFilter.toggleExclusion(of: id) } else { documentTypeFilter.click(id) }
        recordNavigationHistory()
        reloadDocuments()
    }

    func clearCorrespondentFilters() {
        correspondentFilter.clear()
        recordNavigationHistory()
        reloadDocuments()
    }

    func toggleCorrespondent(_ id: Int, exclude: Bool = false) {
        if exclude { correspondentFilter.toggleExclusion(of: id) } else { correspondentFilter.click(id) }
        recordNavigationHistory()
        reloadDocuments()
    }

    /// - Parameter searchText: Text for a new kind of search, if it changes along with it.
    func updateAdvancedFilter(_ filter: AdvancedFilterState, searchText newText: String? = nil) {
        guard filter != advancedFilter || (newText ?? searchText) != searchText else { return }
        advancedFilter = filter
        if let text = newText {
            searchDebounceItem?.cancel()
            searchText = text
        }
        leaveSimilarDocumentsIfSearching()
        recordNavigationHistory()
        reloadDocuments()
    }

    /// The server cannot search for a text in similar documents. The text typed last counts.
    private func leaveSimilarDocumentsIfSearching() {
        guard !isDemoMode, moreLikeDocumentID != nil,
              let rule = advancedFilter.searchKind.rule(for: searchText), rule.ruleType != FilterRuleID.mimeType else { return }
        moreLikeDocumentID = nil
    }

    private func mayLeaveDocument() -> Bool {
        guard openDocument != nil else { return true }
        return confirmLeavingDocument?() ?? true
    }

    func showSimilarDocuments(to documentId: Int) {
        guard mayLeaveDocument() else { return }
        openDocument = nil
        destination = .allDocuments
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        resetFiltersInternal()
        moreLikeDocumentID = documentId
        recordNavigationHistory()
        reloadDocuments()
    }

    func clearMoreLikeFilter() {
        moreLikeDocumentID = nil
        recordNavigationHistory()
        reloadDocuments()
    }

    func resetFilters() {
        resetFiltersInternal()
        recordNavigationHistory()
        reloadDocuments()
    }

    /// Snapshot of currently active filter rules (for "Ansicht speichern").
    func currentFilterRules() -> [FilterRule] {
        if !isDemoMode, let rules = documentQuery?.filterRules { return rules }
        var rules: [FilterRule] = []
        switch destination {
        case .inbox:
            rules.append(FilterRule(ruleType: FilterRuleID.isInInbox, value: "true"))
        case .savedView(let id):
            if let sv = savedViewByID[id] {
                rules.append(contentsOf: sv.filterRules)
            }
        case .tag(let id):
            rules.append(FilterRule(ruleType: FilterRuleID.hasTagsAll, value: String(id)))
        case .correspondent(let id):
            rules.append(FilterRule(ruleType: FilterRuleID.hasCorrespondentAny, value: String(id)))
        case .documentType(let id):
            rules.append(FilterRule(ruleType: FilterRuleID.hasDocumentTypeAny, value: String(id)))
        default:
            break
        }
        for id in selectedTagIDs.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasTagsAll, value: String(id)))
        }
        for id in correspondentFilter.selected.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasCorrespondentAny, value: String(id)))
        }
        for id in correspondentFilter.excluded.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.doesNotHaveCorrespondent, value: String(id)))
        }
        for id in documentTypeFilter.selected.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasDocumentTypeAny, value: String(id)))
        }
        for id in documentTypeFilter.excluded.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.doesNotHaveDocumentType, value: String(id)))
        }
        rules.append(contentsOf: advancedFilter.toFilterRules())
        if let rule = advancedFilter.searchKind.rule(for: searchText) { rules.append(rule) }
        if let moreLike = moreLikeDocumentID {
            rules.append(FilterRule(ruleType: FilterRuleID.fulltextMoreLike, value: String(moreLike)))
        }
        return rules
    }

    // MARK: - Selection / Bulk Mode

    func toggleSelectionMode() {
        setSelectionMode(!isSelectionMode)
    }

    func setSelectionMode(_ enabled: Bool) {
        selectionEndsWhenEmpty = false
        guard enabled != isSelectionMode || (!enabled && !selectedDocumentIDs.isEmpty) else { return }
        isSelectionMode = enabled
        if !enabled {
            selectedDocumentIDs.removeAll()
        }
        notifyChange(.selection)
    }

    func toggleDocumentSelection(_ id: Int) {
        beginSelection()
        if selectedDocumentIDs.contains(id) {
            selectedDocumentIDs.remove(id)
        } else {
            selectedDocumentIDs.insert(id)
        }
        endSelectionIfEmpty()
        notifyChange(.selection)
    }

    func selectAllLoadedDocuments() {
        beginSelection()
        selectedDocumentIDs = Set(documentsOnPage.map { $0.id })
        endSelectionIfEmpty()
        notifyChange(.selection)
    }

    private func beginSelection() {
        guard !isSelectionMode else { return }
        isSelectionMode = true
        selectionEndsWhenEmpty = true
    }

    private func endSelectionIfEmpty() {
        if selectionEndsWhenEmpty, selectedDocumentIDs.isEmpty { isSelectionMode = false }
    }

    /// What can be picked on the page that is open.
    var documentsOnPage: [PaperlessDocument] { destination == .dashboard ? dashboardDocuments : documents }

    /// Told by the start page: only what it shows can be picked there.
    func setDashboardDocuments(_ shown: [PaperlessDocument]) {
        guard shown != dashboardDocuments else { return }
        dashboardDocuments = shown
        guard destination == .dashboard, !selectedDocumentIDs.isEmpty else { return }
        let former = selectedDocumentIDs
        pruneSelection()
        if selectedDocumentIDs != former { notifyChange(.selection) }
    }

    func clearDocumentSelection() {
        selectedDocumentIDs.removeAll()
        notifyChange(.selection)
    }

    // MARK: - Detail Navigation

    func openDocumentDetail(_ document: PaperlessDocument) {
        // List entries carry truncated content and must not replace the fully loaded open document.
        if openDocument?.id == document.id { return }
        guard mayLeaveDocument() else { return }
        openDocument = document
        recordNavigationHistory()
        notifyChange(.openDocument)
    }

    /// Only the document asked for last is opened.
    private var detailRequest = 0

    func openDocumentDetail(byID id: Int) {
        if let existing = documents.first(where: { $0.id == id }) {
            openDocumentDetail(existing)
            return
        }
        detailRequest += 1
        let request = detailRequest
        let origin = (page: destination, documentID: openDocument?.id)
        fetchFullDocument(id: id) { [weak self] result in
            // Whoever has gone elsewhere in the meantime must not be pulled away from there.
            guard let self = self, request == self.detailRequest,
                  self.destination == origin.page, self.openDocument?.id == origin.documentID else { return }
            switch result {
            case .success(let doc): self.openDocumentDetail(doc)
            case .failure(let error):
                if case .http(status: 404, message: _) = error { self.reading.removeFromList([id]) }
                self.showToast(error.userMessage, isError: true)
            }
        }
    }

    func closeDocumentDetail() {
        guard openDocument != nil, mayLeaveDocument() else { return }
        openDocument = nil
        recordNavigationHistory()
        notifyChange(.openDocument)
    }

    func openPreviousDocument() {
        guard let idx = currentDocumentIndex, idx > 0, mayLeaveDocument() else { return }
        openDocument = documents[idx - 1]
        recordNavigationHistory()
        notifyChange(.openDocument)
    }

    func openNextDocument() {
        guard let idx = currentDocumentIndex, idx + 1 < documents.count, mayLeaveDocument() else { return }
        openDocument = documents[idx + 1]
        recordNavigationHistory()
        notifyChange(.openDocument)
    }

    // MARK: - History Navigation (T1)

    func goBack() {
        guard navigationHistory.canGoBack, mayLeaveDocument() else { return }
        guard let target = navigationHistory.goBack() else { return }
        applyHistorySnapshot(target)
    }

    func goForward() {
        guard navigationHistory.canGoForward, mayLeaveDocument() else { return }
        guard let target = navigationHistory.goForward() else { return }
        applyHistorySnapshot(target)
    }

    private func currentNavigationSnapshot() -> NavigationSnapshot {
        NavigationSnapshot(
            destination: destination,
            openDocumentID: openDocument?.id,
            searchText: searchText,
            sortField: sortField,
            sortReverse: sortReverse,
            selectedTagIDs: selectedTagIDs,
            correspondentFilter: correspondentFilter,
            documentTypeFilter: documentTypeFilter,
            advancedFilter: advancedFilter,
            moreLikeDocumentID: moreLikeDocumentID
        )
    }

    private func recordNavigationHistory() {
        guard !isRestoringHistory else { return }
        navigationHistory.push(currentNavigationSnapshot())
    }

    private func resetNavigationHistory() {
        navigationHistory.reset(to: currentNavigationSnapshot())
    }

    private func applyHistorySnapshot(_ snap: NavigationSnapshot) {
        isRestoringHistory = true
        defer { isRestoringHistory = false }

        let isOtherPage = destination != snap.destination
        let listChanged = isOtherPage
            || searchText != snap.searchText
            || sortField != snap.sortField
            || sortReverse != snap.sortReverse
            || selectedTagIDs != snap.selectedTagIDs
            || correspondentFilter != snap.correspondentFilter
            || documentTypeFilter != snap.documentTypeFilter
            || advancedFilter != snap.advancedFilter
            || moreLikeDocumentID != snap.moreLikeDocumentID

        searchDebounceItem?.cancel()
        destination = snap.destination
        searchText = snap.searchText
        sortField = snap.sortField
        sortReverse = snap.sortReverse
        selectedTagIDs = snap.selectedTagIDs
        correspondentFilter = snap.correspondentFilter
        documentTypeFilter = snap.documentTypeFilter
        advancedFilter = snap.advancedFilter
        moreLikeDocumentID = snap.moreLikeDocumentID
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        errorMessage = nil

        if let docID = snap.openDocumentID {
            if openDocument?.id != docID {
                if let existing = documents.first(where: { $0.id == docID }) {
                    openDocument = existing
                } else if isDemoMode, let existing = demoStore.dataset.documents.first(where: { $0.id == docID }) {
                    openDocument = existing
                } else {
                    openDocument = nil
                    fetchFullDocument(id: docID) { [weak self] result in
                        guard let self = self else { return }
                        if case .success(let doc) = result, self.navigationHistory.current?.openDocumentID == docID {
                            self.openDocument = doc
                            self.notifyChange(.openDocument)
                        }
                    }
                }
            }
        } else {
            openDocument = nil
        }

        if listChanged {
            switch destination {
            case .dashboard:
                showRememberedDocuments()
                reloadDocuments()
                refreshShownTasks()
            case .tasks:
                refreshTasks()
            case .trash:
                refreshTrash()
            case .manage, .settings:
                break
            case .studiumCalendar, .studiumEvents, .studiumProblems, .studiumSettings:
                refreshStudiumSummary(opensPage: isOtherPage)
            default:
                showRememberedDocuments()
                reloadDocuments()
            }
        }
        notifyChange()
    }

    /// For demo screenshots only: shows fictional upload progress in the top bar (T7).
    func setDemoUploads(_ items: [UploadQueueItem]) {
        guard isDemoMode else { return }
        activeUploads = items
        notifyChange(.uploads)
    }

    func refreshAll() {
        if isDemoMode {
            reloadDocuments()
            refreshVersionInbox()
            refreshStudiumSummary(dataChanged: true)
        } else {
            forgetStudiumBadges()
            loadInitialServerData(isRefresh: true)
        }
    }

    /// After a longer absence. One small question comes first: without an answer nothing on screen
    /// changes, nobody hears of it, and `completion` gets false.
    func refreshAfterReturn(completion: @escaping (Bool) -> Void) {
        guard !isDemoMode, !isSessionExpired, session != nil else {
            completion(true)
            return
        }
        apiClient.fetchStatistics(completion: deliver(to: { result in
            if case .failure(let error) = result, error.isTemporary { return completion(false) }
            completion(true)
        }, onSuccess: { state, statistics in
            state.savedViewCounts.documentsDidChange()
            state.show(statistics)
            state.loadInitialServerData(isRefresh: true, isSilent: true)
        }))
    }

    // MARK: - Menu Bar

    /// Only the numbers, whatever is on screen stays as it is. `completion` gets false without an answer.
    func refreshCounters(completion: @escaping (Bool) -> Void) {
        guard !isDemoMode, !isSessionExpired, session != nil else { return completion(true) }
        apiClient.fetchStatistics(completion: deliver(to: { result in
            if case .success = result { completion(true) } else { completion(false) }
        }, onSuccess: { state, statistics in
            state.show(statistics)
            state.loadTaskCounts(answered: {})
        }))
    }

    /// The newest documents in the inbox.
    func fetchInboxDocuments(limit: Int, completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            let documents = demoStore.filterDocuments(inboxOnly: true, sortField: SortField.added.rawValue, sortReverse: true)
            DispatchQueue.main.async { completion(.success(Array(documents.prefix(limit)))) }
            return
        }
        guard session != nil, case .parameters(let query) = DocumentQuery(page: .inbox).request else {
            DispatchQueue.main.async { completion(.success([])) }
            return
        }
        _ = apiClient.fetchDocuments(
            page: 1,
            pageSize: limit,
            ordering: FilterRules.orderingParam(sortField: SortField.added.rawValue, sortReverse: true),
            extraQuery: query,
            fields: .list,
            completion: deliver(to: { result in completion(result.map { $0.results }) })
        )
    }

    // MARK: - Initial & Paginated Data Loading

    /// The page in view comes first and has the server to itself; the rest begins with its answer, and at
    /// the latest after a few seconds. What only marks documents or fills a menu is last.
    /// - Parameter isSilent: After a longer absence. The statistics are there already.
    private func loadInitialServerData(isRefresh: Bool = false, isSilent: Bool = false) {
        guard !isDemoMode, session != nil else { return }
        let isStudyPage = destination.isStudyPage
        var isLoadingViews = false

        let page: LoadSteps.Load = { [weak self] answered in
            guard let self = self else { return }
            if isSilent { self.refreshOpenDocument() }
            if case .savedView(let id) = self.destination {
                isLoadingViews = true
                // Its rules may have changed. Without them there is nothing to ask for.
                guard self.savedViewByID[id] != nil else {
                    return self.reloadSavedViews { [weak self] in self?.afterList(answered) }
                }
                self.reloadSavedViews()
            }
            if isSilent {
                if !self.isLoading { self.refreshDocuments(isSilent: true) }
            } else if self.documents.isEmpty {
                self.reloadDocuments()
            } else {
                self.refreshDocuments()
            }
            if self.destination == .tasks { self.refreshTasks() }
            if isStudyPage { self.refreshStudiumSummary(dataChanged: isRefresh) }
            self.afterList(answered)
        }
        var overview: [LoadSteps.Load] = [
            { [weak self] in self?.reloadTaxonomies(answered: $0) },
            { [weak self] in isLoadingViews ? $0() : self?.reloadSavedViews(answered: $0) },
            { [weak self] in self?.loadUiSettings(answered: $0) },
            { [weak self] in self?.loadTaskCounts(answered: $0) }
        ]
        if !isSilent { overview.append { [weak self] in self?.refreshStatistics(answered: $0) } }
        let marks: LoadSteps.Load = { [weak self] answered in
            self?.refreshVersionInbox()
            if isStudyPage {
                self?.loadStudiumBadgesForCurrentDocuments()
            } else {
                self?.refreshStudiumSummary(dataChanged: isRefresh)
            }
            self?.offline.scheduleSync(delay: isSilent ? 4.0 : 2.5)
            answered()
        }
        let loading = LoadSteps([[page], overview, [marks]], patience: 3)
        initialLoad = loading
        loading.start()
    }

    /// Runs `work` as soon as no list is on its way any more, whatever became of it.
    func afterList(_ work: @escaping () -> Void) {
        if isRefreshingList { listWaiters.append(work) } else { work() }
    }

    /// Asks for the next page unless one is on its way, and runs `work` once it is there, came to nothing or was
    /// replaced by another list.
    func afterNextPage(_ work: @escaping () -> Void) {
        loadNextPageIfNeeded()
        if isLoadingMore || isRefreshingList { listWaiters.append(work) } else { work() }
    }

    private func listDidAnswer() {
        // Whoever heard of the answer may have asked for the next list already.
        guard !isRefreshingList else { return }
        let waiting = listWaiters
        listWaiters = []
        waiting.forEach { $0() }
    }

    /// Tells `answered` once an answer was dealt with, a failure included.
    private func reporting<Value>(
        _ answered: @escaping () -> Void, _ completion: @escaping (Result<Value, PaperlessAPIError>) -> Void
    ) -> (Result<Value, PaperlessAPIError>) -> Void {
        { result in
            completion(result)
            DispatchQueue.main.async(execute: answered)
        }
    }

    private func loadTaskCounts(answered: @escaping () -> Void) {
        apiClient.fetchTaskStatusCounts(completion: reporting(answered, receive { state, result in
            guard case .success(let counts) = result else { return }
            if state.assign(\.taskCounts, counts) { state.notifyChange(.tasks) }
            if counts.inProgress > 0 {
                state.trackServerTasks(expectsResult: false)
            } else if !state.taskPolling.isRunning {
                // Finished while the server could not be reached.
                state.announceChangedFiles()
            }
        }))
    }

    private func loadUiSettings(answered: @escaping () -> Void = {}) {
        guard !isDemoMode, session != nil else { return }
        let generation = uiSettingsGeneration
        apiClient.fetchUiSettings(completion: reporting(answered, receive { state, result in
            switch result {
            case .success(let settings):
                // Something was saved in the meantime: this answer may still be from before.
                guard state.uiSettingsGeneration == generation else {
                    state.loadUiSettings()
                    return
                }
                state.uiSettingsLoadError = nil
                state.uiSettings = settings
                state.savedViewSettings = SavedViewSettings(settings: settings.settings)
                let name = settings.user.displayName
                state.displayUsername = name
                state.preferences.username = settings.user.username
                state.preferences.displayName = name
                state.scheduleSnapshotSave()
                state.notifyChange()
            case .failure(.cancelled):
                break
            case .failure(let error):
                if state.assign(\.uiSettingsLoadError, error.userMessage) { state.notifyChange(.lookups) }
            }
        }))
    }

    /// Loads again what is missing for the saved views.
    func retrySavedViews() {
        savedViewsLoadError = nil
        uiSettingsLoadError = nil
        notifyChange(.lookups)
        reloadSavedViews()
        loadUiSettings()
    }

    /// For pictures of the demo: as if the server had not delivered the saved views.
    func showDemoOfFailedViews() {
        guard isDemoMode else { return }
        savedViews = []
        savedViewsLoadError = PaperlessAPIError.timeout.userMessage
        rebuildLookupTables()
        notifyChange(.lookups)
    }

    /// Shows one kind of lookup data as soon as it is there.
    private func applyLookup<Value: Equatable>(
        _ path: ReferenceWritableKeyPath<AppState, Value>,
        _ result: Result<Value, PaperlessAPIError>
    ) {
        guard case .success(let value) = result, assign(path, value) else { return }
        rebuildLookupTables()
        scheduleSnapshotSave()
        notifyChange()
    }

    /// Loads the list anew from its first page (other page, filter or sorting).
    func reloadDocuments() {
        listIdentity += 1
        loadDocuments(count: destination == .dashboard ? dashboardPageSize : pageSize, isQuiet: false)
    }

    /// Fetches the shown documents again without losing the loaded extent or the position.
    /// - Parameter isSilent: Nobody asked for it, so a failure leaves everything as it is.
    func refreshDocuments(isSilent: Bool = false) {
        listMemory = [:]
        let firstPages = destination == .dashboard ? dashboardPageSize : pageSize
        let pages = max(1, (documents.count + firstPages - 1) / firstPages)
        loadDocuments(count: pages * firstPages, isQuiet: isSilent || !documents.isEmpty, isSilent: isSilent)
    }

    private func loadDocuments(count requestedCount: Int, isQuiet: Bool, isSilent: Bool = false) {
        let earlierError = errorMessage
        activeListTask?.cancel()
        if !isQuiet { searchDebounceItem?.cancel() }
        listGeneration += 1
        let generation = listGeneration
        isLoadingMore = false
        if !isQuiet {
            currentPage = 1
            hasMorePages = false
        }
        errorMessage = nil
        loadMoreRetry.reset()

        if isDemoMode {
            syncFromDemoStore()
            let filtered = demoDocuments()
            showDocuments(filtered, count: filtered.count)
            pruneSelection()
            isLoading = false
            isLoadingMore = false
            loadStudiumBadgesForCurrentDocuments()
            notifyChange()
            return
        }

        guard session != nil else {
            showDocuments([], count: 0)
            isRefreshingList = false
            isLoading = false
            notifyChange()
            listDidAnswer()
            return
        }

        guard let request = documentQuery?.request else {
            finishLoadingWithoutRequest()
            return
        }
        let query: [String: String]
        switch request {
        case .parameters(let parameters):
            query = parameters
        case .nothing:
            showDocuments([], count: 0)
            finishLoadingWithoutRequest()
            return
        case .unavailable(let reason):
            showDocuments([], count: 0)
            finishLoadingWithoutRequest(error: reason)
            return
        }

        // A quiet refresh still blocks loading more pages of the outdated list.
        isRefreshingList = true
        isLoading = !isQuiet
        notifyChange()

        let ordering = FilterRules.orderingParam(sortField: sortField.rawValue, sortReverse: sortReverse)
        let basePageSize = destination == .dashboard ? dashboardPageSize : pageSize
        let countGeneration = savedViewCounts.generation

        activeListTask = apiClient.fetchDocuments(
            page: 1,
            pageSize: requestedCount,
            ordering: ordering,
            extraQuery: query,
            fields: .list,
            completion: receive { state, result in
                guard state.listGeneration == generation else { return }
                state.isRefreshingList = false
                state.isLoading = false
                defer { state.listDidAnswer() }
                switch result {
                case .success(let page):
                    state.showDocuments(page.results, count: page.count)
                    if case .savedView(let id) = state.destination, !state.hasActiveFilters, let view = state.savedViewByID[id] {
                        _ = state.savedViewCounts.record(page.count, for: view, generation: countGeneration)
                    }
                    state.currentPage = max(1, requestedCount / basePageSize)
                    state.hasMorePages = page.next != nil && page.results.count < page.count
                    state.errorMessage = nil
                    state.pruneSelection()
                    state.rememberFirstPage()
                    state.loadStudiumBadgesForCurrentDocuments()
                case .failure(let error):
                    if error == .cancelled { break }
                    if error.isTemporary, state.documents.isEmpty,
                       state.destination == .allDocuments, !state.hasActiveFilters {
                        let cached = state.offline.offlineDocuments()
                        if !cached.isEmpty {
                            state.showDocuments(cached, count: cached.count)
                        }
                    }
                    state.errorMessage = isSilent ? earlierError : error.userMessage
                }
                state.notifyChange()
            }
        )
    }

    /// A bulk action must only ever reach documents that are on the page.
    private func pruneSelection() {
        selectedDocumentIDs = DocumentSelection.pruned(selectedDocumentIDs, to: documentsOnPage)
        endSelectionIfEmpty()
    }

    private func rememberFirstPage() {
        guard !hasActiveFilters else { return }
        if destination.isDocumentListDestination, !hasDefaultSorting { return }
        let limit = destination == .dashboard ? dashboardPageSize : pageSize
        let first = (documents: Array(documents.prefix(limit)), count: totalCount)
        listMemory[destination] = first
        if destination == .allDocuments {
            snapshotDocuments = first
            scheduleSnapshotSave()
        }
    }

    private func demoDocuments() -> [PaperlessDocument] {
        let activeSavedView: SavedView?
        var effectiveTags = selectedTagIDs
        var effectiveCorrespondents = correspondentFilter.selected
        var effectiveDocTypes = documentTypeFilter.selected
        var inboxOnly = false

        switch destination {
        case .allDocuments, .dashboard:
            activeSavedView = nil
        case .inbox:
            activeSavedView = nil
            inboxOnly = true
        case .savedView(let id):
            activeSavedView = savedViewByID[id]
        case .tag(let id):
            activeSavedView = nil
            effectiveTags.insert(id)
        case .correspondent(let id):
            activeSavedView = nil
            effectiveCorrespondents.insert(id)
        case .documentType(let id):
            activeSavedView = nil
            effectiveDocTypes.insert(id)
        default:
            activeSavedView = nil
        }

        let filtered = demoStore.filterDocuments(
            searchText: searchText,
            inboxOnly: inboxOnly,
            savedView: activeSavedView,
            selectedTagIDs: effectiveTags,
            selectedCorrespondentIDs: effectiveCorrespondents,
            excludedCorrespondentIDs: correspondentFilter.excluded,
            selectedDocumentTypeIDs: effectiveDocTypes,
            excludedDocumentTypeIDs: documentTypeFilter.excluded,
            advancedFilter: advancedFilter,
            sortField: sortField.rawValue,
            sortReverse: sortReverse
        )
        guard let refID = moreLikeDocumentID, let refDoc = demoStore.document(id: refID) else { return filtered }
        let refTags = Set(refDoc.tags ?? [])
        return filtered.filter { doc in
            if doc.id == refID { return false }
            if doc.correspondent != nil && doc.correspondent == refDoc.correspondent { return true }
            if doc.documentType != nil && doc.documentType == refDoc.documentType { return true }
            return !refTags.isDisjoint(with: Set(doc.tags ?? []))
        }
    }

    func loadNextPageIfNeeded() {
        guard !isDemoMode, !isLoading, !isRefreshingList, !isLoadingMore, hasMorePages, session != nil,
              loadMoreRetry.allowsAttempt(), case .parameters(let query)? = documentQuery?.request else { return }
        isLoadingMore = true
        notifyChange(.listStatus)
        let generation = listGeneration
        let nextPage = loadedDocuments.nextPage(after: currentPage, pageSize: pageSize)
        let ordering = FilterRules.orderingParam(sortField: sortField.rawValue, sortReverse: sortReverse)

        activeListTask = apiClient.fetchDocuments(
            page: nextPage,
            pageSize: pageSize,
            ordering: ordering,
            extraQuery: query,
            fields: .list,
            completion: receive { state, result in
                guard state.listGeneration == generation else { return }
                state.isLoadingMore = false
                defer { state.listDidAnswer() }
                switch result {
                case .success(let page):
                    state.loadedDocuments.append(page.results, count: page.count)
                    state.showLoadedDocuments()
                    state.currentPage = nextPage
                    state.hasMorePages = page.next != nil && state.documents.count < page.count
                    state.errorMessage = nil
                    state.loadMoreRetry.reset()
                    state.loadStudiumBadgesForCurrentDocuments()
                case .failure(let error):
                    if error != .cancelled {
                        // Scrolling on tries again, but not before the pause is over.
                        state.loadMoreRetry.recordFailure()
                        state.errorMessage = error.userMessage
                    }
                }
                state.notifyChange()
            }
        )
    }

    /// Fetches a small list of documents for a specific SavedView (used by Dashboard widgets).
    func fetchPreviewDocuments(for savedView: SavedView, limit: Int = 6, completion: @escaping (Result<[PaperlessDocument], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            let docs = demoStore.filterDocuments(
                savedView: savedView,
                sortField: savedView.sortField ?? "created",
                sortReverse: savedView.sortReverse
            )
            DispatchQueue.main.async {
                self.loadStudiumBadges(forPreviews: Array(docs.prefix(limit)))
                completion(.success(Array(docs.prefix(limit))))
            }
            return
        }
        guard session != nil else {
            DispatchQueue.main.async { completion(.failure(.missingSession)) }
            return
        }
        let params: [String: String]
        switch DocumentQuery(page: .savedView(savedView)).request {
        case .parameters(let parameters):
            params = parameters
        case .nothing:
            DispatchQueue.main.async { completion(.success([])) }
            return
        case .unavailable(let reason):
            DispatchQueue.main.async { completion(.failure(.http(status: 422, message: reason))) }
            return
        }
        let countGeneration = savedViewCounts.generation
        _ = apiClient.fetchDocuments(
            page: 1,
            pageSize: limit,
            ordering: FilterRules.orderingParam(sortField: savedView.sortField, sortReverse: savedView.sortReverse),
            extraQuery: params,
            fields: .list,
            completion: deliver(to: { [weak self] result in
                if case .success(let res) = result {
                    self?.loadStudiumBadges(forPreviews: res.results)
                    if self?.savedViewCounts.record(res.count, for: savedView, generation: countGeneration) == true {
                        self?.notifyChange(.counters)
                    }
                }
                completion(result.map { $0.results })
            })
        )
    }

    // MARK: - Uploads

    func uploadFiles(
        _ urls: [URL],
        fields: PostDocumentFields = PostDocumentFields(),
        onResult: ((URL, Result<String, PaperlessAPIError>) -> Void)? = nil,
        completion: ((Int, Int) -> Void)? = nil
    ) {
        guard !urls.isEmpty else {
            completion?(0, 0)
            return
        }
        let group = DispatchGroup()
        var succeeded = 0
        var failed = 0

        for url in urls {
            group.enter()
            upload(
                .file(url),
                fileName: url.lastPathComponent,
                mimeType: mimeTypeForFileExtension(url.pathExtension),
                fields: fields
            ) { result in
                if case .success = result { succeeded += 1 } else { failed += 1 }
                onResult?(url, result)
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            if succeeded > 0 {
                let msg = succeeded == 1 ? "1 Dokument hochgeladen." : "\(succeeded) Dokumente hochgeladen."
                self?.showToast(failed > 0 ? "\(msg) (\(failed) fehlgeschlagen)" : msg, isError: failed > 0)
                self?.refreshShownTasks()
                // Accepted is not processed yet: the list follows when the server has made documents of it.
                if self?.isDemoMode == true { self?.refreshDocuments() }
            } else if failed > 0 {
                self?.showToast("Hochladen fehlgeschlagen.", isError: true)
            }
            completion?(succeeded, failed)
        }
    }

    func uploadFileData(
        data: Data,
        fileName: String,
        mimeType: String? = nil,
        fields: PostDocumentFields = PostDocumentFields(),
        pageCount: Int? = nil,
        completion: ((Result<String, PaperlessAPIError>) -> Void)? = nil
    ) {
        upload(.data(data), fileName: fileName, mimeType: mimeType, fields: fields, pageCount: pageCount) {
            completion?($0)
        }
    }

    enum UploadSource {
        case data(Data)
        case file(URL)
    }

    /// Lists the upload at once and starts it when one of the two places is free.
    /// Call on the main thread; `completion` runs there exactly once.
    /// - Parameters:
    ///   - cancellation: Ends an upload from a file, or one in the demo. To be cancelled on the main thread.
    ///   - onProgress: How much of the file is on the server, from 0 to 1.
    func upload(
        _ source: UploadSource,
        fileName: String,
        mimeType: String?,
        fields: PostDocumentFields,
        pageCount: Int? = nil,
        cancellation: UploadCancellation? = nil,
        onProgress: ((Double) -> Void)? = nil,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) {
        let uploadId = UUID()
        let item = UploadQueueItem(id: uploadId, fileName: fileName, progress: 0.05, status: .uploading, taskId: nil)
        activeUploads.insert(item, at: 0)
        notifyChange(.uploads)

        if isDemoMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self else { return }
                self.updateUploadItem(id: uploadId, progress: 0.65, status: .processing, taskId: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self = self else { return }
                    guard cancellation?.isCancelled != true else {
                        self.removeUploadItem(id: uploadId)
                        return completion(.failure(.cancelled))
                    }
                    let resolvedMime = mimeType ?? mimeTypeForFileExtension((fileName as NSString).pathExtension)
                    let outcome = self.demoStore.uploadDocument(
                        fileName: fileName,
                        mimeType: resolvedMime,
                        fields: fields,
                        pageCount: pageCount
                    )
                    if case .data(let rawData) = source, resolvedMime == "application/pdf", !rawData.isEmpty {
                        DemoPDFGenerator.shared.setCustomPDFData(rawData, forDocumentID: outcome.document.id)
                        DragFileManager.shared.invalidateCache(for: outcome.document.id)
                        ThumbnailCache.shared.invalidate(documentIDs: [outcome.document.id])
                    }
                    self.updateUploadItem(id: uploadId, progress: 1.0, status: .succeeded, taskId: outcome.task.taskId)
                    self.refreshDocuments()
                    completion(.success(outcome.task.taskId))
                }
            }
            return
        }

        let epoch = sessionEpoch.current
        // Nobody who changes their mind waits until a place is free.
        cancellation?.onCancel { [weak self] in
            self?.removeUploadItem(id: uploadId)
            completion(.failure(.cancelled))
        }
        uploadLimiter.add { [weak self] done in
            if let cancellation = cancellation, !cancellation.onCancel(nil) { return done() }
            guard let self = self, self.sessionEpoch.isCurrent(epoch) else {
                done()
                completion(.failure(.cancelled))
                return
            }
            let finish = self.deliver(to: { [weak self] (result: Result<String, PaperlessAPIError>) in
                done()
                if case .failure(.cancelled) = result, cancellation?.isCancelled == true {
                    self?.removeUploadItem(id: uploadId)
                } else if case .failure(let error) = result {
                    self?.updateUploadItem(id: uploadId, progress: 0, status: .failed(error.userMessage), taskId: nil)
                }
                completion(result)
            }, onSuccess: { state, taskId in
                state.updateUploadItem(id: uploadId, progress: 1.0, status: .succeeded, taskId: taskId)
                state.refreshShownTasks()
                state.trackServerTasks()
            })
            let showProgress: (UploadProgress) -> Void = { [weak self] progress in
                DispatchQueue.main.async {
                    onProgress?(progress.fraction)
                    self?.updateUploadItem(
                        id: uploadId,
                        progress: max(0.05, progress.fraction),
                        status: progress.fraction >= 0.99 ? .processing : .uploading,
                        taskId: nil
                    )
                }
            }
            switch source {
            case .data(let data):
                self.apiClient.uploadDocument(
                    fileData: data,
                    fileName: fileName,
                    mimeType: mimeType,
                    fields: fields,
                    onProgress: showProgress,
                    completion: finish
                )
            case .file(let url):
                self.apiClient.uploadDocument(
                    fileURL: url,
                    fileName: fileName,
                    mimeType: mimeType,
                    fields: fields,
                    cancellation: cancellation,
                    onProgress: showProgress,
                    completion: finish
                )
            }
        }
    }

    func dismissCompletedUploads() {
        activeUploads.removeAll {
            switch $0.status {
            case .succeeded, .failed: return true
            case .uploading, .processing: return false
            }
        }
        notifyChange(.uploads)
    }

    func removeUploadItem(id: UUID) {
        activeUploads.removeAll { $0.id == id }
        notifyChange(.uploads)
    }

    private func updateUploadItem(id: UUID, progress: Double, status: UploadQueueStatus, taskId: String?) {
        guard let idx = activeUploads.firstIndex(where: { $0.id == id }) else { return }
        // Byte-level progress arrives very often; only visible steps may refresh the UI.
        if activeUploads[idx].status == status, taskId == nil, abs(activeUploads[idx].progress - progress) < 0.03 {
            return
        }
        activeUploads[idx].progress = progress
        activeUploads[idx].status = status
        if let taskId = taskId {
            activeUploads[idx].taskId = taskId
        }
        notifyChange(.uploads)
    }

    // MARK: - Document Detail CRUD, Versions, Notes, History, Suggestions, Share Links

    func fetchFullDocument(
        id: Int,
        versionId: Int? = nil,
        completion: @escaping (Result<PaperlessDocument, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let doc = self.demoStore.document(id: id) {
                    completion(.success(doc))
                } else {
                    completion(.failure(.http(status: 404, message: "Dokument nicht gefunden.")))
                }
            }
            return
        }
        // With `full_perms` the server leaves out whether the user may change the document.
        apiClient.fetchDocument(id: id, versionId: versionId, fullPerms: false, completion: deliver(to: completion))
    }

    /// - Parameter isUndoable: Not for a part of something larger that would be wrong without it.
    func patchDocument(
        id: Int,
        patch: DocumentPatch,
        versionId: Int? = nil,
        isUndoable: Bool = true,
        completion: @escaping (Result<PaperlessDocument, PaperlessAPIError>) -> Void
    ) {
        let ticket = undo.begin([id], .patch(patch), isUndoable: isUndoable && versionId == nil)
        if isDemoMode {
            undo.prepare(ticket, cancelled: { completion(.failure(.cancelled)) }, send: {
                DispatchQueue.main.async {
                    if let updated = self.demoStore.patchDocument(id: id, patch: patch) {
                        self.undo.finish(ticket, answer: updated)
                        self.replaceDocumentInMemory(updated)
                        self.refreshDocuments()
                        self.undo.offering(ticket) { completion(.success(updated)) }
                    } else {
                        self.undo.fail(ticket)
                        completion(.failure(.http(status: 404, message: "Dokument nicht gefunden.")))
                    }
                }
            })
            return
        }
        let known = openDocument?.id == id ? openDocument : documents.first { $0.id == id }
        let completeAnswer: (Result<PaperlessDocument, PaperlessAPIError>) -> Result<PaperlessDocument, PaperlessAPIError> = {
            $0.map { $0.keepingChangeRight(of: known) }
        }
        let answer = deliver(to: { (result: Result<PaperlessDocument, PaperlessAPIError>) in
            if case .failure = result { self.undo.fail(ticket) }
            self.undo.offering(ticket) { completion(completeAnswer(result)) }
        }, onSuccess: { state, answer in
            state.undo.finish(ticket, answer: answer)
            state.showSavedDocument(
                answer.keepingChangeRight(of: known), previous: known, textChanged: patch.content != .unchanged
            )
        })
        undo.prepare(ticket, cancelled: { answer(.failure(.cancelled)) }, send: {
            self.apiClient.patchDocument(id: id, patch: patch, versionId: versionId, completion: answer)
        })
    }

    /// - Parameter isUndoable: Not for an original something new was made of.
    func deleteDocument(
        id: Int, isUndoable: Bool = true, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        let ticket = undo.beginTrash([id], isUndoable: isUndoable)
        if isDemoMode {
            undo.prepare(ticket, cancelled: { completion(.failure(.cancelled)) }, send: {
                DispatchQueue.main.async {
                    _ = self.demoStore.moveToTrash(documentId: id)
                    self.undo.finish(ticket)
                    self.reading.removeFromList([id])
                    self.offline.removeDocuments([id])
                    if self.openDocument?.id == id { self.openDocument = nil }
                    self.selectedDocumentIDs.remove(id)
                    self.refreshDocuments()
                    self.undo.offering(ticket) { completion(.success(())) }
                }
            })
            return
        }
        let answer = deliver(to: { (result: Result<Void, PaperlessAPIError>) in
            if case .failure = result { self.undo.fail(ticket) }
            self.undo.offering(ticket) { completion(result) }
        }, onSuccess: { state, _ in
            state.undo.finish(ticket)
            if state.openDocument?.id == id { state.openDocument = nil }
            state.reading.removeFromList([id])
            state.offline.removeDocuments([id])
            state.listMemory = [:]
            state.takeOffList([id])
            state.countersDidChange()
        })
        undo.prepare(ticket, cancelled: { answer(.failure(.cancelled)) }, send: {
            self.apiClient.deleteDocument(id: id, completion: answer)
        })
    }

    func fetchDocumentMetadata(
        id: Int,
        versionId: Int? = nil,
        completion: @escaping (Result<DocumentMetadata, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let meta = self.demoStore.metadata(for: id) {
                    completion(.success(meta))
                } else {
                    completion(.failure(.http(status: 404, message: "Metadaten nicht verfügbar.")))
                }
            }
            return
        }
        apiClient.fetchDocumentMetadata(id: id, versionId: versionId, completion: deliver(to: completion))
    }

    func fetchDocumentNotes(
        id: Int,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.document(id: id)?.notes ?? []))
            }
            return
        }
        apiClient.fetchDocumentNotes(id: id, completion: deliver(to: completion))
    }

    func addDocumentNote(
        documentId: Int,
        note: String,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                let notes = self.demoStore.addNote(documentId: documentId, note: note)
                if let updated = self.demoStore.document(id: documentId) {
                    self.replaceDocumentInMemory(updated)
                }
                completion(.success(notes))
            }
            return
        }
        apiClient.addDocumentNote(documentId: documentId, note: note, completion: deliver(to: completion))
    }

    func deleteDocumentNote(
        documentId: Int,
        noteId: Int,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                let notes = self.demoStore.deleteNote(documentId: documentId, noteId: noteId)
                if let updated = self.demoStore.document(id: documentId) {
                    self.replaceDocumentInMemory(updated)
                }
                completion(.success(notes))
            }
            return
        }
        apiClient.deleteDocumentNote(documentId: documentId, noteId: noteId, completion: deliver(to: completion))
    }

    func fetchDocumentSuggestions(
        id: Int,
        completion: @escaping (Result<DocumentSuggestions, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.suggestions(for: id)))
            }
            return
        }
        apiClient.fetchDocumentSuggestions(id: id, completion: deliver(to: completion))
    }

    func fetchDocumentHistory(
        id: Int,
        completion: @escaping (Result<[AuditLogEntry], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.history(for: id)))
            }
            return
        }
        apiClient.fetchDocumentHistory(id: id, completion: deliver(to: completion))
    }

    func fetchNextASN(completion: @escaping (Result<Int, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.nextASN()))
            }
            return
        }
        apiClient.fetchNextASN(completion: deliver(to: completion))
    }

    // MARK: - Versions & Version Inbox

    func fetchDocumentVersions(
        id: Int,
        completion: @escaping (Result<[DocumentVersionInfo], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.versions(for: id)))
            }
            return
        }
        apiClient.fetchDocumentVersions(id: id, completion: deliver(to: completion))
    }

    /// The server turns down longer ones.
    private static let longestVersionLabel = 64

    /// - Parameters:
    ///   - onProcessed: Called once the server has made the current file out of it, or has turned it down.
    ///     Returns whether a failure was shown, or else a message appears.
    ///   - completion: Called as soon as the server has accepted the upload.
    func uploadDocumentVersion(
        documentId: Int,
        data: Data,
        fileName: String,
        mimeType: String? = nil,
        versionLabel: String? = nil,
        pageCount: Int? = nil,
        origin: UUID? = nil,
        onProgress: ((UploadProgress) -> Void)? = nil,
        onProcessed: ((Result<Void, PaperlessAPIError>) -> Bool)? = nil,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self = self else { return }
                if !data.isEmpty {
                    DemoPDFGenerator.shared.setCustomPDFData(data, forDocumentID: documentId)
                }
                _ = self.demoStore.addVersion(documentId: documentId, versionLabel: versionLabel, pageCount: pageCount)
                if let updated = self.demoStore.document(id: documentId) {
                    self.replaceDocumentInMemory(updated)
                }
                self.documentFileDidChange(documentId, origin: origin)
                completion(.success("demo-version-\(UUID().uuidString.prefix(8))"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { _ = onProcessed?(.success(())) }
            }
            return
        }
        let isFromHere = origin == nil
        if isFromHere { runningVersionUploads += 1 }
        let epoch = sessionEpoch.current
        fileChanges.began(documentId)
        let ended = { [weak self] in
            if let self = self, self.sessionEpoch.isCurrent(epoch) { self.fileChanges.ended(documentId) }
        }
        apiClient.uploadDocumentVersion(
            documentId: documentId,
            fileData: data,
            fileName: fileName,
            mimeType: mimeType,
            versionLabel: versionLabel.map { String($0.prefix(Self.longestVersionLabel)) },
            onProgress: onProgress,
            completion: deliver(to: { [weak self] result in
                if isFromHere { self?.runningVersionUploads -= 1 }
                if case .failure = result { ended() }
                completion(result)
            }, onSuccess: { state, taskId in
                state.trackServerTasks()
                // The old file stays the current one until the server has processed the new one.
                state.waitForServerTasks([taskId]) { [weak state] result in
                    guard let state = state else { return }
                    if case .success = result { state.documentFileDidChange(documentId, origin: origin) }
                    ended()
                    let isShown = onProcessed?(result) ?? false
                    if case .failure(let error) = result, error != .cancelled, !isShown {
                        state.showToast("Neue Version wurde nicht übernommen: \(error.userMessage)", isError: true)
                    }
                }
            })
        )
    }

    func renameDocumentVersion(
        rootDocumentId: Int,
        versionId: Int,
        versionLabel: String?,
        completion: @escaping (Result<DocumentVersionInfo, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let info = self.demoStore.renameVersion(rootDocumentId: rootDocumentId, versionId: versionId, versionLabel: versionLabel) {
                    if let updated = self.demoStore.document(id: rootDocumentId) {
                        self.replaceDocumentInMemory(updated)
                    }
                    self.refreshVersionInbox()
                    completion(.success(info))
                } else {
                    completion(.failure(.http(status: 404, message: "Version nicht gefunden.")))
                }
            }
            return
        }
        apiClient.renameDocumentVersion(
            rootDocumentId: rootDocumentId,
            versionId: versionId,
            versionLabel: versionLabel,
            completion: deliver(to: completion) { state, _ in state.refreshVersionInbox() }
        )
    }

    func deleteDocumentVersion(
        rootDocumentId: Int,
        versionId: Int,
        completion: @escaping (Result<VersionDeleteResponse, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let res = self.demoStore.deleteVersion(rootDocumentId: rootDocumentId, versionId: versionId) {
                    DragFileManager.shared.invalidateCache(for: rootDocumentId)
                    if let updated = self.demoStore.document(id: rootDocumentId) {
                        self.replaceDocumentInMemory(updated)
                    }
                    self.refreshVersionInbox()
                    completion(.success(res))
                } else {
                    completion(.failure(.http(status: 400, message: "Originalversion kann nicht gelöscht werden.")))
                }
            }
            return
        }
        apiClient.deleteDocumentVersion(
            rootDocumentId: rootDocumentId,
            versionId: versionId,
            completion: deliver(to: completion) { state, _ in
                DragFileManager.shared.invalidateCache(for: rootDocumentId)
                state.refreshVersionInbox()
            }
        )
    }

    /// New versions, and documents the server has put together.
    func refreshVersionInbox() {
        if isDemoMode {
            versionInboxItems = VersionInboxItem.items(from: demoStore.documents, readMarks: loadVersionInboxReadMap())
            versionInboxError = nil
            isLoadingVersionInbox = false
            notifyChange(.versionInbox)
            return
        }

        guard session != nil else {
            versionInboxItems = []
            return
        }

        guard versionInboxGate.begin() else { return }
        isLoadingVersionInbox = true
        versionInboxError = nil
        notifyChange(.versionInbox)

        // Changing a document puts it in front of the others, so a merged one is soon out of reach there.
        apiClient.fetchDocuments(
            pageSize: 60,
            ordering: "-modified",
            fields: .versionInbox,
            completion: receive { state, changed in
                if case .failure = changed { return state.finishVersionInbox(changed, merged: nil) }
                state.apiClient.fetchDocuments(
                    pageSize: 25,
                    ordering: "-added",
                    extraQuery: ["original_filename__iendswith": MergedFileName.ending],
                    fields: .versionInbox,
                    completion: state.receive { $0.finishVersionInbox(changed, merged: $1) }
                )
            }
        )
    }

    private func finishVersionInbox(
        _ changed: Result<Results<PaperlessDocument>, PaperlessAPIError>,
        merged: Result<Results<PaperlessDocument>, PaperlessAPIError>?
    ) {
        isLoadingVersionInbox = false
        for case .failure(let error)? in [changed, merged] where error != .cancelled {
            versionInboxError = error.userMessage
        }
        if case .success(let changed) = changed {
            var documents = changed.results
            if case .success(let merged)? = merged { documents += merged.results }
            var items = VersionInboxItem.items(from: documents, readMarks: loadVersionInboxReadMap())
            if case .failure? = merged {
                // Not asking successfully does not mean that they are gone.
                let known = Set(items.map { $0.id })
                items += versionInboxItems.filter { $0.isMerged && !known.contains($0.id) }
            }
            versionInboxItems = items
        }
        notifyChange(.versionInbox)
        if versionInboxGate.finish() { refreshVersionInbox() }
    }

    func markVersionInboxRead(documentId: Int) {
        guard let item = versionInboxItems.first(where: { $0.documentId == documentId }) else { return }
        var map = loadVersionInboxReadMap()
        map[String(documentId)] = item.latestVersionId
        saveVersionInboxReadMap(map)
        versionInboxItems = versionInboxItems.map { existing in
            var item = existing
            if item.documentId == documentId { item.unread = false }
            return item
        }
        notifyChange(.versionInbox)
    }

    func markAllVersionInboxRead() {
        var map = loadVersionInboxReadMap()
        for item in versionInboxItems {
            map[String(item.documentId)] = item.latestVersionId
        }
        saveVersionInboxReadMap(map)
        versionInboxItems = versionInboxItems.map { existing in
            var item = existing
            item.unread = false
            return item
        }
        notifyChange(.versionInbox)
    }

    var versionReadAccount: String {
        guard !isDemoMode, let session = session else { return VersionReadMarks.demoAccount }
        return VersionReadMarks.account(
            serverURL: session.serverURL, username: preferences.username ?? session.username
        )
    }

    private func loadVersionInboxReadMap() -> [String: Int] {
        return versionReadMarks.marks(for: versionReadAccount)
    }

    private func saveVersionInboxReadMap(_ map: [String: Int]) {
        versionReadMarks.save(map, for: versionReadAccount)
    }

    // MARK: - Share Links

    func fetchDocumentShareLinks(
        documentId: Int,
        completion: @escaping (Result<[ShareLink], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.shareLinks(for: documentId)))
            }
            return
        }
        apiClient.fetchDocumentShareLinks(documentId: documentId, completion: deliver(to: completion))
    }

    func fetchAllShareLinks(completion: @escaping (Result<[ShareLink], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.shareLinks))
            }
            return
        }
        apiClient.fetchAllShareLinks(completion: deliver(to: completion))
    }

    func createShareLink(
        documentId: Int,
        fileVersion: ShareLinkFileVersion = .archive,
        expiration: Date? = nil,
        completion: @escaping (Result<ShareLink, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                let link = self.demoStore.createShareLink(documentId: documentId, fileVersion: fileVersion, expiration: expiration)
                completion(.success(link))
            }
            return
        }
        apiClient.createShareLink(documentId: documentId, fileVersion: fileVersion, expiration: expiration, completion: deliver(to: completion))
    }

    func deleteShareLink(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.deleteShareLink(id: id)
                completion(.success(()))
            }
            return
        }
        apiClient.deleteShareLink(id: id, completion: deliver(to: completion))
    }

    func publicShareURL(for slug: String) -> String {
        let base = session?.serverURL ?? "https://demo.paperless.local"
        return "\(base)/share/\(slug)"
    }

    // MARK: - Bulk Actions

    /// Whoever asked waits for an answer, also if there is nothing left to do.
    private static let selectionChanged = PaperlessAPIError.http(status: 409, message: "Die Auswahl hat sich geändert.")

    /// - Parameter documentIDs: Other documents than the selected ones, or only some of them.
    func performBulkEdit(
        of documentIDs: [Int]? = nil,
        method: DocumentBulkEditMethod,
        parameters: [String: AnyCodableValue],
        done: String? = nil,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) {
        let ids = (documentIDs ?? Array(selectedDocumentIDs)).sorted()
        guard !ids.isEmpty else {
            completion(.failure(Self.selectionChanged))
            return
        }
        let ticket = undo.begin(ids, .bulk(method, parameters))
        if isDemoMode {
            undo.prepare(ticket, cancelled: { completion(.failure(.cancelled)) }, send: {
                DispatchQueue.main.async {
                    let res = self.demoStore.bulkEdit(documentIds: ids, method: method, parameters: parameters)
                    self.undo.finish(ticket)
                    self.refreshDocuments()
                    self.undo.offering(ticket) { completion(.success(res)) }
                }
            })
            return
        }
        let rules = listRules, changed = Set(ids)
        let leaving = documents.filter { document in
            guard changed.contains(document.id) else { return false }
            let known = DocumentTraits(document)
            return rules.effect(from: known, to: known.applying(method, parameters)) == .leaves
        }
        startBulk(
            .edit, ids: ids, hiding: leaving.map { $0.id }, onlyHere: true, done: done, ticket: ticket, completion: completion
        ) { answer in
            self.undo.prepare(ticket, cancelled: { answer(.failure(.cancelled)) }, send: {
                self.apiClient.bulkEdit(documentIds: ids, method: method, parameters: parameters, completion: answer)
            })
        }
    }

    func performBulkDelete(
        of documentIDs: [Int]? = nil,
        done: String? = nil,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) {
        let ids = (documentIDs ?? Array(selectedDocumentIDs)).sorted()
        guard !ids.isEmpty else {
            completion(.failure(Self.selectionChanged))
            return
        }
        let ticket = undo.beginTrash(ids)
        if isDemoMode {
            undo.prepare(ticket, cancelled: { completion(.failure(.cancelled)) }, send: {
                DispatchQueue.main.async {
                    let res = self.demoStore.bulkDelete(documentIds: ids)
                    self.undo.finish(ticket)
                    self.reading.removeFromList(Set(ids))
                    self.offline.removeDocuments(Set(ids))
                    self.selectedDocumentIDs.removeAll()
                    self.isSelectionMode = false
                    self.refreshDocuments()
                    self.undo.offering(ticket) { completion(.success(res)) }
                }
            })
            return
        }
        startBulk(.delete, ids: ids, hiding: ids, done: done, ticket: ticket, completion: completion) { answer in
            self.undo.prepare(ticket, cancelled: { answer(.failure(.cancelled)) }, send: {
                self.apiClient.bulkDelete(documentIds: ids, completion: answer)
            })
        }
    }

    func performBulkRotate(degrees: Int, completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard !ids.isEmpty else {
            completion(.failure(Self.selectionChanged))
            return
        }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkRotate(documentIds: ids, degrees: degrees)
                for id in ids { DragFileManager.shared.invalidateCache(for: id) }
                ThumbnailCache.shared.invalidate(documentIDs: ids)
                self.refreshDocuments()
                ids.forEach { self.announceNewFile(of: $0) }
                completion(.success(res))
            }
            return
        }
        startBulk(.rotate, ids: ids, completion: completion) {
            self.apiClient.bulkRotate(documentIds: ids, degrees: degrees, completion: $0)
        }
    }

    func performBulkReprocess(completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard !ids.isEmpty else {
            completion(.failure(Self.selectionChanged))
            return
        }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkReprocess(documentIds: ids)
                self.refreshDocuments()
                completion(.success(res))
            }
            return
        }
        startBulk(.reprocess, ids: ids, completion: completion) {
            self.apiClient.bulkReprocess(documentIds: ids, completion: $0)
        }
    }

    /// The selected documents as they stand on the page, from top to bottom.
    var selectedDocumentsInListOrder: [PaperlessDocument] {
        guard !selectedDocumentIDs.isEmpty else { return [] }
        let shown = destination == .dashboard ? dashboardDocuments : groupedDocuments.flatMap { $0.documents }
        return shown.filter { selectedDocumentIDs.contains($0.id) }
    }

    func performBulkMergeAsVersions(
        rootDocumentId: Int,
        versionLabel: String? = nil,
        done: String? = nil,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard ids.count >= 2 else {
            completion(.failure(Self.selectionChanged))
            return
        }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.mergeAsVersions(ids: ids, rootDocumentId: rootDocumentId, versionLabel: versionLabel)
                self.selectedDocumentIDs.removeAll()
                self.isSelectionMode = false
                self.refreshDocuments()
                self.refreshVersionInbox()
                completion(.success(res))
            }
            return
        }
        startBulk(
            .mergeAsVersions, ids: ids, hiding: ids.filter { $0 != rootDocumentId }, done: done, completion: completion
        ) {
            self.apiClient.mergeDocumentsAsVersions(
                ids: ids, rootDocumentId: rootDocumentId, versionLabel: versionLabel, completion: $0
            )
        }
    }

    /// Sends a bulk action. Nobody waits for the server: what the action takes off the list is gone at
    /// once and comes back if the server refuses it or fails.
    /// - Parameters:
    ///   - onlyHere: The documents still exist and only leave the list that is open now, with its filters.
    ///   - done: Shown when the server is through.
    ///   - ticket: For actions that can be taken back.
    ///   - completion: Called when the server has accepted the action, not when it is done.
    private func startBulk(
        _ action: BulkAction,
        ids: [Int],
        hiding: [Int] = [],
        onlyHere: Bool = false,
        done: String? = nil,
        ticket: UndoTicket? = nil,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void,
        send: (@escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void) -> Void
    ) {
        let selection = selectedDocumentIDs
        let hidden = hiding.isEmpty ? nil : loadedDocuments.hide(Set(hiding), onlyIn: onlyHere ? listScope : nil)
        switch action {
        case .delete, .mergeAsVersions: endSelection()
        case .edit, .rotate, .reprocess: break
        }
        showLoadedDocuments()
        pruneSelection()
        notifyChange()

        send(deliver(to: { [weak self] result in
            if case .failure(let error) = result, error != .cancelled, let self = self {
                if let ticket = ticket { self.undo.fail(ticket) }
                self.showAgain(hidden)
                if self.selectedDocumentIDs.isEmpty {
                    self.selectedDocumentIDs = selection
                    self.pruneSelection()
                    self.isSelectionMode = !self.selectedDocumentIDs.isEmpty
                }
                self.notifyChange()
            }
            completion(result)
        }, onSuccess: { state, answer in
            if case .delete = action {
                state.reading.removeFromList(Set(ids))
                state.offline.removeDocuments(Set(ids))
            }
            state.follow(action, answer, ids: ids, hidden: hidden, done: done, ticket: ticket)
        }))
    }

    private func showAgain(_ hidden: Int?) {
        guard let hidden = hidden else { return }
        loadedDocuments.finishHiding(hidden, areGone: false)
        showLoadedDocuments()
    }

    /// Waits for what the server has only accepted so far.
    private func follow(
        _ action: BulkAction, _ answer: BulkOperationResponse, ids: [Int], hidden: Int?, done: String?, ticket: UndoTicket?
    ) {
        refreshShownTasks()
        let epoch = sessionEpoch.current
        func finish(_ outcome: BulkAction.Outcome, done: String?, after delay: TimeInterval = 0) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return }
                if let ticket = ticket {
                    if case .failed = outcome {
                        self.undo.fail(ticket)
                    } else {
                        // After a delay nobody has said that it is done.
                        self.undo.finish(ticket, isConfirmed: outcome == .done && delay == 0)
                    }
                }
                self.undo.offering(ticket) {
                    self.finishBulk(action, outcome, ids: ids, hidden: hidden, done: done)
                }
            }
        }
        guard let taskId = answer.taskId, !taskId.isEmpty else { return finish(.done, done: done) }
        waitForServerTasks([taskId], maximumQuestions: BulkAction.maximumQuestions) { result in
            switch result {
            case .success: finish(.done, done: done)
            case .failure(.cancelled): break
            // The user may not look at tasks. The list tells what has become of it.
            case .failure(.http(status: 403, message: _)): finish(.done, done: nil, after: 5)
            case .failure(.http(status: 408, message: _)): finish(.unconfirmed, done: nil)
            case .failure(.http(status: _, message: let reason)): finish(.failed(reason), done: nil)
            case .failure(let error): finish(.failed(error.userMessage), done: nil)
            }
        }
    }

    private func finishBulk(_ action: BulkAction, _ outcome: BulkAction.Outcome, ids: [Int], hidden: Int?, done: String?) {
        if let hidden = hidden {
            loadedDocuments.finishHiding(hidden, areGone: outcome == .done)
            showLoadedDocuments()
            pruneSelection()
            notifyChange()
        }
        if let message = action.message(for: outcome, done: done) { showToast(message.text, isError: message.isError) }
        if action.hasFollowUps, outcome == .done {
            // One more task for every file. Each of them shows as soon as it is through.
            changingFileIDs.formUnion(ids)
            trackServerTasks()
            return
        }
        refreshShownTasks()
        documentsDidChange()
        if action == .mergeAsVersions { refreshVersionInbox() }
        if let open = openDocument?.id, ids.contains(open) { refreshOpenDocument() }
    }

    func fetchSelectionData(
        of documentIDs: [Int]? = nil, completion: @escaping (Result<SelectionData, PaperlessAPIError>) -> Void
    ) {
        let ids = (documentIDs ?? Array(selectedDocumentIDs)).sorted()
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.selectionData(documentIds: ids)))
            }
            return
        }
        apiClient.fetchSelectionData(documentIds: ids, completion: deliver(to: completion))
    }

    // MARK: - Taxonomies & Saved Views CRUD

    func createTaxonomy(
        kind: TaxonomyKind,
        payload: TaxonomyPayload,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                switch kind {
                case .tags: _ = self.demoStore.createTag(payload)
                case .correspondents: _ = self.demoStore.createCorrespondent(payload)
                case .documentTypes: _ = self.demoStore.createDocumentType(payload)
                case .storagePaths: _ = self.demoStore.createStoragePath(payload)
                case .customFields: _ = self.demoStore.createCustomField(payload)
                }
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(()))
            }
            return
        }

        switch kind {
        case .tags:
            apiClient.createTag(payload, completion: deliverTaxonomyChange(to: completion))
        case .correspondents:
            apiClient.createCorrespondent(payload, completion: deliverTaxonomyChange(to: completion))
        case .documentTypes:
            apiClient.createDocumentType(payload, completion: deliverTaxonomyChange(to: completion))
        case .storagePaths:
            apiClient.createStoragePath(payload, completion: deliverTaxonomyChange(to: completion))
        case .customFields:
            apiClient.createCustomField(payload, completion: deliverTaxonomyChange(to: completion))
        }
    }

    /// Makes a tag and tells which one it became, so that it can be given to a document right away.
    func createTag(named name: String, completion: @escaping (Result<Tag, PaperlessAPIError>) -> Void) {
        let payload = TaxonomyPayload(name: name)
        if isDemoMode {
            DispatchQueue.main.async {
                let tag = self.demoStore.createTag(payload)
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(tag))
            }
            return
        }
        apiClient.createTag(payload, completion: deliver(to: completion, onSuccess: { state, tag in
            state.applyLookup(\.tags, .success(state.tags.filter { $0.id != tag.id } + [tag]))
            state.reloadTaxonomies()
        }))
    }

    func updateTaxonomy(
        kind: TaxonomyKind,
        id: Int,
        payload: TaxonomyPayload,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                switch kind {
                case .tags: _ = self.demoStore.updateTag(id: id, payload)
                case .correspondents: _ = self.demoStore.updateCorrespondent(id: id, payload)
                case .documentTypes: _ = self.demoStore.updateDocumentType(id: id, payload)
                case .storagePaths: _ = self.demoStore.updateStoragePath(id: id, payload)
                case .customFields: _ = self.demoStore.updateCustomField(id: id, payload)
                }
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(()))
            }
            return
        }

        switch kind {
        case .tags:
            apiClient.updateTag(id: id, payload, completion: deliverTaxonomyChange(to: completion))
        case .correspondents:
            apiClient.updateCorrespondent(id: id, payload, completion: deliverTaxonomyChange(to: completion))
        case .documentTypes:
            apiClient.updateDocumentType(id: id, payload, completion: deliverTaxonomyChange(to: completion))
        case .storagePaths:
            apiClient.updateStoragePath(id: id, payload, completion: deliverTaxonomyChange(to: completion))
        case .customFields:
            apiClient.updateCustomField(id: id, payload, completion: deliverTaxonomyChange(to: completion))
        }
    }

    func deleteTaxonomy(
        kind: TaxonomyKind,
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                switch kind {
                case .tags: _ = self.demoStore.deleteTag(id: id)
                case .correspondents: _ = self.demoStore.deleteCorrespondent(id: id)
                case .documentTypes: _ = self.demoStore.deleteDocumentType(id: id)
                case .storagePaths: _ = self.demoStore.deleteStoragePath(id: id)
                case .customFields: _ = self.demoStore.deleteCustomField(id: id)
                }
                self.syncFromDemoStore()
                self.leaveDeletedDestination(kind.destination(for: id))
                self.notifyChange()
                completion(.success(()))
            }
            return
        }

        apiClient.deleteTaxonomy(kind: kind, id: id, completion: deliver(to: completion) { state, _ in
            state.reloadTaxonomies()
            state.leaveDeletedDestination(kind.destination(for: id))
        })
    }

    private func deliverTaxonomyChange<Value>(
        to completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> (Result<Value, PaperlessAPIError>) -> Void {
        deliver(to: { result in completion(result.map { _ in () }) }, onSuccess: { state, _ in
            state.reloadTaxonomies()
        })
    }

    /// The page of something deleted has no content any more: show all documents instead.
    private func leaveDeletedDestination(_ deleted: SidebarDestination?) {
        guard let deleted = deleted else { return }
        listMemory[deleted] = nil
        guard destination == deleted else { return }
        destination = .allDocuments
        sortField = .created
        sortReverse = true
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        resetFiltersInternal()
        showRememberedDocuments()
        reloadDocuments()
    }

    func createSavedView(
        _ payload: SavedViewPayload,
        completion: @escaping (Result<SavedViewSaveResult, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                let sv = self.demoStore.createSavedView(payload)
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(SavedViewSaveResult(view: sv)))
            }
            return
        }
        // A new view is shown nowhere yet, so hiding it needs no request.
        apiClient.createSavedView(payload, completion: finishSavingView(
            inSidebar: payload.showInSidebar == true ? true : nil,
            onDashboard: payload.showOnDashboard == true ? true : nil,
            completion
        ))
    }

    func updateSavedView(
        id: Int,
        _ payload: SavedViewPayload,
        completion: @escaping (Result<SavedViewSaveResult, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let sv = self.demoStore.updateSavedView(id: id, payload) {
                    self.syncFromDemoStore()
                    self.notifyChange()
                    completion(.success(SavedViewSaveResult(view: sv)))
                } else {
                    completion(.failure(.http(status: 404, message: "Ansicht nicht gefunden.")))
                }
            }
            return
        }
        apiClient.updateSavedView(id: id, payload, completion: finishSavingView(
            inSidebar: payload.showInSidebar,
            onDashboard: payload.showOnDashboard,
            completion
        ))
    }

    /// The server keeps the view and the places where it is shown apart. Once the view is saved the
    /// whole step counts as done: reported as an error it would be saved a second time.
    private func finishSavingView(
        inSidebar: Bool?,
        onDashboard: Bool?,
        _ completion: @escaping (Result<SavedViewSaveResult, PaperlessAPIError>) -> Void
    ) -> (Result<SavedView, PaperlessAPIError>) -> Void {
        deliver(to: { [weak self] result in
            guard case .success(let view) = result, let self = self else {
                // The answer may have been lost on the way back: then the view is there all the same.
                self?.reloadSavedViews()
                completion(result.map { SavedViewSaveResult(view: $0) })
                return
            }
            var views = self.savedViews
            if let index = views.firstIndex(where: { $0.id == view.id }) {
                views[index] = view
            } else {
                views.append(view)
            }
            self.showSavedViews(views)
            self.reloadSavedViews()

            guard inSidebar != nil || onDashboard != nil else {
                completion(.success(SavedViewSaveResult(view: view)))
                return
            }
            self.apiClient.changeUiSettings({
                try SavedViewSettings.settingVisibility(
                    of: view.id, inSidebar: inSidebar, onDashboard: onDashboard, in: $0
                )
            }, completion: self.deliver(to: { result in
                var visibilityError: String?
                if case .failure(let error) = result { visibilityError = error.userMessage }
                completion(.success(SavedViewSaveResult(view: view, visibilityError: visibilityError)))
            }, onSuccess: { $0.applySavedSettings($1) }))
        })
    }

    private func applySavedSettings(_ settings: [String: AnyCodableValue]) {
        uiSettingsGeneration += 1
        uiSettingsLoadError = nil
        savedViewSettings = SavedViewSettings(settings: settings)
        if let known = uiSettings {
            uiSettings = UiSettings(user: known.user, settings: settings, permissions: known.permissions)
        }
        scheduleSnapshotSave()
        notifyChange(.lookups)
    }

    private func showSavedViews(_ views: [SavedView]) {
        let former = (views: savedViewByID, request: documentQuery?.request)
        guard assign(\.savedViews, views) else { return }
        rebuildLookupTables()
        scheduleSnapshotSave()
        if case .savedView(let id) = destination {
            if let view = savedViewByID[id] {
                follow(view, from: former.views[id], request: former.request)
            } else {
                leaveDeletedDestination(destination)
                showToast("Die geöffnete Ansicht gibt es nicht mehr.")
            }
        }
        notifyChange()
    }

    /// The open view was changed elsewhere, or only now it is known: its list has to follow. A sorting
    /// chosen by the user stays.
    private func follow(_ view: SavedView, from former: SavedView?, request: DocumentQuery.Request?) {
        let sorting = Self.sorting(of: view)
        let isSortedByView = former.map { Self.sorting(of: $0) == (sortField, sortReverse) } ?? true
        let changesSorting = isSortedByView && sorting != (sortField, sortReverse)
        if changesSorting { (sortField, sortReverse) = sorting }
        if changesSorting || documentQuery?.request != request { reloadDocuments() }
    }

    func deleteSavedView(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.deleteSavedView(id: id)
                self.syncFromDemoStore()
                self.leaveDeletedDestination(.savedView(id))
                self.notifyChange()
                completion(.success(()))
            }
            return
        }
        apiClient.deleteSavedView(id: id, completion: deliver(to: completion) { state, _ in
            state.leaveDeletedDestination(.savedView(id))
            state.showSavedViews(state.savedViews.filter { $0.id != id })
            state.reloadSavedViews()
        })
    }

    private func reloadTaxonomies(answered: @escaping () -> Void = {}) {
        guard !isDemoMode, session != nil else { return }
        let group = DispatchGroup()
        func leaving<Value>(
            _ completion: @escaping (Result<Value, PaperlessAPIError>) -> Void
        ) -> (Result<Value, PaperlessAPIError>) -> Void {
            group.enter()
            return reporting({ group.leave() }, completion)
        }
        apiClient.fetchAllTags(completion: leaving(receive { $0.applyLookup(\.tags, $1) }))
        apiClient.fetchAllCorrespondents(completion: leaving(receive { $0.applyLookup(\.correspondents, $1) }))
        apiClient.fetchAllDocumentTypes(completion: leaving(receive { $0.applyLookup(\.documentTypes, $1) }))
        apiClient.fetchAllStoragePaths(completion: leaving(receive { $0.applyLookup(\.storagePaths, $1) }))
        apiClient.fetchAllCustomFields(completion: leaving(receive { $0.applyLookup(\.customFields, $1) }))
        group.notify(queue: .main, execute: answered)
    }

    private func reloadSavedViews(answered: @escaping () -> Void = {}) {
        guard !isDemoMode, session != nil else { return }
        savedViewsGeneration += 1
        let generation = savedViewsGeneration
        apiClient.fetchAllSavedViews(completion: reporting(answered, receive { state, result in
            guard state.savedViewsGeneration == generation else { return }
            var loadError: String?
            switch result {
            case .success(let views):
                state.showSavedViews(views)
            case .failure(.cancelled):
                return
            case .failure(.http(status: 403, message: _)):
                // The user may not see any views, and trying again would not help.
                state.showSavedViews([])
            case .failure(let error):
                loadError = error.userMessage
            }
            if state.assign(\.savedViewsLoadError, loadError) { state.notifyChange(.lookups) }
        }))
    }

    // MARK: - Tasks & Trash

    /// Loads again what depends on the documents after some of them were changed here.
    private func documentsDidChange() {
        refreshDocuments()
        countersDidChange()
    }

    private func countersDidChange() {
        savedViewCounts.documentsDidChange()
        refreshStatistics()
    }

    /// Documents have got back what an action had changed, or are back from the trash.
    func documentsCameBack(_ ids: Set<Int>, fromTrash: Bool) {
        listMemory = [:]
        documentsDidChange()
        if fromTrash { refreshTrash() }
        if let open = openDocument?.id, ids.contains(open) { refreshOpenDocument() }
    }

    /// Only one document is different now, so nothing else is loaded, unless it may belong elsewhere.
    private func showSavedDocument(_ updated: PaperlessDocument, previous: PaperlessDocument?, textChanged: Bool) {
        // An answer on its way may still be from before.
        let isListCurrent = !isLoading && !isRefreshingList && documents.contains { $0.id == updated.id }
        let effect = previous.map {
            listRules.effect(from: DocumentTraits($0), to: DocumentTraits(updated), textChanged: textChanged)
        }
        if let previous = previous, inboxTags.contain(previous) != inboxTags.contain(updated) {
            // The server tells the number a little later.
            inboxCount = max(0, inboxCount + (inboxTags.contain(updated) ? 1 : -1))
        }
        replaceDocumentInMemory(updated)
        listMemory = [:]
        switch effect {
        case .stays? where isListCurrent: rememberFirstPage()
        case .leaves? where isListCurrent: takeOffList([updated.id])
        default: refreshDocuments()
        }
        countersDidChange()
    }

    private var listRules: DocumentListRules {
        DocumentListRules(
            request: documentQuery?.request ?? .nothing,
            sortField: sortField,
            inboxTagIDs: inboxTags.ids
        )
    }

    private func refreshStatistics(answered: @escaping () -> Void = {}) {
        guard !isDemoMode, session != nil else { return }
        let generation = savedViewCounts.generation
        apiClient.fetchStatistics(completion: reporting(answered, receive { state, result in
            // Documents have changed since. The numbers from after that are on their way.
            guard state.savedViewCounts.generation == generation else { return }
            if case .success(let stats) = result { state.show(stats) }
        }))
    }

    private func show(_ stats: Statistics) {
        let isNewCount = assign(\.inboxCount, stats.documentsInbox ?? 0)
        guard assign(\.statistics, stats) || isNewCount else { return }
        scheduleSnapshotSave()
        notifyChange(.counters)
    }

    /// The file of a document is another one now: nothing made from the old one may be shown again.
    private func documentFileDidChange(_ documentId: Int, origin: UUID? = nil) {
        DragFileManager.shared.invalidateCache(for: documentId)
        ThumbnailCache.shared.invalidate(documentIDs: [documentId])
        refreshDocuments()
        refreshVersionInbox()
        announceNewFile(of: documentId, origin: origin)
    }

    /// Taken along with whatever is made from the files, see `hasNewerFile`.
    func fileMark(of ids: [Int]) -> FileChangeLog.Mark { fileChanges.mark(of: ids) }

    /// Whether the document has got another file since then or is about to: its original has to stay.
    func hasNewerFile(_ id: Int, since mark: FileChangeLog.Mark) -> Bool {
        changingFileIDs.contains(id) || fileChanges.hasNewerFile(id, since: mark)
    }

    /// For everybody who has the file open. `origin` is the window that made it and shows it already.
    private func announceNewFile(of documentId: Int, origin: UUID? = nil) {
        fileChanges.changed(documentId)
        var details: [String: Any] = ["documentId": documentId]
        if let origin = origin { details["origin"] = origin }
        NotificationCenter.default.post(name: .paperlessDocumentFileDidChange, object: self, userInfo: details)
    }

    /// Calls back once the server has processed all these uploads, or as soon as one failed.
    /// An accepted upload may still be turned down, so nothing may be deleted before.
    /// Ends with the error 403 at once if the user may not look at tasks.
    /// - Parameters:
    ///   - maximumQuestions: The default is about half an hour; text recognition of a long scan takes its time.
    func waitForServerTasks(
        _ taskIds: [String],
        maximumQuestions: Int = 450,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            completion(.success(()))
            return
        }
        pollServerTasks(
            ServerTaskWait(taskIds: taskIds), attempt: 0, limit: maximumQuestions,
            epoch: sessionEpoch.current, completion: completion
        )
    }

    private func pollServerTasks(
        _ wait: ServerTaskWait,
        attempt: Int,
        limit: Int,
        epoch: SessionEpoch.Ticket,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        guard sessionEpoch.isCurrent(epoch) else {
            completion(.failure(.cancelled))
            return
        }
        switch wait.outcome {
        case .succeeded:
            completion(.success(()))
            return
        case .failed(let task):
            completion(.failure(.http(status: 422, message: TaskPresentation.message(for: task) ?? "Verarbeitung fehlgeschlagen.")))
            return
        case .waiting:
            break
        }
        guard attempt < limit, let next = wait.open.first else {
            completion(.failure(.http(status: 408, message: "Der Server ist mit der Verarbeitung noch nicht fertig.")))
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + ServerTaskWait.pause(beforeQuestion: attempt)) { [weak self] in
            guard let self = self, self.sessionEpoch.isCurrent(epoch) else {
                completion(.failure(.cancelled))
                return
            }
            self.apiClient.fetchTasks(pageSize: 100, taskId: next, completion: self.receiveAlways { state, result in
                guard let state = state else {
                    completion(.failure(.cancelled))
                    return
                }
                var updated = wait
                switch result {
                case .success(let list): updated.update(with: list.results)
                case .failure(.http(status: 403, _)):
                    completion(.failure(.http(status: 403, message: "Dein Konto darf die Aufgaben des Servers nicht sehen.")))
                    return
                case .failure: break
                }
                // Go on at once with the next part if this one is through.
                let isNext = updated.open.first != next
                state.pollServerTasks(
                    updated, attempt: isNext ? 0 : attempt + 1, limit: limit,
                    epoch: epoch, completion: completion
                )
            })
        }
    }

    static let hasNewerVersion = PaperlessAPIError.network("Es gibt inzwischen eine neuere Version.")

    /// Moves the original to the trash, but only after the server has made documents out of all uploads.
    /// It stays if it gets a newer file until then. To be called while the uploads show its current one.
    /// - Parameter archiveNumber: The number of the original, which goes on with the first of them.
    func deleteOriginal(
        id: Int, archiveNumber: Int? = nil, after taskIds: [String],
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        pendingOriginalDeletions += 1
        let epoch = sessionEpoch.current
        let mark = fileMark(of: [id])
        waitForServerTasks(taskIds) { [weak self] result in
            guard let self = self else { return }
            func finish(_ result: Result<Void, PaperlessAPIError>) {
                if self.sessionEpoch.isCurrent(epoch) { self.pendingOriginalDeletions -= 1 }
                completion(result)
            }
            if case .failure(let error) = result { return finish(.failure(error)) }
            func delete() {
                guard !self.hasNewerFile(id, since: mark) else { return finish(.failure(Self.hasNewerVersion)) }
                self.deleteDocument(id: id, isUndoable: false, completion: finish)
            }
            guard let number = archiveNumber, let first = taskIds.first, !self.hasNewerFile(id, since: mark) else {
                return delete()
            }
            self.handOverArchiveNumber(number, from: id, toResultOf: first) { problem in
                guard let problem = problem else { return delete() }
                finish(.failure(.network("Die Archivnummer ließ sich nicht übertragen. \(problem)")))
            }
        }
    }

    /// Follows server-side processing (consume, OCR, merge …) and loads the affected data again as parts
    /// of it are done. Quiet: the UI is only notified when the counters change.
    /// - Parameter expectsResult: Whether something was started here that has to show in the end.
    func trackServerTasks(expectsResult: Bool = true) {
        guard !isDemoMode, session != nil else { return }
        pollTasks(after: taskPolling.start(expectsResult: expectsResult, now: Date()))
    }

    private func pollTasks(after delay: TimeInterval) {
        taskPollItem?.cancel()
        let epoch = sessionEpoch.current
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.sessionEpoch.isCurrent(epoch), self.session != nil else { return }
            self.apiClient.fetchTaskStatusCounts(includingAcknowledged: true, completion: self.receive { state, result in
                let counts: PaperlessTaskStatusCounts
                switch result {
                case .success(let answer):
                    counts = answer
                case .failure(let error):
                    if let pause = state.taskPolling.failed() { return state.pollTasks(after: pause) }
                    // Nobody will tell when the server is through, so this has to be enough time. Without a
                    // connection the open files stay; `loadTaskCounts` catches up.
                    if !error.isTemporary {
                        state.showFinishedTasks()
                        state.announceChangedFiles()
                    }
                    return
                }
                let step = state.taskPolling.answered(counts, loaded: state.documents.count, now: Date())
                if step.reloadsDocuments { state.showFinishedTasks() }
                if let pause = step.pause {
                    if step.countsChanged { state.refreshShownTasks() }
                    state.pollTasks(after: pause)
                } else {
                    state.announceChangedFiles()
                    state.refreshShownTasks()
                }
            })
        }
        taskPollItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func showFinishedTasks() {
        if !changingFileIDs.isEmpty {
            // The server may keep checksum and date, which name the cached preview.
            ThumbnailCache.shared.invalidate(documentIDs: Array(changingFileIDs))
            DragFileManager.shared.invalidateCache(for: changingFileIDs)
        }
        documentsDidChange()
        refreshVersionInbox()
        refreshOpenDocument()
    }

    /// Only once everything is through: whoever has such a file open loads it again and leaves its editor.
    private func announceChangedFiles() {
        let changed = changingFileIDs
        changingFileIDs = []
        guard !changed.isEmpty else { return }
        ThumbnailCache.shared.invalidate(documentIDs: Array(changed))
        DragFileManager.shared.invalidateCache(for: changed)
        for id in changed { announceNewFile(of: id) }
    }

    private func refreshOpenDocument() {
        guard let openID = openDocument?.id else { return }
        fetchFullDocument(id: openID) { [weak self] result in
            if case .success(let full) = result { self?.adoptFullDocument(full) }
        }
    }

    /// The tasks themselves only where they can be seen, elsewhere just their number.
    private func refreshShownTasks() {
        guard !isDemoMode, destination != .tasks, !isUploadWindowOpen else { return refreshTasks() }
        guard session != nil else { return }
        apiClient.fetchTaskStatusCounts(completion: receive { state, result in
            guard case .success(let counts) = result, state.assign(\.taskCounts, counts) else { return }
            state.notifyChange(.tasks)
        })
    }

    /// Replaces the open (possibly truncated) list entry with the fully loaded document.
    func adoptFullDocument(_ full: PaperlessDocument) {
        guard openDocument?.id == full.id, openDocument != full else { return }
        replaceDocumentInMemory(full)
    }

    func refreshTasks(completion: (() -> Void)? = nil) {
        if isDemoMode {
            DispatchQueue.main.async {
                self.syncFromDemoStore()
                self.isLoadingTasks = false
                self.notifyChange()
                completion?()
            }
            return
        }
        guard session != nil else {
            completion?()
            return
        }
        if let completion = completion { tasksCompletions.append(completion) }
        guard tasksGate.begin() else { return }
        if allTasks.isEmpty { isLoadingTasks = true }
        notifyChange(.tasks)
        let epoch = sessionEpoch.current
        let group = DispatchGroup()

        group.enter()
        apiClient.fetchTaskStatusCounts(completion: receiveAlways { state, result in
            if case .success(let counts) = result { state?.taskCounts = counts }
            group.leave()
        })

        group.enter()
        // The page lists everything there is to act on; elsewhere the newest are enough.
        loadTasks(page: 1, limit: destination == .tasks ? AppState.maximumListedTasks : taskPageSize, loaded: []) {
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return }
            self.isLoadingTasks = false
            self.notifyChange(.tasks)
            let again = self.tasksGate.finish()
            if again {
                self.refreshTasks()
            } else {
                let waiting = self.tasksCompletions
                self.tasksCompletions = []
                waiting.forEach { $0() }
            }
        }
    }

    private func loadTasks(page: Int, limit: Int, loaded: [PaperlessTask], done: @escaping () -> Void) {
        apiClient.fetchTasks(
            page: page,
            pageSize: taskPageSize,
            ordering: "-date_created",
            completion: receiveAlways { state, result in
                guard let state = state, case .success(let list) = result else {
                    if case .failure(let error) = result { state?.tasksError = error.userMessage }
                    done()
                    return
                }
                state.tasksError = nil
                let known = Set(loaded.map { $0.id })
                let all = loaded + list.results.filter { !known.contains($0.id) }
                state.tasksTotalCount = max(list.count, all.count)
                if all.count >= state.allTasks.count || list.next == nil || all.count >= limit {
                    state.assign(\.allTasks, all)
                    state.activeTasks = all.filter { $0.status == .pending || $0.status == .started }
                }
                if list.next != nil, all.count < limit, !list.results.isEmpty {
                    state.isLoadingTasks = false
                    state.notifyChange(.tasks)
                    state.loadTasks(page: page + 1, limit: limit, loaded: all, done: done)
                } else {
                    done()
                }
            }
        )
    }

    /// Like `receive`, but also runs (without a state) when the session has changed.
    private func receiveAlways<Value>(
        _ handler: @escaping (AppState?, Result<Value, PaperlessAPIError>) -> Void
    ) -> (Result<Value, PaperlessAPIError>) -> Void {
        let epoch = sessionEpoch.current
        return { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else {
                    handler(nil, result)
                    return
                }
                handler(self, result)
            }
        }
    }

    func acknowledgeTasks(ids: [Int], completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.acknowledgeTasks(ids: ids)
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(()))
            }
            return
        }
        apiClient.acknowledgeTasks(ids: ids, completion: deliver(to: { result in
            completion(result.map { _ in () })
        }, onSuccess: { state, _ in
            state.refreshTasks()
        }))
    }

    func acknowledgeAllTasks(completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.acknowledgeAllTasks()
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(()))
            }
            return
        }
        apiClient.acknowledgeAllTasks(completion: deliver(to: { result in
            completion(result.map { _ in () })
        }, onSuccess: { state, _ in
            state.refreshTasks()
        }))
    }

    func refreshTrash(completion: (() -> Void)? = nil) {
        if isDemoMode {
            DispatchQueue.main.async {
                self.syncFromDemoStore()
                self.isLoadingTrash = false
                self.notifyChange()
                completion?()
            }
            return
        }
        guard session != nil else {
            completion?()
            return
        }
        trashGeneration += 1
        if trashedDocuments.isEmpty { isLoadingTrash = true }
        notifyChange(.trash)
        loadTrash(page: 1, loaded: [], generation: trashGeneration) { completion?() }
    }

    /// Shows page after page until the whole trash is listed.
    private func loadTrash(
        page: Int,
        loaded: [PaperlessDocument],
        generation: Int,
        done: @escaping () -> Void
    ) {
        apiClient.fetchTrash(page: page, pageSize: trashPageSize, completion: receiveAlways { state, result in
            guard let state = state, state.trashGeneration == generation else {
                done()
                return
            }
            state.isLoadingTrash = false
            var hasMore = false
            switch result {
            case .failure(let error):
                state.trashError = error.userMessage
            case .success(let res):
                state.trashError = nil
                let all = DocumentSelection.appending(res.results, to: loaded)
                hasMore = res.next != nil && !res.results.isEmpty
                state.trashedTotalCount = res.count
                // A longer list stays until the new one has caught up, so nothing jumps.
                if !hasMore || all.count >= state.trashedDocuments.count { state.assign(\.trashedDocuments, all) }
                if hasMore { state.loadTrash(page: page + 1, loaded: all, generation: generation, done: done) }
            }
            state.notifyChange(.trash)
            if !hasMore { done() }
        })
    }

    func restoreFromTrash(documentIds: [Int], completion: @escaping (Result<TrashActionResponse, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.restoreFromTrash(documentIds: documentIds)
                self.refreshDocuments()
                completion(.success(res))
            }
            return
        }
        apiClient.restoreFromTrash(documentIds: documentIds, completion: deliver(to: completion) { state, _ in
            state.removeFromTrashInMemory(documentIds)
            state.refreshTrash()
            state.documentsDidChange()
        })
    }

    func emptyTrash(documentIds: [Int]? = nil, completion: @escaping (Result<TrashActionResponse, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.emptyTrash(documentIds: documentIds)
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(res))
            }
            return
        }
        apiClient.emptyTrash(documentIds: documentIds, completion: deliver(to: completion) { state, _ in
            state.removeFromTrashInMemory(documentIds)
            state.refreshTrash()
        })
    }

    private func removeFromTrashInMemory(_ ids: [Int]?) {
        let before = trashedDocuments.count
        if let ids = ids {
            let gone = Set(ids)
            trashedDocuments.removeAll { gone.contains($0.id) }
            trashedTotalCount = max(trashedDocuments.count, trashedTotalCount - (before - trashedDocuments.count))
        } else {
            trashedDocuments = []
            trashedTotalCount = 0
        }
    }

    // MARK: - Global Search & Autocomplete

    /// The returned request can be cancelled when a newer search replaces it.
    @discardableResult
    func globalSearch(
        query: String,
        dbOnly: Bool = false,
        completion: @escaping (Result<GlobalSearchResult, PaperlessAPIError>) -> Void
    ) -> URLSessionTask? {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.globalSearch(query: query)))
            }
            return nil
        }
        return apiClient.globalSearch(query: query, dbOnly: dbOnly, completion: deliver(to: completion))
    }

    @discardableResult
    func searchAutocomplete(
        term: String,
        limit: Int = 8,
        completion: @escaping (Result<[String], PaperlessAPIError>) -> Void
    ) -> URLSessionTask? {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.searchAutocomplete(term: term, limit: limit)))
            }
            return nil
        }
        return apiClient.searchAutocomplete(term: term, limit: limit, completion: deliver(to: completion))
    }

    // MARK: - Studium API / Demo Bridge

    /// - Parameters:
    ///   - dataChanged: the app just changed study data, or the user asked for a refresh. The study
    ///     page in view loads again right away. Otherwise that only happens if the answer differs
    ///     from the last one.
    ///   - opensPage: a study page is just being opened and loads its data itself.
    func refreshStudiumSummary(dataChanged: Bool = false, opensPage: Bool = false) {
        if isDemoMode {
            let problems = studiumDemoStore.problems()
            studiumApiState = studiumDemoStore.apiState
            studiumDocumentProblemCount = StudiumLogic.countProblems(problems)
            studiumPendingEventCount = studiumDemoStore.pendingEvents().count
            if dataChanged || lastStudiumProblems != problems {
                studiumDataVersion += 1
                lastStudiumProblems = problems
                forgetStudiumBadges()
                NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
            }
            loadStudiumBadgesForCurrentDocuments()
            notifyChange([.studium, .counters])
            return
        }
        guard session != nil else { return }
        if dataChanged {
            studiumDataVersion += 1
            studiumProblemsLoad.invalidate()
            studiumPendingLoad.invalidate()
            forgetStudiumBadges()
            notifyChange(.studium)
        }
        if dataChanged || opensPage { isStudiumPageUpToDate = true }
        // The running one never ends with an answer from before a change.
        guard !isLoadingStudiumSummary else { return }
        isLoadingStudiumSummary = true
        let epoch = sessionEpoch.current
        studiumClient.loadApiState(force: false) { [weak self] apiState in
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return }
                self.studiumApiState = apiState
                self.fetchStudiumPendingEvents { _ in }
                self.fetchStudiumProblems { [weak self] result in
                    guard let self = self, self.sessionEpoch.isCurrent(epoch) else { return }
                    self.isLoadingStudiumSummary = false
                    self.applyStudiumSummary(result)
                }
            }
        }
    }

    private func applyStudiumSummary(_ result: Result<[StudiumProblemItem], PaperlessAPIError>) {
        let isPageUpToDate = isStudiumPageUpToDate
        isStudiumPageUpToDate = false
        if case .success(let items) = result, items != lastStudiumProblems {
            // The first answer is no change: a study page loads its data itself.
            let isFirst = lastStudiumProblems == nil
            lastStudiumProblems = items
            studiumDocumentProblemCount = StudiumLogic.countProblems(items)
            if !isFirst {
                forgetStudiumBadges()
                if !isPageUpToDate { studiumDataVersion += 1 }
            }
            NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
        }
        loadStudiumBadgesForCurrentDocuments()
        notifyChange([.studium, .counters])
    }

    /// Asks once more what the server can do. If that has changed, the page in view loads again by
    /// itself; `whenUnchanged` is for the other case.
    func reloadStudiumApiState(whenUnchanged: @escaping () -> Void) {
        let version = studiumDataVersion
        studiumClient.loadApiState(force: true) { [weak self] _ in
            DispatchQueue.main.async {
                if self?.studiumDataVersion == version { whenUnchanged() }
            }
        }
    }

    /// All badges are asked for again; what is still on its way no longer counts.
    private func forgetStudiumBadges() {
        badgeRequestedIDs = []
        badgeGeneration += 1
    }

    /// Asks only for documents whose badge is not known yet.
    func loadStudiumBadgesForCurrentDocuments() {
        var wanted = documents.map { $0.id }
        if destination == .dashboard { wanted += previewDocumentIDs.subtracting(wanted) }
        let ids = wanted.filter { !badgeRequestedIDs.contains($0) }
        // The last step of a start asks for all of them.
        guard !ids.isEmpty, initialLoad?.isHoldingBack != true else { return }
        if isDemoMode {
            badgeRequestedIDs.formUnion(ids)
            applyBadges(studiumDemoStore.badges(for: ids), requested: ids)
            return
        }
        guard session != nil else { return }
        badgeRequestedIDs.formUnion(ids)
        let generation = badgeGeneration
        studiumClient.fetchAssignments(documentIds: ids, completion: receive { state, result in
            // All of them are asked for again since then.
            guard state.badgeGeneration == generation else { return }
            switch result {
            case .success(let badges):
                state.applyBadges(badges, requested: ids)
            case .failure:
                // Another list or page may ask again.
                state.badgeRequestedIDs.subtract(ids)
            }
        })
    }

    /// The previews of several views arrive one after the other; one request is enough for all of them.
    func loadStudiumBadges(forPreviews previews: [PaperlessDocument]) {
        let ids = previews.map { $0.id }
        guard !previewDocumentIDs.isSuperset(of: ids) || !badgeRequestedIDs.isSuperset(of: ids) else { return }
        previewDocumentIDs.formUnion(ids)
        previewBadgesItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.loadStudiumBadgesForCurrentDocuments() }
        previewBadgesItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: item)
    }

    private func applyBadges(_ badges: [StudiumAssignmentBadge], requested ids: [Int]) {
        var map = studiumBadgesByDocID
        for id in ids { map[id] = nil }
        for badge in badges { map[badge.document] = badge }
        if assign(\.studiumBadgesByDocID, map) { notifyChange(.badges) }
    }

    /// The server renames the document along with the assignment.
    private func applyAssignedTitle(_ title: String?, documentId: Int) {
        guard let title = title, !title.isEmpty else { return }
        if let known = documents.first(where: { $0.id == documentId }) ?? openDocument, known.id == documentId,
           known.title != title || openDocument?.title != title {
            let full = openDocument?.id == documentId ? openDocument : nil
            replaceDocumentInMemory((full ?? known).withTitle(title))
        }
    }

    func fetchStudiumCalendar(start: String, end: String, completion: @escaping (Result<StudiumCalendarResponse, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.calendar(start: start, end: end))) }
            return
        }
        studiumClient.fetchCalendar(start: start, end: end, completion: deliver(to: completion))
    }

    func fetchStudiumEvents(query: StudiumEventQuery = StudiumEventQuery(), completion: @escaping (Result<[StudiumEvent], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.events(query: query))) }
            return
        }
        studiumClient.fetchEvents(query: query, completion: deliver(to: completion))
    }

    func fetchStudiumEvent(id: Int, completion: @escaping (Result<StudiumEvent, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let ev = self.studiumDemoStore.event(id: id) { completion(.success(ev)) }
                else { completion(.failure(.http(status: 404, message: "Termin nicht gefunden."))) }
            }
            return
        }
        studiumClient.fetchEvent(id: id, completion: deliver(to: completion))
    }

    func patchStudiumEvent(id: Int, patch: StudiumEventPatch, completion: @escaping (Result<StudiumEvent, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let ev = self.studiumDemoStore.patchEvent(id: id, patch: patch) {
                    self.refreshStudiumSummary(dataChanged: true)
                    completion(.success(ev))
                } else {
                    completion(.failure(.http(status: 404, message: "Termin nicht gefunden.")))
                }
            }
            return
        }
        studiumClient.patchEvent(id: id, patch: patch, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func fetchStudiumPendingEvents(completion: @escaping (Result<[StudiumEvent], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.pendingEvents())) }
            return
        }
        studiumPendingLoad.get({ [weak self] finish in
            guard let self = self else { return finish(.failure(.cancelled)) }
            self.studiumClient.fetchPendingEvents(completion: self.deliver(to: finish))
        }, completion: { [weak self] result in
            if let self = self, case .success(let events) = result, self.studiumPendingEventCount != events.count {
                self.studiumPendingEventCount = events.count
                self.notifyChange([.studium, .counters])
            }
            completion(result)
        })
    }

    func fetchStudiumDocumentAssignment(documentId: Int, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.documentAssignment(for: documentId))) }
            return
        }
        studiumClient.fetchDocumentAssignment(documentId: documentId, completion: deliver(to: completion))
    }

    func setStudiumDocumentAssignment(documentId: Int, eventId: Int?, renameTitle: Bool, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.setDocumentAssignment(documentId: documentId, eventId: eventId, renameTitle: renameTitle)
                if let newTitle = res.title, !newTitle.isEmpty {
                    if let updated = self.demoStore.patchDocument(id: documentId, patch: DocumentPatch(title: .value(newTitle))) {
                        self.replaceDocumentInMemory(updated)
                    }
                    self.refreshDocuments()
                }
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(res))
            }
            return
        }
        studiumClient.setDocumentAssignment(documentId: documentId, eventId: eventId, renameTitle: renameTitle, completion: deliver(to: completion) { state, result in
            state.applyAssignedTitle(result.title, documentId: documentId)
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func setStudiumDismissedHints(documentId: Int, hints: [StudiumHint], completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.setDismissedHints(documentId: documentId, hints: hints)
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(res))
            }
            return
        }
        studiumClient.setDocumentDismissedHints(documentId: documentId, hints: hints, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func resetStudiumDocumentAssignment(documentId: Int, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.resetDocumentAssignment(documentId: documentId)
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(res))
            }
            return
        }
        studiumClient.resetDocumentAssignment(documentId: documentId, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func previewStudiumDocumentAssignment(documentId: Int, eventId: Int?, completion: @escaping (Result<StudiumAssignmentPreview, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewAssignment(documentId: documentId, eventId: eventId))) }
            return
        }
        studiumClient.previewDocumentAssignment(documentId: documentId, eventId: eventId, completion: deliver(to: completion))
    }

    func renameStudiumDocument(documentId: Int, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.renameDocument(documentId: documentId)
                if let newTitle = res.title, !newTitle.isEmpty {
                    if let updated = self.demoStore.patchDocument(id: documentId, patch: DocumentPatch(title: .value(newTitle))) {
                        self.replaceDocumentInMemory(updated)
                    }
                    self.refreshDocuments()
                }
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(res))
            }
            return
        }
        studiumClient.renameDocumentForAssignment(documentId: documentId, completion: deliver(to: completion) { state, result in
            state.applyAssignedTitle(result.title, documentId: documentId)
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func fetchStudiumProblems(completion: @escaping (Result<[StudiumProblemItem], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.problems())) }
            return
        }
        studiumProblemsLoad.get({ [weak self] finish in
            guard let self = self else { return finish(.failure(.cancelled)) }
            self.studiumClient.fetchProblems(completion: self.deliver(to: finish))
        }, completion: completion)
    }

    /// Events that can be offered for documents without one, by document; nothing if they could not be loaded.
    func fetchStudiumSuggestions(
        for items: [StudiumProblemItem], completion: @escaping ([Int: [StudiumEvent]]?) -> Void
    ) {
        let wanted = items.filter { StudiumLogic.offersEvents($0.problem) }
        guard !wanted.isEmpty, let period = StudiumLogic.suggestionPeriod(for: wanted) else {
            DispatchQueue.main.async { completion([:]) }
            return
        }
        let group = DispatchGroup()
        var series: [StudiumSeries]?
        var events: [StudiumEvent]?
        var documents: [StudiumCandidateDocument]?

        group.enter()
        fetchStudiumSeries { result in
            series = try? result.get()
            group.leave()
        }
        group.enter()
        fetchStudiumEvents(query: StudiumEventQuery(start: period.start, end: period.end)) { result in
            events = try? result.get()
            group.leave()
        }
        group.enter()
        fetchCandidateDocuments(for: wanted) { found in
            documents = found
            group.leave()
        }
        group.notify(queue: .main) {
            guard let series = series, let events = events, let documents = documents else { return completion(nil) }
            completion(StudiumLogic.problemSuggestions(
                items: wanted, documents: documents, events: events, series: series
            ))
        }
    }

    /// The list of problems has neither the module's number nor the tags of a document.
    private func fetchCandidateDocuments(
        for items: [StudiumProblemItem], completion: @escaping ([StudiumCandidateDocument]?) -> Void
    ) {
        if isDemoMode {
            let documents = items.map { item in
                StudiumCandidateDocument(
                    id: item.document.id, documentType: item.document.documentType, tags: [],
                    created: item.document.created,
                    correspondent: studiumModules.first { $0.name == item.document.correspondentName }?.id
                )
            }
            DispatchQueue.main.async { completion(documents) }
            return
        }
        // Everything beyond that is still assigned with "Termin wählen …".
        let ids = items.prefix(100).map { String($0.document.id) }
        apiClient.fetchDocuments(
            page: 1, pageSize: ids.count, extraQuery: ["id__in": ids.joined(separator: ",")], fields: .eventCandidates,
            completion: deliver(to: { (result: Result<Results<PaperlessDocument>, PaperlessAPIError>) in
                completion((try? result.get())?.results.map { document in
                    StudiumCandidateDocument(
                        id: document.id, documentType: document.documentType, tags: document.tags,
                        created: document.created, correspondent: document.correspondent
                    )
                })
            })
        )
    }

    func fetchStudiumDismissedHints(completion: @escaping (Result<[StudiumProblemItem], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.dismissedHints())) }
            return
        }
        studiumClient.fetchDismissedHints(completion: deliver(to: completion))
    }

    func fetchStudiumManualAssignments(completion: @escaping (Result<[StudiumManualAssignment], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.manualAssignments())) }
            return
        }
        studiumClient.fetchManualAssignments(completion: deliver(to: completion))
    }

    func fetchStudiumSeries(completion: @escaping (Result<[StudiumSeries], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.allSeries())) }
            return
        }
        studiumClient.fetchSeries(completion: deliver(to: completion))
    }

    func createStudiumSeries(_ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let s = self.studiumDemoStore.createSeries(payload)
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(s))
            }
            return
        }
        studiumClient.createSeries(payload, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func updateStudiumSeries(id: Int, _ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let s = self.studiumDemoStore.updateSeries(id: id, payload) {
                    self.refreshStudiumSummary(dataChanged: true)
                    completion(.success(s))
                } else {
                    completion(.failure(.http(status: 404, message: "Serie nicht gefunden.")))
                }
            }
            return
        }
        studiumClient.updateSeries(id: id, payload, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func deleteStudiumSeries(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.studiumDemoStore.deleteSeries(id: id)
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(()))
            }
            return
        }
        studiumClient.deleteSeries(id: id, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func previewCreateStudiumSeries(_ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewCreateSeries(payload))) }
            return
        }
        studiumClient.previewCreateSeries(payload, completion: deliver(to: completion))
    }

    func previewUpdateStudiumSeries(id: Int, _ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewUpdateSeries(id: id, payload))) }
            return
        }
        studiumClient.previewUpdateSeries(id: id, payload, completion: deliver(to: completion))
    }

    func previewDeleteStudiumSeries(id: Int, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewDeleteSeries(id: id))) }
            return
        }
        studiumClient.previewDeleteSeries(id: id, completion: deliver(to: completion))
    }

    func fetchStudiumLectureFreePeriods(completion: @escaping (Result<[StudiumLectureFreePeriod], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.allLectureFreePeriods())) }
            return
        }
        studiumClient.fetchLectureFreePeriods(completion: deliver(to: completion))
    }

    func createStudiumLectureFreePeriod(_ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let p = self.studiumDemoStore.createLectureFreePeriod(payload)
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(p))
            }
            return
        }
        studiumClient.createLectureFreePeriod(payload, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func updateStudiumLectureFreePeriod(id: Int, _ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let p = self.studiumDemoStore.updateLectureFreePeriod(id: id, payload) {
                    self.refreshStudiumSummary(dataChanged: true)
                    completion(.success(p))
                } else {
                    completion(.failure(.http(status: 404, message: "Zeitraum nicht gefunden.")))
                }
            }
            return
        }
        studiumClient.updateLectureFreePeriod(id: id, payload, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func deleteStudiumLectureFreePeriod(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.studiumDemoStore.deleteLectureFreePeriod(id: id)
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(()))
            }
            return
        }
        studiumClient.deleteLectureFreePeriod(id: id, completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    func previewCreateStudiumLectureFreePeriod(_ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewCreateLectureFreePeriod(payload))) }
            return
        }
        studiumClient.previewCreateLectureFreePeriod(payload, completion: deliver(to: completion))
    }

    func previewUpdateStudiumLectureFreePeriod(id: Int, _ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewUpdateLectureFreePeriod(id: id, payload))) }
            return
        }
        studiumClient.previewUpdateLectureFreePeriod(id: id, payload, completion: deliver(to: completion))
    }

    func previewDeleteStudiumLectureFreePeriod(id: Int, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewDeleteLectureFreePeriod(id: id))) }
            return
        }
        studiumClient.previewDeleteLectureFreePeriod(id: id, completion: deliver(to: completion))
    }

    func fetchStudiumSyncState(completion: @escaping (Result<StudiumSyncState, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.syncState())) }
            return
        }
        studiumClient.fetchSyncState(completion: deliver(to: completion))
    }

    func runStudiumSync(completion: @escaping (Result<StudiumSyncState, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let s = self.studiumDemoStore.runSync()
                self.refreshStudiumSummary(dataChanged: true)
                completion(.success(s))
            }
            return
        }
        studiumClient.runSync(completion: deliver(to: completion) { state, _ in
            state.refreshStudiumSummary(dataChanged: true)
        })
    }

    // MARK: - Internal Helpers

    private func replaceDocumentInMemory(_ updated: PaperlessDocument) {
        loadedDocuments.replace(updated)
        showLoadedDocuments()
        if openDocument?.id == updated.id {
            openDocument = updated
        }
        notifyChange()
    }

    /// Takes documents off the list that are not part of it any more. The others stay where they are.
    private func takeOffList(_ ids: Set<Int>) {
        loadedDocuments.remove(ids)
        showLoadedDocuments()
        pruneSelection()
        notifyChange()
        if destination == .dashboard || isLoading || isRefreshingList || isLoadingMore {
            // Few are shown there, or an answer on its way may still contain them.
            refreshDocuments()
        } else if documents.count < pageSize / 2 {
            // Too few for scrolling on, which is what loads the next page otherwise.
            loadNextPageIfNeeded()
        }
    }

    func endSelection() {
        selectedDocumentIDs.removeAll()
        isSelectionMode = false
    }

    /// What the shown list asks for, `nil` on pages without one.
    var listRequest: DocumentQuery.Request? { documentQuery?.request }

    /// `nil` on pages without a document list.
    private var documentQuery: DocumentQuery? {
        let page: DocumentQuery.Page
        switch destination {
        case .allDocuments, .dashboard: page = .all
        case .inbox: page = .inbox
        case .savedView(let id): page = .savedView(savedViewByID[id])
        case .tag(let id): page = .tag(id)
        case .correspondent(let id): page = .correspondent(id)
        case .documentType(let id): page = .documentType(id)
        default: return nil
        }
        return DocumentQuery(
            page: page,
            tagIDs: selectedTagIDs,
            correspondents: correspondentFilter,
            documentTypes: documentTypeFilter,
            advanced: advancedFilter,
            searchText: searchText,
            similarTo: moreLikeDocumentID
        )
    }

    /// Ends loading without having asked the server.
    private func finishLoadingWithoutRequest(error: String? = nil) {
        isRefreshingList = false
        isLoading = false
        hasMorePages = false
        errorMessage = error
        pruneSelection()
        notifyChange()
        listDidAnswer()
    }

    private func resetFiltersInternal() {
        searchDebounceItem?.cancel()
        searchText = ""
        selectedTagIDs.removeAll()
        correspondentFilter.clear()
        documentTypeFilter.clear()
        advancedFilter = AdvancedFilterState()
        moreLikeDocumentID = nil
    }

    private func rebuildLookupTables() {
        tagByID = Dictionary(tags.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        correspondentByID = Dictionary(correspondents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        documentTypeByID = Dictionary(documentTypes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        storagePathByID = Dictionary(storagePaths.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        customFieldByID = Dictionary(customFields.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        savedViewByID = Dictionary(savedViews.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        inboxTags = InboxTags(tags)
    }

    /// Reports a change. Everything reported in one pass of the run loop is announced together.
    private func notifyChange(_ change: StateChange = .all) {
        changes.add(change)
    }

    /// Announces pending changes right away, for snapshots of the window.
    func flushPendingChanges() {
        changes.flush()
    }
}

private extension TaxonomyKind {
    /// The page that lists the documents of one entry.
    func destination(for id: Int) -> SidebarDestination? {
        switch self {
        case .tags: return .tag(id)
        case .correspondents: return .correspondent(id)
        case .documentTypes: return .documentType(id)
        case .storagePaths, .customFields: return nil
        }
    }
}
