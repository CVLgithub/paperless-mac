import Foundation

/// An action on documents as it is sent, seen by what it changes.
public enum DocumentAction: Equatable {
    /// A single document, where the answer is the new state.
    case patch(DocumentPatch)
    /// Any number of them, where the server only says that it will do it.
    case bulk(DocumentBulkEditMethod, [String: AnyCodableValue])

    /// What the action is called in the menu.
    /// - Parameter inbox: Taking exactly these tags away is what the button for the inbox does.
    public func name(inbox: InboxTags) -> String {
        let leavesInbox = "Aus dem Posteingang nehmen"
        switch self {
        case .patch(let patch):
            if patch.removeInboxTags == .value(true) { return leavesInbox }
            let kinds = Self.kinds(of: patch)
            return kinds.count == 1 ? Self.name(kinds[0]) : "Angaben ändern"
        case .bulk(let method, let parameters):
            switch method {
            case .setCorrespondent: return Self.name(.correspondent)
            case .setDocumentType: return Self.name(.documentType)
            case .setStoragePath: return Self.name(.storagePath)
            case .modifyCustomFields: return Self.name(.customFields)
            case .modifyTags where !inbox.ids.isEmpty && parameters == inbox.bulkRemoval: return leavesInbox
            case .addTag, .removeTag, .modifyTags: return Self.name(.tags)
            case .setPermissions, .runWorkflow: return "Angaben ändern"
            }
        }
    }

    private static func name(_ kind: DocumentDetail.Kind) -> String { "\(kind.name) ändern" }

    /// Whether everything it changes can be told and put back.
    public var isUndoable: Bool {
        switch self {
        case .patch(let patch): return patch.owner == .unchanged && !patch.isEmpty
        case .bulk(let method, _): return method != .setPermissions && method != .runWorkflow
        }
    }

    /// The text of a document is long, so it is only asked for if it is needed.
    public var changesText: Bool {
        guard case .patch(let patch) = self else { return false }
        return patch.content != .unchanged
    }

    private static func kinds(of patch: DocumentPatch) -> [DocumentDetail.Kind] {
        DocumentDetail.Kind.allCases.filter { kind in
            switch kind {
            case .title: return patch.title != .unchanged
            case .created: return patch.created != .unchanged
            case .correspondent: return patch.correspondent != .unchanged
            case .documentType: return patch.documentType != .unchanged
            case .storagePath: return patch.storagePath != .unchanged
            case .archiveSerialNumber: return patch.archiveSerialNumber != .unchanged
            case .tags: return patch.tags != .unchanged || patch.removeInboxTags == .value(true)
            case .customFields: return patch.customFields != .unchanged
            case .content: return patch.content != .unchanged
            }
        }
    }

    // MARK: - Changes

    /// What the action will do, worked out before it is sent by the rules of the server.
    /// - Parameter documents: As they are now.
    /// - Returns: Only documents that something changes for, or nothing if it cannot be told.
    public func expectedChanges(to documents: [DocumentDetails], tree: TagTree, inbox: InboxTags) -> [DocumentChange]? {
        var changes: [DocumentChange] = []
        for document in documents {
            guard let new = result(for: document, tree: tree, inbox: inbox) else { return nil }
            if let change = DocumentChange(from: document, to: new) { changes.append(change) }
        }
        return changes
    }

    /// What a saved document really changed. The server may have made something else of it than was sent.
    /// - Parameter answer: The document in the answer of the server.
    public func change(from old: DocumentDetails, answer: DocumentDetails) -> DocumentChange? {
        guard case .patch(let patch) = self else { return nil }
        if changesText, old[.content] == nil || answer[.content] == nil { return nil }
        let kinds = Set(Self.kinds(of: patch))
        return DocumentChange(from: old, to: answer) { detail in
            guard kinds.contains(detail.kind) else { return false }
            // Only taking tags away was asked for, so somebody else gave this one.
            if case .tag = detail, patch.tags == .unchanged { return old[detail] != nil }
            return true
        }
    }

    private func result(for old: DocumentDetails, tree: TagTree, inbox: InboxTags) -> DocumentDetails? {
        var new = old
        switch self {
        case .patch(let patch):
            func set<Value>(_ detail: DocumentDetail, _ field: PatchField<Value>, _ wrap: (Value) -> AnyCodableValue) {
                switch field {
                case .unchanged: break
                case .value(let value): new[detail] = wrap(value)
                case .null: new[detail] = .null
                }
            }
            set(.title, patch.title) { .string($0) }
            set(.created, patch.created) { .string(String($0.prefix(10))) }
            set(.correspondent, patch.correspondent) { .int($0) }
            set(.documentType, patch.documentType) { .int($0) }
            set(.storagePath, patch.storagePath) { .int($0) }
            set(.archiveSerialNumber, patch.archiveSerialNumber) { .int($0) }
            set(.content, patch.content) { .string($0) }
            if case .value(let tags) = patch.tags { new.tags = tree.withAncestors(Set(tags)) }
            if patch.removeInboxTags == .value(true) { new.tags.subtract(tree.withDescendants(inbox.ids)) }
            if case .value(let fields) = patch.customFields {
                for detail in old.values.keys where detail.customFieldID != nil { new[detail] = nil }
                for field in fields { new[.customField(field.field)] = field.value }
            }
        case .bulk(let method, let parameters):
            switch method {
            case .setCorrespondent, .setDocumentType, .setStoragePath:
                let (detail, name): (DocumentDetail, String)
                switch method {
                case .setCorrespondent: (detail, name) = (.correspondent, "correspondent")
                case .setDocumentType: (detail, name) = (.documentType, "document_type")
                default: (detail, name) = (.storagePath, "storage_path")
                }
                guard let value = parameters[name], value.isNull || value.intValue != nil else { return nil }
                new[detail] = value
            case .addTag:
                guard let tag = parameters["tag"]?.intValue else { return nil }
                new.tags = tree.modify(old.tags, adding: [tag], removing: [])
            case .removeTag:
                guard let tag = parameters["tag"]?.intValue else { return nil }
                new.tags = tree.modify(old.tags, adding: [], removing: [tag])
            case .modifyTags:
                guard let added = parameters["add_tags"]?.arrayValue, let removed = parameters["remove_tags"]?.arrayValue
                else { return nil }
                new.tags = tree.modify(
                    old.tags, adding: Set(added.compactMap { $0.intValue }), removing: Set(removed.compactMap { $0.intValue })
                )
            case .modifyCustomFields:
                guard case .object(let given)? = parameters["add_custom_fields"],
                      let removed = parameters["remove_custom_fields"]?.arrayValue else { return nil }
                for (name, value) in given {
                    guard let id = Int(name) else { return nil }
                    new[.customField(id)] = value
                }
                for id in removed.compactMap({ $0.intValue }) { new[.customField(id)] = nil }
            case .setPermissions, .runWorkflow: return nil
            }
        }
        return new
    }
}

extension DocumentChange {
    /// Links to other documents are kept on both sides. Putting back one side would not put back the other as
    /// it was, and of a kind that is not known nobody can say.
    public func canBePutBack(fields: [CustomField]) -> Bool {
        details.compactMap { $0.customFieldID }.allSatisfy { id in
            fields.first { $0.id == id }.map { $0.dataType != .documentlink } ?? false
        }
    }
}
