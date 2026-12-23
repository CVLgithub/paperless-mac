import Foundation
import XCTest
@testable import PaperlessCore

final class WriteEndpointsTests: XCTestCase {
    private var urlSession: URLSession!
    private var client: PaperlessAPIClient!

    override func setUp() {
        super.setUp()
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        urlSession = URLSession(configuration: config)
        let session = PaperlessSession(serverURL: "https://mock.paperless.invalid/", token: "unit-test-token")
        client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })
    }

    private func jsonResponse(for request: URLRequest, statusCode: Int = 200, body: String) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        return (response, Data(body.utf8))
    }

    private func decodeJSONDict(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] ?? [:]
    }

    // MARK: - Document Patch, Delete, Next ASN, History, Suggestions, Metadata

    func testPatchDocumentDistinguishesNullUnchangedAndValues() {
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "PATCH")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/42/")
            XCTAssertEqual(request.url?.query, "version=99")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json; version=10")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token unit-test-token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")

            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["title"] as? String, "Neuer Titel")
            XCTAssertTrue(body["correspondent"] is NSNull, "Explicit .null must serialize as JSON null")
            XCTAssertNil(body["document_type"], ".unchanged must be omitted from JSON")
            XCTAssertNil(body["content"], ".unchanged must be omitted from JSON")
            XCTAssertEqual(body["storage_path"] as? Int, 3)
            XCTAssertEqual(body["tags"] as? [Int], [2, 4])
            XCTAssertEqual(body["remove_inbox_tags"] as? Bool, true)
            XCTAssertTrue(body["archive_serial_number"] is NSNull)

            return jsonResponse(
                for: request,
                body: #"{"id":42,"title":"Neuer Titel","correspondent":null,"storage_path":3,"tags":[2,4]}"#
            )
        }

        let patch = DocumentPatch(
            title: .value("Neuer Titel"),
            correspondent: .null,
            documentType: .unchanged,
            storagePath: .value(3),
            tags: .value([2, 4]),
            archiveSerialNumber: .null,
            removeInboxTags: .value(true)
        )

        let exp = expectation(description: "PATCH document")
        client.patchDocument(id: 42, patch: patch, versionId: 99) { result in
            switch result {
            case .success(let doc):
                XCTAssertEqual(doc.id, 42)
                XCTAssertEqual(doc.title, "Neuer Titel")
                XCTAssertNil(doc.correspondent)
                XCTAssertEqual(doc.storagePath, 3)
                XCTAssertEqual(doc.tags, [2, 4])
            case .failure(let error):
                XCTFail("Unexpected error: \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }

    func testDeleteDocumentAndNextASNAndHistoryAndSuggestions() {
        // 1. DELETE /api/documents/15/
        CountingMockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/15/")
            let resp = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }
        let delExp = expectation(description: "DELETE document")
        client.deleteDocument(id: 15) { result in
            if case .failure(let error) = result { XCTFail("Delete failed: \(error)") }
            delExp.fulfill()
        }
        wait(for: [delExp], timeout: 2.0)

        // 2. GET /api/documents/next_asn/ (primitive JSON int fragment!)
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/next_asn/")
            return jsonResponse(for: request, body: "414")
        }
        let asnExp = expectation(description: "GET next_asn")
        client.fetchNextASN { result in
            if case .success(let asn) = result {
                XCTAssertEqual(asn, 414)
            } else {
                XCTFail("Expected next ASN 414, got \(result)")
            }
            asnExp.fulfill()
        }
        wait(for: [asnExp], timeout: 2.0)

        // 3. GET /api/documents/15/history/
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/15/history/")
            return jsonResponse(
                for: request,
                body: #"[{"id":1,"timestamp":"2026-12-20T10:00:00Z","action":"update","changes":{"title":["Alt","Neu"]},"actor":{"id":1,"username":"alice"}}]"#
            )
        }
        let histExp = expectation(description: "GET history")
        client.fetchDocumentHistory(id: 15) { result in
            if case .success(let entries) = result {
                XCTAssertEqual(entries.count, 1)
                XCTAssertEqual(entries.first?.actor?.username, "alice")
                XCTAssertEqual(entries.first?.action, "update")
            } else {
                XCTFail("Expected history, got \(result)")
            }
            histExp.fulfill()
        }
        wait(for: [histExp], timeout: 2.0)

        // 4. GET /api/documents/15/suggestions/
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/15/suggestions/")
            return jsonResponse(
                for: request,
                body: #"{"title":"Vorschlag","tags":[2,3],"correspondents":[1],"document_types":[1],"storage_paths":[2],"dates":["2026-12-01"]}"#
            )
        }
        let sugExp = expectation(description: "GET suggestions")
        client.fetchDocumentSuggestions(id: 15) { result in
            if case .success(let suggestions) = result {
                XCTAssertEqual(suggestions.tags, [2, 3])
                XCTAssertEqual(suggestions.correspondents, [1])
                XCTAssertEqual(suggestions.dates, ["2026-12-01"])
            } else {
                XCTFail("Expected suggestions, got \(result)")
            }
            sugExp.fulfill()
        }
        wait(for: [sugExp], timeout: 2.0)
    }

    // MARK: - Multipart Upload & taskIdFromUploadResponse

    func testUploadDocumentBuildsMultipartBodyWithRepeatedTagsAndParsesTaskId() {
        let samplePDF = Data("%PDF-1.4\nDemo\n".utf8)
        var receivedProgress: [UploadProgress] = []

        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/post_document/")
            let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
            XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary="))

            let body = CountingMockURLProtocol.bodyData(from: request)
            let bodyString = String(data: body, encoding: .utf8) ?? ""

            XCTAssertTrue(bodyString.contains("name=\"document\"; filename=\"Rechnung_2026.pdf\""))
            XCTAssertTrue(bodyString.contains("Content-Type: application/pdf"))
            XCTAssertTrue(bodyString.contains("%PDF-1.4"))
            XCTAssertTrue(bodyString.contains("name=\"title\"\r\n\r\nStromrechnung\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"correspondent\"\r\n\r\n5\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"document_type\"\r\n\r\n2\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"storage_path\"\r\n\r\n3\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"archive_serial_number\"\r\n\r\n500\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"tags\"\r\n\r\n1\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"tags\"\r\n\r\n7\r\n"))
            XCTAssertTrue(bodyString.contains("name=\"custom_fields\"\r\n\r\n[10,11]\r\n"))
            XCTAssertEqual(bodyString.components(separatedBy: "name=\"custom_fields\"").count, 2)

            return jsonResponse(for: request, body: #""c8a1f2e0-1234-5678-90ab-abcdef123456""#)
        }

        let fields = PostDocumentFields(
            title: "Stromrechnung",
            created: "2026-12-20",
            correspondent: 5,
            documentType: 2,
            storagePath: 3,
            tags: [1, 7],
            archiveSerialNumber: 500,
            customFields: [10, 11]
        )

        let exp = expectation(description: "Upload document")
        client.uploadDocument(
            fileData: samplePDF,
            fileName: "Rechnung_2026.pdf",
            fields: fields,
            onProgress: { progress in
                receivedProgress.append(progress)
            }
        ) { result in
            switch result {
            case .success(let taskId):
                XCTAssertEqual(taskId, "c8a1f2e0-1234-5678-90ab-abcdef123456")
            case .failure(let error):
                XCTFail("Upload failed: \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        XCTAssertFalse(receivedProgress.isEmpty)
        XCTAssertEqual(receivedProgress.last?.fraction, 1.0)

        // Verify taskIdFromUploadResponse handles both string and object shapes
        XCTAssertEqual(
            PaperlessAPIClient.taskIdFromUploadResponse(Data(#""task-abc-123""#.utf8)),
            "task-abc-123"
        )
        XCTAssertEqual(
            PaperlessAPIClient.taskIdFromUploadResponse(Data(#"{"task_id":"task-obj-999"}"#.utf8)),
            "task-obj-999"
        )
        XCTAssertEqual(mimeTypeForFileExtension("pdf"), "application/pdf")
        XCTAssertEqual(mimeTypeForFileExtension(".JPEG"), "image/jpeg")
        XCTAssertEqual(mimeTypeForFileExtension("unknownext"), "application/octet-stream")
    }

    // MARK: - Notes POST & DELETE

    func testNotesAddAndDelete() {
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/7/notes/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["note"] as? String, "Bitte prüfen")
            return jsonResponse(for: request, body: #"[{"id":99,"note":"Bitte prüfen","created":"2026-12-22T10:00:00Z"}]"#)
        }

        let addExp = expectation(description: "POST note")
        client.addDocumentNote(documentId: 7, note: "Bitte prüfen") { result in
            if case .success(let notes) = result {
                XCTAssertEqual(notes.count, 1)
                XCTAssertEqual(notes.first?.id, 99)
            } else {
                XCTFail("Add note failed: \(result)")
            }
            addExp.fulfill()
        }
        wait(for: [addExp], timeout: 2.0)

        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/7/notes/")
            XCTAssertEqual(request.url?.query, "id=99")
            return jsonResponse(for: request, body: "[]")
        }

        let delExp = expectation(description: "DELETE note")
        client.deleteDocumentNote(documentId: 7, noteId: 99) { result in
            if case .success(let notes) = result {
                XCTAssertTrue(notes.isEmpty)
            } else {
                XCTFail("Delete note failed: \(result)")
            }
            delExp.fulfill()
        }
        wait(for: [delExp], timeout: 2.0)
    }

    // MARK: - Versions (upload, rename, delete, merge_as_versions)

    func testVersionsUploadRenameDeleteAndMergeAsVersions() {
        // 1. uploadDocumentVersion
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/10/update_version/")
            let bodyString = String(data: CountingMockURLProtocol.bodyData(from: request), encoding: .utf8) ?? ""
            XCTAssertTrue(bodyString.contains("name=\"version_label\"\r\n\r\nNachtrag v2\r\n"))
            XCTAssertTrue(bodyString.contains("filename=\"v2.pdf\""))
            return jsonResponse(for: request, body: #""version-task-1""#)
        }
        let upExp = expectation(description: "Upload version")
        client.uploadDocumentVersion(
            documentId: 10,
            fileData: Data("PDF".utf8),
            fileName: "v2.pdf",
            versionLabel: "Nachtrag v2"
        ) { result in
            if case .success(let tid) = result {
                XCTAssertEqual(tid, "version-task-1")
            } else {
                XCTFail("Upload version failed: \(result)")
            }
            upExp.fulfill()
        }
        wait(for: [upExp], timeout: 2.0)

        // 2. renameDocumentVersion (including nil -> JSON null)
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "PATCH")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/10/versions/22/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertTrue(body["version_label"] is NSNull)
            return jsonResponse(for: request, body: #"{"id":22,"version_label":null,"is_root":false}"#)
        }
        let renExp = expectation(description: "Rename version")
        client.renameDocumentVersion(rootDocumentId: 10, versionId: 22, versionLabel: nil) { result in
            if case .success(let info) = result {
                XCTAssertEqual(info.id, 22)
                XCTAssertNil(info.versionLabel)
            } else {
                XCTFail("Rename version failed: \(result)")
            }
            renExp.fulfill()
        }
        wait(for: [renExp], timeout: 2.0)

        // 3. deleteDocumentVersion
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/10/versions/22/")
            return jsonResponse(for: request, body: #"{"result":"OK","current_version_id":10}"#)
        }
        let delExp = expectation(description: "Delete version")
        client.deleteDocumentVersion(rootDocumentId: 10, versionId: 22) { result in
            if case .success(let resp) = result {
                XCTAssertEqual(resp.currentVersionId, 10)
            } else {
                XCTFail("Delete version failed: \(result)")
            }
            delExp.fulfill()
        }
        wait(for: [delExp], timeout: 2.0)

        // 4. mergeDocumentsAsVersions
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/merge_as_versions/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["documents"] as? [Int], [10, 11])
            XCTAssertEqual(body["root_document_id"] as? Int, 10)
            XCTAssertEqual(body["version_label"] as? String, "Korrektur")
            XCTAssertEqual(body["from_webui"] as? Bool, true)
            return jsonResponse(for: request, body: #"{"result":"OK","task_id":"merge-ver-1"}"#)
        }
        let mExp = expectation(description: "Merge as versions")
        client.mergeDocumentsAsVersions(ids: [10, 11], rootDocumentId: 10, versionLabel: "Korrektur") { result in
            if case .success(let resp) = result {
                XCTAssertEqual(resp.taskId, "merge-ver-1")
            } else {
                XCTFail("Merge as versions failed: \(result)")
            }
            mExp.fulfill()
        }
        wait(for: [mExp], timeout: 2.0)
    }

    // MARK: - Bulk Operations & Selection Data

    func testBulkEditDeleteRotateReprocessMergeAndSelectionData() {
        // bulkEdit
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/bulk_edit/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["documents"] as? [Int], [1, 2])
            XCTAssertEqual(body["method"] as? String, "modify_tags")
            XCTAssertEqual(body["from_webui"] as? Bool, true)
            return jsonResponse(for: request, body: #"{"result":"OK","task_id":"bulk-1"}"#)
        }
        let editExp = expectation(description: "bulkEdit")
        client.bulkEdit(
            documentIds: [1, 2],
            method: .modifyTags,
            parameters: ["add_tags": .array([.int(3)]), "remove_tags": .array([.int(1)])]
        ) { result in
            if case .success(let resp) = result {
                XCTAssertEqual(resp.taskId, "bulk-1")
            } else {
                XCTFail("bulkEdit failed: \(result)")
            }
            editExp.fulfill()
        }
        wait(for: [editExp], timeout: 2.0)

        // bulkDelete
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/delete/")
            return jsonResponse(for: request, body: #"{"result":"OK"}"#)
        }
        let delExp = expectation(description: "bulkDelete")
        client.bulkDelete(documentIds: [1, 2]) { result in
            if case .failure(let err) = result { XCTFail("bulkDelete failed: \(err)") }
            delExp.fulfill()
        }
        wait(for: [delExp], timeout: 2.0)

        // bulkRotate
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/rotate/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["degrees"] as? Int, 90)
            XCTAssertEqual(body["source_mode"] as? String, "latest_version")
            return jsonResponse(for: request, body: #"{"result":"OK","task_id":"rot-1"}"#)
        }
        let rotExp = expectation(description: "bulkRotate")
        client.bulkRotate(documentIds: [1], degrees: 90) { result in
            if case .failure(let err) = result { XCTFail("bulkRotate failed: \(err)") }
            rotExp.fulfill()
        }
        wait(for: [rotExp], timeout: 2.0)

        // bulkReprocess
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/reprocess/")
            return jsonResponse(for: request, body: #"{"result":"OK"}"#)
        }
        let repExp = expectation(description: "bulkReprocess")
        client.bulkReprocess(documentIds: [1]) { result in
            if case .failure(let err) = result { XCTFail("bulkReprocess failed: \(err)") }
            repExp.fulfill()
        }
        wait(for: [repExp], timeout: 2.0)

        // bulkMerge
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/merge/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["documents"] as? [Int], [1, 2])
            XCTAssertEqual(body["metadata_document_id"] as? Int, 1)
            XCTAssertEqual(body["delete_originals"] as? Bool, true)
            return jsonResponse(for: request, body: #"{"result":"OK","task_id":"merge-1"}"#)
        }
        let mergeExp = expectation(description: "bulkMerge")
        client.bulkMerge(
            documentIds: [1, 2],
            request: MergeDocumentsRequest(metadataDocumentId: 1, deleteOriginals: true)
        ) { result in
            if case .failure(let err) = result { XCTFail("bulkMerge failed: \(err)") }
            mergeExp.fulfill()
        }
        wait(for: [mergeExp], timeout: 2.0)

        // selection_data
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/documents/selection_data/")
            return jsonResponse(
                for: request,
                body: #"{"selected_storage_paths":[{"id":1,"document_count":2}],"selected_correspondents":[],"selected_tags":[{"id":2,"document_count":1}],"selected_document_types":[],"selected_custom_fields":[]}"#
            )
        }
        let selExp = expectation(description: "selectionData")
        client.fetchSelectionData(documentIds: [1, 2]) { result in
            if case .success(let data) = result {
                XCTAssertEqual(data.selectedStoragePaths.first?.id, 1)
                XCTAssertEqual(data.selectedTags.first?.documentCount, 1)
            } else {
                XCTFail("selectionData failed: \(result)")
            }
            selExp.fulfill()
        }
        wait(for: [selExp], timeout: 2.0)
    }

    // MARK: - Trash, Taxonomies, Saved Views, Tasks, Search, Share Links

    func testTrashRestoreAndEmpty() {
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/trash/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["action"] as? String, "restore")
            XCTAssertEqual(body["documents"] as? [Int], [1091])
            return jsonResponse(for: request, body: #"{"result":"OK","doc_ids":[1091]}"#)
        }
        let restExp = expectation(description: "restore trash")
        client.restoreFromTrash(documentIds: [1091]) { result in
            if case .success(let resp) = result {
                XCTAssertEqual(resp.docIds, [1091])
            } else {
                XCTFail("restore failed: \(result)")
            }
            restExp.fulfill()
        }
        wait(for: [restExp], timeout: 2.0)

        CountingMockURLProtocol.handler = { [self] request in
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["action"] as? String, "empty")
            XCTAssertNil(body["documents"], "Emptying whole trash must omit documents key")
            return jsonResponse(for: request, body: #"{"result":"OK"}"#)
        }
        let emptyExp = expectation(description: "empty all trash")
        client.emptyTrash(documentIds: nil) { result in
            if case .failure(let err) = result { XCTFail("empty trash failed: \(err)") }
            emptyExp.fulfill()
        }
        wait(for: [emptyExp], timeout: 2.0)
    }

    func testTaxonomiesAndSavedViewsCRUD() {
        // Create Tag
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/tags/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["name"] as? String, "Archiv")
            XCTAssertEqual(body["color"] as? String, "#123456")
            return jsonResponse(for: request, statusCode: 201, body: ##"{"id":12,"name":"Archiv","color":"#123456"}"##)
        }
        let tagExp = expectation(description: "create tag")
        client.createTag(TaxonomyPayload(name: "Archiv", color: "#123456")) { result in
            if case .success(let tag) = result {
                XCTAssertEqual(tag.id, 12)
                XCTAssertEqual(tag.name, "Archiv")
            } else {
                XCTFail("createTag failed: \(result)")
            }
            tagExp.fulfill()
        }
        wait(for: [tagExp], timeout: 2.0)

        // Update StoragePath
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "PATCH")
            XCTAssertEqual(request.url?.rawPath, "/api/storage_paths/3/")
            return jsonResponse(for: request, body: #"{"id":3,"name":"Steuern","path":"Steuern/{{ title }}"}"#)
        }
        let spExp = expectation(description: "update storage path")
        client.updateStoragePath(id: 3, TaxonomyPayload(name: "Steuern", path: "Steuern/{{ title }}")) { result in
            if case .success(let sp) = result {
                XCTAssertEqual(sp.path, "Steuern/{{ title }}")
            } else {
                XCTFail("updateStoragePath failed: \(result)")
            }
            spExp.fulfill()
        }
        wait(for: [spExp], timeout: 2.0)

        // Create CustomField
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/custom_fields/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["data_type"] as? String, "monetary")
            return jsonResponse(for: request, statusCode: 201, body: #"{"id":9,"name":"Betrag","data_type":"monetary"}"#)
        }
        let cfExp = expectation(description: "create custom field")
        client.createCustomField(TaxonomyPayload(name: "Betrag", dataType: .monetary)) { result in
            if case .success(let cf) = result {
                XCTAssertEqual(cf.dataType, .monetary)
            } else {
                XCTFail("createCustomField failed: \(result)")
            }
            cfExp.fulfill()
        }
        wait(for: [cfExp], timeout: 2.0)

        // SavedView Create + Update + Delete
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/saved_views/")
            return jsonResponse(
                for: request,
                statusCode: 201,
                body: #"{"id":77,"name":"Offene Rechnungen","icon":null,"sort_field":"created","sort_reverse":true,"filter_rules":[{"rule_type":6,"value":"2"}],"page_size":null,"display_mode":null,"display_fields":null,"owner":3,"user_can_change":true}"#
            )
        }
        let svExp = expectation(description: "create saved view")
        client.createSavedView(SavedViewPayload(
            name: "Offene Rechnungen",
            showOnDashboard: true,
            showInSidebar: true,
            sortField: .value("created"),
            sortReverse: true,
            filterRules: [FilterRule(ruleType: FilterRuleID.hasTagsAll, value: "2")]
        )) { result in
            if case .success(let view) = result {
                XCTAssertEqual(view.id, 77)
                XCTAssertEqual(view.filterRules.count, 1)
            } else {
                XCTFail("createSavedView failed: \(result)")
            }
            svExp.fulfill()
        }
        wait(for: [svExp], timeout: 2.0)
    }

    func testTasksSearchAndShareLinksEndpoints() {
        // Task status_counts
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/tasks/status_counts/")
            // What was marked as read must not keep the red number alive.
            XCTAssertEqual(request.url?.query, "acknowledged=false")
            return jsonResponse(for: request, body: #"{"all":10,"needs_attention":1,"in_progress":2,"completed":7}"#)
        }
        let countsExp = expectation(description: "task status_counts")
        client.fetchTaskStatusCounts { result in
            if case .success(let counts) = result {
                XCTAssertEqual(counts.needsAttention, 1)
                XCTAssertEqual(counts.inProgress, 2)
            } else {
                XCTFail("statusCounts failed: \(result)")
            }
            countsExp.fulfill()
        }
        wait(for: [countsExp], timeout: 2.0)

        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertNil(request.url?.query)
            return jsonResponse(for: request, body: #"{"all":10,"needs_attention":1,"in_progress":2,"completed":7}"#)
        }
        let allCountsExp = expectation(description: "task status_counts with the read ones")
        client.fetchTaskStatusCounts(includingAcknowledged: true) { _ in allCountsExp.fulfill() }
        wait(for: [allCountsExp], timeout: 2.0)

        // Acknowledge tasks
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/tasks/acknowledge/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["tasks"] as? [Int], [501, 503])
            return jsonResponse(for: request, body: #"{"result":2}"#)
        }
        let ackExp = expectation(description: "acknowledge tasks")
        client.acknowledgeTasks(ids: [501, 503]) { result in
            if case .success(let resp) = result {
                XCTAssertEqual(resp.result, 2)
            } else {
                XCTFail("acknowledgeTasks failed: \(result)")
            }
            ackExp.fulfill()
        }
        wait(for: [ackExp], timeout: 2.0)

        // Global search & autocomplete
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/search/autocomplete/")
            return jsonResponse(for: request, body: #"["Stadtwerke","Strom"]"#)
        }
        let autoExp = expectation(description: "autocomplete")
        client.searchAutocomplete(term: "St") { result in
            if case .success(let terms) = result {
                XCTAssertEqual(terms, ["Stadtwerke", "Strom"])
            } else {
                XCTFail("autocomplete failed: \(result)")
            }
            autoExp.fulfill()
        }
        wait(for: [autoExp], timeout: 2.0)

        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/search/")
            XCTAssertTrue(request.url?.query?.contains("query=Strom") == true)
            return jsonResponse(
                for: request,
                body: #"{"total":2,"documents":[{"id":1,"title":"Strom"}],"saved_views":[],"tags":[{"id":3,"name":"Strom"}],"correspondents":[],"document_types":[],"storage_paths":[],"custom_fields":[]}"#
            )
        }
        let searchExp = expectation(description: "global search")
        client.globalSearch(query: "Strom", dbOnly: true) { result in
            if case .success(let res) = result {
                XCTAssertEqual(res.total, 2)
                XCTAssertEqual(res.documents.count, 1)
                XCTAssertEqual(res.tags.count, 1)
            } else {
                XCTFail("globalSearch failed: \(result)")
            }
            searchExp.fulfill()
        }
        wait(for: [searchExp], timeout: 2.0)

        // ShareLinks GET / POST / DELETE
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.rawPath, "/api/documents/42/share_links/")
            return jsonResponse(
                for: request,
                body: #"[{"id":5,"created":"2026-12-20T10:00:00Z","expiration":null,"slug":"abc123","document":42,"file_version":"archive"}]"#
            )
        }
        let slGetExp = expectation(description: "get share links")
        client.fetchDocumentShareLinks(documentId: 42) { result in
            if case .success(let links) = result {
                XCTAssertEqual(links.first?.slug, "abc123")
                XCTAssertEqual(links.first?.fileVersion, .archive)
            } else {
                XCTFail("fetchDocumentShareLinks failed: \(result)")
            }
            slGetExp.fulfill()
        }
        wait(for: [slGetExp], timeout: 2.0)

        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.rawPath, "/api/share_links/")
            let body = decodeJSONDict(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertEqual(body["document"] as? Int, 42)
            XCTAssertEqual(body["file_version"] as? String, "original")
            return jsonResponse(
                for: request,
                statusCode: 201,
                body: #"{"id":6,"created":"2026-12-22T10:00:00Z","expiration":"2026-12-29T10:00:00Z","slug":"xyz789","document":42,"file_version":"original"}"#
            )
        }
        let slPostExp = expectation(description: "create share link")
        client.createShareLink(documentId: 42, fileVersion: .original, expiration: Date()) { result in
            if case .success(let link) = result {
                XCTAssertEqual(link.id, 6)
                XCTAssertEqual(link.fileVersion, .original)
            } else {
                XCTFail("createShareLink failed: \(result)")
            }
            slPostExp.fulfill()
        }
        wait(for: [slPostExp], timeout: 2.0)

        CountingMockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.rawPath, "/api/share_links/6/")
            let resp = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }
        let slDelExp = expectation(description: "delete share link")
        client.deleteShareLink(id: 6) { result in
            if case .failure(let err) = result { XCTFail("deleteShareLink failed: \(err)") }
            slDelExp.fulfill()
        }
        wait(for: [slDelExp], timeout: 2.0)
    }

    // MARK: - DemoStore Local Write Simulation

    func testDemoStoreMutationsAndAdvancedFiltering() {
        let store = DemoStore()
        let initialDocCount = store.documents.count
        XCTAssertGreaterThanOrEqual(initialDocCount, 12)
        XCTAssertFalse(store.storagePaths.isEmpty)
        XCTAssertFalse(store.customFields.isEmpty)
        XCTAssertFalse(store.trashedDocuments.isEmpty)
        XCTAssertFalse(store.shareLinks.isEmpty)
        XCTAssertGreaterThanOrEqual(store.versions(for: 1001).count, 2)

        // Patch document (including clearing correspondent to null & removing inbox tag)
        let patched = store.patchDocument(
            id: 1001,
            patch: DocumentPatch(
                title: .value("Geänderter Titel"),
                correspondent: .null,
                removeInboxTags: .value(true)
            )
        )
        XCTAssertEqual(patched?.title, "Geänderter Titel")
        XCTAssertNil(patched?.correspondent)
        XCTAssertFalse((patched?.tags ?? []).contains(store.inboxTagID))
        XCTAssertFalse(store.history(for: 1001).isEmpty)

        // Notes
        let notesAfterAdd = store.addNote(documentId: 1001, note: "Demo-Notiz")
        XCTAssertTrue(notesAfterAdd.contains(where: { $0.note == "Demo-Notiz" }))
        if let addedId = notesAfterAdd.last?.id {
            let notesAfterDel = store.deleteNote(documentId: 1001, noteId: addedId)
            XCTAssertFalse(notesAfterDel.contains(where: { $0.id == addedId }))
        }

        // Upload & Next ASN
        let nextASN = store.nextASN()
        let uploaded = store.uploadDocument(
            fileName: "Quittung_Demo.pdf",
            fields: PostDocumentFields(title: "Neue Quittung", tags: [2], archiveSerialNumber: nextASN)
        )
        XCTAssertEqual(store.documents.count, initialDocCount + 1)
        XCTAssertEqual(uploaded.task.status, .success)
        XCTAssertEqual(store.nextASN(), nextASN + 1)

        // Versions: add, rename, delete
        let addedVersion = store.addVersion(documentId: 1001, versionLabel: "v3")
        XCTAssertNotNil(addedVersion)
        if let vid = addedVersion?.id {
            let renamed = store.renameVersion(rootDocumentId: 1001, versionId: vid, versionLabel: "v3 final")
            XCTAssertEqual(renamed?.versionLabel, "v3 final")
            let delResp = store.deleteVersion(rootDocumentId: 1001, versionId: vid)
            XCTAssertNotNil(delResp)
        }

        // Bulk edit
        _ = store.bulkEdit(documentIds: [1002], method: .addTag, parameters: ["tag": .int(4)])
        XCTAssertTrue((store.document(id: 1002)?.tags ?? []).contains(4))

        // Move to trash & restore & empty
        XCTAssertTrue(store.moveToTrash(documentId: uploaded.document.id))
        XCTAssertNil(store.document(id: uploaded.document.id))
        let restored = store.restoreFromTrash(documentIds: [uploaded.document.id])
        XCTAssertEqual(restored.docIds, [uploaded.document.id])
        XCTAssertNotNil(store.document(id: uploaded.document.id))

        let trashBeforeEmpty = store.trashedDocuments.count
        XCTAssertGreaterThan(trashBeforeEmpty, 0)
        _ = store.emptyTrash(documentIds: nil)
        XCTAssertTrue(store.trashedDocuments.isEmpty)

        // Taxonomies CRUD
        let newTag = store.createTag(TaxonomyPayload(name: "TestTag", color: "#00ff00"))
        XCTAssertEqual(store.updateTag(id: newTag.id, TaxonomyPayload(name: "TestTag2"))?.name, "TestTag2")
        XCTAssertTrue(store.deleteTag(id: newTag.id))

        let newPath = store.createStoragePath(TaxonomyPayload(name: "TestPfad", path: "Test/{{ title }}"))
        XCTAssertTrue(store.deleteStoragePath(id: newPath.id))

        // Saved Views & Share Links CRUD
        let newView = store.createSavedView(SavedViewPayload(name: "Meine Ansicht"))
        XCTAssertEqual(store.updateSavedView(id: newView.id, SavedViewPayload(name: "Umbenannt"))?.name, "Umbenannt")
        XCTAssertTrue(store.deleteSavedView(id: newView.id))

        let newLink = store.createShareLink(documentId: 1001, fileVersion: .original)
        XCTAssertTrue(store.shareLinks(for: 1001).contains(where: { $0.id == newLink.id }))
        XCTAssertTrue(store.deleteShareLink(id: newLink.id))

        // Tasks acknowledge
        let ackCount = store.acknowledgeAllTasks()
        XCTAssertGreaterThan(ackCount, 0)
        XCTAssertEqual(store.taskStatusCounts().needsAttention, 0)

        // Global search & Autocomplete
        let search = store.globalSearch(query: "Steuer")
        XCTAssertGreaterThan(search.total, 0)
        XCTAssertFalse(store.searchAutocomplete(term: "St").isEmpty)

        // AdvancedFilterState filtering
        let adv = AdvancedFilterState(
            tagsAll: [2],
            tagsNone: [6],
            storagePathIds: [1],
            asnGt: 400,
            customFieldIds: [2]
        )
        let filtered = store.filterDocuments(advancedFilter: adv)
        XCTAssertFalse(filtered.isEmpty)
        for doc in filtered {
            XCTAssertTrue((doc.tags ?? []).contains(2))
            XCTAssertFalse((doc.tags ?? []).contains(6))
            XCTAssertEqual(doc.storagePath, 1)
            XCTAssertGreaterThan(doc.archiveSerialNumber ?? 0, 400)
            XCTAssertTrue((doc.customFields ?? []).contains(where: { $0.field == 2 }))
        }
    }
}

private extension URL {
    var rawPath: String {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.path ?? path
    }
}
