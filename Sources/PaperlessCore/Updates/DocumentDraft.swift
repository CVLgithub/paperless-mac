import Foundation

/// The editable fields of a document as they stand in the inspector. A list entry has neither its
/// custom fields nor its text: they are `nil` until the full document is there, and cannot be changed or
/// saved before.
public struct DocumentDraft: Equatable {
    public var title: String
    public var createdDate: String
    public var correspondent: Int?
    public var documentType: Int?
    public var storagePath: Int?
    public var archiveSerialNumberText: String
    public var tags: [Int]
    public var customFields: [CustomFieldInstance]?
    public var content: String?

    public init(
        title: String,
        createdDate: String,
        correspondent: Int?,
        documentType: Int?,
        storagePath: Int?,
        archiveSerialNumberText: String,
        tags: [Int],
        customFields: [CustomFieldInstance]?,
        content: String?
    ) {
        self.title = title
        self.createdDate = createdDate
        self.correspondent = correspondent
        self.documentType = documentType
        self.storagePath = storagePath
        self.archiveSerialNumberText = archiveSerialNumberText
        self.tags = tags
        self.customFields = customFields
        self.content = content
    }

    public static func from(_ doc: PaperlessDocument) -> DocumentDraft {
        let dateOnly: String
        if let raw = doc.effectiveCreatedDateString, raw.count >= 10 {
            dateOnly = String(raw.prefix(10))
        } else {
            dateOnly = doc.effectiveCreatedDateString ?? ""
        }
        let normalizedFields = doc.customFields?.map {
            CustomFieldInstance(field: $0.field, value: $0.value)
        }
        return DocumentDraft(
            title: doc.title ?? "",
            createdDate: dateOnly,
            correspondent: doc.correspondent,
            documentType: doc.documentType,
            storagePath: doc.storagePath,
            archiveSerialNumberText: doc.archiveSerialNumber.map { String($0) } ?? "",
            tags: Array(Set(doc.tags ?? [])).sorted(),
            customFields: normalizedFields,
            content: doc.content
        )
    }

    /// The draft after a save: what the server now has, plus everything the user changed
    /// since the save was sent.
    /// - Parameters:
    ///   - sent: the draft at the moment the save started.
    ///   - current: the draft at the moment the answer arrived.
    ///   - server: the draft built from the answer.
    public static func merged(sent: DocumentDraft, current: DocumentDraft, server: DocumentDraft) -> DocumentDraft {
        func pick<Value: Equatable>(_ field: KeyPath<DocumentDraft, Value>) -> Value {
            current[keyPath: field] == sent[keyPath: field] ? server[keyPath: field] : current[keyPath: field]
        }
        return DocumentDraft(
            title: pick(\.title),
            createdDate: pick(\.createdDate),
            correspondent: pick(\.correspondent),
            documentType: pick(\.documentType),
            storagePath: pick(\.storagePath),
            archiveSerialNumberText: pick(\.archiveSerialNumberText),
            tags: pick(\.tags),
            customFields: pick(\.customFields),
            content: pick(\.content)
        )
    }

    /// The custom fields to save. `nil` without a change, and as long as either side is unknown: saving
    /// would put an empty list in place of what the server has.
    public func changedCustomFields(since original: DocumentDraft) -> [CustomFieldInstance]? {
        guard let fields = customFields, let known = original.customFields, fields != known else { return nil }
        return fields
    }

    /// The text to save, by the same rule.
    public func changedContent(since original: DocumentDraft) -> String? {
        guard let text = content, let known = original.content, text != known else { return nil }
        return text
    }
}
