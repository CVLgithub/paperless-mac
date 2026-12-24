import Foundation
import XCTest
@testable import PaperlessCore

/// Lists leave out what they do not show. What is missing there must never be taken for empty.
final class DocumentFieldsTests: XCTestCase {
    /// The answer to a question for one document, with everything the app reads.
    private let full = """
    {
        "id": 7, "correspondent": 3, "document_type": 4, "storage_path": 5, "title": "Rechnung Mai",
        "content": "Zu zahlen sind 12 Euro.", "tags": [1, 2], "created": "2026-05-02", "created_date": "2026-05-02",
        "modified": "2026-05-04T10:00:00+02:00", "added": "2026-05-03T09:00:00+02:00", "deleted_at": null,
        "archive_serial_number": 20, "original_file_name": "scan.docx", "archived_file_name": "2026 Rechnung Mai.pdf",
        "owner": 9, "user_can_change": false,
        "notes": [{"id": 1, "note": "Bezahlt", "created": "2026-05-05T08:00:00+02:00", "user": null}],
        "custom_fields": [{"field": 6, "value": "EUR12.00"}], "page_count": 2,
        "mime_type": "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "root_document": null,
        "versions": [{"id": 7, "added": "2026-05-03T09:00:00+02:00", "version_label": null, "checksum": "abc123", "is_root": true}]
    }
    """

    private func decode(_ object: [String: Any]) throws -> PaperlessDocument {
        try JSONDecoder().decode(PaperlessDocument.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func fullObject() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(full.utf8)) as? [String: Any])
    }

    /// Like the server: only what was asked for.
    private func entry(_ fields: DocumentFields) throws -> PaperlessDocument {
        let names = Set(fields.parameter.components(separatedBy: ","))
        return try decode(try fullObject().filter { names.contains($0.key) })
    }

    func testFieldsHaveTheNamesOfTheServer() throws {
        let known = Set(try fullObject().keys)
        for fields in [DocumentFields.list, .versionInbox, .eventCandidates, .details] {
            let names = fields.parameter.components(separatedBy: ",")
            XCTAssertEqual(Set(names).count, names.count)
            XCTAssertTrue(Set(names).isSubset(of: known), "\(Set(names).subtracting(known))")
            XCTAssertTrue(names.contains("id"))
        }
        XCTAssertEqual(DocumentFields.versionInbox.parameter, "id,title,added,modified,original_file_name,versions")
        XCTAssertEqual(DocumentFields.eventCandidates.parameter, "id,correspondent,document_type,tags,created")
    }

    /// What can be put back has to be known completely.
    func testDetailsAreCompleteApartFromTheText() throws {
        let known = try XCTUnwrap(DocumentDetails(try entry(.details)))
        var all = try XCTUnwrap(DocumentDetails(try decode(try fullObject())))
        XCTAssertNotNil(all[.content])
        all[.content] = nil
        XCTAssertEqual(known, all)
        XCTAssertTrue(known.isReadOnly)
        XCTAssertNil(DocumentDetails(try entry(.list)), "Own fields are unknown there")
    }

    /// Whoever adds a property has to decide whether lists need it.
    func testListLeavesOutOnlyWhatIsKnownToBeMissing() throws {
        let names = Set(DocumentFields.list.parameter.components(separatedBy: ","))
        XCTAssertEqual(
            Set(try fullObject().keys).subtracting(names),
            ["content", "custom_fields", "notes", "created_date", "deleted_at", "root_document"]
        )
        let entry = try self.entry(.list)
        XCTAssertNil(entry.content)
        XCTAssertNil(entry.customFields)
        XCTAssertNil(entry.notes)
    }

    func testListEntryHasEverythingListsShowAndCachesAreNamedAfter() throws {
        let document = try decode(try fullObject())
        let entry = try self.entry(.list)

        XCTAssertEqual(entry.displayTitle, document.displayTitle)
        XCTAssertEqual(entry.correspondent, document.correspondent)
        XCTAssertEqual(entry.documentType, document.documentType)
        XCTAssertEqual(entry.tags, document.tags)
        XCTAssertEqual(entry.pageCount, document.pageCount)
        XCTAssertEqual(entry.archiveSerialNumber, document.archiveSerialNumber)
        XCTAssertEqual(entry.effectiveCreatedDateString, document.effectiveCreatedDateString)
        XCTAssertEqual(entry.versions, document.versions)
        XCTAssertTrue(entry.isReadOnly)

        XCTAssertEqual(entry.thumbnailCacheKey, "abc123")
        XCTAssertEqual(entry.thumbnailCacheKey, document.thumbnailCacheKey)
        XCTAssertEqual(entry.modified, document.modified)
        for original in [false, true] {
            XCTAssertEqual(
                FilenameBuilder.suggestedFilename(for: entry, original: original),
                FilenameBuilder.suggestedFilename(for: document, original: original)
            )
        }
        for sortField in ["created", "added", "modified", "title"] {
            XCTAssertEqual(
                DocumentGrouper.groupByRecency(documents: [entry], sortField: sortField).map { $0.key },
                DocumentGrouper.groupByRecency(documents: [document], sortField: sortField).map { $0.key }
            )
        }
    }

    func testFiltersKnowWhatAListEntryLeavesOut() throws {
        let document = DocumentTraits(try decode(try fullObject()))
        let entry = DocumentTraits(try self.entry(.list))
        XCTAssertNil(entry.customFields)
        XCTAssertNil(entry.noteCount)

        var completed = entry
        completed.customFields = document.customFields
        completed.noteCount = document.noteCount
        XCTAssertEqual(completed, document, "Alles andere muss die Liste mitbringen.")
    }

    func testUnknownFieldsNeverCountAsUnchanged() throws {
        let entry = DocumentTraits(try self.entry(.list))
        let document = DocumentTraits(try decode(try fullObject()))
        func effect(
            _ filter: AdvancedFilterState = AdvancedFilterState(), sort: SortField = .created, search: String = "",
            from old: DocumentTraits, to new: DocumentTraits
        ) -> DocumentListRules.Effect {
            let query = DocumentQuery(page: .all, advanced: filter, searchText: search)
            return DocumentListRules(request: query.request, sortField: sort, inboxTagIDs: []).effect(from: old, to: new, textChanged: false)
        }
        let byField = AdvancedFilterState(customFieldIds: [6])
        let fulltext = AdvancedFilterState(searchKind: .fulltext)
        for old in [entry, document] {
            // Without a filter that needs them it does not matter.
            XCTAssertEqual(effect(from: old, to: document), .stays)
        }
        for new in [entry, document] {
            XCTAssertEqual(effect(byField, from: entry, to: new), .uncertain)
            XCTAssertEqual(effect(fulltext, search: "Mai", from: entry, to: new), .uncertain)
            XCTAssertEqual(effect(sort: .other("custom_field_6"), from: entry, to: new), .uncertain)
            XCTAssertEqual(effect(sort: .other("num_notes"), from: entry, to: new), .uncertain)
        }
        XCTAssertEqual(effect(byField, from: document, to: document), .stays)
        XCTAssertEqual(effect(fulltext, search: "Mai", from: document, to: document), .stays)
        XCTAssertEqual(effect(sort: .other("custom_field_6"), from: document, to: document), .stays)
        XCTAssertEqual(effect(sort: .other("num_notes"), from: document, to: document), .stays)
    }

    func testListEntrySurvivesTheSnapshot() throws {
        let entry = try self.entry(.list)
        let snapshot = ServerSnapshot(documents: [entry], documentCount: 1)
        let restored = try JSONDecoder().decode(ServerSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(restored.documents, [entry])
        XCTAssertNil(restored.documents[0].customFields)
    }

    // MARK: - Nothing unknown is saved

    func testDraftOfAListEntrySavesNeitherTextNorCustomFields() throws {
        let original = DocumentDraft.from(try entry(.list))
        XCTAssertNil(original.customFields)
        XCTAssertNil(original.content)

        var current = original
        current.title = "Rechnung Juni"
        XCTAssertNil(current.changedCustomFields(since: original))
        XCTAssertNil(current.changedContent(since: original))

        // Not even if one side gets to know them alone.
        current.customFields = []
        current.content = ""
        XCTAssertNil(current.changedCustomFields(since: original))
        XCTAssertNil(current.changedContent(since: original))
        XCTAssertNil(original.changedCustomFields(since: current))
        XCTAssertNil(original.changedContent(since: current))
    }

    func testFullDocumentCompletesTheDraftAndKeepsWhatWasTyped() throws {
        let sent = DocumentDraft.from(try entry(.list))
        var current = sent
        current.title = "Rechnung Juni"
        let server = DocumentDraft.from(try decode(try fullObject()))

        let merged = DocumentDraft.merged(sent: sent, current: current, server: server)
        XCTAssertEqual(merged.title, "Rechnung Juni")
        XCTAssertEqual(merged.customFields, [CustomFieldInstance(field: 6, value: .string("EUR12.00"))])
        XCTAssertEqual(merged.content, "Zu zahlen sind 12 Euro.")
        XCTAssertNil(merged.changedCustomFields(since: server))
        XCTAssertNil(merged.changedContent(since: server))
    }

    func testKnownFieldsCanStillBeEmptied() throws {
        let original = DocumentDraft.from(try decode(try fullObject()))
        var current = original
        current.customFields = []
        current.content = ""
        XCTAssertEqual(current.changedCustomFields(since: original), [])
        XCTAssertEqual(current.changedContent(since: original), "")
    }

    func testDemoAnswersForOneDocumentAreComplete() throws {
        let store = DemoStore()
        for document in store.documents {
            let answer = try XCTUnwrap(store.document(id: document.id))
            XCTAssertNotNil(answer.content)
            XCTAssertNotNil(answer.customFields)
            XCTAssertNotNil(answer.notes)
            XCTAssertEqual(answer.title, document.title)
            XCTAssertEqual(answer.tags, document.tags)
        }
    }

    // MARK: - Request

    func testRequestAsksOnlyForTheFields() throws {
        XCTAssertEqual(
            try query(fields: .list)["fields"],
            "id,title,correspondent,document_type,storage_path,tags,created,added,modified,owner,user_can_change,"
                + "archive_serial_number,page_count,mime_type,original_file_name,archived_file_name,versions"
        )
        XCTAssertNil(try query(fields: nil)["fields"])
    }

    private func query(fields: DocumentFields?) throws -> [String: String] {
        CountingMockURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CountingMockURLProtocol.self]
        let session = PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "fake-test-token")
        let client = PaperlessAPIClient(urlSession: URLSession(configuration: configuration), sessionProvider: { session })
        var url: URL?
        CountingMockURLProtocol.handler = { request in
            url = request.url
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"count":0,"next":null,"previous":null,"results":[]}"#.utf8))
        }
        let answered = expectation(description: "Antwort")
        client.fetchDocuments(fields: fields) { _ in answered.fulfill() }
        wait(for: [answered], timeout: 2)
        let items = try XCTUnwrap(URLComponents(url: XCTUnwrap(url), resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
    }
}
