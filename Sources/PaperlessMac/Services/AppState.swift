import Foundation
import PaperlessCore

enum DisplayMode: String {
    case grid
    case list
}

enum SortField: String, CaseIterable {
    case created
    case added
    case title

    var title: String {
        switch self {
        case .created: return "Datum"
        case .added: return "Hinzugefügt"
        case .title: return "Titel"
        }
    }
}

enum ManageSection: String, CaseIterable, Equatable {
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

enum SidebarDestination: Equatable {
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

struct VersionInboxItem: Equatable, Identifiable {
    var id: Int { documentId }
    let documentId: Int
    let title: String
    let versionCount: Int
    let latestVersionId: Int
    let latestVersionLabel: String?
    let latestAdded: String?
    let unread: Bool
}

extension Notification.Name {
    static let paperlessStateDidChange = Notification.Name("de.cvl.paperless-mac.stateDidChange")
    static let paperlessAppearanceDidChange = Notification.Name("de.cvl.paperless-mac.appearanceDidChange")
    static let paperlessGlassSettingDidChange = Notification.Name("de.cvl.paperless-mac.glassDidChange")
    static let paperlessUnauthorized = Notification.Name("de.cvl.paperless-mac.unauthorized")
    static let paperlessToastDidChange = Notification.Name("de.cvl.paperless-mac.toastDidChange")
    static let paperlessStudiumDidChange = Notification.Name("de.cvl.paperless-mac.studiumDidChange")
}

/// Central application store for documents, filters, taxonomies, uploads, bulk ops,
/// versions, tasks, trash, global search, Studium, and Demo/Live mode.
final class AppState {
    let preferences: AppPreferences
    let tokenStore: TokenStoreProtocol
    private(set) var apiClient: PaperlessAPIClient!
    private(set) var studiumClient: StudiumAPIClient!

    private(set) var session: PaperlessSession?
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
    private(set) var statistics: Statistics?
    private(set) var uiSettings: UiSettings?
    private(set) var inboxCount: Int = 0
    private(set) var displayUsername: String = "Demo-Modus"

    // Tasks & Trash
    private(set) var taskCounts: PaperlessTaskStatusCounts = PaperlessTaskStatusCounts(all: 0, needsAttention: 0, inProgress: 0, completed: 0)
    private(set) var activeTasks: [PaperlessTask] = []
    private(set) var allTasks: [PaperlessTask] = []
    private(set) var trashedDocuments: [PaperlessDocument] = []
    private(set) var trashedTotalCount: Int = 0
    private(set) var isLoadingTasks: Bool = false
    private(set) var isLoadingTrash: Bool = false

    // Uploads
    private(set) var activeUploads: [UploadQueueItem] = []

    // Version Inbox
    private(set) var versionInboxItems: [VersionInboxItem] = []
    private(set) var isLoadingVersionInbox: Bool = false
    private(set) var versionInboxError: String?

    // Studium
    private(set) var studiumApiState: StudiumApiState = .unknown
    private(set) var studiumProblemCount: Int = 0
    private(set) var studiumBadgesByDocID: [Int: StudiumAssignmentBadge] = [:]

    // Toast feedback
    private(set) var toastMessage: String?
    private(set) var toastIsError: Bool = false
    private var toastClearWorkItem: DispatchWorkItem?

    private var tagByID: [Int: Tag] = [:]
    private var correspondentByID: [Int: Correspondent] = [:]
    private var documentTypeByID: [Int: DocumentType] = [:]
    private var storagePathByID: [Int: StoragePath] = [:]
    private var customFieldByID: [Int: CustomField] = [:]
    private var savedViewByID: [Int: SavedView] = [:]

    // Active Navigation & Filters
    private(set) var destination: SidebarDestination = .allDocuments
    private(set) var searchText: String = ""
    private(set) var sortField: SortField = .created
    private(set) var sortReverse: Bool = true
    private(set) var selectedTagIDs: Set<Int> = []
    private(set) var selectedCorrespondentIDs: Set<Int> = []
    private(set) var excludedCorrespondentIDs: Set<Int> = []
    private(set) var selectedDocumentTypeIDs: Set<Int> = []
    private(set) var excludedDocumentTypeIDs: Set<Int> = []
    private(set) var advancedFilter: AdvancedFilterState = AdvancedFilterState()
    private(set) var moreLikeDocumentID: Int?
    var isAdvancedFilterOpen: Bool = false {
        didSet { notifyChange() }
    }

    // Selection / Bulk Mode
    private(set) var isSelectionMode: Bool = false
    private(set) var selectedDocumentIDs: Set<Int> = []

    // UI Preferences
    var displayMode: DisplayMode {
        didSet {
            preferences.displayMode = displayMode.rawValue
            notifyChange()
        }
    }

    var appearanceMode: AppearanceMode {
        didSet {
            preferences.appearance = appearanceMode.rawValue
            NotificationCenter.default.post(name: .paperlessAppearanceDidChange, object: self)
            notifyChange()
        }
    }

    var isGlassEnabled: Bool {
        didSet {
            preferences.glassEnabled = isGlassEnabled
            NotificationCenter.default.post(name: .paperlessGlassSettingDidChange, object: self)
        }
    }

    var isSidebarCollapsed: Bool = false {
        didSet { notifyChange() }
    }

    var isInspectorOpen: Bool = true {
        didSet { notifyChange() }
    }

    // Documents & Pagination
    private(set) var documents: [PaperlessDocument] = []
    private(set) var groupedDocuments: [DocumentTimeGroup] = []
    private(set) var totalCount: Int = 0
    private(set) var currentPage: Int = 1
    private(set) var hasMorePages: Bool = false
    private(set) var isLoading: Bool = false
    private(set) var isLoadingMore: Bool = false
    private(set) var errorMessage: String?

    // Detail View
    private(set) var openDocument: PaperlessDocument?

    private var activeListTask: URLSessionDataTask?
    /// Incremented per list load; late responses of superseded loads are dropped.
    private var listGeneration = 0
    /// Incremented on every login/logout/demo switch; late responses of the previous session are dropped.
    private var sessionEpoch = 0
    /// Incremented whenever Studium data may have changed; Studium pages reload when it differs.
    private(set) var studiumDataVersion = 0
    private var taskPollItem: DispatchWorkItem?
    private var taskPollGrace = 0
    private var taskPollFailures = 0
    /// Asks the detail editor whether the open document may be left (unsaved changes).
    var confirmLeavingDocument: (() -> Bool)?
    private var searchDebounceItem: DispatchWorkItem?
    private let pageSize = 40
    private let versionInboxReadKey = "de.cvl.paperless-mac.versionInboxRead"

    init(
        preferences: AppPreferences = AppPreferences(),
        tokenStore: TokenStoreProtocol = KeychainTokenStore()
    ) {
        self.preferences = preferences
        self.tokenStore = tokenStore
        self.displayMode = DisplayMode(rawValue: preferences.displayMode) ?? .grid
        self.isGlassEnabled = preferences.glassEnabled
        self.appearanceMode = AppearanceMode(rawValue: preferences.appearance) ?? .system

        let unauthorizedHandler: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, !self.isDemoMode else { return }
                NotificationCenter.default.post(name: .paperlessUnauthorized, object: self)
            }
        }

        self.apiClient = PaperlessAPIClient(
            readOnlyMode: false,
            sessionProvider: { [weak self] in self?.session },
            onUnauthorized: unauthorizedHandler
        )

        self.studiumClient = StudiumAPIClient(
            sessionProvider: { [weak self] in self?.session },
            onUnauthorized: unauthorizedHandler,
            onApiStateChange: { [weak self] newState in
                DispatchQueue.main.async {
                    guard let self = self, !self.isDemoMode else { return }
                    self.studiumApiState = newState
                    NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
                    self.notifyChange()
                }
            }
        )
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

    var sidebarSavedViews: [SavedView] {
        savedViews.filter { $0.showInSidebar }
    }

    var dashboardSavedViews: [SavedView] {
        savedViews.filter { $0.showOnDashboard }
    }

    var unreadVersionInboxCount: Int {
        versionInboxItems.filter { $0.unread }.count
    }

    var activeUploadCount: Int {
        activeUploads.filter {
            switch $0.status {
            case .uploading, .processing: return true
            case .succeeded, .failed: return false
            }
        }.count
    }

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

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !selectedTagIDs.isEmpty
            || !selectedCorrespondentIDs.isEmpty
            || !excludedCorrespondentIDs.isEmpty
            || !selectedDocumentTypeIDs.isEmpty
            || !excludedDocumentTypeIDs.isEmpty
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
        DispatchQueue.main.async {
            self.toastClearWorkItem?.cancel()
            self.toastMessage = message
            self.toastIsError = isError
            NotificationCenter.default.post(name: .paperlessToastDidChange, object: self)
            let work = DispatchWorkItem { [weak self] in
                self?.toastMessage = nil
                NotificationCenter.default.post(name: .paperlessToastDidChange, object: self)
            }
            self.toastClearWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
        }
    }

    func dismissToast() {
        toastClearWorkItem?.cancel()
        toastMessage = nil
        NotificationCenter.default.post(name: .paperlessToastDidChange, object: self)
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
        preferences.serverURL = newSession.serverURL
        if let user = newSession.username, !user.isEmpty {
            preferences.username = user
            displayUsername = user
        } else {
            displayUsername = URL(string: newSession.serverURL)?.host ?? "Verbunden"
        }
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        studiumApiState = .unknown
        studiumProblemCount = 0
        studiumBadgesByDocID = [:]
        activeUploads = []
        resetFiltersInternal()
        destination = .allDocuments
        errorMessage = nil
        ThumbnailCache.shared.clearMemoryCache()
        notifyChange()
        loadInitialServerData()
    }

    func activateDemoMode(dataset: DemoDataset? = nil) {
        activeListTask?.cancel()
        studiumClient.resetApiState()
        clearLoadedData()
        isDemoMode = true
        session = nil
        DragFileManager.shared.setCacheNamespace("demo")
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
        reloadDocuments()
        refreshVersionInbox()
        refreshStudiumSummary()
    }

    func logout() {
        if let current = session {
            tokenStore.deleteToken(forServer: current.serverURL)
        }
        activeListTask?.cancel()
        studiumClient.resetApiState()
        clearLoadedData()
        isDemoMode = false
        session = nil
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        errorMessage = nil
        DragFileManager.shared.clearCache()
        ThumbnailCache.shared.clearAll()
        notifyChange()
    }

    /// Drops everything loaded for the previous session so no data leaks into the next one.
    private func clearLoadedData() {
        sessionEpoch += 1
        listGeneration += 1
        taskPollItem?.cancel()
        taskPollItem = nil
        documents = []
        groupedDocuments = []
        totalCount = 0
        hasMorePages = false
        isLoading = false
        isLoadingMore = false
        tags = []
        correspondents = []
        documentTypes = []
        storagePaths = []
        customFields = []
        savedViews = []
        statistics = nil
        uiSettings = nil
        inboxCount = 0
        taskCounts = PaperlessTaskStatusCounts(all: 0, needsAttention: 0, inProgress: 0, completed: 0)
        activeTasks = []
        allTasks = []
        trashedDocuments = []
        trashedTotalCount = 0
        versionInboxItems = []
        studiumProblemCount = 0
        studiumBadgesByDocID = [:]
        rebuildLookupTables()
    }

    private func syncFromDemoStore() {
        tags = demoStore.tags
        correspondents = demoStore.correspondents
        documentTypes = demoStore.documentTypes
        storagePaths = demoStore.storagePaths
        customFields = demoStore.customFields
        savedViews = demoStore.savedViews
        statistics = demoStore.statistics()
        uiSettings = demoStore.uiSettings
        inboxCount = statistics?.documentsInbox ?? 0
        trashedDocuments = demoStore.trashedDocuments
        trashedTotalCount = trashedDocuments.count
        allTasks = demoStore.tasks
        activeTasks = demoStore.tasks.filter { $0.status == .pending || $0.status == .started }
        taskCounts = demoStore.taskStatusCounts()
        studiumApiState = studiumDemoStore.apiState
        studiumProblemCount = StudiumLogic.countProblems(studiumDemoStore.problems())
        rebuildLookupTables()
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
        destination = newDestination
        openDocument = nil
        isSelectionMode = false
        selectedDocumentIDs.removeAll()
        resetFiltersInternal()

        if case .savedView(let viewId) = newDestination, let view = savedViewByID[viewId] {
            if let sf = view.sortField, let mapped = SortField(rawValue: sf) {
                sortField = mapped
            } else {
                sortField = .created
            }
            sortReverse = view.sortReverse
        }

        switch newDestination {
        case .dashboard:
            reloadDocuments()
            refreshTasks()
        case .tasks:
            refreshTasks()
            notifyChange()
        case .trash:
            refreshTrash()
            notifyChange()
        case .manage, .settings:
            notifyChange()
        case .studiumCalendar, .studiumEvents, .studiumProblems, .studiumSettings:
            refreshStudiumSummary()
            notifyChange()
        default:
            reloadDocuments()
        }
    }

    func setSearchText(_ text: String, immediate: Bool = false) {
        searchText = text
        searchDebounceItem?.cancel()
        if immediate {
            reloadDocuments()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.reloadDocuments()
        }
        searchDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: item)
    }

    func selectSort(_ field: SortField) {
        if sortField == field {
            sortReverse.toggle()
        } else {
            sortField = field
            sortReverse = (field != .title)
        }
        reloadDocuments()
    }

    func clearDocumentTypeFilters() {
        selectedDocumentTypeIDs.removeAll()
        excludedDocumentTypeIDs.removeAll()
        reloadDocuments()
    }

    func toggleDocumentType(_ id: Int, exclude: Bool = false) {
        if exclude {
            selectedDocumentTypeIDs.remove(id)
            if excludedDocumentTypeIDs.contains(id) {
                excludedDocumentTypeIDs.remove(id)
            } else {
                excludedDocumentTypeIDs.insert(id)
            }
        } else {
            excludedDocumentTypeIDs.remove(id)
            if selectedDocumentTypeIDs.contains(id) {
                selectedDocumentTypeIDs.remove(id)
            } else {
                selectedDocumentTypeIDs.insert(id)
            }
        }
        reloadDocuments()
    }

    func clearCorrespondentFilters() {
        selectedCorrespondentIDs.removeAll()
        excludedCorrespondentIDs.removeAll()
        reloadDocuments()
    }

    func toggleCorrespondent(_ id: Int, exclude: Bool = false) {
        if exclude {
            selectedCorrespondentIDs.remove(id)
            if excludedCorrespondentIDs.contains(id) {
                excludedCorrespondentIDs.remove(id)
            } else {
                excludedCorrespondentIDs.insert(id)
            }
        } else {
            excludedCorrespondentIDs.remove(id)
            if selectedCorrespondentIDs.contains(id) {
                selectedCorrespondentIDs.remove(id)
            } else {
                selectedCorrespondentIDs.insert(id)
            }
        }
        reloadDocuments()
    }

    func toggleTagFilter(_ id: Int) {
        if selectedTagIDs.contains(id) {
            selectedTagIDs.remove(id)
        } else {
            selectedTagIDs.insert(id)
        }
        reloadDocuments()
    }

    func updateAdvancedFilter(_ filter: AdvancedFilterState) {
        advancedFilter = filter
        reloadDocuments()
    }

    private func mayLeaveDocument() -> Bool {
        guard openDocument != nil else { return true }
        return confirmLeavingDocument?() ?? true
    }

    func showSimilarDocuments(to documentId: Int) {
        guard mayLeaveDocument() else { return }
        openDocument = nil
        destination = .allDocuments
        resetFiltersInternal()
        moreLikeDocumentID = documentId
        reloadDocuments()
    }

    func clearMoreLikeFilter() {
        moreLikeDocumentID = nil
        reloadDocuments()
    }

    func resetFilters() {
        resetFiltersInternal()
        reloadDocuments()
    }

    /// Snapshot of currently active filter rules (for "Ansicht speichern").
    func currentFilterRules() -> [FilterRule] {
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
        for id in selectedCorrespondentIDs.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasCorrespondentAny, value: String(id)))
        }
        for id in excludedCorrespondentIDs.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.doesNotHaveCorrespondent, value: String(id)))
        }
        for id in selectedDocumentTypeIDs.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.hasDocumentTypeAny, value: String(id)))
        }
        for id in excludedDocumentTypeIDs.sorted() {
            rules.append(FilterRule(ruleType: FilterRuleID.doesNotHaveDocumentType, value: String(id)))
        }
        rules.append(contentsOf: advancedFilter.toFilterRules())
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            rules.append(FilterRule(ruleType: FilterRuleID.simpleText, value: trimmed))
        }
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
        isSelectionMode = enabled
        if !enabled {
            selectedDocumentIDs.removeAll()
        }
        notifyChange()
    }

    func toggleDocumentSelection(_ id: Int) {
        if !isSelectionMode {
            isSelectionMode = true
        }
        if selectedDocumentIDs.contains(id) {
            selectedDocumentIDs.remove(id)
        } else {
            selectedDocumentIDs.insert(id)
        }
        notifyChange()
    }

    func selectAllLoadedDocuments() {
        isSelectionMode = true
        selectedDocumentIDs = Set(documents.map { $0.id })
        notifyChange()
    }

    func clearDocumentSelection() {
        selectedDocumentIDs.removeAll()
        notifyChange()
    }

    // MARK: - Detail Navigation

    func openDocumentDetail(_ document: PaperlessDocument) {
        // List entries carry truncated content and must not replace the fully loaded open document.
        if openDocument?.id == document.id { return }
        guard mayLeaveDocument() else { return }
        openDocument = document
        notifyChange()
    }

    func openDocumentDetail(byID id: Int) {
        if let existing = documents.first(where: { $0.id == id }) {
            openDocumentDetail(existing)
            return
        }
        fetchFullDocument(id: id) { [weak self] result in
            if case .success(let doc) = result {
                self?.openDocumentDetail(doc)
            } else if case .failure(let err) = result {
                self?.showToast(err.userMessage, isError: true)
            }
        }
    }

    func closeDocumentDetail() {
        guard mayLeaveDocument() else { return }
        openDocument = nil
        notifyChange()
    }

    func openPreviousDocument() {
        guard let idx = currentDocumentIndex, idx > 0, mayLeaveDocument() else { return }
        openDocument = documents[idx - 1]
        notifyChange()
    }

    func openNextDocument() {
        guard let idx = currentDocumentIndex, idx + 1 < documents.count, mayLeaveDocument() else { return }
        openDocument = documents[idx + 1]
        notifyChange()
    }

    func refreshAll() {
        if isDemoMode {
            syncFromDemoStore()
            reloadDocuments()
            refreshVersionInbox()
            refreshStudiumSummary()
        } else {
            loadInitialServerData()
        }
    }

    // MARK: - Initial & Paginated Data Loading

    private func loadInitialServerData() {
        guard !isDemoMode, session != nil else { return }

        let epoch = sessionEpoch
        let group = DispatchGroup()

        group.enter()
        apiClient.fetchAllTags { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result, self?.sessionEpoch == epoch { self?.tags = list }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllCorrespondents { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result, self?.sessionEpoch == epoch { self?.correspondents = list }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllDocumentTypes { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result, self?.sessionEpoch == epoch { self?.documentTypes = list }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllStoragePaths { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result, self?.sessionEpoch == epoch { self?.storagePaths = list }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllCustomFields { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result, self?.sessionEpoch == epoch { self?.customFields = list }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllSavedViews { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result, self?.sessionEpoch == epoch { self?.savedViews = list }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchStatistics { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let stats) = result, self?.sessionEpoch == epoch {
                    self?.statistics = stats
                    self?.inboxCount = stats.documentsInbox ?? 0
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchUiSettings { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let settings) = result, self?.sessionEpoch == epoch {
                    self?.uiSettings = settings
                    let name = settings.user.displayName
                    self?.displayUsername = name
                    self?.preferences.username = name
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchTaskStatusCounts { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let counts) = result, self?.sessionEpoch == epoch { self?.taskCounts = counts }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, self.sessionEpoch == epoch else { return }
            self.rebuildLookupTables()
            self.notifyChange()
            if self.taskCounts.inProgress > 0 { self.trackServerTasks() }
        }

        reloadDocuments()
        refreshVersionInbox()
        refreshStudiumSummary()
    }

    func reloadDocuments() {
        activeListTask?.cancel()
        listGeneration += 1
        let generation = listGeneration
        isLoadingMore = false
        currentPage = 1
        hasMorePages = false
        errorMessage = nil

        if isDemoMode {
            syncFromDemoStore()
            let activeSavedView: SavedView?
            var effectiveTags = selectedTagIDs
            var effectiveCorrespondents = selectedCorrespondentIDs
            var effectiveDocTypes = selectedDocumentTypeIDs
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

            var filtered = demoStore.filterDocuments(
                searchText: searchText,
                inboxOnly: inboxOnly,
                savedView: activeSavedView,
                selectedTagIDs: effectiveTags,
                selectedCorrespondentIDs: effectiveCorrespondents,
                excludedCorrespondentIDs: excludedCorrespondentIDs,
                selectedDocumentTypeIDs: effectiveDocTypes,
                excludedDocumentTypeIDs: excludedDocumentTypeIDs,
                advancedFilter: advancedFilter.isEmpty ? nil : advancedFilter,
                sortField: sortField.rawValue,
                sortReverse: sortReverse
            )
            if let refID = moreLikeDocumentID, let refDoc = demoStore.document(id: refID) {
                let refTags = Set(refDoc.tags ?? [])
                filtered = filtered.filter { doc in
                    if doc.id == refID { return false }
                    if doc.correspondent != nil && doc.correspondent == refDoc.correspondent { return true }
                    if doc.documentType != nil && doc.documentType == refDoc.documentType { return true }
                    return !refTags.isDisjoint(with: Set(doc.tags ?? []))
                }
            }
            documents = filtered
            totalCount = filtered.count
            groupedDocuments = DocumentGrouper.groupByRecency(documents: documents, sortField: sortField.rawValue)
            isLoading = false
            isLoadingMore = false
            loadStudiumBadgesForCurrentDocuments()
            notifyChange()
            return
        }

        guard session != nil else {
            documents = []
            groupedDocuments = []
            totalCount = 0
            isLoading = false
            notifyChange()
            return
        }

        isLoading = true
        notifyChange()

        let query = buildDocumentQuery()
        let ordering = FilterRules.orderingParam(sortField: sortField.rawValue, sortReverse: sortReverse)

        activeListTask = apiClient.fetchDocuments(
            page: 1,
            pageSize: pageSize,
            ordering: ordering,
            extraQuery: query
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.listGeneration == generation else { return }
                self.isLoading = false
                switch result {
                case .success(let pageResult):
                    self.documents = pageResult.results
                    self.totalCount = pageResult.count
                    self.currentPage = 1
                    self.hasMorePages = (pageResult.next != nil) && (self.documents.count < pageResult.count)
                    self.groupedDocuments = DocumentGrouper.groupByRecency(
                        documents: self.documents,
                        sortField: self.sortField.rawValue
                    )
                    self.errorMessage = nil
                    self.loadStudiumBadgesForCurrentDocuments()
                case .failure(let error):
                    if error == .cancelled { return }
                    self.errorMessage = error.userMessage
                }
                self.notifyChange()
            }
        }
    }

    func loadNextPageIfNeeded() {
        guard !isDemoMode, !isLoading, !isLoadingMore, hasMorePages, session != nil else { return }
        isLoadingMore = true
        let generation = listGeneration
        let nextPage = currentPage + 1
        let query = buildDocumentQuery()
        let ordering = FilterRules.orderingParam(sortField: sortField.rawValue, sortReverse: sortReverse)

        activeListTask = apiClient.fetchDocuments(
            page: nextPage,
            pageSize: pageSize,
            ordering: ordering,
            extraQuery: query
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.listGeneration == generation else { return }
                self.isLoadingMore = false
                switch result {
                case .success(let pageResult):
                    let existingIDs = Set(self.documents.map { $0.id })
                    let fresh = pageResult.results.filter { !existingIDs.contains($0.id) }
                    self.documents.append(contentsOf: fresh)
                    self.totalCount = pageResult.count
                    self.currentPage = nextPage
                    self.hasMorePages = (pageResult.next != nil) && (self.documents.count < pageResult.count)
                    self.groupedDocuments = DocumentGrouper.groupByRecency(
                        documents: self.documents,
                        sortField: self.sortField.rawValue
                    )
                    self.loadStudiumBadgesForCurrentDocuments()
                case .failure(let error):
                    if error != .cancelled {
                        self.errorMessage = error.userMessage
                    }
                }
                self.notifyChange()
            }
        }
    }

    /// Fetches a small list of documents for a specific SavedView (used by Dashboard widgets).
    func fetchPreviewDocuments(for savedView: SavedView, limit: Int = 6, completion: @escaping ([PaperlessDocument]) -> Void) {
        if isDemoMode {
            let docs = demoStore.filterDocuments(
                savedView: savedView,
                sortField: savedView.sortField ?? "created",
                sortReverse: savedView.sortReverse
            )
            DispatchQueue.main.async { completion(Array(docs.prefix(limit))) }
            return
        }
        guard session != nil else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        let params = FilterRules.savedViewListParams(for: savedView)
        _ = apiClient.fetchDocuments(
            page: 1,
            pageSize: limit,
            ordering: params["ordering"] ?? "-created",
            extraQuery: params
        ) { result in
            DispatchQueue.main.async {
                if case .success(let res) = result {
                    completion(res.results)
                } else {
                    completion([])
                }
            }
        }
    }

    // MARK: - Uploads

    func uploadFiles(
        _ urls: [URL],
        fields: PostDocumentFields = PostDocumentFields(),
        completion: ((Int, Int) -> Void)? = nil
    ) {
        guard !urls.isEmpty else {
            completion?(0, 0)
            return
        }
        let group = DispatchGroup()
        var succeeded = 0
        var failed = 0
        let lock = NSLock()

        for url in urls {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = try? Data(contentsOf: url)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, let data = data else {
                        lock.lock(); failed += 1; lock.unlock()
                        group.leave()
                        return
                    }
                    self.uploadFileData(
                        data: data,
                        fileName: url.lastPathComponent,
                        mimeType: mimeTypeForFileExtension(url.pathExtension),
                        fields: fields
                    ) { result in
                        lock.lock()
                        if case .success = result { succeeded += 1 } else { failed += 1 }
                        lock.unlock()
                        group.leave()
                    }
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            if succeeded > 0 {
                let msg = succeeded == 1 ? "1 Dokument hochgeladen." : "\(succeeded) Dokumente hochgeladen."
                self?.showToast(failed > 0 ? "\(msg) (\(failed) fehlgeschlagen)" : msg, isError: failed > 0)
                self?.refreshTasks()
                self?.reloadDocuments()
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
        completion: ((Result<String, PaperlessAPIError>) -> Void)? = nil
    ) {
        let uploadId = UUID()
        let item = UploadQueueItem(id: uploadId, fileName: fileName, progress: 0.05, status: .uploading, taskId: nil)
        DispatchQueue.main.async {
            self.activeUploads.insert(item, at: 0)
            self.notifyChange()
        }

        if isDemoMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self else { return }
                self.updateUploadItem(id: uploadId, progress: 0.65, status: .processing, taskId: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self = self else { return }
                    let resolvedMime = mimeType ?? mimeTypeForFileExtension((fileName as NSString).pathExtension)
                    let outcome = self.demoStore.uploadDocument(fileName: fileName, mimeType: resolvedMime, fields: fields)
                    self.updateUploadItem(id: uploadId, progress: 1.0, status: .succeeded, taskId: outcome.task.taskId)
                    self.syncFromDemoStore()
                    self.reloadDocuments()
                    completion?(.success(outcome.task.taskId))
                }
            }
            return
        }

        _ = apiClient.uploadDocument(
            fileData: data,
            fileName: fileName,
            mimeType: mimeType,
            fields: fields,
            onProgress: { [weak self] progress in
                DispatchQueue.main.async {
                    self?.updateUploadItem(
                        id: uploadId,
                        progress: max(0.05, progress.fraction),
                        status: progress.fraction >= 0.99 ? .processing : .uploading,
                        taskId: nil
                    )
                }
            },
            completion: { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    switch result {
                    case .success(let taskId):
                        self.updateUploadItem(id: uploadId, progress: 1.0, status: .succeeded, taskId: taskId)
                        self.refreshTasks()
                        self.trackServerTasks()
                    case .failure(let error):
                        self.updateUploadItem(id: uploadId, progress: 0, status: .failed(error.userMessage), taskId: nil)
                    }
                    completion?(result)
                }
            }
        )
    }

    func dismissCompletedUploads() {
        activeUploads.removeAll {
            switch $0.status {
            case .succeeded, .failed: return true
            case .uploading, .processing: return false
            }
        }
        notifyChange()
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
        notifyChange()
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
        _ = apiClient.fetchDocument(id: id, versionId: versionId, fullPerms: true) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func patchDocument(
        id: Int,
        patch: DocumentPatch,
        versionId: Int? = nil,
        completion: @escaping (Result<PaperlessDocument, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let updated = self.demoStore.patchDocument(id: id, patch: patch) {
                    self.replaceDocumentInMemory(updated)
                    self.syncFromDemoStore()
                    self.reloadDocuments()
                    completion(.success(updated))
                } else {
                    completion(.failure(.http(status: 404, message: "Dokument nicht gefunden.")))
                }
            }
            return
        }
        _ = apiClient.patchDocument(id: id, patch: patch, versionId: versionId) { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let updated) = result {
                    self?.replaceDocumentInMemory(updated)
                    self?.reloadDocuments()
                    self?.refreshStatistics()
                }
                completion(result)
            }
        }
    }

    func deleteDocument(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.moveToTrash(documentId: id)
                if self.openDocument?.id == id { self.openDocument = nil }
                self.selectedDocumentIDs.remove(id)
                self.syncFromDemoStore()
                self.reloadDocuments()
                completion(.success(()))
            }
            return
        }
        _ = apiClient.deleteDocument(id: id) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    if self?.openDocument?.id == id { self?.openDocument = nil }
                    self?.selectedDocumentIDs.remove(id)
                    self?.reloadDocuments()
                    self?.refreshStatistics()
                }
                completion(result)
            }
        }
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
        _ = apiClient.fetchDocumentMetadata(id: id, versionId: versionId) { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.fetchDocumentNotes(id: id) { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.addDocumentNote(documentId: documentId, note: note) { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.deleteDocumentNote(documentId: documentId, noteId: noteId) { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.fetchDocumentSuggestions(id: id) { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.fetchDocumentHistory(id: id) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func fetchNextASN(completion: @escaping (Result<Int, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.nextASN()))
            }
            return
        }
        _ = apiClient.fetchNextASN { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.fetchDocumentVersions(id: id) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func uploadDocumentVersion(
        documentId: Int,
        data: Data,
        fileName: String,
        mimeType: String? = nil,
        versionLabel: String? = nil,
        onProgress: ((UploadProgress) -> Void)? = nil,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self else { return }
                _ = self.demoStore.addVersion(documentId: documentId, versionLabel: versionLabel)
                DragFileManager.shared.invalidateCache(for: documentId)
                if let updated = self.demoStore.document(id: documentId) {
                    self.replaceDocumentInMemory(updated)
                }
                self.refreshVersionInbox()
                completion(.success("demo-version-\(UUID().uuidString.prefix(8))"))
            }
            return
        }
        _ = apiClient.uploadDocumentVersion(
            documentId: documentId,
            fileData: data,
            fileName: fileName,
            mimeType: mimeType,
            versionLabel: versionLabel,
            onProgress: onProgress
        ) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    DragFileManager.shared.invalidateCache(for: documentId)
                    self?.refreshVersionInbox()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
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
        _ = apiClient.renameDocumentVersion(
            rootDocumentId: rootDocumentId,
            versionId: versionId,
            versionLabel: versionLabel
        ) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result { self?.refreshVersionInbox() }
                completion(result)
            }
        }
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
        _ = apiClient.deleteDocumentVersion(rootDocumentId: rootDocumentId, versionId: versionId) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    DragFileManager.shared.invalidateCache(for: rootDocumentId)
                    self?.refreshVersionInbox()
                }
                completion(result)
            }
        }
    }

    func refreshVersionInbox() {
        let readMap = loadVersionInboxReadMap()

        if isDemoMode {
            let docs = demoStore.documents.filter { ($0.versions?.count ?? 0) > 1 }
            versionInboxItems = buildVersionInboxItems(from: docs, readMap: readMap)
            versionInboxError = nil
            isLoadingVersionInbox = false
            notifyChange()
            return
        }

        guard session != nil else {
            versionInboxItems = []
            return
        }

        isLoadingVersionInbox = true
        versionInboxError = nil
        notifyChange()

        _ = apiClient.fetchDocuments(
            page: 1,
            pageSize: 60,
            ordering: "-modified",
            extraQuery: [:]
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoadingVersionInbox = false
                switch result {
                case .success(let res):
                    let multi = res.results.filter { ($0.versions?.count ?? 0) > 1 }
                    self.versionInboxItems = self.buildVersionInboxItems(from: multi, readMap: self.loadVersionInboxReadMap())
                    self.versionInboxError = nil
                case .failure(let err):
                    if err != .cancelled {
                        self.versionInboxError = err.userMessage
                    }
                }
                self.notifyChange()
            }
        }
    }

    func markVersionInboxRead(documentId: Int) {
        guard let item = versionInboxItems.first(where: { $0.documentId == documentId }) else { return }
        var map = loadVersionInboxReadMap()
        map[String(documentId)] = item.latestVersionId
        saveVersionInboxReadMap(map)
        versionInboxItems = versionInboxItems.map { existing in
            guard existing.documentId == documentId else { return existing }
            return VersionInboxItem(
                documentId: existing.documentId,
                title: existing.title,
                versionCount: existing.versionCount,
                latestVersionId: existing.latestVersionId,
                latestVersionLabel: existing.latestVersionLabel,
                latestAdded: existing.latestAdded,
                unread: false
            )
        }
        notifyChange()
    }

    func markAllVersionInboxRead() {
        var map = loadVersionInboxReadMap()
        for item in versionInboxItems {
            map[String(item.documentId)] = item.latestVersionId
        }
        saveVersionInboxReadMap(map)
        versionInboxItems = versionInboxItems.map { existing in
            VersionInboxItem(
                documentId: existing.documentId,
                title: existing.title,
                versionCount: existing.versionCount,
                latestVersionId: existing.latestVersionId,
                latestVersionLabel: existing.latestVersionLabel,
                latestAdded: existing.latestAdded,
                unread: false
            )
        }
        notifyChange()
    }

    private func buildVersionInboxItems(from docs: [PaperlessDocument], readMap: [String: Int]) -> [VersionInboxItem] {
        return docs.compactMap { doc -> VersionInboxItem? in
            guard let versions = doc.versions, versions.count > 1 else { return nil }
            let sorted = versions.sorted { ($0.added ?? "") > ($1.added ?? "") }
            guard let latest = sorted.first else { return nil }
            let seenId = readMap[String(doc.id)] ?? 0
            return VersionInboxItem(
                documentId: doc.id,
                title: doc.displayTitle,
                versionCount: versions.count,
                latestVersionId: latest.id,
                latestVersionLabel: latest.versionLabel,
                latestAdded: latest.added ?? doc.modified,
                unread: seenId < latest.id
            )
        }.sorted { ($0.latestAdded ?? "") > ($1.latestAdded ?? "") }
    }

    private func loadVersionInboxReadMap() -> [String: Int] {
        return (UserDefaults.standard.dictionary(forKey: versionInboxReadKey) as? [String: Int]) ?? [:]
    }

    private func saveVersionInboxReadMap(_ map: [String: Int]) {
        UserDefaults.standard.set(map, forKey: versionInboxReadKey)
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
        _ = apiClient.fetchDocumentShareLinks(documentId: documentId) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func fetchAllShareLinks(completion: @escaping (Result<[ShareLink], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.shareLinks))
            }
            return
        }
        apiClient.fetchAllShareLinks { result in
            DispatchQueue.main.async { completion(result) }
        }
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
        _ = apiClient.createShareLink(documentId: documentId, fileVersion: fileVersion, expiration: expiration) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func deleteShareLink(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.deleteShareLink(id: id)
                completion(.success(()))
            }
            return
        }
        _ = apiClient.deleteShareLink(id: id) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func publicShareURL(for slug: String) -> String {
        let base = session?.serverURL ?? "https://demo.paperless.local"
        return "\(base)/share/\(slug)"
    }

    // MARK: - Bulk Actions

    func performBulkEdit(
        method: DocumentBulkEditMethod,
        parameters: [String: AnyCodableValue],
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard !ids.isEmpty else { return }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkEdit(documentIds: ids, method: method, parameters: parameters)
                self.syncFromDemoStore()
                self.reloadDocuments()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.bulkEdit(documentIds: ids, method: method, parameters: parameters) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.reloadDocuments()
                    self?.refreshTasks()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
    }

    func performBulkDelete(completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard !ids.isEmpty else { return }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkDelete(documentIds: ids)
                self.selectedDocumentIDs.removeAll()
                self.isSelectionMode = false
                self.syncFromDemoStore()
                self.reloadDocuments()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.bulkDelete(documentIds: ids) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.selectedDocumentIDs.removeAll()
                    self?.isSelectionMode = false
                    self?.reloadDocuments()
                    self?.refreshTasks()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
    }

    func performBulkRotate(degrees: Int, completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard !ids.isEmpty else { return }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkRotate(documentIds: ids, degrees: degrees)
                for id in ids { DragFileManager.shared.invalidateCache(for: id) }
                self.syncFromDemoStore()
                self.reloadDocuments()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.bulkRotate(documentIds: ids, degrees: degrees) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    for id in ids { DragFileManager.shared.invalidateCache(for: id) }
                    self?.refreshTasks()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
    }

    func performBulkReprocess(completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard !ids.isEmpty else { return }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkReprocess(documentIds: ids)
                self.syncFromDemoStore()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.bulkReprocess(documentIds: ids) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.refreshTasks()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
    }

    func performBulkMerge(
        request: MergeDocumentsRequest = MergeDocumentsRequest(),
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard ids.count >= 2 else { return }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.bulkMerge(documentIds: ids, request: request)
                self.selectedDocumentIDs.removeAll()
                self.isSelectionMode = false
                self.syncFromDemoStore()
                self.reloadDocuments()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.bulkMerge(documentIds: ids, request: request) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.selectedDocumentIDs.removeAll()
                    self?.isSelectionMode = false
                    self?.reloadDocuments()
                    self?.refreshTasks()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
    }

    func performBulkMergeAsVersions(
        rootDocumentId: Int,
        versionLabel: String? = nil,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) {
        let ids = Array(selectedDocumentIDs).sorted()
        guard ids.count >= 2 else { return }
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.mergeAsVersions(ids: ids, rootDocumentId: rootDocumentId, versionLabel: versionLabel)
                self.selectedDocumentIDs.removeAll()
                self.isSelectionMode = false
                self.syncFromDemoStore()
                self.reloadDocuments()
                self.refreshVersionInbox()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.mergeDocumentsAsVersions(ids: ids, rootDocumentId: rootDocumentId, versionLabel: versionLabel) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.selectedDocumentIDs.removeAll()
                    self?.isSelectionMode = false
                    self?.reloadDocuments()
                    self?.refreshVersionInbox()
                    self?.trackServerTasks()
                }
                completion(result)
            }
        }
    }

    func fetchSelectionData(completion: @escaping (Result<SelectionData, PaperlessAPIError>) -> Void) {
        let ids = Array(selectedDocumentIDs).sorted()
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.selectionData(documentIds: ids)))
            }
            return
        }
        _ = apiClient.fetchSelectionData(documentIds: ids) { result in
            DispatchQueue.main.async { completion(result) }
        }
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

        let finish: (PaperlessAPIError?) -> Void = { [weak self] err in
            DispatchQueue.main.async {
                if let err = err {
                    completion(.failure(err))
                } else {
                    self?.reloadTaxonomies()
                    completion(.success(()))
                }
            }
        }

        switch kind {
        case .tags:
            _ = apiClient.createTag(payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .correspondents:
            _ = apiClient.createCorrespondent(payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .documentTypes:
            _ = apiClient.createDocumentType(payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .storagePaths:
            _ = apiClient.createStoragePath(payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .customFields:
            _ = apiClient.createCustomField(payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        }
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

        let finish: (PaperlessAPIError?) -> Void = { [weak self] err in
            DispatchQueue.main.async {
                if let err = err {
                    completion(.failure(err))
                } else {
                    self?.reloadTaxonomies()
                    completion(.success(()))
                }
            }
        }

        switch kind {
        case .tags:
            _ = apiClient.updateTag(id: id, payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .correspondents:
            _ = apiClient.updateCorrespondent(id: id, payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .documentTypes:
            _ = apiClient.updateDocumentType(id: id, payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .storagePaths:
            _ = apiClient.updateStoragePath(id: id, payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
        case .customFields:
            _ = apiClient.updateCustomField(id: id, payload) { if case .failure(let e) = $0 { finish(e) } else { finish(nil) } }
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
                self.notifyChange()
                completion(.success(()))
            }
            return
        }

        _ = apiClient.deleteTaxonomy(kind: kind, id: id) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result { self?.reloadTaxonomies() }
                completion(result)
            }
        }
    }

    func createSavedView(
        _ payload: SavedViewPayload,
        completion: @escaping (Result<SavedView, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                let sv = self.demoStore.createSavedView(payload)
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(sv))
            }
            return
        }
        _ = apiClient.createSavedView(payload) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result { self?.reloadSavedViews() }
                completion(result)
            }
        }
    }

    func updateSavedView(
        id: Int,
        _ payload: SavedViewPayload,
        completion: @escaping (Result<SavedView, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let sv = self.demoStore.updateSavedView(id: id, payload) {
                    self.syncFromDemoStore()
                    self.notifyChange()
                    completion(.success(sv))
                } else {
                    completion(.failure(.http(status: 404, message: "Ansicht nicht gefunden.")))
                }
            }
            return
        }
        _ = apiClient.updateSavedView(id: id, payload) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result { self?.reloadSavedViews() }
                completion(result)
            }
        }
    }

    func deleteSavedView(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.demoStore.deleteSavedView(id: id)
                if self.destination == .savedView(id) {
                    self.destination = .allDocuments
                }
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(()))
            }
            return
        }
        _ = apiClient.deleteSavedView(id: id) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    if self?.destination == .savedView(id) {
                        self?.destination = .allDocuments
                    }
                    self?.reloadSavedViews()
                }
                completion(result)
            }
        }
    }

    private func reloadTaxonomies() {
        guard !isDemoMode, session != nil else { return }
        let group = DispatchGroup()
        group.enter()
        apiClient.fetchAllTags { [weak self] res in DispatchQueue.main.async { if case .success(let l) = res { self?.tags = l }; group.leave() } }
        group.enter()
        apiClient.fetchAllCorrespondents { [weak self] res in DispatchQueue.main.async { if case .success(let l) = res { self?.correspondents = l }; group.leave() } }
        group.enter()
        apiClient.fetchAllDocumentTypes { [weak self] res in DispatchQueue.main.async { if case .success(let l) = res { self?.documentTypes = l }; group.leave() } }
        group.enter()
        apiClient.fetchAllStoragePaths { [weak self] res in DispatchQueue.main.async { if case .success(let l) = res { self?.storagePaths = l }; group.leave() } }
        group.enter()
        apiClient.fetchAllCustomFields { [weak self] res in DispatchQueue.main.async { if case .success(let l) = res { self?.customFields = l }; group.leave() } }
        group.notify(queue: .main) { [weak self] in
            self?.rebuildLookupTables()
            self?.notifyChange()
        }
    }

    private func reloadSavedViews() {
        guard !isDemoMode, session != nil else { return }
        apiClient.fetchAllSavedViews { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result {
                    self?.savedViews = list
                    self?.rebuildLookupTables()
                    self?.notifyChange()
                }
            }
        }
    }

    // MARK: - Tasks & Trash

    private func refreshStatistics() {
        guard !isDemoMode, session != nil else { return }
        let epoch = sessionEpoch
        apiClient.fetchStatistics { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch == epoch, case .success(let stats) = result else { return }
                self.statistics = stats
                self.inboxCount = stats.documentsInbox ?? 0
                self.notifyChange()
            }
        }
    }

    /// Follows server-side processing (consume, OCR, merge …) until it is done and then reloads the
    /// affected data. Quiet: the UI is only notified when the counters change.
    func trackServerTasks() {
        guard !isDemoMode, session != nil else { return }
        taskPollGrace = 2 // the server may need a moment to register the task
        taskPollFailures = 0
        pollTasks(after: 2)
    }

    private func pollTasks(after delay: TimeInterval) {
        taskPollItem?.cancel()
        let epoch = sessionEpoch
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.sessionEpoch == epoch, self.session != nil else { return }
            self.apiClient.fetchTaskStatusCounts { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self, self.sessionEpoch == epoch else { return }
                    guard case .success(let counts) = result else {
                        self.taskPollFailures += 1
                        if self.taskPollFailures < 10 { self.pollTasks(after: 15) }
                        return
                    }
                    self.taskPollFailures = 0
                    if counts != self.taskCounts {
                        self.taskCounts = counts
                        self.notifyChange()
                    }
                    if counts.inProgress > 0 {
                        self.taskPollGrace = 0
                        self.pollTasks(after: 4)
                    } else if self.taskPollGrace > 0 {
                        self.taskPollGrace -= 1
                        self.pollTasks(after: 3)
                    } else {
                        self.serverTasksDidFinish()
                    }
                }
            }
        }
        taskPollItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func serverTasksDidFinish() {
        refreshTasks()
        reloadDocuments()
        refreshVersionInbox()
        refreshStatistics()
        guard let openID = openDocument?.id else { return }
        fetchFullDocument(id: openID) { [weak self] result in
            if case .success(let full) = result { self?.adoptFullDocument(full) }
        }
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
        isLoadingTasks = true
        notifyChange()
        let group = DispatchGroup()

        group.enter()
        apiClient.fetchTaskStatusCounts { [weak self] res in
            DispatchQueue.main.async {
                if case .success(let c) = res { self?.taskCounts = c }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchTasks(page: 1, pageSize: 50, ordering: "-date_created") { [weak self] res in
            DispatchQueue.main.async {
                if case .success(let list) = res {
                    self?.allTasks = list.results
                    self?.activeTasks = list.results.filter { $0.status == .pending || $0.status == .started }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            self?.isLoadingTasks = false
            self?.notifyChange()
            completion?()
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
        _ = apiClient.acknowledgeTasks(ids: ids) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self?.refreshTasks()
                    completion(.success(()))
                case .failure(let err):
                    completion(.failure(err))
                }
            }
        }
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
        _ = apiClient.acknowledgeAllTasks { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self?.refreshTasks()
                    completion(.success(()))
                case .failure(let err):
                    completion(.failure(err))
                }
            }
        }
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
        isLoadingTrash = true
        notifyChange()
        _ = apiClient.fetchTrash(page: 1, pageSize: 100) { [weak self] result in
            DispatchQueue.main.async {
                self?.isLoadingTrash = false
                if case .success(let res) = result {
                    self?.trashedDocuments = res.results
                    self?.trashedTotalCount = res.count
                }
                self?.notifyChange()
                completion?()
            }
        }
    }

    func restoreFromTrash(documentIds: [Int], completion: @escaping (Result<TrashActionResponse, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.demoStore.restoreFromTrash(documentIds: documentIds)
                self.syncFromDemoStore()
                self.notifyChange()
                completion(.success(res))
            }
            return
        }
        _ = apiClient.restoreFromTrash(documentIds: documentIds) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.refreshTrash()
                }
                completion(result)
            }
        }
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
        _ = apiClient.emptyTrash(documentIds: documentIds) { [weak self] result in
            DispatchQueue.main.async {
                if case .success = result {
                    self?.refreshTrash()
                }
                completion(result)
            }
        }
    }

    // MARK: - Global Search & Autocomplete

    func globalSearch(
        query: String,
        dbOnly: Bool = false,
        completion: @escaping (Result<GlobalSearchResult, PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.globalSearch(query: query)))
            }
            return
        }
        _ = apiClient.globalSearch(query: query, dbOnly: dbOnly) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    func searchAutocomplete(
        term: String,
        limit: Int = 8,
        completion: @escaping (Result<[String], PaperlessAPIError>) -> Void
    ) {
        if isDemoMode {
            DispatchQueue.main.async {
                completion(.success(self.demoStore.searchAutocomplete(term: term, limit: limit)))
            }
            return
        }
        _ = apiClient.searchAutocomplete(term: term, limit: limit) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - Studium API / Demo Bridge

    func refreshStudiumSummary() {
        if isDemoMode {
            studiumApiState = studiumDemoStore.apiState
            studiumProblemCount = StudiumLogic.countProblems(studiumDemoStore.problems())
            studiumDataVersion += 1
            loadStudiumBadgesForCurrentDocuments()
            NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
            notifyChange()
            return
        }
        guard session != nil else { return }
        let epoch = sessionEpoch
        studiumClient.loadApiState(force: false) { [weak self] apiState in
            DispatchQueue.main.async {
                guard let self = self, self.sessionEpoch == epoch else { return }
                self.studiumApiState = apiState
                self.studiumClient.fetchProblems { [weak self] result in
                    DispatchQueue.main.async {
                        guard let self = self, self.sessionEpoch == epoch else { return }
                        if case .success(let items) = result {
                            self.studiumProblemCount = StudiumLogic.countProblems(items)
                        }
                        self.studiumDataVersion += 1
                        self.loadStudiumBadgesForCurrentDocuments()
                        NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
                        self.notifyChange()
                    }
                }
            }
        }
    }

    func loadStudiumBadgesForCurrentDocuments() {
        let ids = documents.map { $0.id }
        guard !ids.isEmpty else { return }
        if isDemoMode {
            let badges = studiumDemoStore.badges(for: ids)
            var map = studiumBadgesByDocID
            for b in badges { map[b.document] = b }
            studiumBadgesByDocID = map
            NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
            return
        }
        guard session != nil else { return }
        studiumClient.fetchAssignments(documentIds: ids) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, case .success(let badges) = result else { return }
                var map = self.studiumBadgesByDocID
                for b in badges { map[b.document] = b }
                self.studiumBadgesByDocID = map
                NotificationCenter.default.post(name: .paperlessStudiumDidChange, object: self)
                self.notifyChange()
            }
        }
    }

    func fetchStudiumCalendar(start: String, end: String, completion: @escaping (Result<StudiumCalendarResponse, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.calendar(start: start, end: end))) }
            return
        }
        _ = studiumClient.fetchCalendar(start: start, end: end) { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumEvents(query: StudiumEventQuery = StudiumEventQuery(), completion: @escaping (Result<[StudiumEvent], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.events(query: query))) }
            return
        }
        _ = studiumClient.fetchEvents(query: query) { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumEvent(id: Int, completion: @escaping (Result<StudiumEvent, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let ev = self.studiumDemoStore.event(id: id) { completion(.success(ev)) }
                else { completion(.failure(.http(status: 404, message: "Termin nicht gefunden."))) }
            }
            return
        }
        _ = studiumClient.fetchEvent(id: id) { res in DispatchQueue.main.async { completion(res) } }
    }

    func patchStudiumEvent(id: Int, patch: StudiumEventPatch, completion: @escaping (Result<StudiumEvent, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let ev = self.studiumDemoStore.patchEvent(id: id, patch: patch) {
                    self.refreshStudiumSummary()
                    completion(.success(ev))
                } else {
                    completion(.failure(.http(status: 404, message: "Termin nicht gefunden.")))
                }
            }
            return
        }
        _ = studiumClient.patchEvent(id: id, patch: patch) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func fetchStudiumPendingEvents(completion: @escaping (Result<[StudiumEvent], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.pendingEvents())) }
            return
        }
        _ = studiumClient.fetchPendingEvents { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumDocumentAssignment(documentId: Int, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.documentAssignment(for: documentId))) }
            return
        }
        _ = studiumClient.fetchDocumentAssignment(documentId: documentId) { res in DispatchQueue.main.async { completion(res) } }
    }

    func setStudiumDocumentAssignment(documentId: Int, eventId: Int?, renameTitle: Bool, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.setDocumentAssignment(documentId: documentId, eventId: eventId, renameTitle: renameTitle)
                if let newTitle = res.title, !newTitle.isEmpty {
                    _ = self.demoStore.patchDocument(id: documentId, patch: DocumentPatch(title: .value(newTitle)))
                    self.reloadDocuments()
                }
                self.refreshStudiumSummary()
                completion(.success(res))
            }
            return
        }
        _ = studiumClient.setDocumentAssignment(documentId: documentId, eventId: eventId, renameTitle: renameTitle) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func setStudiumDismissedHints(documentId: Int, hints: [StudiumHint], completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.setDismissedHints(documentId: documentId, hints: hints)
                self.refreshStudiumSummary()
                completion(.success(res))
            }
            return
        }
        studiumClient.setDocumentDismissedHints(documentId: documentId, hints: hints) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func resetStudiumDocumentAssignment(documentId: Int, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.resetDocumentAssignment(documentId: documentId)
                self.refreshStudiumSummary()
                completion(.success(res))
            }
            return
        }
        _ = studiumClient.resetDocumentAssignment(documentId: documentId) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func previewStudiumDocumentAssignment(documentId: Int, eventId: Int?, completion: @escaping (Result<StudiumAssignmentPreview, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewAssignment(documentId: documentId, eventId: eventId))) }
            return
        }
        _ = studiumClient.previewDocumentAssignment(documentId: documentId, eventId: eventId) { res in DispatchQueue.main.async { completion(res) } }
    }

    func renameStudiumDocument(documentId: Int, completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let res = self.studiumDemoStore.renameDocument(documentId: documentId)
                if let newTitle = res.title, !newTitle.isEmpty {
                    _ = self.demoStore.patchDocument(id: documentId, patch: DocumentPatch(title: .value(newTitle)))
                    self.reloadDocuments()
                }
                self.refreshStudiumSummary()
                completion(.success(res))
            }
            return
        }
        _ = studiumClient.renameDocumentForAssignment(documentId: documentId) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func fetchStudiumProblems(completion: @escaping (Result<[StudiumProblemItem], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.problems())) }
            return
        }
        _ = studiumClient.fetchProblems { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumDismissedHints(completion: @escaping (Result<[StudiumProblemItem], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.dismissedHints())) }
            return
        }
        studiumClient.fetchDismissedHints { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumManualAssignments(completion: @escaping (Result<[StudiumManualAssignment], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.manualAssignments())) }
            return
        }
        studiumClient.fetchManualAssignments { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumSeries(completion: @escaping (Result<[StudiumSeries], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.allSeries())) }
            return
        }
        _ = studiumClient.fetchSeries { res in DispatchQueue.main.async { completion(res) } }
    }

    func createStudiumSeries(_ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let s = self.studiumDemoStore.createSeries(payload)
                self.refreshStudiumSummary()
                completion(.success(s))
            }
            return
        }
        _ = studiumClient.createSeries(payload) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func updateStudiumSeries(id: Int, _ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let s = self.studiumDemoStore.updateSeries(id: id, payload) {
                    self.refreshStudiumSummary()
                    completion(.success(s))
                } else {
                    completion(.failure(.http(status: 404, message: "Serie nicht gefunden.")))
                }
            }
            return
        }
        _ = studiumClient.updateSeries(id: id, payload) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func deleteStudiumSeries(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.studiumDemoStore.deleteSeries(id: id)
                self.refreshStudiumSummary()
                completion(.success(()))
            }
            return
        }
        _ = studiumClient.deleteSeries(id: id) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func previewCreateStudiumSeries(_ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewCreateSeries(payload))) }
            return
        }
        studiumClient.previewCreateSeries(payload) { res in DispatchQueue.main.async { completion(res) } }
    }

    func previewUpdateStudiumSeries(id: Int, _ payload: StudiumSeriesPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewUpdateSeries(id: id, payload))) }
            return
        }
        studiumClient.previewUpdateSeries(id: id, payload) { res in DispatchQueue.main.async { completion(res) } }
    }

    func previewDeleteStudiumSeries(id: Int, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewDeleteSeries(id: id))) }
            return
        }
        studiumClient.previewDeleteSeries(id: id) { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumLectureFreePeriods(completion: @escaping (Result<[StudiumLectureFreePeriod], PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.allLectureFreePeriods())) }
            return
        }
        _ = studiumClient.fetchLectureFreePeriods { res in DispatchQueue.main.async { completion(res) } }
    }

    func createStudiumLectureFreePeriod(_ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let p = self.studiumDemoStore.createLectureFreePeriod(payload)
                self.refreshStudiumSummary()
                completion(.success(p))
            }
            return
        }
        _ = studiumClient.createLectureFreePeriod(payload) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func updateStudiumLectureFreePeriod(id: Int, _ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                if let p = self.studiumDemoStore.updateLectureFreePeriod(id: id, payload) {
                    self.refreshStudiumSummary()
                    completion(.success(p))
                } else {
                    completion(.failure(.http(status: 404, message: "Zeitraum nicht gefunden.")))
                }
            }
            return
        }
        _ = studiumClient.updateLectureFreePeriod(id: id, payload) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func deleteStudiumLectureFreePeriod(id: Int, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                _ = self.studiumDemoStore.deleteLectureFreePeriod(id: id)
                self.refreshStudiumSummary()
                completion(.success(()))
            }
            return
        }
        _ = studiumClient.deleteLectureFreePeriod(id: id) { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    func previewCreateStudiumLectureFreePeriod(_ payload: StudiumLectureFreePeriodPayload, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewCreateLectureFreePeriod(payload))) }
            return
        }
        studiumClient.previewCreateLectureFreePeriod(payload) { res in DispatchQueue.main.async { completion(res) } }
    }

    func previewDeleteStudiumLectureFreePeriod(id: Int, completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.previewDeleteLectureFreePeriod(id: id))) }
            return
        }
        studiumClient.previewDeleteLectureFreePeriod(id: id) { res in DispatchQueue.main.async { completion(res) } }
    }

    func fetchStudiumSyncState(completion: @escaping (Result<StudiumSyncState, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async { completion(.success(self.studiumDemoStore.syncState())) }
            return
        }
        _ = studiumClient.fetchSyncState { res in DispatchQueue.main.async { completion(res) } }
    }

    func runStudiumSync(completion: @escaping (Result<StudiumSyncState, PaperlessAPIError>) -> Void) {
        if isDemoMode {
            DispatchQueue.main.async {
                let s = self.studiumDemoStore.runSync()
                self.refreshStudiumSummary()
                completion(.success(s))
            }
            return
        }
        _ = studiumClient.runSync { [weak self] res in
            DispatchQueue.main.async {
                if case .success = res { self?.refreshStudiumSummary() }
                completion(res)
            }
        }
    }

    // MARK: - Internal Helpers

    private func replaceDocumentInMemory(_ updated: PaperlessDocument) {
        if let idx = documents.firstIndex(where: { $0.id == updated.id }) {
            documents[idx] = updated
            groupedDocuments = DocumentGrouper.groupByRecency(documents: documents, sortField: sortField.rawValue)
        }
        if openDocument?.id == updated.id {
            openDocument = updated
        }
        notifyChange()
    }

    private func buildDocumentQuery() -> [String: String] {
        var params: [String: String] = [:]

        switch destination {
        case .allDocuments, .dashboard:
            break
        case .inbox:
            params["is_in_inbox"] = "1"
        case .savedView(let id):
            if let view = savedViewByID[id] {
                params = FilterRules.queryParams(from: view.filterRules)
            }
        case .tag(let id):
            params["tags__id__all"] = String(id)
        case .correspondent(let id):
            params["correspondent__id__in"] = String(id)
        case .documentType(let id):
            params["document_type__id__in"] = String(id)
        default:
            break
        }

        // Merge advanced filters
        for (k, v) in advancedFilter.queryParams() {
            if k == "tags__id__all", let existing = params[k], !existing.isEmpty {
                var merged = Set(existing.split(separator: ",").compactMap { Int($0) })
                merged.formUnion(v.split(separator: ",").compactMap { Int($0) })
                params[k] = merged.sorted().map(String.init).joined(separator: ",")
            } else {
                params[k] = v
            }
        }

        if !selectedTagIDs.isEmpty {
            var merged = Set((params["tags__id__all"] ?? "").split(separator: ",").compactMap { Int($0) })
            merged.formUnion(selectedTagIDs)
            params["tags__id__all"] = merged.sorted().map(String.init).joined(separator: ",")
        }

        if !selectedCorrespondentIDs.isEmpty {
            params["correspondent__id__in"] = selectedCorrespondentIDs.sorted().map(String.init).joined(separator: ",")
        }
        if !excludedCorrespondentIDs.isEmpty {
            params["correspondent__id__none"] = excludedCorrespondentIDs.sorted().map(String.init).joined(separator: ",")
        }
        if !selectedDocumentTypeIDs.isEmpty {
            params["document_type__id__in"] = selectedDocumentTypeIDs.sorted().map(String.init).joined(separator: ",")
        }
        if !excludedDocumentTypeIDs.isEmpty {
            params["document_type__id__none"] = excludedDocumentTypeIDs.sorted().map(String.init).joined(separator: ",")
        }

        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            params[FilterRuleID.simpleTextParameter] = trimmedSearch
        }

        if let moreLike = moreLikeDocumentID {
            params["more_like_id"] = String(moreLike)
        }

        return params
    }

    private func resetFiltersInternal() {
        searchDebounceItem?.cancel()
        searchText = ""
        selectedTagIDs.removeAll()
        selectedCorrespondentIDs.removeAll()
        excludedCorrespondentIDs.removeAll()
        selectedDocumentTypeIDs.removeAll()
        excludedDocumentTypeIDs.removeAll()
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
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .paperlessStateDidChange, object: self)
    }
}
