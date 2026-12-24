import Foundation
import XCTest
@testable import PaperlessCore

private func tag(_ id: Int, parent: Int? = nil, isInbox: Bool = false) -> Tag {
    Tag(id: id, name: "Tag \(id)", isInboxTag: isInbox, parent: parent)
}

private func document(
    _ id: Int, title: String = "Beispiel", created: String = "2026-03-01", correspondent: Int? = nil, type: Int? = nil,
    path: Int? = nil, tags: [Int] = [], number: Int? = nil, fields: [Int: AnyCodableValue] = [:], text: String? = nil,
    versions: [Int] = [], canChange: Bool? = true
) -> DocumentDetails {
    DocumentDetails(PaperlessDocument(
        id: id, correspondent: correspondent, documentType: type, storagePath: path, title: title, content: text, tags: tags,
        created: created, archiveSerialNumber: number,
        versions: versions.isEmpty ? nil : versions.map { DocumentVersionInfo(id: $0) },
        customFields: fields.map { CustomFieldInstance(field: $0.key, value: $0.value) }, userCanChange: canChange
    ))!
}

private func byID(_ documents: [DocumentDetails]) -> [Int: DocumentDetails] {
    Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0) })
}

private let noInbox = InboxTags([])

private extension DocumentAction {
    func changes(_ documents: [DocumentDetails], _ tags: [Tag] = [], inbox: InboxTags = noInbox) -> [DocumentChange]? {
        expectedChanges(to: documents, tree: TagTree(tags), inbox: inbox)
    }
}

private func tagRequest(_ ids: [Int], add: [Int] = [], remove: [Int] = []) -> UndoRequest {
    .bulk(ids: ids, .modifyTags, [
        "add_tags": .array(add.map { .int($0) }), "remove_tags": .array(remove.map { .int($0) })
    ])
}

/// Carries out requests by the rules of the server.
private func send(_ requests: [UndoRequest], to documents: [DocumentDetails], tree: TagTree) -> [DocumentDetails] {
    var now = byID(documents)
    for request in requests {
        let (ids, action): ([Int], DocumentAction)
        switch request {
        case .patch(let id, let patch): (ids, action) = ([id], .patch(patch))
        case .bulk(let several, let method, let parameters): (ids, action) = (several, .bulk(method, parameters))
        }
        for id in ids {
            guard let old = now[id], let changes = action.expectedChanges(to: [old], tree: tree, inbox: noInbox) else { continue }
            for change in changes { for detail in change.details { now[id]?[detail] = change.new[detail] } }
        }
    }
    return documents.compactMap { now[$0.id] }
}

final class DocumentChangeTests: XCTestCase {
    func testUnknownPartsAreNotTakenForEmpty() {
        let known = PaperlessDocument(id: 1, title: "A", tags: [], created: "2026-03-01", customFields: [])
        XCTAssertNotNil(DocumentDetails(known))
        XCTAssertNil(DocumentDetails(PaperlessDocument(id: 1, title: "A", tags: [], created: "2026-03-01")))
        XCTAssertNil(DocumentDetails(PaperlessDocument(id: 1, title: "A", created: "2026-03-01", customFields: [])))
        XCTAssertNil(DocumentDetails(PaperlessDocument(id: 1, tags: [], created: "2026-03-01", customFields: [])))
        XCTAssertNil(DocumentDetails(PaperlessDocument(id: 1, title: "A", tags: [], customFields: [])))
        // The demo has all of it as well.
        let store = DemoStore()
        XCTAssertTrue(store.documents.allSatisfy { store.document(id: $0.id).flatMap { DocumentDetails($0) } != nil })
    }

    func testTreeOfTags() {
        let tree = TagTree([tag(1), tag(2, parent: 1), tag(3, parent: 2), tag(4, parent: 1), tag(5, parent: 6), tag(6, parent: 5)])
        XCTAssertEqual(tree.withAncestors([3]), [1, 2, 3])
        XCTAssertEqual(tree.withDescendants([1]), [1, 2, 3, 4])
        XCTAssertEqual(tree.withDescendants([5]), [5, 6], "A circle does not go on forever")
        XCTAssertEqual(tree.modify([1, 2, 3, 9], adding: [4], removing: [2]), [1, 4, 9])
    }

    func testOnlyDocumentsThatChangeAreInTheStep() throws {
        let action = DocumentAction.bulk(.addTag, ["tag": .int(7)])
        let changes = try XCTUnwrap(action.changes([document(1, tags: [7]), document(2, tags: [3]), document(3)], [tag(3), tag(7)]))
        XCTAssertEqual(changes.map { $0.id }, [2, 3])
        XCTAssertEqual(changes[0].details, [.tag(7)])
        XCTAssertEqual(changes[0].old, [:])
        XCTAssertEqual(changes[0].new, [.tag(7): .bool(true)])
    }

    func testTagsAboveAndBelowBelongToTheChange() throws {
        let tags = [tag(1), tag(2, parent: 1), tag(3, parent: 2)]
        let added = try XCTUnwrap(DocumentAction.bulk(.addTag, ["tag": .int(3)]).changes([document(1, tags: [1])], tags))
        XCTAssertEqual(added[0].details, [.tag(2), .tag(3)])
        let removed = try XCTUnwrap(DocumentAction.bulk(.removeTag, ["tag": .int(2)]).changes([document(1, tags: [1, 2, 3])], tags))
        XCTAssertEqual(removed[0].details, [.tag(2), .tag(3)])
    }

    func testBulkActionsWithValues() throws {
        let old = document(1, correspondent: 4, type: 5, path: nil)
        XCTAssertEqual(try XCTUnwrap(DocumentAction.bulk(.setCorrespondent, ["correspondent": .null]).changes([old]))[0].old,
                       [.correspondent: .int(4)])
        XCTAssertEqual(try XCTUnwrap(DocumentAction.bulk(.setStoragePath, ["storage_path": .int(2)]).changes([old]))[0].old,
                       [.storagePath: .null])
        XCTAssertEqual(DocumentAction.bulk(.setDocumentType, ["document_type": .int(5)]).changes([old]), [])
        // Nobody can say what these do.
        XCTAssertNil(DocumentAction.bulk(.setDocumentType, [:]).changes([old]))
        XCTAssertNil(DocumentAction.bulk(.runWorkflow, [:]).changes([old]))
        XCTAssertFalse(DocumentAction.bulk(.setPermissions, [:]).isUndoable)
        XCTAssertFalse(DocumentAction.patch(DocumentPatch(title: .value("A"), owner: .value(2))).isUndoable)
        XCTAssertTrue(DocumentAction.bulk(.addTag, [:]).isUndoable)
    }

    func testOwnFields() throws {
        let action = DocumentAction.bulk(.modifyCustomFields, [
            "add_custom_fields": .object(["1": .double(12), "2": .string("neu")]), "remove_custom_fields": .array([.int(3)])
        ])
        let changes = try XCTUnwrap(action.changes([
            document(1, fields: [1: .int(12), 2: .string("alt"), 3: .null]), document(2, fields: [2: .string("neu")]),
            document(3, fields: [1: .int(12), 2: .string("neu")])
        ]))
        // 12 and 12.0 are the same number, and a field without a value is still there.
        XCTAssertEqual(changes.map { $0.id }, [1, 2])
        XCTAssertEqual(changes[0].old, [.customField(2): .string("alt"), .customField(3): .null])
        XCTAssertEqual(changes[1].details, [.customField(1)])
        XCTAssertNil(DocumentAction.bulk(.modifyCustomFields, [
            "add_custom_fields": .array([.int(1)]), "remove_custom_fields": .array([])
        ]).changes([document(1)]))
    }

    func testLinkedDocumentsAndUnknownFieldsCannotBePutBack() throws {
        let fields = [CustomField(id: 1, name: "Betrag", dataType: .monetary), CustomField(id: 2, name: "Anhang", dataType: .documentlink)]
        func change(_ id: Int) throws -> DocumentChange {
            try XCTUnwrap(DocumentAction.bulk(.modifyCustomFields, [
                "add_custom_fields": .object([String(id): .string("x")]), "remove_custom_fields": .array([])
            ]).changes([document(1)])).first!
        }
        XCTAssertTrue(try change(1).canBePutBack(fields: fields))
        XCTAssertFalse(try change(2).canBePutBack(fields: fields))
        XCTAssertFalse(try change(3).canBePutBack(fields: fields))
    }

    /// The answer counts, but only for what was asked.
    func testSavedDocument() throws {
        let old = document(1, title: "Alt", correspondent: 3, tags: [1, 2], fields: [5: .string("a")])
        let answer = document(1, title: "Neu ", correspondent: 9, tags: [2, 4], fields: [5: .string("b")])
        let title = try XCTUnwrap(DocumentAction.patch(DocumentPatch(title: .value("Neu"))).change(from: old, answer: answer))
        XCTAssertEqual(title.new, [.title: .string("Neu ")])
        // Taking the inbox tag away does not give others.
        let inbox = DocumentAction.patch(DocumentPatch(removeInboxTags: .value(true)))
        XCTAssertEqual(try XCTUnwrap(inbox.change(from: old, answer: answer)).details, [.tag(1)])
        let all = DocumentAction.patch(DocumentPatch(tags: .value([2, 4]), customFields: .value([])))
        XCTAssertEqual(try XCTUnwrap(all.change(from: old, answer: answer)).details, [.tag(1), .tag(4), .customField(5)])
        XCTAssertNil(DocumentAction.patch(DocumentPatch(documentType: .value(1))).change(from: old, answer: answer))
        XCTAssertNil(DocumentAction.bulk(.addTag, ["tag": .int(1)]).change(from: old, answer: answer))
    }

    func testTextNeedsBothSidesAndBelongsToAVersion() throws {
        let action = DocumentAction.patch(DocumentPatch(title: .value("Neu"), content: .value("neu")))
        XCTAssertTrue(action.changesText)
        XCTAssertNil(action.change(from: document(1), answer: document(1, title: "Neu", text: "neu")))
        let old = document(1, text: "alt", versions: [1, 4])
        let change = try XCTUnwrap(action.change(from: old, answer: document(1, title: "Neu", text: "neu", versions: [1, 4])))
        XCTAssertEqual(change.details, [.title, .content])
        let plan = UndoPlan([change], now: [1: document(1, title: "Neu", text: "neu", versions: [1, 4])], tree: TagTree([]))
        XCTAssertEqual(plan.requests, [.patch(id: 1, DocumentPatch(title: .value("Beispiel"), content: .value("alt")))])
        // A new version has a text of its own, even with the same words.
        let later = UndoPlan([change], now: [1: document(1, title: "Neu", text: "neu", versions: [1, 4, 6])], tree: TagTree([]))
        XCTAssertEqual(later.requests, [.patch(id: 1, DocumentPatch(title: .value("Beispiel")))])
    }

    func testNames() {
        let inbox = InboxTags([tag(1, isInbox: true)])
        XCTAssertEqual(DocumentAction.patch(DocumentPatch(title: .value("A"))).name(inbox: inbox), "Titel ändern")
        XCTAssertEqual(DocumentAction.patch(DocumentPatch(title: .value("A"), created: .value("2026-01-01"))).name(inbox: inbox), "Angaben ändern")
        XCTAssertEqual(DocumentAction.patch(inbox.finishing(DocumentPatch(title: .value("A")))).name(inbox: inbox), "Aus dem Posteingang nehmen")
        XCTAssertEqual(DocumentAction.bulk(.modifyTags, inbox.bulkRemoval).name(inbox: inbox), "Aus dem Posteingang nehmen")
        XCTAssertEqual(DocumentAction.bulk(.modifyTags, ["add_tags": .array([])]).name(inbox: inbox), "Tags ändern")
        XCTAssertEqual(DocumentAction.bulk(.setStoragePath, [:]).name(inbox: inbox), "Speicherpfad ändern")
    }
}

final class UndoPlanTests: XCTestCase {
    /// Three of ten had the tag before. They keep it.
    func testEveryDocumentGetsItsOwnOldState() throws {
        let tags = [tag(7), tag(8)]
        let old = (1...10).map { document($0, tags: $0 <= 3 ? [7, 8] : [8]) }
        let changes = try XCTUnwrap(DocumentAction.bulk(.addTag, ["tag": .int(7)]).changes(old, tags))
        let now = byID((1...10).map { document($0, tags: [7, 8]) })
        let plan = UndoPlan(changes, now: now, tree: TagTree(tags))
        XCTAssertEqual(plan.requests, [tagRequest([4, 5, 6, 7, 8, 9, 10], remove: [7])])
        XCTAssertEqual(UndoReport(plan, after: byID(old)).text, "Änderung bei 7 Dokumenten rückgängig gemacht.")
    }

    func testSameOldValuesShareARequest() throws {
        let old = [document(1, correspondent: 4), document(2, correspondent: 5), document(3, correspondent: 4),
                   document(4), document(5), document(6, correspondent: 9)]
        let changes = try XCTUnwrap(DocumentAction.bulk(.setCorrespondent, ["correspondent": .int(9)]).changes(old))
        let plan = UndoPlan(changes, now: byID((1...6).map { document($0, correspondent: 9) }), tree: TagTree([]))
        XCTAssertEqual(plan.requests, [
            .bulk(ids: [1, 3], .setCorrespondent, ["correspondent": .int(4)]),
            .bulk(ids: [4, 5], .setCorrespondent, ["correspondent": .null]),
            .patch(id: 2, DocumentPatch(correspondent: .value(5)))
        ])
    }

    func testOneDocumentGetsEverythingInOneRequestApartFromTagsAndFields() throws {
        let old = document(1, title: "Alt", correspondent: 2, tags: [1], number: nil, fields: [5: .string("a")])
        let new = document(1, title: "Neu", created: "2026-04-01", correspondent: nil, tags: [3], number: 12, fields: [6: .null])
        let action = DocumentAction.patch(DocumentPatch(
            title: .value("Neu"), correspondent: .null, tags: .value([3]), created: .value("2026-04-01"),
            archiveSerialNumber: .value(12), customFields: .value([])
        ))
        let change = try XCTUnwrap(action.change(from: old, answer: new))
        let tree = TagTree([tag(1), tag(3)])
        let plan = UndoPlan([change], now: [1: new], tree: tree)
        XCTAssertEqual(plan.requests, [
            .patch(id: 1, DocumentPatch(
                title: .value("Alt"), correspondent: .value(2), created: .value("2026-03-01"), archiveSerialNumber: .null
            )),
            tagRequest([1], add: [1], remove: [3]),
            .bulk(ids: [1], .modifyCustomFields, [
                "add_custom_fields": .object(["5": .string("a")]), "remove_custom_fields": .array([.int(6)])
            ])
        ])
        XCTAssertEqual(send(plan.requests, to: [new], tree: tree), [old])
    }

    func testOwnFieldsComeBackWithTheirValuesOrGo() throws {
        let old = [document(1, fields: [1: .string("a")]), document(2), document(3, fields: [1: .null]), document(4)]
        let action = DocumentAction.bulk(.modifyCustomFields, [
            "add_custom_fields": .object(["1": .string("x")]), "remove_custom_fields": .array([])
        ])
        let changes = try XCTUnwrap(action.changes(old))
        let new = (1...4).map { document($0, fields: [1: .string("x")]) }
        let plan = UndoPlan(changes, now: byID(new), tree: TagTree([]))
        XCTAssertEqual(plan.requests.count, 3)
        XCTAssertEqual(plan.requests[1], .bulk(ids: [2, 4], .modifyCustomFields, [
            "add_custom_fields": .object([:]), "remove_custom_fields": .array([.int(1)])
        ]))
        XCTAssertEqual(send(plan.requests, to: new, tree: TagTree([])), old)
    }

    // MARK: - Nothing Newer Is Overwritten

    func testWhatWasChangedSinceStays() throws {
        let old = [document(1, correspondent: 4), document(2, correspondent: 4), document(3, correspondent: 4)]
        let changes = try XCTUnwrap(DocumentAction.bulk(.setCorrespondent, ["correspondent": .int(9)]).changes(old))
        let now = [document(1, correspondent: 9), document(2, correspondent: 5), document(3, correspondent: 9)]
        let plan = UndoPlan(changes, now: byID(now), tree: TagTree([]))
        XCTAssertEqual(plan.requests, [.bulk(ids: [1, 3], .setCorrespondent, ["correspondent": .int(4)])])
        let report = UndoReport(plan, after: byID(send(plan.requests, to: now, tree: TagTree([]))))
        XCTAssertEqual(report.text, "2 von 3 Dokumenten zurückgesetzt. Bei 1 wurde seitdem etwas geändert, das bleibt.")
        XCTAssertEqual(report.backIDs, [1, 3])
        XCTAssertFalse(report.isError)
    }

    func testOtherDetailsDoNotMatter() throws {
        let old = document(1, title: "Alt", tags: [1])
        let change = try XCTUnwrap(DocumentAction.patch(DocumentPatch(title: .value("Neu"))).change(from: old, answer: document(1, title: "Neu", tags: [1])))
        // Somebody gave it a tag and a correspondent. Neither is sent back.
        let now = document(1, title: "Neu", correspondent: 8, tags: [1, 2])
        let plan = UndoPlan([change], now: [1: now], tree: TagTree([tag(1), tag(2)]))
        XCTAssertEqual(plan.requests, [.patch(id: 1, DocumentPatch(title: .value("Alt")))])
    }

    func testPartOfADocument() throws {
        let old = document(1, title: "Alt", created: "2026-01-01")
        let action = DocumentAction.patch(DocumentPatch(title: .value("Neu"), created: .value("2026-02-02")))
        let change = try XCTUnwrap(action.change(from: old, answer: document(1, title: "Neu", created: "2026-02-02")))
        let now = document(1, title: "Neu", created: "2026-05-05")
        let plan = UndoPlan([change], now: [1: now], tree: TagTree([]))
        XCTAssertEqual(plan.requests, [.patch(id: 1, DocumentPatch(title: .value("Alt")))])
        let report = UndoReport(plan, after: [1: document(1, title: "Alt", created: "2026-05-05")])
        XCTAssertEqual(report.text, "Nur zum Teil zurückgesetzt. Seitdem geändert und deshalb gelassen: Datum.")
        XCTAssertFalse(report.isError)
        XCTAssertEqual(report.backIDs, [])
    }

    /// The server would take a newer tag along with the one above it.
    func testNewerTagBelowKeepsTheOneAbove() throws {
        let tags = [tag(1), tag(2, parent: 1), tag(3, parent: 1), tag(4, parent: 2)]
        let changes = try XCTUnwrap(DocumentAction.bulk(.addTag, ["tag": .int(2)]).changes([document(1), document(2), document(3)], tags))
        let now = [document(1, tags: [1, 2]), document(2, tags: [1, 2, 3]), document(3, tags: [1, 2, 4])]
        let plan = UndoPlan(changes, now: byID(now), tree: TagTree(tags))
        XCTAssertEqual(plan.requests, [tagRequest([1], remove: [1, 2]), tagRequest([2], remove: [2])])
        let after = send(plan.requests, to: now, tree: TagTree(tags))
        XCTAssertEqual(after.map { $0.tags }, [[], [1, 3], [1, 2, 4]])
        XCTAssertEqual(UndoReport(plan, after: byID(after)).text, "1 von 3 Dokumenten zurückgesetzt. Bei 2 wurde seitdem etwas geändert, das bleibt.")
    }

    /// One of them may be below the tag that would be taken away, and nobody here could tell.
    func testTagsThatCannotBeSeenKeepTheOthers() throws {
        let changes = try XCTUnwrap(DocumentAction.bulk(.addTag, ["tag": .int(1)]).changes([document(1), document(2)], [tag(1)]))
        let now = byID([document(1, tags: [1, 77]), document(2, tags: [1])])
        XCTAssertEqual(UndoPlan(changes, now: now, tree: TagTree([tag(1)])).requests, [tagRequest([2], remove: [1])])
    }

    /// Giving back a tag would give one above it that was not there.
    func testTagsThatWouldBringOthersOrAreGoneAreNotGiven() throws {
        let tags = [tag(1), tag(2, parent: 1), tag(5)]
        let old = [document(1, tags: [2]), document(2, tags: [1, 2])]
        let changes = try XCTUnwrap(DocumentAction.bulk(.modifyTags, [
            "add_tags": .array([]), "remove_tags": .array([.int(1), .int(2)])
        ]).changes(old, tags))
        let now = byID([document(1), document(2)])
        XCTAssertEqual(UndoPlan(changes, now: now, tree: TagTree(tags)).requests, [tagRequest([2], add: [1, 2])])
        let deleted = UndoPlan(changes, now: now, tree: TagTree([tag(5)]))
        XCTAssertEqual(deleted.requests, [])
        let report = UndoReport(deleted, after: now)
        XCTAssertEqual(report.text, "Das ließ sich nicht zurücksetzen. Bei 2 ging es nicht.")
        XCTAssertTrue(report.isError)
    }

    func testDocumentsThatAreGoneOrLockedAreNotSent() throws {
        let old = (1...4).map { document($0, type: 1) }
        let changes = try XCTUnwrap(DocumentAction.bulk(.setDocumentType, ["document_type": .int(2)]).changes(old))
        let now = [document(1, type: 2), document(2, type: 2), document(3, type: 2, canChange: false)]
        let plan = UndoPlan(changes, now: byID(now), tree: TagTree([]))
        XCTAssertEqual(plan.requests, [.bulk(ids: [1, 2], .setDocumentType, ["document_type": .int(1)])])
        let after = byID([document(1, type: 1), document(2, type: 1), document(3, type: 2, canChange: false)])
        XCTAssertEqual(UndoReport(plan, after: after).text, "2 von 4 Dokumenten zurückgesetzt. 1 ist nicht mehr da. 1 darfst du nur noch ansehen.")
    }

    // MARK: - Actions That Are Not Through

    func testServerThatIsNotThrough() throws {
        let old = [document(1, type: 1), document(2, type: 1)]
        let changes = try XCTUnwrap(DocumentAction.bulk(.setDocumentType, ["document_type": .int(2)]).changes(old))
        let half = byID([document(1, type: 2), document(2, type: 1)])
        let early = UndoPlan(changes, now: half, tree: TagTree([]), isConfirmed: false)
        XCTAssertTrue(early.isTooEarly)
        XCTAssertEqual(early.requests, [])
        XCTAssertTrue(UndoReport(early, after: half).isError)
        XCTAssertEqual(UndoReport(early, after: half).backIDs, [])
        // It has done it, only nobody said so.
        let through = byID([document(1, type: 2), document(2, type: 2)])
        XCTAssertEqual(UndoPlan(changes, now: through, tree: TagTree([]), isConfirmed: false).requests.count, 1)
        // The same state after a confirmed action was put back by somebody else.
        let plan = UndoPlan(changes, now: byID(old), tree: TagTree([]))
        XCTAssertFalse(plan.isTooEarly)
        XCTAssertEqual(UndoReport(plan, after: byID(old)).text, "Es ist schon alles wieder wie vorher.")
    }

    // MARK: - Messages

    func testMessagesForOneDocument() throws {
        let old = document(1, title: "Alt")
        let change = try XCTUnwrap(DocumentAction.patch(DocumentPatch(title: .value("Neu"))).change(from: old, answer: document(1, title: "Neu")))
        func report(now: DocumentDetails?, after: DocumentDetails?, reason: String? = nil) -> UndoReport {
            UndoReport(UndoPlan([change], now: now.map { [1: $0] } ?? [:], tree: TagTree([])), after: after.map { [1: $0] } ?? [:], reason: reason)
        }
        let new = document(1, title: "Neu"), other = document(1, title: "Anders")
        XCTAssertEqual(report(now: new, after: old).text, "Änderung rückgängig gemacht.")
        XCTAssertEqual(report(now: other, after: other).text, "Das ließ sich nicht zurücksetzen. Seitdem geändert und deshalb gelassen: Titel.")
        XCTAssertTrue(report(now: other, after: other).isError)
        XCTAssertEqual(report(now: nil, after: nil).text, "Das ließ sich nicht zurücksetzen. Das Dokument ist nicht mehr da.")
        XCTAssertEqual(report(now: new, after: new, reason: "Der Server ist überlastet").text,
                       "Das ließ sich nicht zurücksetzen: Der Server ist überlastet.")
        XCTAssertEqual(report(now: new, after: new).text, "Das ließ sich nicht zurücksetzen.")
        XCTAssertEqual(report(now: document(1, title: "Neu", canChange: false), after: new).text,
                       "Das ließ sich nicht zurücksetzen. Du darfst das Dokument nur noch ansehen.")
    }

    func testMessagesForTheTrash() {
        XCTAssertEqual(UndoReport(restoring: [1], alive: [1]).text, "Das Dokument ist wieder da.")
        XCTAssertEqual(UndoReport(restoring: [1, 2, 3], alive: [1, 2, 3, 9]).text, "3 Dokumente sind wieder da.")
        let some = UndoReport(restoring: Array(1...10), alive: Set(1...8), reason: "Nicht im Papierkorb.")
        XCTAssertEqual(some.text, "8 von 10 Dokumenten sind wieder da. 2 ließen sich nicht zurückholen: Nicht im Papierkorb.")
        XCTAssertTrue(some.isError)
        XCTAssertEqual(some.backIDs, Set(1...8))
        XCTAssertEqual(UndoReport(restoring: [1], alive: []).text, "Das Dokument ließ sich nicht zurückholen.")
        XCTAssertEqual(UndoReport(restoring: [1], alive: [1], lostEvents: 1).text,
                       "Das Dokument ist wieder da. Bitte ordne bei 1 Dokument den Termin neu zu.")
    }
}

final class UndoHistoryTests: XCTestCase {
    func testStepsGoBackOneAfterTheOther() {
        var history = UndoHistory()
        let first = history.begin("Titel ändern"), second = history.begin("In den Papierkorb")
        XCTAssertEqual(history.steps.last?.name, "In den Papierkorb")
        XCTAssertEqual(history.step(first)?.state, .preparing)
        history.sent(second, .trash([3, 4], events: [:]))
        XCTAssertEqual(history.step(second)?.state, .running)
        XCTAssertEqual(history.step(second)?.documentIDs, [3, 4])
        history.finish(second)
        XCTAssertEqual(history.remove(second)?.state, .done)
        XCTAssertEqual(history.steps.map { $0.id }, [first])
        XCTAssertNil(history.remove(second))
    }

    func testStepsWithoutAnythingToTakeBackAreGone() {
        var history = UndoHistory()
        let first = history.begin("Titel ändern")
        history.sent(first, nil)
        history.finish(first)
        XCTAssertTrue(history.steps.isEmpty)
    }

    func testAtMostTwenty() {
        var history = UndoHistory()
        for number in 1...25 {
            let id = history.begin("Schritt \(number)")
            history.finish(id, .trash([number], events: [:]))
        }
        XCTAssertEqual(history.steps.map { $0.name }, (6...25).map { "Schritt \($0)" })
        // One that cannot be taken back in the end does not push out the oldest.
        let id = history.begin("Eigene Felder ändern")
        XCTAssertEqual(history.steps.count, 21)
        history.remove(id)
        XCTAssertEqual(history.steps.count, 20)
    }

    func testStepThatNobodyConfirmed() {
        var history = UndoHistory()
        let id = history.begin("Tags ändern")
        history.sent(id, .trash([1], events: [:]))
        history.finish(id, isConfirmed: false)
        XCTAssertEqual(history.step(id)?.state, .unconfirmed)
    }

    /// An answer for the account before must not find a step of the next one.
    func testOtherAccount() {
        var history = UndoHistory()
        let old = history.begin("Titel ändern")
        history.removeAll()
        let new = history.begin("Titel ändern")
        XCTAssertNotEqual(old, new)
        history.finish(old, .trash([1], events: [:]))
        XCTAssertEqual(history.steps.map { $0.id }, [new])
        XCTAssertEqual(history.step(new)?.state, .preparing)
    }

    // MARK: - Own Changes on Their Way

    private func change(_ id: Int, _ action: DocumentAction) -> [DocumentChange] { action.changes([document(id)])! }

    func testStateThatWasReadDuringAnotherChangeIsNotTrusted() {
        let tagged = change(1, .bulk(.addTag, ["tag": .int(3)])), typed = change(1, .bulk(.setDocumentType, ["document_type": .int(2)]))
        var work = ChangesUnderWay()
        let first = work.start([1])
        work.send(first, tagged)
        let read = work.now()
        XCTAssertTrue(work.mayHaveDisturbed(tagged, since: read))
        XCTAssertFalse(work.mayHaveDisturbed(typed, since: read), "Another detail")
        XCTAssertFalse(work.mayHaveDisturbed(change(2, .bulk(.addTag, ["tag": .int(3)])), since: read), "Another document")
        XCTAssertTrue(work.isWorking(on: [1, 5]))
        work.finish(first)
        XCTAssertFalse(work.isWorking(on: [1, 5]))
        // It ended after the question, so the answer may still be from before it.
        XCTAssertTrue(work.mayHaveDisturbed(tagged, since: read))
        XCTAssertFalse(work.mayHaveDisturbed(tagged, since: work.now()))
    }

    func testUnknownChangesDisturbEverything() {
        var work = ChangesUnderWay()
        let read = work.now()
        let id = work.start([1, 2])
        // The server knows nothing of it yet, but whoever wants to take something back has to wait for it.
        XCTAssertFalse(work.mayHaveDisturbed(change(2, .bulk(.addTag, ["tag": .int(3)])), since: read))
        XCTAssertTrue(work.isWorking(on: [2]))
        work.send(id, nil)
        XCTAssertTrue(work.mayHaveDisturbed(change(2, .bulk(.addTag, ["tag": .int(3)])), since: read))
        XCTAssertFalse(work.mayHaveDisturbed(change(3, .bulk(.addTag, ["tag": .int(3)])), since: read))
    }
}
