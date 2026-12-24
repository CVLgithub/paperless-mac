import Foundation

// MARK: - Generic Paginated Results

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

extension Results: Equatable where T: Equatable {}

// MARK: - Dynamic JSON Value

public enum AnyCodableValue: Codable, Equatable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([AnyCodableValue])
    case object([String: AnyCodableValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolValue = try? container.decode(Bool.self) {
            self = .bool(boolValue)
        } else if let intValue = try? container.decode(Int.self) {
            self = .int(intValue)
        } else if let doubleValue = try? container.decode(Double.self) {
            self = .double(doubleValue)
        } else if let stringValue = try? container.decode(String.self) {
            self = .string(stringValue)
        } else if let arrayValue = try? container.decode([AnyCodableValue].self) {
            self = .array(arrayValue)
        } else if let objectValue = try? container.decode([String: AnyCodableValue].self) {
            self = .object(objectValue)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Nicht unterstützter JSON-Wert in AnyCodableValue."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(v)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var arrayValue: [AnyCodableValue]? {
        if case .array(let v) = self { return v }
        return nil
    }

    public var objectValue: [String: AnyCodableValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    public var displayString: String {
        switch self {
        case .string(let v): return v
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        case .bool(let v): return v ? "Ja" : "Nein"
        case .array(let values): return values.map { $0.displayString }.joined(separator: ", ")
        case .object(let dict):
            return dict
                .sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value.displayString)" }
                .joined(separator: ", ")
        case .null: return "–"
        }
    }
}

// MARK: - Session & Auth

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

    public init(token: String) {
        self.token = token
    }
}

public struct PermissionSet: Codable, Equatable {
    public let users: [Int]
    public let groups: [Int]

    public init(users: [Int] = [], groups: [Int] = []) {
        self.users = users
        self.groups = groups
    }
}

public struct ObjectPermissions: Codable, Equatable {
    public let view: PermissionSet
    public let change: PermissionSet

    public init(view: PermissionSet = PermissionSet(), change: PermissionSet = PermissionSet()) {
        self.view = view
        self.change = change
    }
}

// MARK: - UI Settings & Statistics

public struct UiSettingsUser: Codable, Equatable {
    public let id: Int
    public let username: String
    public let firstName: String?
    public let lastName: String?
    public let isStaff: Bool?
    public let isSuperuser: Bool?
    public let groups: [Int]?

    enum CodingKeys: String, CodingKey {
        case id
        case username
        case firstName = "first_name"
        case lastName = "last_name"
        case isStaff = "is_staff"
        case isSuperuser = "is_superuser"
        case groups
    }

    public init(
        id: Int,
        username: String,
        firstName: String? = nil,
        lastName: String? = nil,
        isStaff: Bool? = nil,
        isSuperuser: Bool? = nil,
        groups: [Int]? = nil
    ) {
        self.id = id
        self.username = username
        self.firstName = firstName
        self.lastName = lastName
        self.isStaff = isStaff
        self.isSuperuser = isSuperuser
        self.groups = groups
    }

    public var displayName: String {
        let full = [firstName, lastName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return full.isEmpty ? username : full
    }
}

public struct UiSettings: Codable, Equatable {
    public let user: UiSettingsUser
    public let settings: [String: AnyCodableValue]
    public let permissions: [String]

    enum CodingKeys: String, CodingKey {
        case user
        case settings
        case permissions
    }

    public init(
        user: UiSettingsUser,
        settings: [String: AnyCodableValue] = [:],
        permissions: [String] = []
    ) {
        self.user = user
        self.settings = settings
        self.permissions = permissions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        user = try container.decode(UiSettingsUser.self, forKey: .user)
        settings = (try? container.decodeIfPresent([String: AnyCodableValue].self, forKey: .settings)) ?? [:]
        permissions = (try? container.decodeIfPresent([String].self, forKey: .permissions)) ?? []
    }
}

public struct FileTypeCount: Codable, Equatable {
    public let mimeType: String
    public let mimeTypeCount: Int

    enum CodingKeys: String, CodingKey {
        case mimeType = "mime_type"
        case mimeTypeCount = "mime_type_count"
    }

    public init(mimeType: String, mimeTypeCount: Int) {
        self.mimeType = mimeType
        self.mimeTypeCount = mimeTypeCount
    }
}

public struct Statistics: Codable, Equatable {
    public let documentsTotal: Int?
    public let documentsInbox: Int?
    public let inboxTag: Int?
    public let inboxTags: [Int]?
    public let tagCount: Int?
    public let correspondentCount: Int?
    public let documentTypeCount: Int?
    public let storagePathCount: Int?
    public let characterCount: Int?
    public let currentAsn: Int?
    public let documentFileTypeCounts: [FileTypeCount]?

    enum CodingKeys: String, CodingKey {
        case documentsTotal = "documents_total"
        case documentsInbox = "documents_inbox"
        case inboxTag = "inbox_tag"
        case inboxTags = "inbox_tags"
        case tagCount = "tag_count"
        case correspondentCount = "correspondent_count"
        case documentTypeCount = "document_type_count"
        case storagePathCount = "storage_path_count"
        case characterCount = "character_count"
        case currentAsn = "current_asn"
        case documentFileTypeCounts = "document_file_type_counts"
    }

    public init(
        documentsTotal: Int? = nil,
        documentsInbox: Int? = nil,
        inboxTag: Int? = nil,
        inboxTags: [Int]? = nil,
        tagCount: Int? = nil,
        correspondentCount: Int? = nil,
        documentTypeCount: Int? = nil,
        storagePathCount: Int? = nil,
        characterCount: Int? = nil,
        currentAsn: Int? = nil,
        documentFileTypeCounts: [FileTypeCount]? = nil
    ) {
        self.documentsTotal = documentsTotal
        self.documentsInbox = documentsInbox
        self.inboxTag = inboxTag
        self.inboxTags = inboxTags
        self.tagCount = tagCount
        self.correspondentCount = correspondentCount
        self.documentTypeCount = documentTypeCount
        self.storagePathCount = storagePathCount
        self.characterCount = characterCount
        self.currentAsn = currentAsn
        self.documentFileTypeCounts = documentFileTypeCounts
    }
}

// MARK: - Custom Fields

public enum CustomFieldDataType: String, Codable, CaseIterable, Equatable {
    case string
    case url
    case date
    case boolean
    case integer
    case float
    case monetary
    case documentlink
    case select
    case longtext

    public var displayName: String {
        switch self {
        case .string: return "Text"
        case .url: return "URL"
        case .date: return "Datum"
        case .boolean: return "Ja/Nein"
        case .integer: return "Ganzzahl"
        case .float: return "Dezimalzahl"
        case .monetary: return "Währung"
        case .documentlink: return "Dokumentverknüpfung"
        case .select: return "Auswahl"
        case .longtext: return "Langtext"
        }
    }
}

public struct CustomFieldSelectOption: Codable, Equatable {
    public let id: String
    public let label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

public struct CustomFieldExtraData: Codable, Equatable {
    public let selectOptions: [CustomFieldSelectOption]?
    public let defaultCurrency: String?

    enum CodingKeys: String, CodingKey {
        case selectOptions = "select_options"
        case defaultCurrency = "default_currency"
    }

    public init(
        selectOptions: [CustomFieldSelectOption]? = nil,
        defaultCurrency: String? = nil
    ) {
        self.selectOptions = selectOptions
        self.defaultCurrency = defaultCurrency
    }
}

public struct CustomField: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let dataType: CustomFieldDataType
    public let extraData: CustomFieldExtraData?
    public let documentCount: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case dataType = "data_type"
        case extraData = "extra_data"
        case documentCount = "document_count"
    }

    public init(
        id: Int,
        name: String,
        dataType: CustomFieldDataType,
        extraData: CustomFieldExtraData? = nil,
        documentCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.dataType = dataType
        self.extraData = extraData
        self.documentCount = documentCount
    }
}

public struct CustomFieldInstance: Codable, Equatable {
    public let field: Int
    public let value: AnyCodableValue
    public let document: Int?
    public let created: String?

    enum CodingKeys: String, CodingKey {
        case field
        case value
        case document
        case created
    }

    public init(
        field: Int,
        value: AnyCodableValue,
        document: Int? = nil,
        created: String? = nil
    ) {
        self.field = field
        self.value = value
        self.document = document
        self.created = created
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        field = try container.decode(Int.self, forKey: .field)
        value = (try? container.decodeIfPresent(AnyCodableValue.self, forKey: .value)) ?? .null
        document = try container.decodeIfPresent(Int.self, forKey: .document)
        created = try container.decodeIfPresent(String.self, forKey: .created)
    }
}

// MARK: - Documents, Notes, Versions, Metadata, Suggestions, History

public struct DocumentVersionInfo: Codable, Equatable, Identifiable {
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

    public init(
        id: Int,
        added: String? = nil,
        versionLabel: String? = nil,
        checksum: String? = nil,
        isRoot: Bool? = nil
    ) {
        self.id = id
        self.added = added
        self.versionLabel = versionLabel
        self.checksum = checksum
        self.isRoot = isRoot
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

    public init(
        id: Int? = nil,
        username: String? = nil,
        firstName: String? = nil,
        lastName: String? = nil
    ) {
        self.id = id
        self.username = username
        self.firstName = firstName
        self.lastName = lastName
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
        if let userObj = try? container.decodeIfPresent(DocumentNoteUser.self, forKey: .user) {
            user = userObj
        } else if let userId = try? container.decodeIfPresent(Int.self, forKey: .user) {
            user = DocumentNoteUser(id: userId)
        } else {
            user = nil
        }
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
    public let customFields: [CustomFieldInstance]?
    public let deletedAt: String?
    public let rootDocument: Int?
    public let userCanChange: Bool?
    public let owner: Int?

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
        case customFields = "custom_fields"
        case deletedAt = "deleted_at"
        case rootDocument = "root_document"
        case userCanChange = "user_can_change"
        case owner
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
        versions: [DocumentVersionInfo]? = nil,
        customFields: [CustomFieldInstance]? = nil,
        deletedAt: String? = nil,
        rootDocument: Int? = nil,
        userCanChange: Bool? = nil,
        owner: Int? = nil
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
        self.customFields = customFields
        self.deletedAt = deletedAt
        self.rootDocument = rootDocument
        self.userCanChange = userCanChange
        self.owner = owner
    }

    public var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Unbenanntes Dokument" : trimmed
    }

    public var effectiveCreatedDateString: String? {
        created ?? createdDate
    }

    /// Names the picture of the first page. The newest version comes first, and it only changes when the
    /// file does, unlike `modified`. Text recognition may make a new picture for the same checksum.
    public var thumbnailCacheKey: String? {
        checksum ?? versions?.first?.checksum ?? modified
    }
}

/// Distinguishes between omitting a JSON field, setting it to a value, or explicitly sending `null`.
public enum PatchField<T> {
    case unchanged
    case value(T)
    case null
}

extension PatchField: Equatable where T: Equatable {}

public struct DocumentPatch: Encodable, Equatable {
    public var title: PatchField<String>
    public var correspondent: PatchField<Int>
    public var documentType: PatchField<Int>
    public var storagePath: PatchField<Int>
    public var tags: PatchField<[Int]>
    public var created: PatchField<String>
    public var archiveSerialNumber: PatchField<Int>
    public var customFields: PatchField<[CustomFieldInstance]>
    public var removeInboxTags: PatchField<Bool>
    public var content: PatchField<String>
    public var owner: PatchField<Int>

    enum CodingKeys: String, CodingKey {
        case title
        case correspondent
        case documentType = "document_type"
        case storagePath = "storage_path"
        case tags
        case created
        case archiveSerialNumber = "archive_serial_number"
        case customFields = "custom_fields"
        case removeInboxTags = "remove_inbox_tags"
        case content
        case owner
    }

    public init(
        title: PatchField<String> = .unchanged,
        correspondent: PatchField<Int> = .unchanged,
        documentType: PatchField<Int> = .unchanged,
        storagePath: PatchField<Int> = .unchanged,
        tags: PatchField<[Int]> = .unchanged,
        created: PatchField<String> = .unchanged,
        archiveSerialNumber: PatchField<Int> = .unchanged,
        customFields: PatchField<[CustomFieldInstance]> = .unchanged,
        removeInboxTags: PatchField<Bool> = .unchanged,
        content: PatchField<String> = .unchanged,
        owner: PatchField<Int> = .unchanged
    ) {
        self.title = title
        self.correspondent = correspondent
        self.documentType = documentType
        self.storagePath = storagePath
        self.tags = tags
        self.created = created
        self.archiveSerialNumber = archiveSerialNumber
        self.customFields = customFields
        self.removeInboxTags = removeInboxTags
        self.content = content
        self.owner = owner
    }

    public var isEmpty: Bool {
        title == .unchanged
            && correspondent == .unchanged
            && documentType == .unchanged
            && storagePath == .unchanged
            && tags == .unchanged
            && created == .unchanged
            && archiveSerialNumber == .unchanged
            && customFields == .unchanged
            && removeInboxTags == .unchanged
            && content == .unchanged
            && owner == .unchanged
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try encodePatchField(title, forKey: .title, into: &container)
        try encodePatchField(correspondent, forKey: .correspondent, into: &container)
        try encodePatchField(documentType, forKey: .documentType, into: &container)
        try encodePatchField(storagePath, forKey: .storagePath, into: &container)
        try encodePatchField(tags, forKey: .tags, into: &container)
        try encodePatchField(created, forKey: .created, into: &container)
        try encodePatchField(archiveSerialNumber, forKey: .archiveSerialNumber, into: &container)
        try encodePatchField(customFields, forKey: .customFields, into: &container)
        try encodePatchField(removeInboxTags, forKey: .removeInboxTags, into: &container)
        try encodePatchField(content, forKey: .content, into: &container)
        try encodePatchField(owner, forKey: .owner, into: &container)
    }

    private func encodePatchField<T: Encodable>(
        _ field: PatchField<T>,
        forKey key: CodingKeys,
        into container: inout KeyedEncodingContainer<CodingKeys>
    ) throws {
        switch field {
        case .unchanged:
            break
        case .value(let val):
            try container.encode(val, forKey: key)
        case .null:
            try container.encodeNil(forKey: key)
        }
    }
}

public struct DocumentMetadataEntry: Codable, Equatable {
    public let namespace: String
    public let prefix: String
    public let key: String
    public let value: String

    public init(namespace: String, prefix: String, key: String, value: String) {
        self.namespace = namespace
        self.prefix = prefix
        self.key = key
        self.value = value
    }

    /// The server passes on what it finds in the file. For some kinds that is a number or a list
    /// instead of a text, and one such entry must not cost all the others.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String {
            let found = (try? container.decodeIfPresent(AnyCodableValue.self, forKey: key)) ?? .null
            return found.isNull ? "" : found.displayString
        }
        namespace = text(.namespace)
        prefix = text(.prefix)
        key = text(.key)
        value = text(.value)
    }
}

public struct DocumentBarcode: Codable, Equatable {
    public let page: Int
    public let value: String

    public init(page: Int, value: String) {
        self.page = page
        self.value = value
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
    public let mediaFilename: String?
    public let archiveMediaFilename: String?
    public let originalMetadata: [DocumentMetadataEntry]?
    public let archiveMetadata: [DocumentMetadataEntry]?
    public let barcodes: [DocumentBarcode]?

    enum CodingKeys: String, CodingKey {
        case originalChecksum = "original_checksum"
        case archivedChecksum = "archive_checksum"
        case originalMimeType = "original_mime_type"
        case originalFilename = "original_filename"
        case originalSize = "original_size"
        case archiveSize = "archive_size"
        case hasArchiveVersion = "has_archive_version"
        case lang
        case mediaFilename = "media_filename"
        case archiveMediaFilename = "archive_media_filename"
        case originalMetadata = "original_metadata"
        case archiveMetadata = "archive_metadata"
        case barcodes
    }

    public init(
        originalChecksum: String? = nil,
        archivedChecksum: String? = nil,
        originalMimeType: String? = nil,
        originalFilename: String? = nil,
        originalSize: Int? = nil,
        archiveSize: Int? = nil,
        hasArchiveVersion: Bool? = nil,
        lang: String? = nil,
        mediaFilename: String? = nil,
        archiveMediaFilename: String? = nil,
        originalMetadata: [DocumentMetadataEntry]? = nil,
        archiveMetadata: [DocumentMetadataEntry]? = nil,
        barcodes: [DocumentBarcode]? = nil
    ) {
        self.originalChecksum = originalChecksum
        self.archivedChecksum = archivedChecksum
        self.originalMimeType = originalMimeType
        self.originalFilename = originalFilename
        self.originalSize = originalSize
        self.archiveSize = archiveSize
        self.hasArchiveVersion = hasArchiveVersion
        self.lang = lang
        self.mediaFilename = mediaFilename
        self.archiveMediaFilename = archiveMediaFilename
        self.originalMetadata = originalMetadata
        self.archiveMetadata = archiveMetadata
        self.barcodes = barcodes
    }
}

public struct DocumentSuggestions: Codable, Equatable {
    public let title: String?
    public let tags: [Int]?
    public let suggestedTags: [String]?
    public let correspondents: [Int]?
    public let suggestedCorrespondents: [String]?
    public let documentTypes: [Int]?
    public let suggestedDocumentTypes: [String]?
    public let storagePaths: [Int]?
    public let suggestedStoragePaths: [String]?
    public let dates: [String]?

    enum CodingKeys: String, CodingKey {
        case title
        case tags
        case suggestedTags = "suggested_tags"
        case correspondents
        case suggestedCorrespondents = "suggested_correspondents"
        case documentTypes = "document_types"
        case suggestedDocumentTypes = "suggested_document_types"
        case storagePaths = "storage_paths"
        case suggestedStoragePaths = "suggested_storage_paths"
        case dates
    }

    public init(
        title: String? = nil,
        tags: [Int]? = nil,
        suggestedTags: [String]? = nil,
        correspondents: [Int]? = nil,
        suggestedCorrespondents: [String]? = nil,
        documentTypes: [Int]? = nil,
        suggestedDocumentTypes: [String]? = nil,
        storagePaths: [Int]? = nil,
        suggestedStoragePaths: [String]? = nil,
        dates: [String]? = nil
    ) {
        self.title = title
        self.tags = tags
        self.suggestedTags = suggestedTags
        self.correspondents = correspondents
        self.suggestedCorrespondents = suggestedCorrespondents
        self.documentTypes = documentTypes
        self.suggestedDocumentTypes = suggestedDocumentTypes
        self.storagePaths = storagePaths
        self.suggestedStoragePaths = suggestedStoragePaths
        self.dates = dates
    }
}

public struct AuditLogActor: Codable, Equatable {
    public let id: Int
    public let username: String

    public init(id: Int, username: String) {
        self.id = id
        self.username = username
    }
}

public struct AuditLogEntry: Codable, Equatable, Identifiable {
    public let id: Int
    public let timestamp: String
    public let action: String
    public let changes: [String: AnyCodableValue]
    public let actor: AuditLogActor?

    enum CodingKeys: String, CodingKey {
        case id
        case timestamp
        case action
        case changes
        case actor
    }

    public init(
        id: Int,
        timestamp: String,
        action: String,
        changes: [String: AnyCodableValue] = [:],
        actor: AuditLogActor? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.action = action
        self.changes = changes
        self.actor = actor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        timestamp = try container.decode(String.self, forKey: .timestamp)
        action = try container.decode(String.self, forKey: .action)
        changes = (try? container.decodeIfPresent([String: AnyCodableValue].self, forKey: .changes)) ?? [:]
        actor = try? container.decodeIfPresent(AuditLogActor.self, forKey: .actor)
    }
}

// MARK: - Uploads, Versions & Bulk Operations

public struct PostDocumentFields: Equatable {
    public var title: String?
    public var created: String?
    public var correspondent: Int?
    public var documentType: Int?
    public var storagePath: Int?
    public var tags: [Int]?
    public var archiveSerialNumber: Int?
    public var customFields: [Int]?
    /// Own fields together with their values; then `customFields` does not count.
    public var customFieldValues: [CustomFieldInstance]?

    public init(
        title: String? = nil,
        created: String? = nil,
        correspondent: Int? = nil,
        documentType: Int? = nil,
        storagePath: Int? = nil,
        tags: [Int]? = nil,
        archiveSerialNumber: Int? = nil,
        customFields: [Int]? = nil,
        customFieldValues: [CustomFieldInstance]? = nil
    ) {
        self.title = title
        self.created = created
        self.correspondent = correspondent
        self.documentType = documentType
        self.storagePath = storagePath
        self.tags = tags
        self.archiveSerialNumber = archiveSerialNumber
        self.customFields = customFields
        self.customFieldValues = customFieldValues
    }
}

public struct UploadProgress: Equatable {
    public let bytesSent: Int64
    public let totalBytesExpected: Int64
    public let fraction: Double

    public init(bytesSent: Int64, totalBytesExpected: Int64, fraction: Double? = nil) {
        self.bytesSent = bytesSent
        self.totalBytesExpected = totalBytesExpected
        if let explicit = fraction {
            self.fraction = min(1.0, max(0.0, explicit))
        } else if totalBytesExpected > 0 {
            self.fraction = min(1.0, max(0.0, Double(bytesSent) / Double(totalBytesExpected)))
        } else {
            self.fraction = 0.0
        }
    }
}

public struct BulkOperationResponse: Codable, Equatable {
    public let result: String
    public let taskId: String?

    enum CodingKeys: String, CodingKey {
        case result
        case taskId = "task_id"
    }

    public init(result: String, taskId: String? = nil) {
        self.result = result
        self.taskId = taskId
    }
}

public enum DocumentBulkEditMethod: String, Codable, Equatable {
    case setCorrespondent = "set_correspondent"
    case setDocumentType = "set_document_type"
    case setStoragePath = "set_storage_path"
    case addTag = "add_tag"
    case removeTag = "remove_tag"
    case modifyTags = "modify_tags"
    case modifyCustomFields = "modify_custom_fields"
    case setPermissions = "set_permissions"
    case runWorkflow = "run_workflow"
}

public enum BulkEditSourceMode: String, Codable, Equatable {
    case latestVersion = "latest_version"
    case explicitSelection = "explicit_selection"
}

public struct MergeDocumentsRequest: Codable, Equatable {
    public var metadataDocumentId: Int?
    public var deleteOriginals: Bool?
    public var archiveFallback: Bool?
    public var sourceMode: BulkEditSourceMode?

    enum CodingKeys: String, CodingKey {
        case metadataDocumentId = "metadata_document_id"
        case deleteOriginals = "delete_originals"
        case archiveFallback = "archive_fallback"
        case sourceMode = "source_mode"
    }

    public init(
        metadataDocumentId: Int? = nil,
        deleteOriginals: Bool? = nil,
        archiveFallback: Bool? = nil,
        sourceMode: BulkEditSourceMode? = nil
    ) {
        self.metadataDocumentId = metadataDocumentId
        self.deleteOriginals = deleteOriginals
        self.archiveFallback = archiveFallback
        self.sourceMode = sourceMode
    }
}

public struct SelectionDataItem: Codable, Equatable {
    public let id: Int
    public let documentCount: Int

    enum CodingKeys: String, CodingKey {
        case id
        case documentCount = "document_count"
    }

    public init(id: Int, documentCount: Int) {
        self.id = id
        self.documentCount = documentCount
    }
}

public struct SelectionData: Codable, Equatable {
    public let selectedStoragePaths: [SelectionDataItem]
    public let selectedCorrespondents: [SelectionDataItem]
    public let selectedTags: [SelectionDataItem]
    public let selectedDocumentTypes: [SelectionDataItem]
    public let selectedCustomFields: [SelectionDataItem]

    enum CodingKeys: String, CodingKey {
        case selectedStoragePaths = "selected_storage_paths"
        case selectedCorrespondents = "selected_correspondents"
        case selectedTags = "selected_tags"
        case selectedDocumentTypes = "selected_document_types"
        case selectedCustomFields = "selected_custom_fields"
    }

    public init(
        selectedStoragePaths: [SelectionDataItem] = [],
        selectedCorrespondents: [SelectionDataItem] = [],
        selectedTags: [SelectionDataItem] = [],
        selectedDocumentTypes: [SelectionDataItem] = [],
        selectedCustomFields: [SelectionDataItem] = []
    ) {
        self.selectedStoragePaths = selectedStoragePaths
        self.selectedCorrespondents = selectedCorrespondents
        self.selectedTags = selectedTags
        self.selectedDocumentTypes = selectedDocumentTypes
        self.selectedCustomFields = selectedCustomFields
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selectedStoragePaths = (try? container.decodeIfPresent([SelectionDataItem].self, forKey: .selectedStoragePaths)) ?? []
        selectedCorrespondents = (try? container.decodeIfPresent([SelectionDataItem].self, forKey: .selectedCorrespondents)) ?? []
        selectedTags = (try? container.decodeIfPresent([SelectionDataItem].self, forKey: .selectedTags)) ?? []
        selectedDocumentTypes = (try? container.decodeIfPresent([SelectionDataItem].self, forKey: .selectedDocumentTypes)) ?? []
        selectedCustomFields = (try? container.decodeIfPresent([SelectionDataItem].self, forKey: .selectedCustomFields)) ?? []
    }
}

public struct VersionDeleteResponse: Codable, Equatable {
    public let result: String
    public let currentVersionId: Int

    enum CodingKeys: String, CodingKey {
        case result
        case currentVersionId = "current_version_id"
    }

    public init(result: String, currentVersionId: Int) {
        self.result = result
        self.currentVersionId = currentVersionId
    }
}

public struct DocumentRootResponse: Codable, Equatable {
    public let rootId: Int

    enum CodingKeys: String, CodingKey {
        case rootId = "root_id"
    }

    public init(rootId: Int) {
        self.rootId = rootId
    }
}

// MARK: - Taxonomies

public enum TaxonomyKind: String, CaseIterable, Equatable {
    case tags = "tags"
    case correspondents = "correspondents"
    case documentTypes = "document_types"
    case storagePaths = "storage_paths"
    case customFields = "custom_fields"

    public var displayTitle: String {
        switch self {
        case .tags: return "Tags"
        case .correspondents: return "Korrespondenten"
        case .documentTypes: return "Dokumenttypen"
        case .storagePaths: return "Speicherpfade"
        case .customFields: return "Benutzerdefinierte Felder"
        }
    }

    public var singularTitle: String {
        switch self {
        case .tags: return "Tag"
        case .correspondents: return "Korrespondent"
        case .documentTypes: return "Dokumenttyp"
        case .storagePaths: return "Speicherpfad"
        case .customFields: return "Benutzerdefiniertes Feld"
        }
    }

    public var apiPath: String {
        "/api/\(rawValue)/"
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
    public let match: String?
    public let matchingAlgorithm: Int?
    public let isInsensitive: Bool?
    public let parent: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case color
        case textColor = "text_color"
        case isInboxTag = "is_inbox_tag"
        case documentCount = "document_count"
        case match
        case matchingAlgorithm = "matching_algorithm"
        case isInsensitive = "is_insensitive"
        case parent
    }

    public init(
        id: Int,
        name: String,
        slug: String? = nil,
        color: String? = nil,
        textColor: String? = nil,
        isInboxTag: Bool? = false,
        documentCount: Int? = nil,
        match: String? = nil,
        matchingAlgorithm: Int? = nil,
        isInsensitive: Bool? = nil,
        parent: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.color = color
        self.textColor = textColor
        self.isInboxTag = isInboxTag
        self.documentCount = documentCount
        self.match = match
        self.matchingAlgorithm = matchingAlgorithm
        self.isInsensitive = isInsensitive
        self.parent = parent
    }
}

public struct Correspondent: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let slug: String?
    public let documentCount: Int?
    public let match: String?
    public let matchingAlgorithm: Int?
    public let isInsensitive: Bool?
    public let lastCorrespondence: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case documentCount = "document_count"
        case match
        case matchingAlgorithm = "matching_algorithm"
        case isInsensitive = "is_insensitive"
        case lastCorrespondence = "last_correspondence"
    }

    public init(
        id: Int,
        name: String,
        slug: String? = nil,
        documentCount: Int? = nil,
        match: String? = nil,
        matchingAlgorithm: Int? = nil,
        isInsensitive: Bool? = nil,
        lastCorrespondence: String? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.documentCount = documentCount
        self.match = match
        self.matchingAlgorithm = matchingAlgorithm
        self.isInsensitive = isInsensitive
        self.lastCorrespondence = lastCorrespondence
    }
}

public struct DocumentType: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let slug: String?
    public let documentCount: Int?
    public let match: String?
    public let matchingAlgorithm: Int?
    public let isInsensitive: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case documentCount = "document_count"
        case match
        case matchingAlgorithm = "matching_algorithm"
        case isInsensitive = "is_insensitive"
    }

    public init(
        id: Int,
        name: String,
        slug: String? = nil,
        documentCount: Int? = nil,
        match: String? = nil,
        matchingAlgorithm: Int? = nil,
        isInsensitive: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.documentCount = documentCount
        self.match = match
        self.matchingAlgorithm = matchingAlgorithm
        self.isInsensitive = isInsensitive
    }
}

public struct StoragePath: Codable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let slug: String?
    public let path: String
    public let match: String?
    public let matchingAlgorithm: Int?
    public let isInsensitive: Bool?
    public let documentCount: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case slug
        case path
        case match
        case matchingAlgorithm = "matching_algorithm"
        case isInsensitive = "is_insensitive"
        case documentCount = "document_count"
    }

    public init(
        id: Int,
        name: String,
        slug: String? = nil,
        path: String,
        match: String? = nil,
        matchingAlgorithm: Int? = nil,
        isInsensitive: Bool? = nil,
        documentCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.path = path
        self.match = match
        self.matchingAlgorithm = matchingAlgorithm
        self.isInsensitive = isInsensitive
        self.documentCount = documentCount
    }
}

public struct TaxonomyPayload: Encodable, Equatable {
    public var name: String?
    public var color: String?
    public var isInboxTag: Bool?
    public var parent: PatchField<Int>
    public var match: String?
    public var matchingAlgorithm: Int?
    public var isInsensitive: Bool?
    public var path: String?
    public var dataType: CustomFieldDataType?
    public var extraData: CustomFieldExtraData?

    enum CodingKeys: String, CodingKey {
        case name
        case color
        case isInboxTag = "is_inbox_tag"
        case parent
        case match
        case matchingAlgorithm = "matching_algorithm"
        case isInsensitive = "is_insensitive"
        case path
        case dataType = "data_type"
        case extraData = "extra_data"
    }

    public init(
        name: String? = nil,
        color: String? = nil,
        isInboxTag: Bool? = nil,
        parent: PatchField<Int> = .unchanged,
        match: String? = nil,
        matchingAlgorithm: Int? = nil,
        isInsensitive: Bool? = nil,
        path: String? = nil,
        dataType: CustomFieldDataType? = nil,
        extraData: CustomFieldExtraData? = nil
    ) {
        self.name = name
        self.color = color
        self.isInboxTag = isInboxTag
        self.parent = parent
        self.match = match
        self.matchingAlgorithm = matchingAlgorithm
        self.isInsensitive = isInsensitive
        self.path = path
        self.dataType = dataType
        self.extraData = extraData
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(isInboxTag, forKey: .isInboxTag)
        switch parent {
        case .unchanged:
            break
        case .value(let val):
            try container.encode(val, forKey: .parent)
        case .null:
            try container.encodeNil(forKey: .parent)
        }
        try container.encodeIfPresent(match, forKey: .match)
        try container.encodeIfPresent(matchingAlgorithm, forKey: .matchingAlgorithm)
        try container.encodeIfPresent(isInsensitive, forKey: .isInsensitive)
        try container.encodeIfPresent(path, forKey: .path)
        try container.encodeIfPresent(dataType, forKey: .dataType)
        try container.encodeIfPresent(extraData, forKey: .extraData)
    }
}

// MARK: - Filter Rules & Saved Views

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
    /// Only in the demo and up to API version 9. Newer servers keep this in `SavedViewSettings`.
    public let showOnDashboard: Bool?
    public let showInSidebar: Bool?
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
        showOnDashboard: Bool? = false,
        showInSidebar: Bool? = true,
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

public struct SavedViewPayload: Encodable, Equatable {
    public var name: String?
    public var icon: PatchField<String>
    /// Where the view is shown is not sent with it, see `SavedViewSettings`.
    public var showOnDashboard: Bool?
    public var showInSidebar: Bool?
    public var sortField: PatchField<String>
    public var sortReverse: Bool?
    public var filterRules: [FilterRule]?
    public var pageSize: PatchField<Int>
    public var displayMode: PatchField<String>

    enum CodingKeys: String, CodingKey {
        case name
        case icon
        case sortField = "sort_field"
        case sortReverse = "sort_reverse"
        case filterRules = "filter_rules"
        case pageSize = "page_size"
        case displayMode = "display_mode"
    }

    public init(
        name: String? = nil,
        icon: PatchField<String> = .unchanged,
        showOnDashboard: Bool? = nil,
        showInSidebar: Bool? = nil,
        sortField: PatchField<String> = .unchanged,
        sortReverse: Bool? = nil,
        filterRules: [FilterRule]? = nil,
        pageSize: PatchField<Int> = .unchanged,
        displayMode: PatchField<String> = .unchanged
    ) {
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

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try encodePatch(icon, forKey: .icon, into: &container)
        try encodePatch(sortField, forKey: .sortField, into: &container)
        try container.encodeIfPresent(sortReverse, forKey: .sortReverse)
        try container.encodeIfPresent(filterRules, forKey: .filterRules)
        try encodePatch(pageSize, forKey: .pageSize, into: &container)
        try encodePatch(displayMode, forKey: .displayMode, into: &container)
    }

    private func encodePatch<T: Encodable>(
        _ field: PatchField<T>,
        forKey key: CodingKeys,
        into container: inout KeyedEncodingContainer<CodingKeys>
    ) throws {
        switch field {
        case .unchanged:
            break
        case .value(let val):
            try container.encode(val, forKey: key)
        case .null:
            try container.encodeNil(forKey: key)
        }
    }
}

// MARK: - Tasks

public enum PaperlessTaskStatus: String, Codable, CaseIterable, Equatable {
    case pending
    case started
    case success
    case failure
    case revoked

    public var displayLabel: String {
        switch self {
        case .pending: return "Ausstehend"
        case .started: return "Läuft"
        case .success: return "Erfolgreich"
        case .failure: return "Fehlgeschlagen"
        case .revoked: return "Abgebrochen"
        }
    }
}

public struct PaperlessTask: Codable, Equatable, Identifiable {
    public let id: Int
    public let taskId: String
    public let taskType: String
    public let taskTypeDisplay: String?
    public let triggerSource: String?
    public let triggerSourceDisplay: String?
    public let status: PaperlessTaskStatus
    public let statusDisplay: String?
    public let dateCreated: String
    public let dateStarted: String?
    public let dateDone: String?
    public let durationSeconds: Double?
    public let waitTimeSeconds: Double?
    public let inputData: [String: AnyCodableValue]?
    public let resultData: [String: AnyCodableValue]?
    public let relatedDocumentIds: [Int]?
    public let acknowledged: Bool
    public let owner: Int?
    public let taskFileName: String?
    public let relatedDocument: String?
    public let result: String?

    enum CodingKeys: String, CodingKey {
        case id
        case taskId = "task_id"
        case taskType = "task_type"
        case taskTypeDisplay = "task_type_display"
        case triggerSource = "trigger_source"
        case triggerSourceDisplay = "trigger_source_display"
        case status
        case statusDisplay = "status_display"
        case dateCreated = "date_created"
        case dateStarted = "date_started"
        case dateDone = "date_done"
        case durationSeconds = "duration_seconds"
        case waitTimeSeconds = "wait_time_seconds"
        case inputData = "input_data"
        case resultData = "result_data"
        case relatedDocumentIds = "related_document_ids"
        case acknowledged
        case owner
        case taskFileName = "task_file_name"
        case relatedDocument = "related_document"
        case result
    }

    public init(
        id: Int,
        taskId: String,
        taskType: String,
        taskTypeDisplay: String? = nil,
        triggerSource: String? = nil,
        triggerSourceDisplay: String? = nil,
        status: PaperlessTaskStatus,
        statusDisplay: String? = nil,
        dateCreated: String,
        dateStarted: String? = nil,
        dateDone: String? = nil,
        durationSeconds: Double? = nil,
        waitTimeSeconds: Double? = nil,
        inputData: [String: AnyCodableValue]? = nil,
        resultData: [String: AnyCodableValue]? = nil,
        relatedDocumentIds: [Int]? = nil,
        acknowledged: Bool = false,
        owner: Int? = nil,
        taskFileName: String? = nil,
        relatedDocument: String? = nil,
        result: String? = nil
    ) {
        self.id = id
        self.taskId = taskId
        self.taskType = taskType
        self.taskTypeDisplay = taskTypeDisplay
        self.triggerSource = triggerSource
        self.triggerSourceDisplay = triggerSourceDisplay
        self.status = status
        self.statusDisplay = statusDisplay
        self.dateCreated = dateCreated
        self.dateStarted = dateStarted
        self.dateDone = dateDone
        self.durationSeconds = durationSeconds
        self.waitTimeSeconds = waitTimeSeconds
        self.inputData = inputData
        self.resultData = resultData
        self.relatedDocumentIds = relatedDocumentIds
        self.acknowledged = acknowledged
        self.owner = owner
        self.taskFileName = taskFileName
        self.relatedDocument = relatedDocument
        self.result = result
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        taskId = try container.decode(String.self, forKey: .taskId)
        taskType = (try? container.decodeIfPresent(String.self, forKey: .taskType)) ?? "consume_file"
        taskTypeDisplay = try container.decodeIfPresent(String.self, forKey: .taskTypeDisplay)
        triggerSource = try container.decodeIfPresent(String.self, forKey: .triggerSource)
        triggerSourceDisplay = try container.decodeIfPresent(String.self, forKey: .triggerSourceDisplay)
        let rawStatus = (try? container.decode(String.self, forKey: .status))?.lowercased() ?? "pending"
        status = PaperlessTaskStatus(rawValue: rawStatus) ?? .pending
        statusDisplay = try container.decodeIfPresent(String.self, forKey: .statusDisplay)
        dateCreated = (try? container.decodeIfPresent(String.self, forKey: .dateCreated)) ?? ""
        dateStarted = try container.decodeIfPresent(String.self, forKey: .dateStarted)
        dateDone = try container.decodeIfPresent(String.self, forKey: .dateDone)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        waitTimeSeconds = try container.decodeIfPresent(Double.self, forKey: .waitTimeSeconds)
        inputData = try? container.decodeIfPresent([String: AnyCodableValue].self, forKey: .inputData)
        resultData = try? container.decodeIfPresent([String: AnyCodableValue].self, forKey: .resultData)
        relatedDocumentIds = try container.decodeIfPresent([Int].self, forKey: .relatedDocumentIds)
        acknowledged = (try? container.decodeIfPresent(Bool.self, forKey: .acknowledged)) ?? false
        owner = try container.decodeIfPresent(Int.self, forKey: .owner)
        taskFileName = try container.decodeIfPresent(String.self, forKey: .taskFileName)
        if let strDoc = try? container.decodeIfPresent(String.self, forKey: .relatedDocument) {
            relatedDocument = strDoc
        } else if let intDoc = try? container.decodeIfPresent(Int.self, forKey: .relatedDocument) {
            relatedDocument = String(intDoc)
        } else {
            relatedDocument = nil
        }
        result = try container.decodeIfPresent(String.self, forKey: .result)
    }
}

public struct PaperlessTaskStatusCounts: Codable, Equatable {
    public let all: Int
    public let needsAttention: Int
    public let inProgress: Int
    public let completed: Int

    enum CodingKeys: String, CodingKey {
        case all
        case needsAttention = "needs_attention"
        case inProgress = "in_progress"
        case completed
    }

    public init(all: Int, needsAttention: Int, inProgress: Int, completed: Int) {
        self.all = all
        self.needsAttention = needsAttention
        self.inProgress = inProgress
        self.completed = completed
    }
}

public struct AcknowledgeTasksResponse: Codable, Equatable {
    public let result: Int

    public init(result: Int) {
        self.result = result
    }
}

// MARK: - Trash & Global Search

public struct TrashActionResponse: Codable, Equatable {
    public let result: String
    public let docIds: [Int]?

    enum CodingKeys: String, CodingKey {
        case result
        case docIds = "doc_ids"
    }

    public init(result: String, docIds: [Int]? = nil) {
        self.result = result
        self.docIds = docIds
    }
}

public struct GlobalSearchResult: Codable, Equatable {
    public let total: Int
    public let documents: [PaperlessDocument]
    public let savedViews: [SavedView]
    public let tags: [Tag]
    public let correspondents: [Correspondent]
    public let documentTypes: [DocumentType]
    public let storagePaths: [StoragePath]
    public let customFields: [CustomField]

    enum CodingKeys: String, CodingKey {
        case total
        case documents
        case savedViews = "saved_views"
        case tags
        case correspondents
        case documentTypes = "document_types"
        case storagePaths = "storage_paths"
        case customFields = "custom_fields"
    }

    public init(
        total: Int = 0,
        documents: [PaperlessDocument] = [],
        savedViews: [SavedView] = [],
        tags: [Tag] = [],
        correspondents: [Correspondent] = [],
        documentTypes: [DocumentType] = [],
        storagePaths: [StoragePath] = [],
        customFields: [CustomField] = []
    ) {
        self.total = total
        self.documents = documents
        self.savedViews = savedViews
        self.tags = tags
        self.correspondents = correspondents
        self.documentTypes = documentTypes
        self.storagePaths = storagePaths
        self.customFields = customFields
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        total = (try? container.decodeIfPresent(Int.self, forKey: .total)) ?? 0
        documents = (try? container.decodeIfPresent([PaperlessDocument].self, forKey: .documents)) ?? []
        savedViews = (try? container.decodeIfPresent([SavedView].self, forKey: .savedViews)) ?? []
        tags = (try? container.decodeIfPresent([Tag].self, forKey: .tags)) ?? []
        correspondents = (try? container.decodeIfPresent([Correspondent].self, forKey: .correspondents)) ?? []
        documentTypes = (try? container.decodeIfPresent([DocumentType].self, forKey: .documentTypes)) ?? []
        storagePaths = (try? container.decodeIfPresent([StoragePath].self, forKey: .storagePaths)) ?? []
        customFields = (try? container.decodeIfPresent([CustomField].self, forKey: .customFields)) ?? []
    }
}

// MARK: - Share Links

public enum ShareLinkFileVersion: String, Codable, CaseIterable, Equatable {
    case archive
    case original

    public var displayLabel: String {
        switch self {
        case .archive: return "Archivversion"
        case .original: return "Originaldatei"
        }
    }
}

public struct ShareLink: Codable, Equatable, Identifiable {
    public let id: Int
    public let created: String
    public let expiration: String?
    public let slug: String
    public let document: Int
    public let documentTitle: String?
    public let fileVersion: ShareLinkFileVersion

    enum CodingKeys: String, CodingKey {
        case id
        case created
        case expiration
        case slug
        case document
        case documentTitle = "document_title"
        case fileVersion = "file_version"
    }

    public init(
        id: Int,
        created: String,
        expiration: String? = nil,
        slug: String,
        document: Int,
        documentTitle: String? = nil,
        fileVersion: ShareLinkFileVersion = .archive
    ) {
        self.id = id
        self.created = created
        self.expiration = expiration
        self.slug = slug
        self.document = document
        self.documentTitle = documentTitle
        self.fileVersion = fileVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        created = try container.decode(String.self, forKey: .created)
        expiration = try container.decodeIfPresent(String.self, forKey: .expiration)
        slug = try container.decode(String.self, forKey: .slug)
        document = try container.decode(Int.self, forKey: .document)
        documentTitle = try container.decodeIfPresent(String.self, forKey: .documentTitle)
        let rawVersion = (try? container.decodeIfPresent(String.self, forKey: .fileVersion))?.lowercased() ?? "archive"
        fileVersion = ShareLinkFileVersion(rawValue: rawVersion) ?? .archive
    }
}

// MARK: - Date Formatting

public enum DateFormatting {
    private static let displayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy, HH:mm"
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

    /// Lists sort, group and show the same few strings over and over; parsing them is slow.
    private static var parsedDates: [String: Date?] = [:]
    private static var displayTexts: [String: String] = [:]
    static let cacheLimit = 4000

    /// Number of remembered strings, for tests.
    static var cachedDateCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return parsedDates.count
    }

    /// Parses either a bare `YYYY-MM-DD` (in local timezone, avoiding UTC midnight drift) or an ISO-8601 timestamp.
    public static func parsePaperlessDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        if let known = parsedDates[raw] { return known }
        let date = parseUncached(raw)
        if parsedDates.count >= cacheLimit { parsedDates.removeAll(keepingCapacity: true) }
        parsedDates[raw] = .some(date)
        return date
    }

    private static func parseUncached(_ raw: String) -> Date? {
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
        guard let raw = raw else { return "–" }
        lock.lock()
        if let known = displayTexts[raw] {
            lock.unlock()
            return known
        }
        lock.unlock()
        guard let date = parsePaperlessDate(raw) else { return raw }
        lock.lock()
        defer { lock.unlock() }
        let text = displayFormatter.string(from: date)
        if displayTexts.count >= cacheLimit { displayTexts.removeAll(keepingCapacity: true) }
        displayTexts[raw] = text
        return text
    }

    /// `22.12.2026, 09:30`, or only the date if there is no time of day.
    public static func formatGermanDateTime(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count > 10,
              let date = parsePaperlessDate(raw) else { return formatMediumGermanDate(raw) }
        lock.lock()
        defer { lock.unlock() }
        return dateTimeFormatter.string(from: date)
    }

    public static func formatISO8601(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return isoBasic.string(from: date)
    }

    public static func formatISODateOnly(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dateOnlyParser.string(from: date)
    }
}
