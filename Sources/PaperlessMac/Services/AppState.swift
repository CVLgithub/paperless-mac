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

enum SidebarDestination: Equatable {
    case allDocuments
    case inbox
    case savedView(Int)
    case tag(Int)
    case correspondent(Int)
    case documentType(Int)
}

extension Notification.Name {
    static let paperlessStateDidChange = Notification.Name("de.cvl.paperless-mac.stateDidChange")
    static let paperlessGlassSettingDidChange = Notification.Name("de.cvl.paperless-mac.glassDidChange")
    static let paperlessUnauthorized = Notification.Name("de.cvl.paperless-mac.unauthorized")
}

/// Central application store for documents, filters, taxonomies, pagination, and Demo/Live mode.
final class AppState {
    let preferences: AppPreferences
    let tokenStore: TokenStoreProtocol
    private(set) var apiClient: PaperlessAPIClient!

    private(set) var session: PaperlessSession?
    private(set) var isDemoMode: Bool = false
    private(set) var demoDataset: DemoDataset = DemoDataset.make()

    // Taxonomies & Sidebar
    private(set) var tags: [Tag] = []
    private(set) var correspondents: [Correspondent] = []
    private(set) var documentTypes: [DocumentType] = []
    private(set) var savedViews: [SavedView] = []
    private(set) var inboxCount: Int = 0
    private(set) var displayUsername: String = "Demo-Modus"

    private var tagByID: [Int: Tag] = [:]
    private var correspondentByID: [Int: Correspondent] = [:]
    private var documentTypeByID: [Int: DocumentType] = [:]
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

    // UI Preferences
    var displayMode: DisplayMode {
        didSet {
            preferences.displayMode = displayMode.rawValue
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
    private var searchDebounceItem: DispatchWorkItem?
    private let pageSize = 40

    init(
        preferences: AppPreferences = AppPreferences(),
        tokenStore: TokenStoreProtocol = KeychainTokenStore()
    ) {
        self.preferences = preferences
        self.tokenStore = tokenStore
        self.displayMode = DisplayMode(rawValue: preferences.displayMode) ?? .grid
        self.isGlassEnabled = preferences.glassEnabled

        self.apiClient = PaperlessAPIClient(
            sessionProvider: { [weak self] in self?.session },
            onUnauthorized: { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self, !self.isDemoMode else { return }
                    NotificationCenter.default.post(name: .paperlessUnauthorized, object: self)
                }
            }
        )
    }

    // MARK: - Lookup Helpers

    func tag(for id: Int) -> Tag? { tagByID[id] }
    func correspondent(for id: Int) -> Correspondent? { correspondentByID[id] }
    func documentType(for id: Int) -> DocumentType? { documentTypeByID[id] }
    func savedView(for id: Int) -> SavedView? { savedViewByID[id] }

    func correspondentName(for id: Int?) -> String? {
        guard let id = id else { return nil }
        return correspondentByID[id]?.name
    }

    func documentTypeName(for id: Int?) -> String? {
        guard let id = id else { return nil }
        return documentTypeByID[id]?.name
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

    var pageTitle: String {
        switch destination {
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
        }
    }

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !selectedTagIDs.isEmpty
            || !selectedCorrespondentIDs.isEmpty
            || !excludedCorrespondentIDs.isEmpty
            || !selectedDocumentTypeIDs.isEmpty
            || !excludedDocumentTypeIDs.isEmpty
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
        isDemoMode = false
        session = newSession
        preferences.serverURL = newSession.serverURL
        if let user = newSession.username, !user.isEmpty {
            preferences.username = user
            displayUsername = user
        } else {
            displayUsername = URL(string: newSession.serverURL)?.host ?? "Verbunden"
        }
        openDocument = nil
        resetFiltersInternal()
        destination = .allDocuments
        errorMessage = nil
        ThumbnailCache.shared.clearMemoryCache()
        notifyChange()
        loadInitialServerData()
    }

    func activateDemoMode() {
        activeListTask?.cancel()
        isDemoMode = true
        session = nil
        demoDataset = DemoDataset.make()
        displayUsername = "Demo-Ansicht"
        tags = demoDataset.tags
        correspondents = demoDataset.correspondents
        documentTypes = demoDataset.documentTypes
        savedViews = demoDataset.savedViews
        rebuildLookupTables()
        inboxCount = demoDataset.documents.filter { ($0.tags ?? []).contains(demoDataset.inboxTagID) }.count
        openDocument = nil
        resetFiltersInternal()
        destination = .allDocuments
        errorMessage = nil
        reloadDocuments()
    }

    func logout() {
        if let current = session {
            tokenStore.deleteToken(forServer: current.serverURL)
        }
        activeListTask?.cancel()
        session = nil
        documents = []
        groupedDocuments = []
        openDocument = nil
        totalCount = 0
        errorMessage = nil
        notifyChange()
    }

    // MARK: - Navigation & Filter Mutations

    func selectDestination(_ newDestination: SidebarDestination) {
        destination = newDestination
        openDocument = nil
        resetFiltersInternal()

        if case .savedView(let viewId) = newDestination, let view = savedViewByID[viewId] {
            if let sf = view.sortField, let mapped = SortField(rawValue: sf) {
                sortField = mapped
            } else {
                sortField = .created
            }
            sortReverse = view.sortReverse
        }
        reloadDocuments()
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

    func resetFilters() {
        resetFiltersInternal()
        reloadDocuments()
    }

    func openDocumentDetail(_ document: PaperlessDocument) {
        openDocument = document
        notifyChange()
    }

    func closeDocumentDetail() {
        openDocument = nil
        notifyChange()
    }

    func openPreviousDocument() {
        guard let idx = currentDocumentIndex, idx > 0 else { return }
        openDocument = documents[idx - 1]
        notifyChange()
    }

    func openNextDocument() {
        guard let idx = currentDocumentIndex, idx + 1 < documents.count else { return }
        openDocument = documents[idx + 1]
        notifyChange()
    }

    func refreshAll() {
        if isDemoMode {
            reloadDocuments()
        } else {
            loadInitialServerData()
        }
    }

    // MARK: - Data Loading

    private func loadInitialServerData() {
        guard !isDemoMode, session != nil else { return }

        let group = DispatchGroup()

        group.enter()
        apiClient.fetchAllTags { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result {
                    self?.tags = list
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllCorrespondents { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result {
                    self?.correspondents = list
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllDocumentTypes { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result {
                    self?.documentTypes = list
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchAllSavedViews { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let list) = result {
                    self?.savedViews = list
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchStatistics { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let stats) = result {
                    self?.inboxCount = stats.documentsInbox ?? 0
                }
                group.leave()
            }
        }

        group.enter()
        apiClient.fetchUiSettings { [weak self] result in
            DispatchQueue.main.async {
                if case .success(let settings) = result {
                    let name = settings.user.displayName
                    self?.displayUsername = name
                    self?.preferences.username = name
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            self?.rebuildLookupTables()
            self?.notifyChange()
        }

        reloadDocuments()
    }

    func reloadDocuments() {
        activeListTask?.cancel()
        currentPage = 1
        hasMorePages = false
        errorMessage = nil

        if isDemoMode {
            let activeSavedView: SavedView?
            var effectiveTags = selectedTagIDs
            var effectiveCorrespondents = selectedCorrespondentIDs
            var effectiveDocTypes = selectedDocumentTypeIDs
            var inboxOnly = false

            switch destination {
            case .allDocuments:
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
            }

            let filtered = demoDataset.filterDocuments(
                searchText: searchText,
                inboxOnly: inboxOnly,
                savedView: activeSavedView,
                selectedTagIDs: effectiveTags,
                selectedCorrespondentIDs: effectiveCorrespondents,
                excludedCorrespondentIDs: excludedCorrespondentIDs,
                selectedDocumentTypeIDs: effectiveDocTypes,
                excludedDocumentTypeIDs: excludedDocumentTypeIDs,
                sortField: sortField.rawValue,
                sortReverse: sortReverse
            )
            documents = filtered
            totalCount = filtered.count
            groupedDocuments = DocumentGrouper.groupByRecency(documents: documents, sortField: sortField.rawValue)
            isLoading = false
            isLoadingMore = false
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
                guard let self = self else { return }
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
                guard let self = self else { return }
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
                case .failure(let error):
                    if error != .cancelled {
                        self.errorMessage = error.userMessage
                    }
                }
                self.notifyChange()
            }
        }
    }

    private func buildDocumentQuery() -> [String: String] {
        var params: [String: String] = [:]

        switch destination {
        case .allDocuments:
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
    }

    private func rebuildLookupTables() {
        tagByID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        correspondentByID = Dictionary(uniqueKeysWithValues: correspondents.map { ($0.id, $0) })
        documentTypeByID = Dictionary(uniqueKeysWithValues: documentTypes.map { ($0.id, $0) })
        savedViewByID = Dictionary(uniqueKeysWithValues: savedViews.map { ($0.id, $0) })
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .paperlessStateDidChange, object: self)
    }
}
