import Foundation

/// Pure view-model value for the document version badge (`v2`, with optional unread dot) on cards and list rows (R7).
public struct DocumentVersionBadge: Equatable {
    public let count: Int
    public let hasUnread: Bool
    public let latestLabel: String?

    public init(count: Int, hasUnread: Bool, latestLabel: String? = nil) {
        self.count = count
        self.hasUnread = hasUnread
        let trimmed = latestLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.latestLabel = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public var shortText: String { "v\(count)" }

    public var tooltip: String {
        var parts = ["\(count) Versionen"]
        if let label = latestLabel {
            parts.append(label)
        }
        if hasUnread {
            parts.append("Neue Version")
        }
        return parts.joined(separator: " · ")
    }

    /// Builds a badge only when the document has more than one version.
    public static func make(
        versionCount: Int,
        latestVersionID: Int?,
        latestLabel: String?,
        readVersionID: Int?
    ) -> DocumentVersionBadge? {
        guard versionCount > 1 else { return nil }
        let unread: Bool
        if let latest = latestVersionID {
            unread = (readVersionID ?? 0) < latest
        } else {
            unread = false
        }
        return DocumentVersionBadge(count: versionCount, hasUnread: unread, latestLabel: latestLabel)
    }
}
