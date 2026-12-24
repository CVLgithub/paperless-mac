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
            tags: mergedTags(sent: sent.tags, current: current.tags, server: server.tags),
            customFields: mergedFields(sent: sent.customFields, current: current.customFields, server: server.customFields),
            content: pick(\.content)
        )
    }

    /// Tags are saved as a whole list. One that the server has got or lost in the meantime must not be undone by
    /// another one that was picked here.
    private static func mergedTags(sent: [Int], current: [Int], server: [Int]) -> [Int] {
        guard current != sent else { return server }
        let added = Set(current).subtracting(sent), removed = Set(sent).subtracting(current)
        return Set(server).subtracting(removed).union(added).sorted()
    }

    /// The same for own fields, which stay in the order of the server.
    private static func mergedFields(
        sent: [CustomFieldInstance]?, current: [CustomFieldInstance]?, server: [CustomFieldInstance]?
    ) -> [CustomFieldInstance]? {
        guard current != sent else { return server }
        guard let sent = sent, let current = current, let server = server else { return current }
        func value(_ id: Int, in fields: [CustomFieldInstance]) -> AnyCodableValue? { fields.first { $0.field == id }?.value }
        func isTouched(_ id: Int) -> Bool { value(id, in: sent) != value(id, in: current) }
        let known = Set(server.map { $0.field })
        return server.compactMap { field in
            isTouched(field.field) ? current.first { $0.field == field.field } : field
        } + current.filter { !known.contains($0.field) && isTouched($0.field) }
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
