import Foundation

public enum HTTPMethod: String, Equatable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case head = "HEAD"
}

/// Optional read-only guard policy (enforced when `PaperlessAPIClient` is initialized with `readOnlyMode: true`):
/// Only `GET` requests are permitted; the sole exception is `POST /api/token/` for authentication.
public enum ReadOnlyPolicy {
    public static func isAllowed(method: String, path: String) -> Bool {
        let upper = method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper == HTTPMethod.get.rawValue {
            return true
        }
        if upper == HTTPMethod.post.rawValue {
            return normalizedPath(path) == "/api/token/"
        }
        return false
    }

    public static func validate(request: URLRequest) throws {
        let method = request.httpMethod ?? HTTPMethod.get.rawValue
        let path = request.url?.path ?? ""
        if !isAllowed(method: method, path: path) {
            throw PaperlessAPIError.readOnlyViolation(method: method, path: path)
        }
    }

    public static func validate(method: HTTPMethod, path: String) throws {
        if !isAllowed(method: method.rawValue, path: path) {
            throw PaperlessAPIError.readOnlyViolation(method: method.rawValue, path: path)
        }
    }

    private static func normalizedPath(_ rawPath: String) -> String {
        let withoutQuery: String
        if let qIndex = rawPath.firstIndex(of: "?") {
            withoutQuery = String(rawPath[..<qIndex])
        } else {
            withoutQuery = rawPath
        }
        if withoutQuery.hasPrefix("http://") || withoutQuery.hasPrefix("https://"),
           let url = URL(string: withoutQuery) {
            return ensureTrailingSlash(url.path)
        }
        let leadingSlash = withoutQuery.hasPrefix("/") ? withoutQuery : "/" + withoutQuery
        return ensureTrailingSlash(leadingSlash)
    }

    private static func ensureTrailingSlash(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }
}
