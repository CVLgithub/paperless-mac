import Foundation

public struct Results<T: Codable>: Codable {
    public let count: Int
    public let next: String?
    public let previous: String?
    public let displayCount: Int?
    public let all: [Int]?
    public let results: [T]

    enum CodingKeys: String, CodingKey {
        case count
        case next
        case previous
        case displayCount = "display_count"
        case all
        case results
    }

    public init(
        count: Int,
        next: String? = nil,
        previous: String? = nil,
        displayCount: Int? = nil,
        all: [Int]? = nil,
        results: [T]
    ) {
        self.count = count
        self.next = next
        self.previous = previous
        self.displayCount = displayCount
        self.all = all
        self.results = results
    }
}

public struct PaperlessSession: Equatable {
    public let serverURL: String
    public let token: String
    public let username: String?

    public init(serverURL: String, token: String, username: String? = nil) {
        self.serverURL = PaperlessSession.normalizeServerURL(serverURL)
        self.token = token
        self.username = username
    }

    public static func normalizeServerURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

public struct TokenResponse: Codable {
    public let token: String
}

public struct UiSettingsUser: Codable {
    public let id: Int
    public let username: String
    public let firstName: String?
    public let lastName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case username
        case firstName = "first_name"
        case lastName = "last_name"
    }

    public var displayName: String {
        let full = [firstName, lastName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return full.isEmpty ? username : full
    }
}

public struct UiSettings: Codable {
    public let user: UiSettingsUser
}

public struct Statistics: Codable {
    public let documentsTotal: Int?
    public let documentsInbox: Int?
    public let inboxTag: Int?
    public let inboxTags: [Int]?
    public let tagCount: Int?
    public let correspondentCount: Int?
    public let documentTypeCount: Int?

    enum CodingKeys: String, CodingKey {
        case documentsTotal = "documents_total"
        case documentsInbox = "documents_inbox"
        case inboxTag = "inbox_tag"
        case inboxTags = "inbox_tags"
        case tagCount = "tag_count"
        case correspondentCount = "correspondent_count"
        case documentTypeCount = "document_type_count"
    }

    public init(
        documentsTotal: Int? = nil,
        documentsInbox: Int? = nil,
        inboxTag: Int? = nil,
        inboxTags: [Int]? = nil,
        tagCount: Int? = nil,
        correspondentCount: Int? = nil,
        documentTypeCount: Int? = nil
    ) {
        self.documentsTotal = documentsTotal
        self.documentsInbox = documentsInbox
        self.inboxTag = inboxTag
        self.inboxTags = inboxTags
        self.tagCount = tagCount
        self.correspondentCount = correspondentCount
        self.documentTypeCount = documentTypeCount
    }
}

public struct DocumentVersionInfo: Codable, Equatable {
    public let id: Int
    public let added: String?
    public let versionLabel: String?
    public let checksum: String?
    public let isRoot: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case added
        case versionLabel = "version_label"
        case checksum
        case isRoot = "is_root"
    }
}

public struct DocumentNoteUser: Codable, Equatable {
    public let id: Int?
    public let username: String?
    public let firstName: String?
    public let lastName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case username
        case firstName = "first_name"
        case lastName = "last_name"
    }
}

public struct DocumentNote: Codable, Equatable, Identifiable {
    public let id: Int
    public let created: String?
    public let note: String?
    public let user: DocumentNoteUser?

    enum CodingKeys: String, CodingKey {
        case id
        case created
        case note
        case user
    }

    public init(id: Int, created: String? = nil, note: String? = nil, user: DocumentNoteUser? = nil) {
        self.id = id
        self.created = created
        self.note = note
        self.user = user
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        created = try container.decodeIfPresent(String.self, forKey: .created)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        user = try? container.decodeIfPresent(DocumentNoteUser.self, forKey: .user)
    }
}

public struct PaperlessDocument: Codable, Equatable, Identifiable {
    public let id: Int
    public let correspondent: Int?
    public let documentType: Int?
    public let storagePath: Int?
    public let title: String?
    public let content: String?
    public let tags: [Int]?
    public let checksum: String?
    public let created: String?
    public let createdDate: String?
    public let modified: String?
    public let added: String?
    public let mimeType: String?
    public let originalFileName: String?
    public let archivedFileName: String?
    public let archiveSerialNumber: Int?
    public let pageCount: Int?
    public let notes: [DocumentNote]?
    public let versions: [DocumentVersionInfo]?

    enum CodingKeys: String, CodingKey {
        case id
        case correspondent
        case documentType = "document_type"
        case storagePath = "storage_path"
        case title
        case content
        case tags
        case checksum
        case created
        case createdDate = "created_date"
        case modified
        case added
        case mimeType = "mime_type"
        case originalFileName = "original_file_name"
        case archivedFileName = "archived_file_name"
        case archiveSerialNumber = "archive_serial_number"
        case pageCount = "page_count"
        case notes
        case versions
    }

    public init(
        id: Int,
        correspondent: Int? = nil,
        documentType: Int? = nil,
        storagePath: Int? = nil,
        title: String? = nil,
        content: String? = nil,
        tags: [Int]? = nil,
        checksum: String? = nil,
        created: String? = nil,
        createdDate: String? = nil,
        modified: String? = nil,
        added: String? = nil,
        mimeType: String? = "application/pdf",
        originalFileName: String? = nil,
        archivedFileName: String? = nil,
        archiveSerialNumber: Int? = nil,
        pageCount: Int? = nil,
        notes: [DocumentNote]? = nil,
        versions: [DocumentVersionInfo]? = nil
    ) {
        self.id = id
        self.correspondent = correspondent
        self.documentType = documentType
        self.storagePath = storagePath
        self.title = title
        self.content = content
        self.tags = tags
        self.checksum = checksum
        self.created = created
        self.createdDate = createdDate
        self.modified = modified
        self.added = added
        self.mimeType = mimeType
        self.originalFileName = originalFileName
        self.archivedFileName = archivedFileName
        self.archiveSerialNumber = archiveSerialNumber
        self.pageCount = pageCount
        self.notes = notes
        self.versions = versions
    }

    public var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Unbenanntes Dokument" : trimmed
    }

    public var effectiveCreatedDateString: String? {
        created ?? createdDate
    }

    public var thumbnailCacheKey: String? {
        checksum ?? modified
    }
}

public struct DocumentMetadata: Codable, Equatable {
    public let originalChecksum: String?
    public let archivedChecksum: String?
    public let originalMimeType: String?
    public let originalFilename: String?
    public let originalSize: Int?
    public let archiveSize: Int?
    public let hasArchiveVersion: Bool?
    public let lang: String?

    enum CodingKeys: String, CodingKey {
        case originalChecksum = "original_checksum"
        case archivedChecksum = "archived_checksum"
        case originalMimeType = "original_mime_type"
        case originalFilename = "original_filename"
        case originalSize = "original_size"
        case archiveSize = "archive_size"
        case hasArchiveVersion = "has_archive_version"
        case lang
    }
}

public struct Tag: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let slug: String?
    public let color: String?
    public let textColor: String?
    public let isInboxTag: Bool?
    public let documentCount: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case color
        case textColor = "text_color"
        case isInboxTag = "is_inbox_tag"
        case documentCount = "document_count"
    }

    public init(
        id: Int,
        name: String,
        slug: String? = nil,
        color: String? = nil,
        textColor: String? = nil,
        isInboxTag: Bool? = false,
        documentCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.color = color
        self.textColor = textColor
        self.isInboxTag = isInboxTag
        self.documentCount = documentCount
    }
}

public struct Correspondent: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let slug: String?
    public let documentCount: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case documentCount = "document_count"
    }

    public init(id: Int, name: String, slug: String? = nil, documentCount: Int? = nil) {
        self.id = id
        self.name = name
        self.slug = slug
        self.documentCount = documentCount
    }
}

public struct DocumentType: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let slug: String?
    public let documentCount: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case documentCount = "document_count"
    }

    public init(id: Int, name: String, slug: String? = nil, documentCount: Int? = nil) {
        self.id = id
        self.name = name
        self.slug = slug
        self.documentCount = documentCount
    }
}

public struct FilterRule: Codable, Equatable {
    public let ruleType: Int
    public let value: String?

    enum CodingKeys: String, CodingKey {
        case ruleType = "rule_type"
        case value
    }

    public init(ruleType: Int, value: String?) {
        self.ruleType = ruleType
        self.value = value
    }
}

public struct SavedView: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let icon: String?
    public let showOnDashboard: Bool
    public let showInSidebar: Bool
    public let sortField: String?
    public let sortReverse: Bool
    public let filterRules: [FilterRule]
    public let pageSize: Int?
    public let displayMode: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case icon
        case showOnDashboard = "show_on_dashboard"
        case showInSidebar = "show_in_sidebar"
        case sortField = "sort_field"
        case sortReverse = "sort_reverse"
        case filterRules = "filter_rules"
        case pageSize = "page_size"
        case displayMode = "display_mode"
    }

    public init(
        id: Int,
        name: String,
        icon: String? = nil,
        showOnDashboard: Bool = false,
        showInSidebar: Bool = true,
        sortField: String? = "created",
        sortReverse: Bool = true,
        filterRules: [FilterRule] = [],
        pageSize: Int? = nil,
        displayMode: String? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.showOnDashboard = showOnDashboard
        self.showInSidebar = showInSidebar
        self.sortField = sortField
        self.sortReverse = sortReverse
        self.filterRules = filterRules
        self.pageSize = pageSize
        self.displayMode = displayMode
    }
}

public enum DateFormatting {
    private static let displayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    private static let dateOnlyParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        return formatter
    }()

    private static let isoWithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let lock = NSLock()

    /// Parses either a bare `YYYY-MM-DD` (in local timezone, avoiding UTC midnight drift) or an ISO-8601 timestamp.
    public static func parsePaperlessDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }

        if raw.count == 10, let date = dateOnlyParser.date(from: raw) {
            return date
        }
        if let date = isoWithFractional.date(from: raw) {
            return date
        }
        if let date = isoBasic.date(from: raw) {
            return date
        }
        if raw.count >= 10 {
            let prefix = String(raw.prefix(10))
            if let date = dateOnlyParser.date(from: prefix) {
                return date
            }
        }
        return nil
    }

    public static func formatMediumGermanDate(_ raw: String?) -> String {
        guard let date = parsePaperlessDate(raw) else {
            return raw ?? "–"
        }
        lock.lock()
        defer { lock.unlock() }
        return displayFormatter.string(from: date)
    }
}
