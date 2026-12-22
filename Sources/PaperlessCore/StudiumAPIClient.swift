import Foundation

/// Callback-based REST client for `/api/studium/` (macOS 10.15 Catalina compatible,
/// no Swift Concurrency). Implements the API-Level-2 gate so older Paperless servers
/// never receive `?dry_run=1`, `?dismissed=1`, `PATCH dismissed_hints`, or
/// `GET assignments/manual/`.
public final class StudiumAPIClient {
    private static let basePath = "/api/studium/"

    private let urlSession: URLSession
    private let sessionProvider: () -> PaperlessSession?
    private let onUnauthorized: (() -> Void)?
    private let onApiStateChange: ((StudiumApiState) -> Void)?

    private let stateLock = NSLock()
    private var cachedApiState: StudiumApiState = .unknown
    private var isLoadingApiState = false
    private var pendingApiStateWaiters: [(StudiumApiState) -> Void] = []
    private var apiStateGeneration: Int = 0

    public init(
        urlSession: URLSession = PaperlessAPIClient.makeDefaultURLSession(),
        sessionProvider: @escaping () -> PaperlessSession?,
        onUnauthorized: (() -> Void)? = nil,
        onApiStateChange: ((StudiumApiState) -> Void)? = nil
    ) {
        self.urlSession = urlSession
        self.sessionProvider = sessionProvider
        self.onUnauthorized = onUnauthorized
        self.onApiStateChange = onApiStateChange
    }

    // MARK: - API Level Gate

    public var apiState: StudiumApiState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cachedApiState
    }

    /// Resets the cached API state (e.g. on logout or server change).
    public func resetApiState() {
        stateLock.lock()
        apiStateGeneration += 1
        cachedApiState = .unknown
        isLoadingApiState = false
        let waiters = pendingApiStateWaiters
        pendingApiStateWaiters.removeAll()
        stateLock.unlock()

        onApiStateChange?(.unknown)
        for waiter in waiters {
            waiter(.unknown)
        }
    }

    /// Queries `GET /api/studium/meta/` once per session. Concurrent calls share
    /// the in-flight request. `.unknown` results are retried on the next call.
    public func loadApiState(
        force: Bool = false,
        completion: @escaping (StudiumApiState) -> Void
    ) {
        stateLock.lock()
        if !force && cachedApiState.status != .unknown {
            let current = cachedApiState
            stateLock.unlock()
            completion(current)
            return
        }
        pendingApiStateWaiters.append(completion)
        if isLoadingApiState {
            stateLock.unlock()
            return
        }
        isLoadingApiState = true
        let generation = apiStateGeneration
        stateLock.unlock()

        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: .get,
                subpath: "meta/",
                query: [:],
                bodyData: nil,
                timeout: StudiumConstants.metaTimeoutSeconds
            )
        } catch {
            finishApiStateLoad(.unknown, generation: generation)
            return
        }

        let task = urlSession.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            if error != nil {
                self.finishApiStateLoad(.unknown, generation: generation)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                self.finishApiStateLoad(.unknown, generation: generation)
                return
            }

            let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
            var parsedBody: Any?
            if contentType.lowercased().contains("application/json"),
               let data = data,
               !data.isEmpty {
                parsedBody = try? JSONSerialization.jsonObject(with: data, options: [])
            }

            let nextState = StudiumLogic.apiStateFromMeta(
                ok: (200..<300).contains(http.statusCode),
                status: http.statusCode,
                contentType: contentType,
                body: parsedBody
            )
            self.finishApiStateLoad(nextState, generation: generation)
        }
        task.resume()
    }

    public func hasLevel2(completion: @escaping (Bool) -> Void) {
        loadApiState { state in
            completion(state.status == .ok)
        }
    }

    private func finishApiStateLoad(_ nextState: StudiumApiState, generation: Int) {
        stateLock.lock()
        guard generation == apiStateGeneration else {
            stateLock.unlock()
            return
        }
        cachedApiState = nextState
        isLoadingApiState = false
        let waiters = pendingApiStateWaiters
        pendingApiStateWaiters.removeAll()
        stateLock.unlock()

        onApiStateChange?(nextState)
        for waiter in waiters {
            waiter(nextState)
        }
    }

    private func requireLevel2(completion: @escaping (Result<Void, PaperlessAPIError>) -> Void) {
        loadApiState { state in
            switch state.status {
            case .ok:
                completion(.success(()))
            case .outdated:
                completion(.failure(.http(status: 404, message: StudiumConstants.outdatedMessage)))
            case .unknown:
                completion(.failure(.http(status: 0, message: StudiumConstants.unknownMessage)))
            }
        }
    }

    // MARK: - Calendar & Events

    @discardableResult
    public func fetchCalendar(
        start: String,
        end: String,
        completion: @escaping (Result<StudiumCalendarResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "calendar/",
            query: ["start": start, "end": end],
            completion: completion
        )
    }

    @discardableResult
    public func fetchEvents(
        query: StudiumEventQuery = StudiumEventQuery(),
        completion: @escaping (Result<[StudiumEvent], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "events/",
            query: query.toQueryParameters(),
            completion: completion
        )
    }

    @discardableResult
    public func fetchEvent(
        id: Int,
        completion: @escaping (Result<StudiumEvent, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "events/\(id)/",
            completion: completion
        )
    }

    @discardableResult
    public func patchEvent(
        id: Int,
        patch: StudiumEventPatch,
        completion: @escaping (Result<StudiumEvent, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .patch,
            subpath: "events/\(id)/",
            body: patch,
            completion: completion
        )
    }

    @discardableResult
    public func fetchPendingEvents(
        completion: @escaping (Result<[StudiumEvent], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "events/",
            query: ["pending": "1"],
            completion: completion
        )
    }

    // MARK: - Assignments

    /// Fetches badges for many documents, deduplicating IDs and batching in chunks of 200.
    public func fetchAssignments(
        documentIds: [Int],
        completion: @escaping (Result<[StudiumAssignmentBadge], PaperlessAPIError>) -> Void
    ) {
        var seen = Set<Int>()
        let uniqueIds = documentIds.filter { seen.insert($0).inserted }
        if uniqueIds.isEmpty {
            completion(.success([]))
            return
        }

        let batches = StudiumLogic.chunk(uniqueIds, size: StudiumConstants.badgeBatchSize)
        let group = DispatchGroup()
        let lock = NSLock()
        var resultsByBatch = Array<[StudiumAssignmentBadge]?>(repeating: nil, count: batches.count)
        var firstError: PaperlessAPIError?

        for (index, batch) in batches.enumerated() {
            group.enter()
            let joined = batch.map(String.init).joined(separator: ",")
            performJSONRequest(
                method: .get,
                subpath: "assignments/",
                query: ["documents": joined]
            ) { (result: Result<[StudiumAssignmentBadge], PaperlessAPIError>) in
                lock.lock()
                switch result {
                case .success(let badges):
                    resultsByBatch[index] = badges
                case .failure(let error):
                    if firstError == nil {
                        firstError = error
                    }
                }
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
            lock.lock()
            let error = firstError
            let combined = resultsByBatch.compactMap { $0 }.flatMap { $0 }
            lock.unlock()

            if let error = error {
                completion(.failure(error))
            } else {
                completion(.success(combined))
            }
        }
    }

    /// Returns all manual assignments on level-2 servers; `[]` without network request below level 2.
    public func fetchManualAssignments(
        completion: @escaping (Result<[StudiumManualAssignment], PaperlessAPIError>) -> Void
    ) {
        hasLevel2 { [weak self] isLevel2 in
            guard isLevel2 else {
                completion(.success([]))
                return
            }
            guard let self = self else {
                completion(.failure(.cancelled))
                return
            }
            self.performJSONRequest(
                method: .get,
                subpath: "assignments/manual/",
                completion: completion
            )
        }
    }

    @discardableResult
    public func fetchDocumentAssignment(
        documentId: Int,
        completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "documents/\(documentId)/assignment/",
            completion: completion
        )
    }

    /// Assigns a document manually to an event, or `nil` for deliberately without event.
    @discardableResult
    public func setDocumentAssignment(
        documentId: Int,
        eventId: Int?,
        renameTitle: Bool,
        completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let body = DocumentAssignmentSetBody(event: eventId, renameTitle: renameTitle)
        return performJSONRequest(
            method: .put,
            subpath: "documents/\(documentId)/assignment/",
            body: body,
            completion: completion
        )
    }

    /// Replaces the dismissed hints of a document (level 2 only).
    public func setDocumentDismissedHints(
        documentId: Int,
        hints: [StudiumHint],
        completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void
    ) {
        requireLevel2 { [weak self] gateResult in
            switch gateResult {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                guard let self = self else {
                    completion(.failure(.cancelled))
                    return
                }
                self.performJSONRequest(
                    method: .patch,
                    subpath: "documents/\(documentId)/assignment/",
                    body: DismissedHintsBody(dismissedHints: hints),
                    completion: completion
                )
            }
        }
    }

    @discardableResult
    public func resetDocumentAssignment(
        documentId: Int,
        completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .delete,
            subpath: "documents/\(documentId)/assignment/",
            completion: completion
        )
    }

    @discardableResult
    public func previewDocumentAssignment(
        documentId: Int,
        eventId: Int?,
        completion: @escaping (Result<StudiumAssignmentPreview, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let body = DocumentAssignmentPreviewBody(event: eventId)
        return performJSONRequest(
            method: .post,
            subpath: "documents/\(documentId)/assignment/preview/",
            body: body,
            completion: completion
        )
    }

    @discardableResult
    public func renameDocumentForAssignment(
        documentId: Int,
        completion: @escaping (Result<StudiumDocumentAssignment, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .post,
            subpath: "documents/\(documentId)/assignment/rename/",
            body: EmptyJSONBody(),
            completion: completion
        )
    }

    // MARK: - Problems & Dismissed Hints

    @discardableResult
    public func fetchProblems(
        completion: @escaping (Result<[StudiumProblemItem], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "problems/",
            completion: completion
        )
    }

    /// Returns documents with dismissed hints on level-2 servers; `[]` without request below level 2.
    public func fetchDismissedHints(
        completion: @escaping (Result<[StudiumProblemItem], PaperlessAPIError>) -> Void
    ) {
        hasLevel2 { [weak self] isLevel2 in
            guard isLevel2 else {
                completion(.success([]))
                return
            }
            guard let self = self else {
                completion(.failure(.cancelled))
                return
            }
            self.performJSONRequest(
                method: .get,
                subpath: "problems/",
                query: ["dismissed": "1"],
                completion: completion
            )
        }
    }

    // MARK: - Series

    @discardableResult
    public func fetchSeries(
        completion: @escaping (Result<[StudiumSeries], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "series/",
            completion: completion
        )
    }

    @discardableResult
    public func createSeries(
        _ payload: StudiumSeriesPayload,
        completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .post,
            subpath: "series/",
            body: payload,
            completion: completion
        )
    }

    @discardableResult
    public func updateSeries(
        id: Int,
        _ payload: StudiumSeriesPayload,
        completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .patch,
            subpath: "series/\(id)/",
            body: payload,
            completion: completion
        )
    }

    @discardableResult
    public func updateSeries(
        id: Int,
        patch: StudiumSeriesPatch,
        completion: @escaping (Result<StudiumSeries, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .patch,
            subpath: "series/\(id)/",
            body: patch,
            completion: completion
        )
    }

    @discardableResult
    public func deleteSeries(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performVoidRequest(
            method: .delete,
            subpath: "series/\(id)/",
            completion: completion
        )
    }

    public func previewCreateSeries(
        _ payload: StudiumSeriesPayload,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChange(method: .post, subpath: "series/", body: payload, completion: completion)
    }

    public func previewUpdateSeries(
        id: Int,
        _ payload: StudiumSeriesPayload,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChange(method: .patch, subpath: "series/\(id)/", body: payload, completion: completion)
    }

    public func previewUpdateSeries(
        id: Int,
        patch: StudiumSeriesPatch,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChange(method: .patch, subpath: "series/\(id)/", body: patch, completion: completion)
    }

    public func previewDeleteSeries(
        id: Int,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChangeWithoutBody(method: .delete, subpath: "series/\(id)/", completion: completion)
    }

    // MARK: - Lecture-Free Periods

    @discardableResult
    public func fetchLectureFreePeriods(
        completion: @escaping (Result<[StudiumLectureFreePeriod], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "lecture_free_periods/",
            completion: completion
        )
    }

    @discardableResult
    public func createLectureFreePeriod(
        _ payload: StudiumLectureFreePeriodPayload,
        completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .post,
            subpath: "lecture_free_periods/",
            body: payload,
            completion: completion
        )
    }

    @discardableResult
    public func updateLectureFreePeriod(
        id: Int,
        _ payload: StudiumLectureFreePeriodPayload,
        completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .patch,
            subpath: "lecture_free_periods/\(id)/",
            body: payload,
            completion: completion
        )
    }

    @discardableResult
    public func updateLectureFreePeriod(
        id: Int,
        patch: StudiumLectureFreePeriodPatch,
        completion: @escaping (Result<StudiumLectureFreePeriod, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .patch,
            subpath: "lecture_free_periods/\(id)/",
            body: patch,
            completion: completion
        )
    }

    @discardableResult
    public func deleteLectureFreePeriod(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performVoidRequest(
            method: .delete,
            subpath: "lecture_free_periods/\(id)/",
            completion: completion
        )
    }

    public func previewCreateLectureFreePeriod(
        _ payload: StudiumLectureFreePeriodPayload,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChange(method: .post, subpath: "lecture_free_periods/", body: payload, completion: completion)
    }

    public func previewUpdateLectureFreePeriod(
        id: Int,
        _ payload: StudiumLectureFreePeriodPayload,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChange(method: .patch, subpath: "lecture_free_periods/\(id)/", body: payload, completion: completion)
    }

    public func previewUpdateLectureFreePeriod(
        id: Int,
        patch: StudiumLectureFreePeriodPatch,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChange(method: .patch, subpath: "lecture_free_periods/\(id)/", body: patch, completion: completion)
    }

    public func previewDeleteLectureFreePeriod(
        id: Int,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        previewConfigChangeWithoutBody(method: .delete, subpath: "lecture_free_periods/\(id)/", completion: completion)
    }

    // MARK: - Sync

    @discardableResult
    public func fetchSyncState(
        completion: @escaping (Result<StudiumSyncState, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .get,
            subpath: "sync/",
            completion: completion
        )
    }

    @discardableResult
    public func runSync(
        completion: @escaping (Result<StudiumSyncState, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performJSONRequest(
            method: .post,
            subpath: "sync/",
            body: EmptyJSONBody(),
            timeout: StudiumConstants.syncTimeoutSeconds,
            completion: completion
        )
    }

    // MARK: - Dry-Run Preview Helper

    private func previewConfigChange<Body: Encodable>(
        method: HTTPMethod,
        subpath: String,
        body: Body,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        hasLevel2 { [weak self] isLevel2 in
            guard isLevel2 else {
                completion(.success(nil))
                return
            }
            guard let self = self else {
                completion(.failure(.cancelled))
                return
            }
            self.performJSONRequest(
                method: method,
                subpath: subpath,
                query: ["dry_run": "1"],
                body: body
            ) { [weak self] (result: Result<StudiumPreviewResponse, PaperlessAPIError>) in
                self?.handlePreviewResponse(result, completion: completion)
            }
        }
    }

    private func previewConfigChangeWithoutBody(
        method: HTTPMethod,
        subpath: String,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        hasLevel2 { [weak self] isLevel2 in
            guard isLevel2 else {
                completion(.success(nil))
                return
            }
            guard let self = self else {
                completion(.failure(.cancelled))
                return
            }
            self.performJSONRequest(
                method: method,
                subpath: subpath,
                query: ["dry_run": "1"]
            ) { [weak self] (result: Result<StudiumPreviewResponse, PaperlessAPIError>) in
                self?.handlePreviewResponse(result, completion: completion)
            }
        }
    }

    private func handlePreviewResponse(
        _ result: Result<StudiumPreviewResponse, PaperlessAPIError>,
        completion: @escaping (Result<StudiumPreview?, PaperlessAPIError>) -> Void
    ) {
        switch result {
        case .failure(let error):
            completion(.failure(error))
        case .success(let response):
            if let preview = response.preview {
                completion(.success(preview))
            } else {
                // Server may have been replaced by an older version and saved already.
                loadApiState(force: true) { _ in }
                completion(.failure(.parse(StudiumConstants.previewMissingMessage)))
            }
        }
    }

    // MARK: - Low-Level Request Pipeline

    private func buildURLRequest(
        method: HTTPMethod,
        subpath: String,
        query: [String: String],
        bodyData: Data?,
        timeout: TimeInterval
    ) throws -> URLRequest {
        guard let currentSession = sessionProvider() else {
            throw PaperlessAPIError.missingSession
        }

        let normalizedBase = PaperlessSession.normalizeServerURL(currentSession.serverURL)
        let trimmedSubpath = subpath.hasPrefix("/") ? String(subpath.dropFirst()) : subpath
        let fullURLString = normalizedBase + Self.basePath + trimmedSubpath

        guard var components = URLComponents(string: fullURLString),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              components.host != nil else {
            throw PaperlessAPIError.invalidServerURL
        }

        if !query.isEmpty {
            components.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }

        guard let url = components.url else {
            throw PaperlessAPIError.invalidServerURL
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method.rawValue
        request.setValue(PaperlessAPIClient.acceptHeader, forHTTPHeaderField: "Accept")
        if !currentSession.token.isEmpty {
            request.setValue("Token \(currentSession.token)", forHTTPHeaderField: "Authorization")
        }
        if let bodyData = bodyData {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
        }
        return request
    }

    @discardableResult
    private func performRawRequest(
        method: HTTPMethod,
        subpath: String,
        query: [String: String] = [:],
        bodyData: Data? = nil,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: method,
                subpath: subpath,
                query: query,
                bodyData: bodyData,
                timeout: timeout
            )
        } catch let apiError as PaperlessAPIError {
            completion(.failure(apiError))
            return nil
        } catch {
            completion(.failure(.network(error.localizedDescription)))
            return nil
        }

        let host = request.url?.host ?? "Server"
        let task = urlSession.dataTask(with: request) { [weak self] data, response, error in
            if let error = error {
                completion(.failure(PaperlessAPIClient.mapAPIError(error, host: host)))
                return
            }

            guard let http = response as? HTTPURLResponse else {
                completion(.failure(.network("Unerwartete Antwort vom Server.")))
                return
            }

            if !(200..<300).contains(http.statusCode) {
                if http.statusCode == 401 {
                    self?.onUnauthorized?()
                    completion(.failure(.unauthorized))
                    return
                }
                let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                let parsedBody = PaperlessAPIClient.parseJSONOrText(data: data, contentType: contentType)
                let messages = PaperlessAPIClient.extractMessages(from: parsedBody)
                let message = (http.statusCode >= 500 || messages.isEmpty)
                    ? PaperlessAPIClient.statusMessage(http.statusCode)
                    : messages.joined(separator: " ")
                completion(.failure(.http(status: http.statusCode, message: message)))
                return
            }

            completion(.success(data ?? Data()))
        }
        task.resume()
        return task
    }

    @discardableResult
    private func performJSONRequest<T: Decodable>(
        method: HTTPMethod,
        subpath: String,
        query: [String: String] = [:],
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        completion: @escaping (Result<T, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performRawRequest(
            method: method,
            subpath: subpath,
            query: query,
            bodyData: nil,
            timeout: timeout
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data):
                do {
                    let decoded = try JSONDecoder().decode(T.self, from: data)
                    completion(.success(decoded))
                } catch {
                    completion(.failure(.parse("Antwort vom Server konnte nicht gelesen werden (\(error.localizedDescription)).")))
                }
            }
        }
    }

    @discardableResult
    private func performJSONRequest<Body: Encodable, T: Decodable>(
        method: HTTPMethod,
        subpath: String,
        query: [String: String] = [:],
        body: Body,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        completion: @escaping (Result<T, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let encodedBody: Data
        do {
            encodedBody = try JSONEncoder().encode(body)
        } catch {
            completion(.failure(.parse("Anfragedaten konnten nicht codiert werden (\(error.localizedDescription)).")))
            return nil
        }

        return performRawRequest(
            method: method,
            subpath: subpath,
            query: query,
            bodyData: encodedBody,
            timeout: timeout
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data):
                do {
                    let decoded = try JSONDecoder().decode(T.self, from: data)
                    completion(.success(decoded))
                } catch {
                    completion(.failure(.parse("Antwort vom Server konnte nicht gelesen werden (\(error.localizedDescription)).")))
                }
            }
        }
    }

    @discardableResult
    private func performVoidRequest(
        method: HTTPMethod,
        subpath: String,
        query: [String: String] = [:],
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performRawRequest(
            method: method,
            subpath: subpath,
            query: query,
            bodyData: nil,
            timeout: timeout
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                completion(.success(()))
            }
        }
    }
}

// MARK: - Private Request Bodies

private struct EmptyJSONBody: Encodable {}

private struct DocumentAssignmentSetBody: Encodable {
    let event: Int?
    let renameTitle: Bool

    enum CodingKeys: String, CodingKey {
        case event
        case renameTitle = "rename_title"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(event, forKey: .event)
        try container.encode(renameTitle, forKey: .renameTitle)
    }
}

private struct DocumentAssignmentPreviewBody: Encodable {
    let event: Int?

    enum CodingKeys: String, CodingKey {
        case event
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(event, forKey: .event)
    }
}

private struct DismissedHintsBody: Encodable {
    let dismissedHints: [StudiumHint]

    enum CodingKeys: String, CodingKey {
        case dismissedHints = "dismissed_hints"
    }
}
