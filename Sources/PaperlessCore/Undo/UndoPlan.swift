import Foundation

/// One request that puts something back.
public enum UndoRequest: Equatable {
    case patch(id: Int, DocumentPatch)
    case bulk(ids: [Int], DocumentBulkEditMethod, [String: AnyCodableValue])
}

/// How changed documents get back to what they were: only what is still exactly as the action left it is touched,
/// and every document gets its own old state.
public struct UndoPlan: Equatable {
    enum Fate: Equatable {
        case putBack
        /// It is as it was before the action. Nothing to do.
        case isBack
        /// Somebody changed it since.
        case changedSince
        /// The server would make something else of it.
        case impossible
    }

    let changes: [DocumentChange]
    let fates: [Int: [DocumentDetail: Fate]]
    let readOnlyIDs: Set<Int>
    /// Sent one after the other.
    public let requests: [UndoRequest]
    /// The server has not got to the action yet and may still do it. Nothing can be put back before that.
    public let isTooEarly: Bool

    /// - Parameters:
    ///   - now: What the server has at this moment. Documents that are missing do not exist any more.
    ///   - isConfirmed: Whether the action is known to be through.
    public init(_ changes: [DocumentChange], now: [Int: DocumentDetails], tree: TagTree, isConfirmed: Bool = true) {
        self.changes = changes
        var fates: [Int: [DocumentDetail: Fate]] = [:]
        var readOnly = Set<Int>()
        for change in changes {
            guard let document = now[change.id] else { continue }
            if document.isReadOnly { readOnly.insert(change.id) } else { fates[change.id] = Self.fates(change, now: document, tree) }
        }
        self.fates = fates
        readOnlyIDs = readOnly
        isTooEarly = !isConfirmed && fates.values.contains { $0.values.contains(.isBack) }
        requests = isTooEarly ? [] : Self.requests(for: changes.compactMap { change in
            let details = (fates[change.id] ?? [:]).filter { $0.value == .putBack }.keys
            return details.isEmpty ? nil : PutBack(change: change, details: Set(details))
        })
    }

    private static func fates(_ change: DocumentChange, now: DocumentDetails, _ tree: TagTree) -> [DocumentDetail: Fate] {
        var fates: [DocumentDetail: Fate] = [:]
        for detail in change.details {
            fates[detail] = change.isOld(detail, in: now) ? .isBack : change.isNew(detail, in: now) ? .putBack : .changedSince
        }

        // The server never changes a single tag only.
        let tags = now.tags
        var adding = Set<Int>(), removing = Set<Int>()
        for case (.tag(let id), .putBack) in fates {
            if change.old[.tag(id)] == nil { removing.insert(id) } else { adding.insert(id) }
        }
        // Tags this account may not see could be below any other.
        if !tags.isSubset(of: tree.ids) { for id in removing { fates[.tag(id)] = .impossible } }
        // With a tag everything below it would go, also what somebody gave the document since.
        for id in removing where !tags.intersection(tree.withDescendants([id])).isSubset(of: removing) {
            fates[.tag(id)] = .changedSince
        }
        removing = removing.filter { fates[.tag($0)] == .putBack }
        let target = tags.subtracting(removing).union(adding)
        // A tag that is gone cannot be given, and one must not bring others along that were not there.
        for id in adding where !tree.ids.contains(id) || !tree.withAncestors([id]).isSubset(of: target) {
            fates[.tag(id)] = .impossible
        }
        adding = adding.filter { fates[.tag($0)] == .putBack }
        if tree.modify(tags, adding: adding, removing: removing) != tags.subtracting(removing).union(adding) {
            for id in adding.union(removing) { fates[.tag(id)] = .impossible }
        }
        return fates
    }

    // MARK: - Requests

    private struct PutBack {
        let change: DocumentChange
        let details: Set<DocumentDetail>
    }

    private struct Group<Key: Hashable> {
        private(set) var keys: [Key] = []
        private(set) var ids: [Key: [Int]] = [:]

        mutating func add(_ id: Int, to key: Key) {
            if ids[key] == nil { keys.append(key) }
            ids[key, default: []].append(id)
        }

        func forEach(_ body: (Key, [Int]) -> Void) {
            for key in keys { body(key, ids[key] ?? []) }
        }
    }

    private struct Value: Hashable {
        let detail: DocumentDetail
        let old: AnyCodableValue
    }

    private struct TagDifference: Hashable {
        let adding: [Int]
        let removing: [Int]
    }

    private struct FieldDifference: Hashable {
        let given: [String: AnyCodableValue]
        let removed: [Int]
    }

    /// Documents that get the same share a request. Tags and own fields are never sent as a whole list: one that
    /// was added a moment ago would be gone.
    private static func requests(for documents: [PutBack]) -> [UndoRequest] {
        var values = Group<Value>(), tags = Group<TagDifference>(), fields = Group<FieldDifference>()
        var single = Group<Int>()
        var patches: [Int: DocumentPatch] = [:]

        func addToPatch(_ value: Value, of id: Int) {
            single.add(id, to: id)
            patches[id, default: DocumentPatch()].put(value.old, for: value.detail)
        }

        for document in documents.sorted(by: { $0.change.id < $1.change.id }) {
            let id = document.change.id, old = document.change.old
            var adding: [Int] = [], removing: [Int] = [], removed: [Int] = []
            var given: [String: AnyCodableValue] = [:]
            var plain: [Value] = []
            for detail in document.details {
                switch detail {
                case .tag(let tag): if old[detail] == nil { removing.append(tag) } else { adding.append(tag) }
                case .customField(let field):
                    if let value = old[detail] { given[String(field)] = value } else { removed.append(field) }
                default: plain.append(Value(detail: detail, old: old[detail] ?? .null))
                }
            }
            if !adding.isEmpty || !removing.isEmpty {
                tags.add(id, to: TagDifference(adding: adding.sorted(), removing: removing.sorted()))
            }
            if !given.isEmpty || !removed.isEmpty { fields.add(id, to: FieldDifference(given: given, removed: removed.sorted())) }
            // Some details only a single document can get, and then the others go along.
            plain.sort { $0.detail.kind.rawValue < $1.detail.kind.rawValue }
            let isAlone = plain.contains { bulkMethod(for: $0.detail) == nil }
            for value in plain { if isAlone { addToPatch(value, of: id) } else { values.add(id, to: value) } }
        }

        var requests: [UndoRequest] = []
        values.forEach { value, ids in
            if ids.count > 1, let (method, name) = bulkMethod(for: value.detail) {
                requests.append(.bulk(ids: ids, method, [name: value.old]))
            } else {
                ids.forEach { addToPatch(value, of: $0) }
            }
        }
        single.keys.forEach { id in patches[id].map { requests.append(.patch(id: id, $0)) } }
        tags.forEach { difference, ids in
            requests.append(.bulk(ids: ids, .modifyTags, [
                "add_tags": .array(difference.adding.map { .int($0) }),
                "remove_tags": .array(difference.removing.map { .int($0) })
            ]))
        }
        fields.forEach { difference, ids in
            requests.append(.bulk(ids: ids, .modifyCustomFields, [
                "add_custom_fields": .object(difference.given),
                "remove_custom_fields": .array(difference.removed.map { .int($0) })
            ]))
        }
        return requests
    }

    private static func bulkMethod(for detail: DocumentDetail) -> (DocumentBulkEditMethod, String)? {
        switch detail {
        case .correspondent: return (.setCorrespondent, "correspondent")
        case .documentType: return (.setDocumentType, "document_type")
        case .storagePath: return (.setStoragePath, "storage_path")
        default: return nil
        }
    }
}

private extension DocumentPatch {
    mutating func put(_ value: AnyCodableValue, for detail: DocumentDetail) {
        let number: PatchField<Int> = value.intValue.map { .value($0) } ?? .null
        switch detail {
        case .title: title = .value(value.stringValue ?? "")
        case .created: created = value.stringValue.map { .value($0) } ?? .unchanged
        case .correspondent: correspondent = number
        case .documentType: documentType = number
        case .storagePath: storagePath = number
        case .archiveSerialNumber: archiveSerialNumber = number
        case .content: content = DocumentDetails.text(of: value).map { .value($0) } ?? .unchanged
        case .tag, .customField: break
        }
    }
}

// MARK: - What Came of It

/// What is said about an undo. It is told from what the server has afterwards, not from what was sent.
public struct UndoReport: Equatable {
    public let text: String
    public let isError: Bool
    /// Documents that are entirely as they were.
    public let backIDs: Set<Int>

    private static let failure = "Das ließ sich nicht zurücksetzen"

    /// - Parameters:
    ///   - after: What the server has now.
    ///   - reason: Why a request failed, if one did.
    public init(_ plan: UndoPlan, after: [Int: DocumentDetails], reason: String? = nil) {
        guard !plan.isTooEarly else {
            text = "Der Server ist mit der Änderung noch nicht fertig. Versuch es gleich noch einmal."
            isError = true
            backIDs = []
            return
        }
        var back = Set<Int>(), changed = 0, gone = 0, readOnly = 0, failed = 0, didAnything = false
        var changedKinds = Set<DocumentDetail.Kind>(), putBackSome = false
        for change in plan.changes {
            if plan.readOnlyIDs.contains(change.id) { readOnly += 1; continue }
            guard let fates = plan.fates[change.id], let now = after[change.id] else { gone += 1; continue }
            var isChanged = false, isFailed = false
            for (detail, fate) in fates {
                switch fate {
                case .isBack: break
                case .changedSince:
                    isChanged = true
                    changedKinds.insert(detail.kind)
                case .impossible: isFailed = true
                case .putBack:
                    if change.isOld(detail, in: now) { didAnything = true; putBackSome = true } else { isFailed = true }
                }
            }
            if isFailed { failed += 1 } else if isChanged { changed += 1 } else { back.insert(change.id) }
        }
        backIDs = back
        isError = failed > 0 || (back.isEmpty && !putBackSome)

        let total = plan.changes.count
        let detail = failed > 0 ? reason.map { ": \(Self.sentence($0))" } ?? "." : "."
        if back.count == total {
            text = !didAnything ? "Es ist schon alles wieder wie vorher."
                : total == 1 ? "Änderung rückgängig gemacht." : "Änderung bei \(DocumentText.dativeCount(total)) rückgängig gemacht."
        } else if total == 1 {
            let kinds = DocumentDetail.Kind.allCases.filter { changedKinds.contains($0) }.map { $0.name }.joined(separator: ", ")
            let start = putBackSome ? "Nur zum Teil zurückgesetzt" : Self.failure
            if gone > 0 {
                text = "\(Self.failure). Das Dokument ist nicht mehr da."
            } else if readOnly > 0 {
                text = "\(Self.failure). Du darfst das Dokument nur noch ansehen."
            } else if failed > 0 {
                text = start + detail
            } else {
                text = "\(start). Seitdem geändert und deshalb gelassen: \(kinds)."
            }
        } else {
            text = DocumentText.joined([
                back.isEmpty ? "\(Self.failure)." : "\(back.count) von \(DocumentText.dativeCount(total)) zurückgesetzt.",
                changed > 0 ? "Bei \(changed) wurde seitdem etwas geändert, das bleibt." : nil,
                gone > 0 ? "\(gone) \(gone == 1 ? "ist" : "sind") nicht mehr da." : nil,
                readOnly > 0 ? "\(readOnly) darfst du nur noch ansehen." : nil,
                failed > 0 ? "Bei \(failed) ging es nicht\(detail)" : nil
            ])
        }
    }

    /// For documents that come back from the trash.
    /// - Parameters:
    ///   - alive: Those the server shows again.
    ///   - lostEvents: How many of them had an event that could not be given back.
    public init(restoring ids: [Int], alive: Set<Int>, reason: String? = nil, lostEvents: Int = 0) {
        backIDs = Set(ids).intersection(alive)
        let missing = ids.count - backIDs.count
        isError = missing > 0 || lostEvents > 0
        let detail = reason.map { ": \(Self.sentence($0))" } ?? "."
        let result: String
        if missing == 0 {
            result = ids.count == 1 ? "Das Dokument ist wieder da." : "\(ids.count) Dokumente sind wieder da."
        } else if backIDs.isEmpty {
            result = "\(ids.count == 1 ? "Das Dokument ließ" : "Die Dokumente ließen") sich nicht zurückholen\(detail)"
        } else {
            result = "\(backIDs.count) von \(DocumentText.dativeCount(ids.count)) \(backIDs.count == 1 ? "ist" : "sind") wieder da. "
                + "\(missing) \(missing == 1 ? "ließ" : "ließen") sich nicht zurückholen\(detail)"
        }
        text = DocumentText.joined([
            result, lostEvents > 0 ? "Bitte ordne bei \(DocumentText.dativeCount(lostEvents)) den Termin neu zu." : nil
        ])
    }

    private static func sentence(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".!?".contains(last) ? text : text + "."
    }
}
