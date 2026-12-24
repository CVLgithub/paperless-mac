import Foundation

public enum PaperlessAPIError: Error, Equatable {
    case readOnlyViolation(method: String, path: String)
    case invalidServerURL
    case missingSession
    case tlsError(String)
    case network(String)
    case timeout
    case cancelled
    case unauthorized
    case http(status: Int, message: String)
    case parse(String)

    /// Says nothing about what was asked for, only that there was no answer.
    public var isTemporary: Bool {
        switch self {
        case .network, .timeout, .tlsError: return true
        case .http(status: let status, message: _): return status >= 500 || status == 429
        default: return false
        }
    }

    public var userMessage: String {
        switch self {
        case .readOnlyViolation(let method, let path):
            return "Schreibzugriff blockiert (\(method) \(path)). Der Client arbeitet im Nur-Lesen-Modus."
        case .invalidServerURL:
            return "Ungültige Server-Adresse. Bitte gib eine vollständige URL ein (z. B. https://paperless.pi)."
        case .missingSession:
            return "Nicht angemeldet. Bitte verbinde dich zuerst mit deinem Paperless-Server."
        case .tlsError(let detail):
            return detail
        case .network(let detail):
            return detail
        case .timeout:
            return "Der Server antwortet nicht (Zeitüberschreitung). Prüfe Adresse und Netzwerkverbindung."
        case .cancelled:
            return "Anfrage abgebrochen."
        case .unauthorized:
            return "Die Anmeldung ist abgelaufen oder ungültig. Bitte melde dich erneut an."
        case .http(_, let message):
            return message
        case .parse(let detail):
            return detail
        }
    }
}

public enum LoginErrorKind: Equatable {
    case credentials
    case mfaRequired
    case mfaInvalid
    case tls
    case network
    case timeout
    case notPaperless
    case server
}

public struct LoginError: Error, Equatable {
    public let kind: LoginErrorKind
    public let message: String

    public init(kind: LoginErrorKind, message: String) {
        self.kind = kind
        self.message = message
    }
}

// MARK: - Internal Session Delegate

private final class UploadTaskIDBox {
    var taskIdentifier: Int = -1
}

/// Ends one upload, also before it has begun. Can be used from any thread.
public final class UploadCancellation {
    private let lock = NSLock()
    private var isEnded = false
    private var action: (() -> Void)?

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isEnded
    }

    public func cancel() {
        lock.lock()
        let action = isEnded ? nil : self.action
        isEnded = true
        self.action = nil
        lock.unlock()
        action?()
    }

    /// Says what is to end from now on, in place of what was said before.
    /// Returns `false` if everything is over already; then `action` never runs.
    @discardableResult
    public func onCancel(_ action: (() -> Void)?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isEnded else { return false }
        self.action = action
        return true
    }
}

/// One download, told step by step what happens to it.
final class RunningDownload {
    typealias Outcome = Result<PaperlessAPIClient.Download, PaperlessAPIError>

    /// Turns the answer into the outcome. The file is gone as soon as this returns.
    private let take: (_ file: URL?, _ answer: URLResponse?) -> Outcome
    private let completion: (Outcome) -> Void
    private var onAnswer: (() -> Void)?
    private let onProgress: ((DownloadProgress) -> Void)?
    private var outcome: Outcome?

    init(
        take: @escaping (_ file: URL?, _ answer: URLResponse?) -> Outcome,
        onAnswer: (() -> Void)?, onProgress: ((DownloadProgress) -> Void)? = nil,
        completion: @escaping (Outcome) -> Void
    ) {
        self.take = take
        self.onAnswer = onAnswer
        self.onProgress = onProgress
        self.completion = completion
    }

    /// The first bytes are here.
    func answerBegins() {
        onAnswer?()
        onAnswer = nil
    }

    func receive(_ bytes: Int64, of expected: Int64) {
        answerBegins()
        onProgress?(DownloadProgress(bytesReceived: bytes, bytesExpected: expected))
    }

    func finish(file: URL, answer: URLResponse?) {
        outcome = take(file, answer)
    }

    /// An answer without a body comes without a file as well.
    func complete(answer: URLResponse?, error: PaperlessAPIError?) {
        answerBegins()
        completion(error.map { .failure($0) } ?? outcome ?? take(nil, answer))
    }
}

/// Hears of the progress of uploads and downloads. Everything else has a completion handler of its own.
private final class TransferSessionDelegate: NSObject, URLSessionDownloadDelegate {
    private let lock = NSLock()
    private var handlers: [Int: (UploadProgress) -> Void] = [:]
    private var downloads: [Int: RunningDownload] = [:]

    func register(_ download: RunningDownload, for task: URLSessionTask) {
        lock.lock()
        downloads[task.taskIdentifier] = download
        lock.unlock()
    }

    private func download(of task: URLSessionTask, isOver: Bool = false) -> RunningDownload? {
        lock.lock()
        defer { lock.unlock() }
        return isOver ? downloads.removeValue(forKey: task.taskIdentifier) : downloads[task.taskIdentifier]
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        download(of: downloadTask)?.receive(totalBytesWritten, of: totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        download(of: downloadTask)?.finish(file: location, answer: downloadTask.response)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        download(of: task, isOver: true)?.complete(
            answer: task.response,
            error: error.map { PaperlessAPIClient.mapAPIError($0, host: task.originalRequest?.url?.host ?? "Server") }
        )
    }

    func register(taskIdentifier: Int, handler: @escaping (UploadProgress) -> Void) {
        lock.lock()
        handlers[taskIdentifier] = handler
        lock.unlock()
    }

    func unregister(taskIdentifier: Int) {
        lock.lock()
        handlers.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        lock.lock()
        let handler = handlers[task.taskIdentifier]
        lock.unlock()

        guard let handler = handler else { return }
        let progress = UploadProgress(
            bytesSent: totalBytesSent,
            totalBytesExpected: totalBytesExpectedToSend
        )
        handler(progress)
    }
}

// MARK: - Internal Request Payloads

private struct UiSettingsSaveBody: Encodable {
    let settings: [String: AnyCodableValue]
}

/// Unlike `UiSettings` this fails if the settings cannot be read: they must never be written back empty.
private struct StoredUiSettings: Decodable {
    let settings: [String: AnyCodableValue]
}

private struct AddNoteBody: Encodable {
    let note: String
}

private struct RenameVersionBody: Encodable {
    let versionLabel: String?

    enum CodingKeys: String, CodingKey {
        case versionLabel = "version_label"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let label = versionLabel {
            try container.encode(label, forKey: .versionLabel)
        } else {
            try container.encodeNil(forKey: .versionLabel)
        }
    }
}

private struct MergeAsVersionsBody: Encodable {
    let documents: [Int]
    let rootDocumentId: Int
    let versionLabel: String?
    let fromWebui: Bool

    enum CodingKeys: String, CodingKey {
        case documents
        case rootDocumentId = "root_document_id"
        case versionLabel = "version_label"
        case fromWebui = "from_webui"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(documents, forKey: .documents)
        try container.encode(rootDocumentId, forKey: .rootDocumentId)
        if let label = versionLabel, !label.isEmpty {
            try container.encode(label, forKey: .versionLabel)
        }
        try container.encode(fromWebui, forKey: .fromWebui)
    }
}

private struct BulkEditBody: Encodable {
    let documents: [Int]
    let method: DocumentBulkEditMethod
    let parameters: [String: AnyCodableValue]
    let fromWebui: Bool

    enum CodingKeys: String, CodingKey {
        case documents
        case method
        case parameters
        case fromWebui = "from_webui"
    }
}

private struct BulkDocumentsBody: Encodable {
    let documents: [Int]
    let fromWebui: Bool

    enum CodingKeys: String, CodingKey {
        case documents
        case fromWebui = "from_webui"
    }
}

private struct BulkDownloadBody: Encodable {
    let documents: [Int]
    let content: DownloadContent
}

private struct BulkRotateBody: Encodable {
    let documents: [Int]
    let degrees: Int
    let sourceMode: BulkEditSourceMode
    let fromWebui: Bool

    enum CodingKeys: String, CodingKey {
        case documents
        case degrees
        case sourceMode = "source_mode"
        case fromWebui = "from_webui"
    }
}

private struct BulkMergeBody: Encodable {
    let documents: [Int]
    let metadataDocumentId: Int?
    let deleteOriginals: Bool?
    let archiveFallback: Bool?
    let sourceMode: BulkEditSourceMode?
    let fromWebui: Bool

    enum CodingKeys: String, CodingKey {
        case documents
        case metadataDocumentId = "metadata_document_id"
        case deleteOriginals = "delete_originals"
        case archiveFallback = "archive_fallback"
        case sourceMode = "source_mode"
        case fromWebui = "from_webui"
    }
}

private struct SelectionDataBody: Encodable {
    let documents: [Int]
}

private struct AcknowledgeTasksBody: Encodable {
    let tasks: [Int]
}

private struct AcknowledgeAllTasksBody: Encodable {
    let all: Bool
}

private struct TrashActionBody: Encodable {
    let action: String
    let documents: [Int]?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(action, forKey: .action)
        if let documents = documents {
            try container.encode(documents, forKey: .documents)
        }
    }

    enum CodingKeys: String, CodingKey {
        case action
        case documents
    }
}

private struct CreateShareLinkBody: Encodable {
    let document: Int
    let fileVersion: ShareLinkFileVersion
    let expiration: String?

    enum CodingKeys: String, CodingKey {
        case document
        case fileVersion = "file_version"
        case expiration
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(document, forKey: .document)
        try container.encode(fileVersion, forKey: .fileVersion)
        if let expiration = expiration {
            try container.encode(expiration, forKey: .expiration)
        }
    }
}

// MARK: - PaperlessAPIClient

public final class PaperlessAPIClient {
    public static let apiVersion = 10
    public static let acceptHeader = "application/json; version=\(apiVersion)"
    public static let binaryAcceptHeader = "*/*; version=\(apiVersion)"
    public static let defaultTimeout: TimeInterval = 30
    public static let uploadTimeout: TimeInterval = 300

    public let readOnlyMode: Bool

    private let session: URLSession
    /// Previews use connections of their own, so they never hold up the lists.
    private let previewSession: URLSession
    private let transferDelegate: TransferSessionDelegate?
    /// Goes up when all uploads end.
    private var uploadGeneration = 0
    private let uploadLock = NSLock()
    private var currentUploadGeneration: Int {
        uploadLock.lock()
        defer { uploadLock.unlock() }
        return uploadGeneration
    }
    private let ownsSession: Bool
    private let sessionProvider: () -> PaperlessSession?
    private let onUnauthorized: (() -> Void)?
    private let encoder: JSONEncoder
    /// Changes of the user settings run here, one at a time.
    private let settingsQueue = DispatchQueue(label: "de.cvl.paperless-mac.settings", qos: .userInitiated)
    private static let uiSettingsPath = "/api/ui_settings/"

    public init(
        urlSession: URLSession? = nil,
        readOnlyMode: Bool = false,
        sessionProvider: @escaping () -> PaperlessSession?,
        onUnauthorized: (() -> Void)? = nil
    ) {
        self.readOnlyMode = readOnlyMode
        self.sessionProvider = sessionProvider
        self.onUnauthorized = onUnauthorized
        self.encoder = JSONEncoder()

        if let customSession = urlSession {
            self.session = customSession
            self.previewSession = customSession
            self.transferDelegate = nil
            self.ownsSession = false
        } else {
            let delegate = TransferSessionDelegate()
            self.transferDelegate = delegate
            self.session = PaperlessAPIClient.makeDefaultURLSession(delegate: delegate)
            self.previewSession = PaperlessAPIClient.makeDefaultURLSession(maximumConnections: 4)
            self.ownsSession = true
        }
    }

    deinit {
        if ownsSession {
            session.finishTasksAndInvalidate()
            previewSession.invalidateAndCancel()
        }
    }

    public static func makeDefaultURLSession(
        delegate: URLSessionDelegate? = nil,
        maximumConnections: Int? = nil
    ) -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = defaultTimeout
        // Upper bound for a whole transfer; large uploads/downloads may take a while.
        config.timeoutIntervalForResource = 3600
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Answers hold private data; the system cache would keep them on disk after logging out.
        config.urlCache = nil
        if let maximumConnections = maximumConnections {
            config.httpMaximumConnectionsPerHost = maximumConnections
        }
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    // MARK: - Login (`POST /api/token/`)

    @discardableResult
    public func obtainToken(
        serverURL: String,
        username: String,
        password: String,
        totpCode: String? = nil,
        completion: @escaping (Result<String, LoginError>) -> Void
    ) -> URLSessionDataTask? {
        let normalized = PaperlessSession.normalizeServerURL(serverURL)
        guard let baseURL = URL(string: normalized),
              let scheme = baseURL.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              baseURL.host != nil else {
            completion(.failure(LoginError(
                kind: .network,
                message: "Ungültige Server-Adresse. Bitte gib z. B. https://paperless.pi ein."
            )))
            return nil
        }

        let path = "/api/token/"
        if readOnlyMode {
            do {
                try ReadOnlyPolicy.validate(method: .post, path: path)
            } catch {
                completion(.failure(LoginError(kind: .server, message: "Anmeldeanfrage wurde blockiert.")))
                return nil
            }
        }

        guard let url = URL(string: normalized + path) else {
            completion(.failure(LoginError(kind: .network, message: "Ungültige Server-Adresse.")))
            return nil
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = HTTPMethod.post.rawValue
        request.setValue(Self.acceptHeader, forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: String] = [
            "username": username,
            "password": password
        ]
        if let code = totpCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            payload["code"] = code
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            completion(.failure(LoginError(kind: .credentials, message: "Eingaben konnten nicht codiert werden.")))
            return nil
        }
        request.httpBody = bodyData

        if readOnlyMode {
            do {
                try ReadOnlyPolicy.validate(request: request)
            } catch {
                completion(.failure(LoginError(kind: .server, message: "Anfrage verletzt den Nur-Lesen-Schutz.")))
                return nil
            }
        }

        let task = session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(Self.mapLoginNetworkError(error, host: baseURL.host ?? normalized)))
                return
            }

            guard let http = response as? HTTPURLResponse else {
                completion(.failure(LoginError(
                    kind: .network,
                    message: "Unerwartete Antwort vom Server."
                )))
                return
            }

            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            let parsedBody = Self.parseJSONOrText(data: data, contentType: contentType)

            if (200..<300).contains(http.statusCode) {
                if let data = data,
                   let tokenResponse = try? JSONDecoder().decode(TokenResponse.self, from: data),
                   !tokenResponse.token.isEmpty {
                    completion(.success(tokenResponse.token))
                } else {
                    completion(.failure(LoginError(
                        kind: .notPaperless,
                        message: "Unter dieser Adresse antwortet kein Paperless-Server."
                    )))
                }
                return
            }

            if http.statusCode == 400 {
                completion(.failure(Self.classifyTokenError(body: parsedBody)))
                return
            }

            if http.statusCode == 401 || http.statusCode == 403 {
                completion(.failure(LoginError(
                    kind: .credentials,
                    message: "Benutzername oder Passwort ist falsch."
                )))
                return
            }

            if http.statusCode == 404 || http.statusCode == 405 || !contentType.contains("json") {
                completion(.failure(LoginError(
                    kind: .notPaperless,
                    message: "Unter dieser Adresse antwortet kein Paperless-Server."
                )))
                return
            }

            completion(.failure(LoginError(
                kind: .server,
                message: "Der Server meldet einen Fehler (\(http.statusCode)). Bitte später erneut versuchen."
            )))
        }
        task.resume()
        return task
    }

    public static func classifyTokenError(body: Any?) -> LoginError {
        let text = extractMessages(from: body).joined(separator: " ")
        let lower = text.lowercased()
        if lower.contains("mfa code is required") {
            return LoginError(
                kind: .mfaRequired,
                message: "Für dieses Konto ist die Zwei-Faktor-Anmeldung aktiv. Bitte gib den Code aus deiner Authenticator-App ein."
            )
        }
        if lower.contains("invalid mfa code") {
            return LoginError(
                kind: .mfaInvalid,
                message: "Der Zwei-Faktor-Code ist ungültig oder abgelaufen. Bitte gib den aktuellen Code ein."
            )
        }
        if lower.contains("unable to log in") || lower.contains("credentials") || lower.contains("zugangsdaten") {
            return LoginError(
                kind: .credentials,
                message: "Benutzername oder Passwort ist falsch."
            )
        }
        return LoginError(
            kind: .credentials,
            message: text.isEmpty ? "Anmeldung fehlgeschlagen. Bitte prüfe deine Eingaben." : text
        )
    }

    // MARK: - Low-level Request Gateway

    public func buildURLRequest(
        method: HTTPMethod = .get,
        path: String,
        query: [String: String] = [:],
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil,
        accept: String = PaperlessAPIClient.acceptHeader,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        account: PaperlessSession? = nil
    ) throws -> URLRequest {
        if readOnlyMode {
            try ReadOnlyPolicy.validate(method: method, path: path)
        }

        guard let currentSession = account ?? sessionProvider() else {
            throw PaperlessAPIError.missingSession
        }

        let normalizedBase = PaperlessSession.normalizeServerURL(currentSession.serverURL)
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard var components = URLComponents(string: normalizedBase + normalizedPath) else {
            throw PaperlessAPIError.invalidServerURL
        }

        var allItems = query
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        allItems.append(contentsOf: queryItems)
        if !allItems.isEmpty {
            components.queryItems = allItems
            // `URLComponents` leaves "+" as it is, but the server reads it as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }

        guard let url = components.url else {
            throw PaperlessAPIError.invalidServerURL
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method.rawValue
        request.setValue(accept, forHTTPHeaderField: "Accept")
        // PDFs and pictures are compressed already. Doing it again only costs the server time, and the
        // file would wait for it.
        if accept == Self.binaryAcceptHeader { request.setValue("identity", forHTTPHeaderField: "Accept-Encoding") }
        if !currentSession.token.isEmpty {
            request.setValue("Token \(currentSession.token)", forHTTPHeaderField: "Authorization")
        }
        if let contentType = contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if let body = body {
            request.httpBody = body
        }

        if readOnlyMode {
            try ReadOnlyPolicy.validate(request: request)
        }
        return request
    }

    /// Sessions call back one after the other; decoding there would make every answer wait
    /// for the ones before it.
    static let decodeQueue = DispatchQueue(
        label: "de.cvl.paperless-mac.decode",
        qos: .userInitiated,
        attributes: .concurrent
    )

    static func decode<Response: Decodable>(
        _ result: Result<Data, PaperlessAPIError>,
        completion: @escaping (Result<Response, PaperlessAPIError>) -> Void
    ) {
        switch result {
        case .failure(let error):
            completion(.failure(error))
        case .success(let data):
            decodeQueue.async {
                do {
                    completion(.success(try JSONDecoder().decode(Response.self, from: data)))
                } catch {
                    completion(.failure(.parse("Antwort vom Server konnte nicht gelesen werden (\(error.localizedDescription)).")))
                }
            }
        }
    }

    /// Low-level gateway used by all API methods; rejects mutating requests when `readOnlyMode == true`.
    /// `account` binds the request to one login, whoever is logged in by now.
    @discardableResult
    public func performRawRequest(
        method: HTTPMethod,
        path: String,
        query: [String: String] = [:],
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil,
        accept: String = PaperlessAPIClient.acceptHeader,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        account: PaperlessSession? = nil,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        performRawRequest(
            in: session,
            priority: URLSessionTask.defaultPriority,
            method: method,
            path: path,
            query: query,
            queryItems: queryItems,
            body: body,
            contentType: contentType,
            accept: accept,
            timeout: timeout,
            account: account,
            completion: completion
        )
    }

    private func performRawRequest(
        in urlSession: URLSession,
        priority: Float,
        method: HTTPMethod,
        path: String,
        query: [String: String],
        queryItems: [URLQueryItem],
        body: Data?,
        contentType: String?,
        accept: String,
        timeout: TimeInterval,
        account: PaperlessSession? = nil,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: method,
                path: path,
                query: query,
                queryItems: queryItems,
                body: body,
                contentType: contentType,
                accept: accept,
                timeout: timeout,
                account: account
            )
        } catch let apiError as PaperlessAPIError {
            completion(.failure(apiError))
            return nil
        } catch {
            completion(.failure(.network(error.localizedDescription)))
            return nil
        }

        let task = urlSession.dataTask(with: request) { [weak self] data, response, error in
            // Everybody gets an answer, also those who outlive the client.
            guard let self = self else { return completion(.failure(.cancelled)) }
            self.handleHTTPCompletion(
                data: data,
                response: response,
                error: error,
                request: request,
                completion: completion
            )
        }
        task.priority = priority
        task.resume()
        return task
    }

    private func handleHTTPCompletion(
        data: Data?,
        response: URLResponse?,
        error: Error?,
        request: URLRequest,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) {
        if let error = error {
            completion(.failure(Self.mapAPIError(error, host: request.url?.host ?? "Server")))
            return
        }

        guard let http = response as? HTTPURLResponse else {
            completion(.failure(.network("Unerwartete Antwort vom Server.")))
            return
        }

        if !(200..<300).contains(http.statusCode) {
            if http.statusCode == 401 {
                reportUnauthorized(request)
                completion(.failure(.unauthorized))
                return
            }
            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            let parsedBody = Self.parseJSONOrText(data: data, contentType: contentType)
            let messages = Self.extractMessages(from: parsedBody)
            let message = (http.statusCode >= 500 || messages.isEmpty)
                ? Self.statusMessage(http.statusCode)
                : messages.joined(separator: " ")
            completion(.failure(.http(status: http.statusCode, message: message)))
            return
        }

        completion(.success(data ?? Data()))
    }

    /// A late refusal of an earlier login must not end the current one.
    private func reportUnauthorized(_ request: URLRequest) {
        if Self.belongs(request, to: sessionProvider()) { onUnauthorized?() }
    }

    static func belongs(_ request: URLRequest, to session: PaperlessSession?) -> Bool {
        guard let session = session else { return false }
        return (request.value(forHTTPHeaderField: "Authorization") ?? "Token ") == "Token \(session.token)"
    }

    @discardableResult
    public func getJSON<T: Decodable>(
        path: String,
        query: [String: String] = [:],
        queryItems: [URLQueryItem] = [],
        completion: @escaping (Result<T, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return performRawRequest(
            method: .get,
            path: path,
            query: query,
            queryItems: queryItems,
            accept: Self.acceptHeader
        ) { result in
            Self.decode(result, completion: completion)
        }
    }

    @discardableResult
    public func sendJSON<Body: Encodable, Response: Decodable>(
        method: HTTPMethod,
        path: String,
        query: [String: String] = [:],
        body: Body,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        completion: @escaping (Result<Response, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let bodyData: Data
        do {
            bodyData = try encoder.encode(body)
        } catch {
            completion(.failure(.parse("Anfragedaten konnten nicht codiert werden (\(error.localizedDescription)).")))
            return nil
        }

        return performRawRequest(
            method: method,
            path: path,
            query: query,
            body: bodyData,
            contentType: "application/json",
            accept: Self.acceptHeader,
            timeout: timeout
        ) { result in
            Self.decode(result, completion: completion)
        }
    }

    @discardableResult
    public func deleteRequest(
        path: String,
        query: [String: String] = [:],
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return performRawRequest(
            method: .delete,
            path: path,
            query: query,
            accept: Self.acceptHeader
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                completion(.success(()))
            }
        }
    }

    @discardableResult
    public func deleteJSON<Response: Decodable>(
        path: String,
        query: [String: String] = [:],
        completion: @escaping (Result<Response, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return performRawRequest(
            method: .delete,
            path: path,
            query: query,
            accept: Self.acceptHeader
        ) { result in
            Self.decode(result, completion: completion)
        }
    }

    @discardableResult
    private func performMultipartUpload(
        path: String,
        query: [String: String] = [:],
        builder: MultipartFormDataBuilder,
        onProgress: ((UploadProgress) -> Void)?,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let bodyData = builder.finalize()
        let useUploadTask = (transferDelegate != nil)

        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: .post,
                path: path,
                query: query,
                body: useUploadTask ? nil : bodyData,
                contentType: builder.contentTypeHeader,
                accept: Self.acceptHeader,
                timeout: Self.uploadTimeout
            )
        } catch let apiError as PaperlessAPIError {
            completion(.failure(apiError))
            return nil
        } catch {
            completion(.failure(.network(error.localizedDescription)))
            return nil
        }

        let totalBytes = Int64(bodyData.count)

        if let transferDelegate = transferDelegate {
            let idBox = UploadTaskIDBox()
            let task = session.uploadTask(with: request, from: bodyData) { [weak self] data, response, error in
                if idBox.taskIdentifier >= 0 {
                    self?.transferDelegate?.unregister(taskIdentifier: idBox.taskIdentifier)
                }
                self?.handleHTTPCompletion(data: data, response: response, error: error, request: request) { result in
                    switch result {
                    case .failure(let apiError):
                        completion(.failure(apiError))
                    case .success(let responseData):
                        let taskId = Self.taskIdFromUploadResponse(responseData) ?? ""
                        completion(.success(taskId))
                    }
                }
            }
            idBox.taskIdentifier = task.taskIdentifier
            if let onProgress = onProgress {
                transferDelegate.register(taskIdentifier: task.taskIdentifier, handler: onProgress)
            }
            task.resume()
            return task
        } else {
            let task = session.dataTask(with: request) { [weak self] data, response, error in
                self?.handleHTTPCompletion(data: data, response: response, error: error, request: request) { result in
                    switch result {
                    case .failure(let apiError):
                        completion(.failure(apiError))
                    case .success(let responseData):
                        onProgress?(UploadProgress(bytesSent: totalBytes, totalBytesExpected: totalBytes))
                        let taskId = Self.taskIdFromUploadResponse(responseData) ?? ""
                        completion(.success(taskId))
                    }
                }
            }
            task.resume()
            return task
        }
    }

    /// Extracts the Celery consume task id from a `post_document/` or `update_version/` response.
    /// Uses `JSONSerialization` with `.allowFragments` for full macOS 10.15 Catalina compatibility.
    public static func taskIdFromUploadResponse(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data, options: [.allowFragments]) {
            if let str = json as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            if let dict = json as? [String: Any], let taskId = dict["task_id"] as? String {
                let trimmed = taskId.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }
        if let raw = String(data: data, encoding: .utf8) {
            let trimmed = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !trimmed.isEmpty && !trimmed.lowercased().contains("<html") {
                return trimmed
            }
        }
        return nil
    }

    // MARK: - Settings & Statistics

    @discardableResult
    public func fetchUiSettings(
        completion: @escaping (Result<UiSettings, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: Self.uiSettingsPath, completion: completion)
    }

    /// Changes single settings of the user. The server replaces the whole object when saving, so it is
    /// loaded right before and sent back with everything the app does not know. If it cannot be loaded
    /// or read, nothing is written. `change` returns `nil` if there is nothing to save.
    /// Changes run one after the other and stay with the account they were made for.
    public func changeUiSettings(
        _ change: @escaping ([String: AnyCodableValue]) throws -> [String: AnyCodableValue]?,
        completion: @escaping (Result<[String: AnyCodableValue], PaperlessAPIError>) -> Void
    ) {
        guard let account = sessionProvider() else {
            completion(.failure(.missingSession))
            return
        }
        settingsQueue.async { [weak self] in
            // Waits for the answer, so that no later change starts from settings read before this one.
            let finished = DispatchSemaphore(value: 0)
            func finish(_ result: Result<[String: AnyCodableValue], PaperlessAPIError>) {
                finished.signal()
                completion(result)
            }
            guard let self = self else {
                completion(.failure(.cancelled))
                return
            }
            self.loadUiSettings(of: account) { result in
                do {
                    let current = try result.get()
                    guard let changed = try change(current) else {
                        finish(.success(current))
                        return
                    }
                    guard self.sessionProvider() == account else { throw PaperlessAPIError.cancelled }
                    self.saveUiSettings(changed, for: account) { result in
                        finish(result.map { _ in changed })
                    }
                } catch {
                    finish(.failure((error as? PaperlessAPIError) ?? .parse(error.localizedDescription)))
                }
            }
            finished.wait()
        }
    }

    private func loadUiSettings(
        of account: PaperlessSession,
        completion: @escaping (Result<[String: AnyCodableValue], PaperlessAPIError>) -> Void
    ) {
        performRawRequest(method: .get, path: Self.uiSettingsPath, account: account) { result in
            Self.decode(result) { (stored: Result<StoredUiSettings, PaperlessAPIError>) in
                completion(stored.map { $0.settings })
            }
        }
    }

    private func saveUiSettings(
        _ settings: [String: AnyCodableValue],
        for account: PaperlessSession,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        let body: Data
        do {
            body = try encoder.encode(UiSettingsSaveBody(settings: settings))
        } catch {
            completion(.failure(.parse("Anfragedaten konnten nicht codiert werden (\(error.localizedDescription)).")))
            return
        }
        performRawRequest(
            method: .post,
            path: Self.uiSettingsPath,
            body: body,
            contentType: "application/json",
            account: account
        ) { result in
            completion(result.map { _ in () })
        }
    }

    @discardableResult
    public func fetchStatistics(
        completion: @escaping (Result<Statistics, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/statistics/", completion: completion)
    }

    // MARK: - Documents

    /// - Parameter fields: Everything else is `nil` in the answer. Without them the server sends all of a
    ///   document, but only the beginning of its text.
    @discardableResult
    public func fetchDocuments(
        page: Int = 1,
        pageSize: Int = 40,
        ordering: String = "-created",
        extraQuery: [String: String] = [:],
        fields: DocumentFields? = nil,
        completion: @escaping (Result<Results<PaperlessDocument>, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query = extraQuery
        query["truncate_content"] = "true"
        query["page"] = String(page)
        query["page_size"] = String(pageSize)
        if query["ordering"] == nil {
            query["ordering"] = ordering
        }
        if let fields = fields { query["fields"] = fields.parameter }
        return getJSON(path: "/api/documents/", query: query, completion: completion)
    }

    @discardableResult
    public func fetchDocument(
        id: Int,
        versionId: Int? = nil,
        fields: String? = nil,
        fullPerms: Bool = false,
        completion: @escaping (Result<PaperlessDocument, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = ["full_perms": fullPerms ? "true" : "false"]
        if let versionId = versionId {
            query["version"] = String(versionId)
        }
        if let fields = fields, !fields.isEmpty {
            query["fields"] = fields
        }
        return getJSON(path: "/api/documents/\(id)/", query: query, completion: completion)
    }

    @discardableResult
    public func patchDocument(
        id: Int,
        patch: DocumentPatch,
        versionId: Int? = nil,
        completion: @escaping (Result<PaperlessDocument, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = [:]
        if let versionId = versionId {
            query["version"] = String(versionId)
        }
        return sendJSON(
            method: .patch,
            path: "/api/documents/\(id)/",
            query: query,
            body: patch,
            completion: completion
        )
    }

    @discardableResult
    public func deleteDocument(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteRequest(path: "/api/documents/\(id)/", completion: completion)
    }

    @discardableResult
    public func fetchDocumentMetadata(
        id: Int,
        versionId: Int? = nil,
        completion: @escaping (Result<DocumentMetadata, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = [:]
        if let versionId = versionId {
            query["version"] = String(versionId)
        }
        return getJSON(path: "/api/documents/\(id)/metadata/", query: query, completion: completion)
    }

    @discardableResult
    public func fetchDocumentHistory(
        id: Int,
        completion: @escaping (Result<[AuditLogEntry], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/history/", completion: completion)
    }

    @discardableResult
    public func fetchDocumentSuggestions(
        id: Int,
        completion: @escaping (Result<DocumentSuggestions, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/suggestions/", completion: completion)
    }

    @discardableResult
    public func fetchNextASN(
        completion: @escaping (Result<Int, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return performRawRequest(method: .get, path: "/api/documents/next_asn/", accept: Self.acceptHeader) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data):
                if let obj = try? JSONSerialization.jsonObject(with: data, options: [.allowFragments]),
                   let num = obj as? NSNumber,
                   CFGetTypeID(num) != CFBooleanGetTypeID() {
                    completion(.success(num.intValue))
                    return
                }
                if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let parsed = Int(raw) {
                    completion(.success(parsed))
                    return
                }
                completion(.failure(.parse("Nächste ASN konnte nicht gelesen werden.")))
            }
        }
    }

    @discardableResult
    public func fetchDocumentNotes(
        id: Int,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/notes/", completion: completion)
    }

    @discardableResult
    public func addDocumentNote(
        documentId: Int,
        note: String,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/\(documentId)/notes/",
            body: AddNoteBody(note: note),
            completion: completion
        )
    }

    @discardableResult
    public func deleteDocumentNote(
        documentId: Int,
        noteId: Int,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteJSON(
            path: "/api/documents/\(documentId)/notes/",
            query: ["id": String(noteId)],
            completion: completion
        )
    }

    @discardableResult
    public func fetchThumbnailData(
        documentId: Int,
        versionId: Int? = nil,
        cacheKey: String? = nil,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = [:]
        if let versionId = versionId {
            query["version"] = String(versionId)
        }
        if let cacheKey = cacheKey, !cacheKey.isEmpty {
            query["v"] = cacheKey
        }
        return performRawRequest(
            in: previewSession,
            priority: URLSessionTask.lowPriority,
            method: .get,
            path: "/api/documents/\(documentId)/thumb/",
            query: query,
            queryItems: [],
            body: nil,
            contentType: nil,
            accept: Self.binaryAcceptHeader,
            timeout: 20,
            completion: completion
        )
    }

    @discardableResult
    public func fetchPreviewData(
        documentId: Int,
        original: Bool = false,
        versionId: Int? = nil,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = [:]
        if original {
            query["original"] = "true"
        }
        if let versionId = versionId {
            query["version"] = String(versionId)
        }
        return performRawRequest(
            method: .get,
            path: "/api/documents/\(documentId)/preview/",
            query: query,
            accept: Self.binaryAcceptHeader,
            timeout: 120,
            completion: completion
        )
    }

    /// What came of asking for a file.
    public enum Download: Equatable {
        /// It is at the destination now. The tag names its content for the next question, if there is one.
        case loaded(tag: String?)
        /// The file with the known tag is still the right one. Nothing was loaded.
        case unchanged
    }

    /// Asks for the preview and not for `download`: both deliver the same file, but only the preview has a tag.
    /// - Parameters:
    ///   - knownTag: The tag of a file that is there already.
    ///   - timeout: How long the server may be silent.
    ///   - onAnswer: Called once, as soon as the file begins to arrive and before `completion`, on any thread.
    @discardableResult
    public func downloadDocument(
        documentId: Int,
        original: Bool = false,
        versionId: Int? = nil,
        knownTag: String? = nil,
        timeout: TimeInterval = 120,
        destinationURL: URL,
        onAnswer: (() -> Void)? = nil,
        completion: @escaping (Result<Download, PaperlessAPIError>) -> Void
    ) -> URLSessionDownloadTask? {
        var query: [String: String] = [:]
        if original {
            query["original"] = "true"
        }
        if let versionId = versionId {
            query["version"] = String(versionId)
        }

        var request: URLRequest
        do {
            request = try buildURLRequest(
                method: .get,
                path: "/api/documents/\(documentId)/preview/",
                query: query,
                accept: Self.binaryAcceptHeader,
                timeout: timeout
            )
            if let tag = knownTag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        } catch let apiError as PaperlessAPIError {
            completion(.failure(apiError))
            return nil
        } catch {
            completion(.failure(.network(error.localizedDescription)))
            return nil
        }

        let download = RunningDownload(take: { [weak self] file, answer in
            guard let http = answer as? HTTPURLResponse else {
                return .failure(.network("Datei konnte nicht heruntergeladen werden."))
            }
            if http.statusCode == 401 { self?.reportUnauthorized(request) }
            return Self.takeDownload(file, answer: http, knownTag: knownTag, to: destinationURL)
        }, onAnswer: onAnswer, completion: completion)
        return start(download, with: request)
    }

    private func start(_ download: RunningDownload, with request: URLRequest) -> URLSessionDownloadTask {
        let task: URLSessionDownloadTask
        if let delegate = transferDelegate {
            // Only the delegate hears when the answer begins, and only without a completion handler.
            task = session.downloadTask(with: request)
            delegate.register(download, for: task)
        } else {
            let host = request.url?.host ?? "Server"
            task = session.downloadTask(with: request) { file, answer, error in
                if let file = file, error == nil { download.finish(file: file, answer: answer) }
                download.complete(answer: answer, error: error.map { Self.mapAPIError($0, host: host) })
            }
        }
        task.resume()
        return task
    }

    /// What the answer to a download means, and the file at its place if there is a new one.
    static func takeDownload(
        _ tempURL: URL?, answer: HTTPURLResponse, knownTag: String?, to destinationURL: URL
    ) -> Result<Download, PaperlessAPIError> {
        switch answer.statusCode {
        case 200..<300: break
        case 304 where knownTag != nil: return .success(.unchanged)
        case 401: return .failure(.unauthorized)
        default: return .failure(.http(status: answer.statusCode, message: statusMessage(answer.statusCode)))
        }
        guard let tempURL = tempURL else { return .failure(.network("Keine Dateidaten vom Server erhalten.")) }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) { try fm.removeItem(at: destinationURL) }
            try fm.moveItem(at: tempURL, to: destinationURL)
            return .success(.loaded(tag: answer.value(forHTTPHeaderField: "ETag")))
        } catch {
            return .failure(.network("Datei konnte lokal nicht gespeichert werden: \(error.localizedDescription)"))
        }
    }

    @discardableResult
    public func uploadDocument(
        fileData: Data,
        fileName: String,
        mimeType: String? = nil,
        fields: PostDocumentFields = PostDocumentFields(),
        onProgress: ((UploadProgress) -> Void)? = nil,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let resolvedMime: String
        if let explicit = mimeType, !explicit.isEmpty {
            resolvedMime = explicit
        } else {
            let ext = (fileName as NSString).pathExtension
            resolvedMime = mimeTypeForFileExtension(ext)
        }

        var builder = MultipartFormDataBuilder()
        builder.appendFile(
            fieldName: "document",
            fileName: fileName,
            mimeType: resolvedMime,
            data: fileData
        )
        builder.appendPostDocumentFields(fields)

        return performMultipartUpload(
            path: "/api/documents/post_document/",
            builder: builder,
            onProgress: onProgress,
            completion: completion
        )
    }

    /// Ends the uploads that are on their way; each of them answers with `cancelled`.
    /// Also those whose file is still being prepared.
    public func cancelUploads() {
        uploadLock.lock()
        uploadGeneration += 1
        uploadLock.unlock()
        session.getTasksWithCompletionHandler { _, uploads, _ in uploads.forEach { $0.cancel() } }
    }

    /// Uploads straight from disk: the file is never held in memory as a whole.
    /// - Parameter cancellation: Ends the upload, which then answers with `cancelled`.
    public func uploadDocument(
        fileURL: URL,
        fileName: String,
        mimeType: String? = nil,
        fields: PostDocumentFields = PostDocumentFields(),
        cancellation: UploadCancellation? = nil,
        onProgress: ((UploadProgress) -> Void)? = nil,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) {
        var newBuilder = MultipartFormDataBuilder()
        newBuilder.appendPostDocumentFields(fields)
        let builder = newBuilder
        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: .post,
                path: "/api/documents/post_document/",
                contentType: builder.contentTypeHeader,
                timeout: Self.uploadTimeout
            )
        } catch {
            completion(.failure((error as? PaperlessAPIError) ?? .network(error.localizedDescription)))
            return
        }

        let bodyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paperless-upload-\(UUID().uuidString)")
        let explicitType = mimeType.flatMap { $0.isEmpty ? nil : $0 }
        let resolvedMime = explicitType ?? mimeTypeForFileExtension((fileName as NSString).pathExtension)
        let generation = currentUploadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let removeBody = { _ = try? FileManager.default.removeItem(at: bodyURL) }
            do {
                try builder.write(to: bodyURL, fieldName: "document", fileName: fileName, mimeType: resolvedMime, contentsOf: fileURL)
            } catch {
                removeBody()
                completion(.failure(.network("„\(fileName)“ konnte nicht gelesen werden.")))
                return
            }
            guard cancellation?.isCancelled != true, generation == self.currentUploadGeneration else {
                removeBody()
                completion(.failure(.cancelled))
                return
            }
            let idBox = UploadTaskIDBox()
            let task = self.session.uploadTask(with: request, fromFile: bodyURL) { [weak self] data, response, error in
                removeBody()
                self?.transferDelegate?.unregister(taskIdentifier: idBox.taskIdentifier)
                self?.handleHTTPCompletion(data: data, response: response, error: error, request: request) { result in
                    completion(result.map { Self.taskIdFromUploadResponse($0) ?? "" })
                }
            }
            idBox.taskIdentifier = task.taskIdentifier
            if let onProgress = onProgress {
                self.transferDelegate?.register(taskIdentifier: task.taskIdentifier, handler: onProgress)
            }
            let isWanted = cancellation?.onCancel { task.cancel() } ?? true
            // From here on `cancelUploads` finds the task by itself.
            if !isWanted || generation != self.currentUploadGeneration { task.cancel() }
            task.resume()
        }
    }

    // MARK: - Document Versions

    @discardableResult
    public func fetchDocumentVersions(
        id: Int,
        completion: @escaping (Result<[DocumentVersionInfo], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/", query: ["fields": "id,versions"]) { (result: Result<PaperlessDocument, PaperlessAPIError>) in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let doc):
                completion(.success(doc.versions ?? []))
            }
        }
    }

    @discardableResult
    public func fetchDocumentRoot(
        id: Int,
        completion: @escaping (Result<DocumentRootResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/root/", completion: completion)
    }

    @discardableResult
    public func uploadDocumentVersion(
        documentId: Int,
        fileData: Data,
        fileName: String,
        mimeType: String? = nil,
        versionLabel: String? = nil,
        onProgress: ((UploadProgress) -> Void)? = nil,
        completion: @escaping (Result<String, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let resolvedMime: String
        if let explicit = mimeType, !explicit.isEmpty {
            resolvedMime = explicit
        } else {
            let ext = (fileName as NSString).pathExtension
            resolvedMime = mimeTypeForFileExtension(ext)
        }

        var builder = MultipartFormDataBuilder()
        builder.appendFile(
            fieldName: "document",
            fileName: fileName,
            mimeType: resolvedMime,
            data: fileData
        )
        if let versionLabel = versionLabel, !versionLabel.isEmpty {
            builder.appendField(name: "version_label", value: versionLabel)
        }

        return performMultipartUpload(
            path: "/api/documents/\(documentId)/update_version/",
            builder: builder,
            onProgress: onProgress,
            completion: completion
        )
    }

    @discardableResult
    public func mergeDocumentsAsVersions(
        ids: [Int],
        rootDocumentId: Int,
        versionLabel: String? = nil,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/merge_as_versions/",
            body: MergeAsVersionsBody(
                documents: ids,
                rootDocumentId: rootDocumentId,
                versionLabel: versionLabel,
                fromWebui: true
            ),
            completion: completion
        )
    }

    @discardableResult
    public func renameDocumentVersion(
        rootDocumentId: Int,
        versionId: Int,
        versionLabel: String?,
        completion: @escaping (Result<DocumentVersionInfo, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .patch,
            path: "/api/documents/\(rootDocumentId)/versions/\(versionId)/",
            body: RenameVersionBody(versionLabel: versionLabel),
            completion: completion
        )
    }

    @discardableResult
    public func deleteDocumentVersion(
        rootDocumentId: Int,
        versionId: Int,
        completion: @escaping (Result<VersionDeleteResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteJSON(
            path: "/api/documents/\(rootDocumentId)/versions/\(versionId)/",
            completion: completion
        )
    }

    // MARK: - Bulk Operations

    @discardableResult
    public func bulkEdit(
        documentIds: [Int],
        method: DocumentBulkEditMethod,
        parameters: [String: AnyCodableValue] = [:],
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/bulk_edit/",
            body: BulkEditBody(
                documents: documentIds,
                method: method,
                parameters: parameters,
                fromWebui: true
            ),
            completion: completion
        )
    }

    @discardableResult
    public func bulkDelete(
        documentIds: [Int],
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/delete/",
            body: BulkDocumentsBody(documents: documentIds, fromWebui: true),
            completion: completion
        )
    }

    @discardableResult
    public func bulkRotate(
        documentIds: [Int],
        degrees: Int,
        sourceMode: BulkEditSourceMode = .latestVersion,
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/rotate/",
            body: BulkRotateBody(
                documents: documentIds,
                degrees: degrees,
                sourceMode: sourceMode,
                fromWebui: true
            ),
            completion: completion
        )
    }

    @discardableResult
    public func bulkReprocess(
        documentIds: [Int],
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/reprocess/",
            body: BulkDocumentsBody(documents: documentIds, fromWebui: true),
            completion: completion
        )
    }

    @discardableResult
    public func bulkMerge(
        documentIds: [Int],
        request: MergeDocumentsRequest = MergeDocumentsRequest(),
        completion: @escaping (Result<BulkOperationResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/merge/",
            body: BulkMergeBody(
                documents: documentIds,
                metadataDocumentId: request.metadataDocumentId,
                deleteOriginals: request.deleteOriginals,
                archiveFallback: request.archiveFallback,
                sourceMode: request.sourceMode,
                fromWebui: true
            ),
            completion: completion
        )
    }

    /// Loads several documents as one ZIP file. The server packs all of it before it sends the first byte.
    /// It turns down the whole request if one of the documents is gone or may not be looked at.
    /// - Parameters:
    ///   - onProgress: Called often, on any thread, once the file begins to arrive.
    ///   - completion: On any thread as well.
    @discardableResult
    public func downloadDocuments(
        documentIds: [Int],
        content: DownloadContent,
        destinationURL: URL,
        timeout: TimeInterval = 1800,
        onProgress: ((DownloadProgress) -> Void)? = nil,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDownloadTask? {
        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: .post,
                path: "/api/documents/bulk_download/",
                body: try encoder.encode(BulkDownloadBody(documents: documentIds, content: content)),
                contentType: "application/json",
                accept: Self.binaryAcceptHeader,
                timeout: timeout
            )
        } catch let apiError as PaperlessAPIError {
            completion(.failure(apiError))
            return nil
        } catch {
            completion(.failure(.network(error.localizedDescription)))
            return nil
        }
        let download = RunningDownload(take: { [weak self] file, answer in
            guard let http = answer as? HTTPURLResponse else {
                return .failure(.network("Dateien konnten nicht heruntergeladen werden."))
            }
            if http.statusCode == 401 { self?.reportUnauthorized(request) }
            return Self.takeZipFile(file, answer: http, to: destinationURL)
        }, onAnswer: nil, onProgress: onProgress, completion: { completion($0.map { _ in () }) })
        return start(download, with: request)
    }

    /// Something between the app and the server may answer with a page of its own instead.
    static func takeZipFile(
        _ tempURL: URL?, answer: HTTPURLResponse, to destinationURL: URL
    ) -> Result<Download, PaperlessAPIError> {
        if (200..<300).contains(answer.statusCode), let file = tempURL, !isZipFile(file) {
            return .failure(.parse("Der Server hat keine ZIP-Datei geschickt."))
        }
        return takeDownload(tempURL, answer: answer, knownTag: nil, to: destinationURL)
    }

    private static func isZipFile(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { handle.closeFile() }
        let start = [UInt8](handle.readData(ofLength: 4))
        return start == [0x50, 0x4B, 0x03, 0x04] || start == [0x50, 0x4B, 0x05, 0x06]
    }

    @discardableResult
    public func fetchSelectionData(
        documentIds: [Int],
        completion: @escaping (Result<SelectionData, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/documents/selection_data/",
            body: SelectionDataBody(documents: documentIds),
            completion: completion
        )
    }

    // MARK: - Taxonomies (Read & CRUD)

    public func fetchAllTags(completion: @escaping (Result<[Tag], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/tags/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllCorrespondents(completion: @escaping (Result<[Correspondent], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/correspondents/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllDocumentTypes(completion: @escaping (Result<[DocumentType], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/document_types/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllStoragePaths(completion: @escaping (Result<[StoragePath], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/storage_paths/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllCustomFields(completion: @escaping (Result<[CustomField], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/custom_fields/", extraQuery: ["ordering": "name"], completion: completion)
    }

    @discardableResult
    public func createTaxonomy<T: Decodable>(
        kind: TaxonomyKind,
        payload: TaxonomyPayload,
        completion: @escaping (Result<T, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(method: .post, path: kind.apiPath, body: payload, completion: completion)
    }

    @discardableResult
    public func updateTaxonomy<T: Decodable>(
        kind: TaxonomyKind,
        id: Int,
        payload: TaxonomyPayload,
        completion: @escaping (Result<T, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(method: .patch, path: "\(kind.apiPath)\(id)/", body: payload, completion: completion)
    }

    @discardableResult
    public func deleteTaxonomy(
        kind: TaxonomyKind,
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteRequest(path: "\(kind.apiPath)\(id)/", completion: completion)
    }

    @discardableResult
    public func createTag(
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<Tag, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return createTaxonomy(kind: .tags, payload: payload, completion: completion)
    }

    @discardableResult
    public func updateTag(
        id: Int,
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<Tag, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return updateTaxonomy(kind: .tags, id: id, payload: payload, completion: completion)
    }

    @discardableResult
    public func deleteTag(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteTaxonomy(kind: .tags, id: id, completion: completion)
    }

    @discardableResult
    public func createCorrespondent(
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<Correspondent, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return createTaxonomy(kind: .correspondents, payload: payload, completion: completion)
    }

    @discardableResult
    public func updateCorrespondent(
        id: Int,
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<Correspondent, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return updateTaxonomy(kind: .correspondents, id: id, payload: payload, completion: completion)
    }

    @discardableResult
    public func deleteCorrespondent(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteTaxonomy(kind: .correspondents, id: id, completion: completion)
    }

    @discardableResult
    public func createDocumentType(
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<DocumentType, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return createTaxonomy(kind: .documentTypes, payload: payload, completion: completion)
    }

    @discardableResult
    public func updateDocumentType(
        id: Int,
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<DocumentType, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return updateTaxonomy(kind: .documentTypes, id: id, payload: payload, completion: completion)
    }

    @discardableResult
    public func deleteDocumentType(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteTaxonomy(kind: .documentTypes, id: id, completion: completion)
    }

    @discardableResult
    public func createStoragePath(
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<StoragePath, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return createTaxonomy(kind: .storagePaths, payload: payload, completion: completion)
    }

    @discardableResult
    public func updateStoragePath(
        id: Int,
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<StoragePath, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return updateTaxonomy(kind: .storagePaths, id: id, payload: payload, completion: completion)
    }

    @discardableResult
    public func deleteStoragePath(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteTaxonomy(kind: .storagePaths, id: id, completion: completion)
    }

    @discardableResult
    public func createCustomField(
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<CustomField, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return createTaxonomy(kind: .customFields, payload: payload, completion: completion)
    }

    @discardableResult
    public func updateCustomField(
        id: Int,
        _ payload: TaxonomyPayload,
        completion: @escaping (Result<CustomField, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return updateTaxonomy(kind: .customFields, id: id, payload: payload, completion: completion)
    }

    @discardableResult
    public func deleteCustomField(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteTaxonomy(kind: .customFields, id: id, completion: completion)
    }

    // MARK: - Saved Views

    public func fetchAllSavedViews(completion: @escaping (Result<[SavedView], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/saved_views/", completion: completion)
    }

    @discardableResult
    public func fetchSavedView(
        id: Int,
        completion: @escaping (Result<SavedView, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/saved_views/\(id)/", completion: completion)
    }

    @discardableResult
    public func createSavedView(
        _ payload: SavedViewPayload,
        completion: @escaping (Result<SavedView, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(method: .post, path: "/api/saved_views/", body: payload, completion: completion)
    }

    @discardableResult
    public func updateSavedView(
        id: Int,
        _ payload: SavedViewPayload,
        completion: @escaping (Result<SavedView, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(method: .patch, path: "/api/saved_views/\(id)/", body: payload, completion: completion)
    }

    @discardableResult
    public func deleteSavedView(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteRequest(path: "/api/saved_views/\(id)/", completion: completion)
    }

    // MARK: - Tasks

    @discardableResult
    public func fetchTasks(
        page: Int = 1,
        pageSize: Int = 25,
        ordering: String = "-date_created",
        statuses: [PaperlessTaskStatus]? = nil,
        acknowledged: Bool? = nil,
        taskId: String? = nil,
        completion: @escaping (Result<Results<PaperlessTask>, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = [
            "page": String(page),
            "page_size": String(pageSize),
            "ordering": ordering
        ]
        if let taskId = taskId { query["task_id"] = taskId }
        if let acknowledged = acknowledged {
            query["acknowledged"] = acknowledged ? "true" : "false"
        }
        let statusItems: [URLQueryItem] = (statuses ?? []).map {
            URLQueryItem(name: "status", value: $0.rawValue)
        }
        return getJSON(path: "/api/tasks/", query: query, queryItems: statusItems, completion: completion)
    }

    @discardableResult
    public func fetchActiveTasks(
        completion: @escaping (Result<Results<PaperlessTask>, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return fetchTasks(
            page: 1,
            pageSize: 100,
            ordering: "-date_created",
            statuses: [.pending, .started],
            acknowledged: nil,
            completion: completion
        )
    }

    /// Counts what nobody has marked as read yet, as the web interface does. Marking as read includes
    /// tasks that are still running, so who waits for them needs all of them.
    @discardableResult
    public func fetchTaskStatusCounts(
        includingAcknowledged: Bool = false,
        completion: @escaping (Result<PaperlessTaskStatusCounts, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(
            path: "/api/tasks/status_counts/",
            query: includingAcknowledged ? [:] : ["acknowledged": FilterRules.queryValue(false)],
            completion: completion
        )
    }

    @discardableResult
    public func acknowledgeTasks(
        ids: [Int],
        completion: @escaping (Result<AcknowledgeTasksResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/tasks/acknowledge/",
            body: AcknowledgeTasksBody(tasks: ids),
            completion: completion
        )
    }

    @discardableResult
    public func acknowledgeAllTasks(
        completion: @escaping (Result<AcknowledgeTasksResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/tasks/acknowledge/",
            body: AcknowledgeAllTasksBody(all: true),
            completion: completion
        )
    }

    // MARK: - Trash

    @discardableResult
    public func fetchTrash(
        page: Int = 1,
        pageSize: Int = 50,
        completion: @escaping (Result<Results<PaperlessDocument>, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(
            path: "/api/trash/",
            query: ["page": String(page), "page_size": String(pageSize)],
            completion: completion
        )
    }

    @discardableResult
    public func restoreFromTrash(
        documentIds: [Int],
        completion: @escaping (Result<TrashActionResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/trash/",
            body: TrashActionBody(action: "restore", documents: documentIds),
            completion: completion
        )
    }

    @discardableResult
    public func emptyTrash(
        documentIds: [Int]? = nil,
        completion: @escaping (Result<TrashActionResponse, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return sendJSON(
            method: .post,
            path: "/api/trash/",
            body: TrashActionBody(action: "empty", documents: documentIds),
            completion: completion
        )
    }

    // MARK: - Search

    /// The server turns down a shorter text for the search in everything.
    public static func canSearchEverything(for query: String) -> Bool {
        query.unicodeScalars.count >= 3
    }

    @discardableResult
    public func searchAutocomplete(
        term: String,
        limit: Int = 10,
        completion: @escaping (Result<[String], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(
            path: "/api/search/autocomplete/",
            query: ["term": term, "limit": String(limit)],
            completion: completion
        )
    }

    @discardableResult
    public func globalSearch(
        query: String,
        dbOnly: Bool = false,
        completion: @escaping (Result<GlobalSearchResult, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var params: [String: String] = ["query": query]
        if dbOnly {
            params["db_only"] = "true"
        }
        return getJSON(path: "/api/search/", query: params, completion: completion)
    }

    // MARK: - Share Links

    @discardableResult
    public func fetchDocumentShareLinks(
        documentId: Int,
        completion: @escaping (Result<[ShareLink], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(documentId)/share_links/", completion: completion)
    }

    public func fetchAllShareLinks(
        completion: @escaping (Result<[ShareLink], PaperlessAPIError>) -> Void
    ) {
        fetchAllPaginated(path: "/api/share_links/", completion: completion)
    }

    @discardableResult
    public func createShareLink(
        documentId: Int,
        fileVersion: ShareLinkFileVersion = .archive,
        expiration: Date? = nil,
        completion: @escaping (Result<ShareLink, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let expirationString = expiration.map { DateFormatting.formatISO8601($0) }
        return sendJSON(
            method: .post,
            path: "/api/share_links/",
            body: CreateShareLinkBody(
                document: documentId,
                fileVersion: fileVersion,
                expiration: expirationString
            ),
            completion: completion
        )
    }

    @discardableResult
    public func deleteShareLink(
        id: Int,
        completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return deleteRequest(path: "/api/share_links/\(id)/", completion: completion)
    }

    // MARK: - Pagination Helper

    private func fetchAllPaginated<T: Codable>(
        path: String,
        extraQuery: [String: String] = [:],
        page: Int = 1,
        accumulated: [T] = [],
        completion: @escaping (Result<[T], PaperlessAPIError>) -> Void
    ) {
        var query = extraQuery
        query["page"] = String(page)
        query["page_size"] = "500"

        _ = getJSON(path: path, query: query) { [weak self] (result: Result<Results<T>, PaperlessAPIError>) in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let pageResult):
                let combined = accumulated + pageResult.results
                if pageResult.next != nil && combined.count < pageResult.count {
                    self?.fetchAllPaginated(
                        path: path,
                        extraQuery: extraQuery,
                        page: page + 1,
                        accumulated: combined,
                        completion: completion
                    )
                } else {
                    completion(.success(combined))
                }
            }
        }
    }

    // MARK: - Error Classification

    public static func isCertificateError(_ nsError: NSError) -> Bool {
        if nsError.domain == NSURLErrorDomain {
            let tlsCodes: Set<Int> = [
                NSURLErrorServerCertificateUntrusted,
                NSURLErrorServerCertificateHasUnknownRoot,
                NSURLErrorServerCertificateNotYetValid,
                NSURLErrorServerCertificateHasBadDate,
                NSURLErrorSecureConnectionFailed,
                NSURLErrorClientCertificateRejected,
                NSURLErrorClientCertificateRequired
            ]
            if tlsCodes.contains(nsError.code) {
                return true
            }
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isCertificateError(underlying)
        }
        return false
    }

    public static func certificateErrorMessage(host: String) -> String {
        return "Zertifikatsfehler bei „\(host)“: Das HTTPS-Zertifikat wird vom macOS-Schlüsselbund nicht als vertrauenswürdig erkannt. Wenn dein Server eine eigene CA nutzt, importiere das CA-Zertifikat in die macOS-Schlüsselbundverwaltung („System“ → „Immer vertrauen“). Die Zertifikatsprüfung wird aus Sicherheitsgründen nicht umgangen."
    }

    public static func mapAPIError(_ error: Error, host: String) -> PaperlessAPIError {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return .cancelled
        }
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorTimedOut {
            return .timeout
        }
        if isCertificateError(nsError) {
            return .tlsError(certificateErrorMessage(host: host))
        }
        return .network("Server „\(host)“ nicht erreichbar. Prüfe die Netzwerkverbindung (WLAN/VPN/Tailscale) und die Server-Adresse.")
    }

    public static func mapLoginNetworkError(_ error: Error, host: String) -> LoginError {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorTimedOut {
            return LoginError(
                kind: .timeout,
                message: "Der Server antwortet nicht (Zeitüberschreitung). Prüfe Adresse und Netzwerk (WLAN/Tailscale)."
            )
        }
        if isCertificateError(nsError) {
            return LoginError(
                kind: .tls,
                message: certificateErrorMessage(host: host)
            )
        }
        return LoginError(
            kind: .network,
            message: "Server „\(host)“ nicht erreichbar. Prüfe die Adresse und ob du im richtigen Netz (WLAN/Tailscale) bist."
        )
    }

    public static func statusMessage(_ status: Int) -> String {
        switch status {
        case 400: return "Die Anfrage wurde vom Server abgelehnt."
        case 401: return "Die Anmeldung ist abgelaufen. Bitte melde dich erneut an."
        case 403: return "Dafür fehlt dir die Berechtigung."
        case 404: return "Nicht gefunden."
        case 409: return "Konflikt: Der Eintrag wurde inzwischen geändert."
        case 413: return "Die Datei ist zu groß für den Server."
        case 500...599: return "Serverfehler (\(status)). Bitte später erneut versuchen."
        default: return "Fehler \(status)."
        }
    }

    public static func parseJSONOrText(data: Data?, contentType: String) -> Any? {
        guard let data = data, !data.isEmpty else { return nil }
        if contentType.contains("json") {
            if let obj = try? JSONSerialization.jsonObject(with: data, options: [.allowFragments]) {
                return obj
            }
        }
        return String(data: data, encoding: .utf8)
    }

    public static func extractMessages(from body: Any?) -> [String] {
        var result: [String] = []
        func collect(_ value: Any?, prefix: String = "") {
            guard let value = value else { return }
            if let arr = value as? [Any] {
                for item in arr {
                    collect(item, prefix: prefix)
                }
            } else if let dict = value as? [String: Any] {
                for (key, inner) in dict.sorted(by: { $0.key < $1.key }) {
                    let nextPrefix = (key == "detail" || key == "non_field_errors" || key == "error") ? prefix : key
                    collect(inner, prefix: nextPrefix)
                }
            } else if let str = value as? String, !str.isEmpty {
                let lower = str.lowercased()
                if str.count < 300 && !lower.contains("<html") && !lower.contains("<!doctype") {
                    result.append(prefix.isEmpty ? str : "\(prefix): \(str)")
                }
            } else if let num = value as? NSNumber {
                let str = num.stringValue
                result.append(prefix.isEmpty ? str : "\(prefix): \(str)")
            }
        }
        collect(body)
        return result
    }
}
