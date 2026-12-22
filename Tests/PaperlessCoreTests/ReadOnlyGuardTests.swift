import Foundation
import XCTest
@testable import PaperlessCore

final class ReadOnlyGuardTests: XCTestCase {
    override func setUp() {
        super.setUp()
        CountingMockURLProtocol.reset()
    }

    func testPolicyAllowsAllGetRequests() {
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "GET", path: "/api/documents/"))
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "get", path: "/api/documents/42/download/"))
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "GET", path: "/api/tags/"))
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "GET", path: "/api/saved_views/"))
    }

    func testPolicyAllowsOnlyPostToApiToken() {
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/token/"))
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/token"))
        XCTAssertTrue(ReadOnlyPolicy.isAllowed(method: "POST", path: "https://example.test/api/token/"))

        XCTAssertFalse(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/documents/post_document/"))
        XCTAssertFalse(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/documents/bulk_edit/"))
        XCTAssertFalse(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/ui_settings/"))
        XCTAssertFalse(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/saved_views/"))
        XCTAssertFalse(ReadOnlyPolicy.isAllowed(method: "POST", path: "/api/token/extra/"))
    }

    func testPolicyBlocksAllMutatingMethods() {
        let blockedMethods = ["PUT", "PATCH", "DELETE", "HEAD"]
        let paths = ["/api/documents/1/", "/api/tags/2/", "/api/saved_views/3/", "/api/token/"]

        for method in blockedMethods {
            for path in paths {
                XCTAssertFalse(
                    ReadOnlyPolicy.isAllowed(method: method, path: path),
                    "Expected \(method) \(path) to be blocked"
                )
            }
        }
    }

    func testAPIClientWithReadOnlyModeBlocksMutatingRequestsBeforeTouchingURLSession() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        let urlSession = URLSession(configuration: config)

        let session = PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "fake-test-token")
        let client = PaperlessAPIClient(urlSession: urlSession, readOnlyMode: true, sessionProvider: { session })

        let forbiddenCalls: [(HTTPMethod, String)] = [
            (.post, "/api/documents/post_document/"),
            (.post, "/api/documents/bulk_edit/"),
            (.patch, "/api/documents/10/"),
            (.put, "/api/documents/10/"),
            (.delete, "/api/documents/10/")
        ]

        for (method, path) in forbiddenCalls {
            let exp = expectation(description: "Block \(method.rawValue) \(path)")
            let task = client.performRawRequest(method: method, path: path) { result in
                if case .failure(let error) = result {
                    XCTAssertEqual(error, .readOnlyViolation(method: method.rawValue, path: path))
                } else {
                    XCTFail("Expected readOnlyViolation for \(method.rawValue) \(path)")
                }
                exp.fulfill()
            }
            XCTAssertNil(task, "Blocked requests must not create a URLSessionTask")
            wait(for: [exp], timeout: 2.0)
        }

        XCTAssertEqual(CountingMockURLProtocol.requestCount, 0, "No network request should ever be issued for blocked methods")
    }

    func testDefaultAPIClientAllowsWriteRequests() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        let urlSession = URLSession(configuration: config)

        let session = PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "fake-test-token")
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })
        XCTAssertFalse(client.readOnlyMode)

        CountingMockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 204,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data())
        }

        let exp = expectation(description: "Default client allows DELETE")
        client.deleteDocument(id: 10) { result in
            if case .failure(let error) = result {
                XCTFail("Expected delete to succeed on writable client, got \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
        XCTAssertEqual(CountingMockURLProtocol.requestCount, 1)
    }
}

final class CountingMockURLProtocol: URLProtocol {
    static var requestCount = 0
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func reset() {
        requestCount = 0
        handler = nil
    }

    static func bodyData(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read > 0 {
                data.append(buffer, count: read)
            } else {
                break
            }
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
