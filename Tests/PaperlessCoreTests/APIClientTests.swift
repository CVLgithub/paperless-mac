import Foundation
import XCTest
@testable import PaperlessCore

final class APIClientTests: XCTestCase {
    private var urlSession: URLSession!

    override func setUp() {
        super.setUp()
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        urlSession = URLSession(configuration: config)
    }

    func testGetDocumentsSendsVersion10AndAuthHeaders() {
        let session = PaperlessSession(serverURL: "https://mock.paperless.invalid/", token: "unit-test-secret-token")
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })

        CountingMockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json; version=10")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token unit-test-secret-token")
            XCTAssertTrue(request.url?.absoluteString.contains("truncate_content=true") == true)
            XCTAssertTrue(request.url?.absoluteString.contains("ordering=-created") == true)

            let json = """
            {"count":1,"next":null,"previous":null,"results":[{"id":7,"title":"Testrechnung","created":"2026-11-10","page_count":2}]}
            """
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(json.utf8))
        }

        let exp = expectation(description: "Fetch documents")
        client.fetchDocuments(page: 1, pageSize: 20, ordering: "-created") { result in
            switch result {
            case .success(let list):
                XCTAssertEqual(list.count, 1)
                XCTAssertEqual(list.results.first?.id, 7)
                XCTAssertEqual(list.results.first?.displayTitle, "Testrechnung")
            case .failure(let error):
                XCTFail("Unexpected error: \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }

    func testObtainTokenHandlesSuccessAndMFARequired() {
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { nil })

        // 1. MFA required
        CountingMockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://mock.paperless.invalid/api/token/")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json; version=10")

            let body = #"{"non_field_errors":["MFA code is required"]}"#
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 400,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(body.utf8))
        }

        let mfaExp = expectation(description: "MFA required")
        client.obtainToken(serverURL: "https://mock.paperless.invalid", username: "alice", password: "secret") { result in
            if case .failure(let err) = result {
                XCTAssertEqual(err.kind, .mfaRequired)
            } else {
                XCTFail("Expected mfaRequired")
            }
            mfaExp.fulfill()
        }
        wait(for: [mfaExp], timeout: 2.0)

        // 2. Success with TOTP code
        CountingMockURLProtocol.handler = { request in
            let body = #"{"token":"mock-issued-token"}"#
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(body.utf8))
        }

        let okExp = expectation(description: "Token success")
        client.obtainToken(
            serverURL: "https://mock.paperless.invalid",
            username: "alice",
            password: "secret",
            totpCode: "123456"
        ) { result in
            if case .success(let token) = result {
                XCTAssertEqual(token, "mock-issued-token")
            } else {
                XCTFail("Expected success token")
            }
            okExp.fulfill()
        }
        wait(for: [okExp], timeout: 2.0)
    }

    func testUntrustedCertificateMapsToClearGermanTLSMessage() {
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { nil })

        CountingMockURLProtocol.handler = { _ in
            throw NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateHasUnknownRoot, userInfo: nil)
        }

        let exp = expectation(description: "TLS error")
        client.obtainToken(serverURL: "https://paperless.pi", username: "alice", password: "secret") { result in
            if case .failure(let err) = result {
                XCTAssertEqual(err.kind, .tls)
                XCTAssertTrue(err.message.contains("Schlüsselbund"))
                XCTAssertTrue(err.message.contains("paperless.pi"))
            } else {
                XCTFail("Expected TLS error")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }

    func testDocumentGrouperAndFilenameBuilderAndDemoDataset() {
        let now = Date()
        let dataset = DemoDataset.make(referenceDate: now)
        XCTAssertGreaterThanOrEqual(dataset.documents.count, 10)

        let groups = DocumentGrouper.groupByRecency(documents: dataset.documents, sortField: "created", now: now)
        XCTAssertEqual(groups.map { $0.key }, [.today, .week, .older])

        let flat = DocumentGrouper.groupByRecency(documents: dataset.documents, sortField: "title", now: now)
        XCTAssertEqual(flat.count, 1)
        XCTAssertEqual(flat.first?.key, .all)

        let filtered = dataset.filterDocuments(
            searchText: "Strom",
            inboxOnly: false,
            savedView: nil,
            selectedTagIDs: [],
            selectedCorrespondentIDs: [],
            excludedCorrespondentIDs: [],
            selectedDocumentTypeIDs: [],
            excludedDocumentTypeIDs: [],
            sortField: "created",
            sortReverse: true
        )
        XCTAssertFalse(filtered.isEmpty)

        let doc = PaperlessDocument(
            id: 99,
            title: "Rechnung: Strom / Gas 2026?",
            created: "2026-12-01",
            mimeType: "application/pdf",
            originalFileName: nil,
            archivedFileName: nil
        )
        let name = FilenameBuilder.suggestedFilename(for: doc)
        XCTAssertEqual(name, "2026-12-01_Rechnung_ Strom _ Gas 2026_.pdf")
        XCTAssertEqual(FilenameBuilder.utiString(for: "application/pdf"), "com.adobe.pdf")
    }

    func testOriginalVariantKeepsOriginalFileName() {
        let doc = PaperlessDocument(
            id: 7,
            title: "Scan",
            created: "2026-12-01",
            mimeType: "image/png",
            originalFileName: "scan.png",
            archivedFileName: "2026-12-01 Scan.pdf"
        )
        XCTAssertEqual(FilenameBuilder.suggestedFilename(for: doc), "2026-12-01 Scan.pdf")
        XCTAssertEqual(FilenameBuilder.suggestedFilename(for: doc, original: true), "scan.png")
    }
}
