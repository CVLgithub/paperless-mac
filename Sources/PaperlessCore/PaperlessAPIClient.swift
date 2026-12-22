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

    public var userMessage: String {
        switch self {
        case .readOnlyViolation(let method, let path):
            return "Schreibzugriff blockiert (\(method) \(path)). Dieser Prototyp arbeitet strikt im Nur-Lesen-Modus."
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

public final class PaperlessAPIClient {
    public static let apiVersion = 10
    public static let acceptHeader = "application/json; version=\(apiVersion)"
    public static let binaryAcceptHeader = "*/*; version=\(apiVersion)"
    public static let defaultTimeout: TimeInterval = 30

    private let session: URLSession
    private let sessionProvider: () -> PaperlessSession?
    private let onUnauthorized: (() -> Void)?
    private let decoder: JSONDecoder

    public init(
        urlSession: URLSession = PaperlessAPIClient.makeDefaultURLSession(),
        sessionProvider: @escaping () -> PaperlessSession?,
        onUnauthorized: (() -> Void)? = nil
    ) {
        self.session = urlSession
        self.sessionProvider = sessionProvider
        self.onUnauthorized = onUnauthorized
        self.decoder = JSONDecoder()
    }

    public static func makeDefaultURLSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = defaultTimeout
        config.timeoutIntervalForResource = 120
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    // MARK: - Login (`POST /api/token/` — sole permitted POST)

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
        do {
            try ReadOnlyPolicy.validate(method: .post, path: path)
        } catch {
            completion(.failure(LoginError(kind: .server, message: "Anmeldeanfrage wurde blockiert.")))
            return nil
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

        do {
            try ReadOnlyPolicy.validate(request: request)
        } catch {
            completion(.failure(LoginError(kind: .server, message: "Anfrage verletzt den Nur-Lesen-Schutz.")))
            return nil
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

    // MARK: - Low-level Read-Only Request Gateway

    public func buildURLRequest(
        method: HTTPMethod = .get,
        path: String,
        query: [String: String] = [:],
        accept: String = PaperlessAPIClient.acceptHeader,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout
    ) throws -> URLRequest {
        try ReadOnlyPolicy.validate(method: method, path: path)

        guard let currentSession = sessionProvider() else {
            throw PaperlessAPIError.missingSession
        }

        let normalizedBase = PaperlessSession.normalizeServerURL(currentSession.serverURL)
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard var components = URLComponents(string: normalizedBase + normalizedPath) else {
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
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if !currentSession.token.isEmpty {
            request.setValue("Token \(currentSession.token)", forHTTPHeaderField: "Authorization")
        }

        try ReadOnlyPolicy.validate(request: request)
        return request
    }

    /// Low-level gateway used by all API methods; rejects any non-GET method (except `POST /api/token/`) before touching URLSession.
    @discardableResult
    public func performRawRequest(
        method: HTTPMethod,
        path: String,
        query: [String: String] = [:],
        accept: String = PaperlessAPIClient.acceptHeader,
        timeout: TimeInterval = PaperlessAPIClient.defaultTimeout,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: method,
                path: path,
                query: query,
                accept: accept,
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
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            if let error = error {
                completion(.failure(Self.mapAPIError(error, host: host)))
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
        task.resume()
        return task
    }

    @discardableResult
    public func getJSON<T: Decodable>(
        path: String,
        query: [String: String] = [:],
        completion: @escaping (Result<T, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return performRawRequest(method: .get, path: path, query: query, accept: Self.acceptHeader) { [decoder] result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let data):
                do {
                    let decoded = try decoder.decode(T.self, from: data)
                    completion(.success(decoded))
                } catch {
                    completion(.failure(.parse("Antwort vom Server konnte nicht gelesen werden (\(error.localizedDescription)).")))
                }
            }
        }
    }

    // MARK: - Paperless Read-Only Endpoints

    @discardableResult
    public func fetchDocuments(
        page: Int = 1,
        pageSize: Int = 40,
        ordering: String = "-created",
        extraQuery: [String: String] = [:],
        completion: @escaping (Result<Results<PaperlessDocument>, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query = extraQuery
        query["truncate_content"] = "true"
        query["page"] = String(page)
        query["page_size"] = String(pageSize)
        if query["ordering"] == nil {
            query["ordering"] = ordering
        }
        return getJSON(path: "/api/documents/", query: query, completion: completion)
    }

    @discardableResult
    public func fetchDocument(
        id: Int,
        completion: @escaping (Result<PaperlessDocument, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/", query: ["full_perms": "false"], completion: completion)
    }

    @discardableResult
    public func fetchDocumentMetadata(
        id: Int,
        completion: @escaping (Result<DocumentMetadata, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/metadata/", completion: completion)
    }

    @discardableResult
    public func fetchDocumentNotes(
        id: Int,
        completion: @escaping (Result<[DocumentNote], PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/documents/\(id)/notes/", completion: completion)
    }

    @discardableResult
    public func fetchStatistics(
        completion: @escaping (Result<Statistics, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/statistics/", completion: completion)
    }

    @discardableResult
    public func fetchUiSettings(
        completion: @escaping (Result<UiSettings, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return getJSON(path: "/api/ui_settings/", completion: completion)
    }

    public func fetchAllTags(completion: @escaping (Result<[Tag], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/tags/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllCorrespondents(completion: @escaping (Result<[Correspondent], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/correspondents/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllDocumentTypes(completion: @escaping (Result<[DocumentType], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/document_types/", extraQuery: ["ordering": "name"], completion: completion)
    }

    public func fetchAllSavedViews(completion: @escaping (Result<[SavedView], PaperlessAPIError>) -> Void) {
        fetchAllPaginated(path: "/api/saved_views/", completion: completion)
    }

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

    @discardableResult
    public func fetchThumbnailData(
        documentId: Int,
        cacheKey: String? = nil,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        var query: [String: String] = [:]
        if let cacheKey = cacheKey, !cacheKey.isEmpty {
            query["v"] = cacheKey
        }
        return performRawRequest(
            method: .get,
            path: "/api/documents/\(documentId)/thumb/",
            query: query,
            accept: Self.binaryAcceptHeader,
            timeout: 20,
            completion: completion
        )
    }

    @discardableResult
    public func fetchPreviewData(
        documentId: Int,
        completion: @escaping (Result<Data, PaperlessAPIError>) -> Void
    ) -> URLSessionDataTask? {
        return performRawRequest(
            method: .get,
            path: "/api/documents/\(documentId)/preview/",
            accept: Self.binaryAcceptHeader,
            timeout: 120,
            completion: completion
        )
    }

    @discardableResult
    public func downloadDocument(
        documentId: Int,
        original: Bool = false,
        destinationURL: URL,
        completion: @escaping (Result<URL, PaperlessAPIError>) -> Void
    ) -> URLSessionDownloadTask? {
        var query: [String: String] = [:]
        if original {
            query["original"] = "true"
        }

        let request: URLRequest
        do {
            request = try buildURLRequest(
                method: .get,
                path: "/api/documents/\(documentId)/download/",
                query: query,
                accept: Self.binaryAcceptHeader,
                timeout: 120
            )
        } catch let apiError as PaperlessAPIError {
            completion(.failure(apiError))
            return nil
        } catch {
            completion(.failure(.network(error.localizedDescription)))
            return nil
        }

        let host = request.url?.host ?? "Server"
        let task = session.downloadTask(with: request) { [weak self] tempURL, response, error in
            if let error = error {
                completion(.failure(Self.mapAPIError(error, host: host)))
                return
            }

            guard let http = response as? HTTPURLResponse else {
                completion(.failure(.network("Datei konnte nicht heruntergeladen werden.")))
                return
            }

            if !(200..<300).contains(http.statusCode) {
                if http.statusCode == 401 {
                    self?.onUnauthorized?()
                    completion(.failure(.unauthorized))
                } else {
                    completion(.failure(.http(status: http.statusCode, message: Self.statusMessage(http.statusCode))))
                }
                return
            }

            guard let tempURL = tempURL else {
                completion(.failure(.network("Keine Dateidaten vom Server erhalten.")))
                return
            }

            do {
                let fm = FileManager.default
                let parent = destinationURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                if fm.fileExists(atPath: destinationURL.path) {
                    try fm.removeItem(at: destinationURL)
                }
                try fm.moveItem(at: tempURL, to: destinationURL)
                completion(.success(destinationURL))
            } catch {
                completion(.failure(.network("Datei konnte lokal nicht gespeichert werden: \(error.localizedDescription)")))
            }
        }
        task.resume()
        return task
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
        case 500...599: return "Serverfehler (\(status)). Bitte später erneut versuchen."
        default: return "Fehler \(status)."
        }
    }

    public static func parseJSONOrText(data: Data?, contentType: String) -> Any? {
        guard let data = data, !data.isEmpty else { return nil }
        if contentType.contains("json") {
            if let obj = try? JSONSerialization.jsonObject(with: data, options: []) {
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
