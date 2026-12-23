import Foundation
import XCTest
@testable import PaperlessCore

/// Findings of the audit of the data layer. These tests describe what the server
/// (`paperless-ngx/src`) expects; those marked "KNOWN BUG" fail until the finding is fixed.
final class AuditServerContractTests: XCTestCase {
    private var urlSession: URLSession!
    private var client: PaperlessAPIClient!

    override func setUp() {
        super.setUp()
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        urlSession = URLSession(configuration: config)
        client = PaperlessAPIClient(
            urlSession: urlSession,
            sessionProvider: { PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "unit-test-token") }
        )
    }

    /// KNOWN BUG D1: `InboxFilter` in `documents/filters.py` compares with "true" and "false". For
    /// every other value, "1" included, it returns all documents.
    func testKnownBugD1InboxFilterIsSentAsTheWordTrue() {
        let on = FilterRules.queryParams(from: [FilterRule(ruleType: FilterRuleID.isInInbox, value: "true")])
        XCTAssertEqual(on["is_in_inbox"], "true")
        let off = FilterRules.queryParams(from: [FilterRule(ruleType: FilterRuleID.isInInbox, value: "false")])
        XCTAssertEqual(off["is_in_inbox"], "false")
    }

    /// KNOWN BUG D6: Django reads "+" in a query string as a space.
    func testKnownBugD6PlusSignInASearchReachesTheServer() {
        var query: String?
        CountingMockURLProtocol.handler = { request in
            query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.percentEncodedQuery
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(#"{"count":0,"next":null,"previous":null,"results":[]}"#.utf8))
        }
        let done = expectation(description: "documents")
        client.fetchDocuments(page: 1, pageSize: 20, extraQuery: ["text": "C++ 1+1"]) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        // What Django makes of the query string.
        let text = query?.split(separator: "&").first { $0.hasPrefix("text=") }.map { String($0.dropFirst(5)) }
        XCTAssertEqual(text?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding, "C++ 1+1")
    }

    /// KNOWN BUG D17: the server names the field `archive_checksum`.
    func testKnownBugD17ArchiveChecksumOfTheMetadataIsRead() throws {
        let json = #"{"original_checksum":"aaa","archive_checksum":"bbb","has_archive_version":true}"#
        let metadata = try JSONDecoder().decode(DocumentMetadata.self, from: Data(json.utf8))
        XCTAssertEqual(metadata.archivedChecksum, "bbb")
    }

    /// KNOWN BUG D17: for Office files the server passes on what Tika returns, without turning it
    /// into text. One entry that is not text must not cost all the others.
    func testKnownBugD17OneOddMetadataEntryDoesNotLoseTheRest() throws {
        let json = #"""
        {"original_checksum":"aaa","original_metadata":[
          {"namespace":"","prefix":"","key":"Author","value":"Anna Beispiel"},
          {"namespace":"","prefix":"","key":"Keywords","value":["eins","zwei"]}
        ]}
        """#
        XCTAssertNoThrow(try JSONDecoder().decode(DocumentMetadata.self, from: Data(json.utf8)))
    }
}
