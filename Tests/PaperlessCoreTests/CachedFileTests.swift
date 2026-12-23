import Foundation
import XCTest
@testable import PaperlessCore

final class CachedFileTests: XCTestCase {
    private var root = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("paperless-mac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func put(_ text: String, _ folder: String, _ name: String = "Datei.pdf", tag: String? = nil) throws -> URL {
        let directory = root.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        ContentTag.write(tag, for: file)
        return file
    }

    private func text(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    // MARK: - Key of a preview (D9)

    func testPreviewStaysValidUntilTheFileChanges() {
        func document(modified: String, _ checksums: String...) -> PaperlessDocument {
            PaperlessDocument(id: 1, modified: modified, versions: checksums.enumerated().map {
                DocumentVersionInfo(id: 10 - $0.offset, checksum: $0.element)
            })
        }
        let before = document(modified: "2026-01-01", "a")
        XCTAssertEqual(before.thumbnailCacheKey, document(modified: "2026-02-02", "a").thumbnailCacheKey)
        XCTAssertNotEqual(before.thumbnailCacheKey, document(modified: "2026-02-02", "b", "a").thumbnailCacheKey)
        XCTAssertEqual(document(modified: "2026-02-02").thumbnailCacheKey, "2026-02-02")
    }

    func testPicturesOfADocumentAreFoundByName() {
        let name = CacheKey.thumbnail(server: "ab12", documentId: 7, version: "x") + ".bin"
        XCTAssertEqual(CacheKey.documentID(ofThumbnail: name, server: "ab12"), 7)
        XCTAssertNil(CacheKey.documentID(ofThumbnail: name, server: "demo"))
        XCTAssertNil(CacheKey.documentID(ofThumbnail: ".DS_Store", server: "ab12"))
    }

    // MARK: - Tag of a file

    func testKnownFileIsTheSameOrOneOfTheSameVariant() throws {
        let target = root.appendingPathComponent("12_new").appendingPathComponent("Neuer Titel.pdf")
        XCTAssertNil(ContentTag.known(for: target, in: root))

        _ = try put("Original", "12_orig_old", tag: "\"o\"")
        _ = try put("Version", "12_v3_old", tag: "\"v\"")
        _ = try put("Fremd", "112_old", tag: "\"f\"")
        _ = try put("Ohne", "12_untagged")
        XCTAssertNil(ContentTag.known(for: target, in: root))

        let old = try put("Alt", "12_old", "Alter Titel.pdf", tag: "\"a\"")
        XCTAssertEqual(ContentTag.known(for: target, in: root)?.file.lastPathComponent, "Alter Titel.pdf")
        XCTAssertEqual(ContentTag.known(for: target, in: root)?.tag, "\"a\"")

        _ = try put("Neu", "12_new", "Neuer Titel.pdf", tag: "\"n\"")
        XCTAssertEqual(ContentTag.known(for: target, in: root)?.tag, "\"n\"")
        ContentTag.write(nil, for: old)
        XCTAssertNil(ContentTag.read(for: old), "Eine Datei ohne Kennung behält keine alte.")
    }

    // MARK: - Asking the server

    private func download(
        knownTag: String?, status: Int, tag: String?, body: String
    ) -> (request: URLRequest?, result: Result<PaperlessAPIClient.Download, PaperlessAPIError>?, file: URL) {
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        let client = PaperlessAPIClient(
            urlSession: URLSession(configuration: config),
            sessionProvider: { PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "unit-test-token") }
        )
        var asked: URLRequest?
        CountingMockURLProtocol.handler = { request in
            asked = request
            let fields = tag.map { ["ETag": $0] }
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: fields)!, Data(body.utf8))
        }
        let file = root.appendingPathComponent("5_key").appendingPathComponent("Datei.pdf")
        var result: Result<PaperlessAPIClient.Download, PaperlessAPIError>?
        let done = expectation(description: "download")
        client.downloadDocument(documentId: 5, versionId: 8, knownTag: knownTag, destinationURL: file) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return (asked, result, file)
    }

    /// `condition(etag_func=preview_etag)` in `documents/views.py`: `download` has no tag.
    func testDownloadAsksWhetherTheKnownFileIsStillRight() {
        let first = download(knownTag: nil, status: 404, tag: nil, body: "")
        XCTAssertEqual(first.request?.url?.path.hasPrefix("/api/documents/5/preview"), true)
        XCTAssertEqual(first.request?.url?.query, "version=8")
        XCTAssertNil(first.request?.value(forHTTPHeaderField: "If-None-Match"))

        let again = download(knownTag: "\"abc\"", status: 304, tag: "\"abc\"", body: "")
        XCTAssertEqual(again.request?.value(forHTTPHeaderField: "If-None-Match"), "\"abc\"")
        XCTAssertEqual(again.result, .success(.unchanged))
        XCTAssertNil(text(again.file))
    }

    func testNewTextRecognitionReplacesTheFile() throws {
        func take(_ loaded: URL?, status: Int, knownTag: String?, to file: URL) -> Result<PaperlessAPIClient.Download, PaperlessAPIError> {
            let answer = HTTPURLResponse(
                url: URL(string: "https://mock.paperless.invalid")!, statusCode: status, httpVersion: nil,
                headerFields: ["ETag": "\"new\""]
            )!
            return PaperlessAPIClient.takeDownload(loaded, answer: answer, knownTag: knownTag, to: file)
        }
        let file = try put("Alt", "5_key", tag: "\"abc\"")
        XCTAssertEqual(take(nil, status: 304, knownTag: "\"abc\"", to: file), .success(.unchanged))
        XCTAssertEqual(take(nil, status: 401, knownTag: "\"abc\"", to: file), .failure(.unauthorized))
        XCTAssertEqual(text(file), "Alt")
        XCTAssertEqual(take(try put("Neu", "geladen"), status: 200, knownTag: "\"abc\"", to: file), .success(.loaded(tag: "\"new\"")))
        XCTAssertEqual(text(file), "Neu")

        let fresh = root.appendingPathComponent("6_key").appendingPathComponent("Datei.pdf")
        XCTAssertEqual(take(try put("PDF", "geladen"), status: 200, knownTag: nil, to: fresh), .success(.loaded(tag: "\"new\"")))
        XCTAssertEqual(text(fresh), "PDF")
        if case .failure = take(nil, status: 304, knownTag: nil, to: fresh) {} else { XCTFail("304 ohne Frage ist ein Fehler.") }
    }

    /// Compressing a PDF once more only holds it up. Answers with text still arrive compressed.
    func testFilesAndPicturesAreNotCompressedAgain() throws {
        XCTAssertEqual(
            download(knownTag: nil, status: 404, tag: nil, body: "").request?.value(forHTTPHeaderField: "Accept-Encoding"), "identity"
        )
        let client = PaperlessAPIClient(
            sessionProvider: { PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "unit-test-token") }
        )
        XCTAssertNil(try client.buildURLRequest(path: "/api/documents/").value(forHTTPHeaderField: "Accept-Encoding"))
        XCTAssertEqual(
            try client.buildURLRequest(path: "/api/documents/5/thumb/", accept: PaperlessAPIClient.binaryAcceptHeader)
                .value(forHTTPHeaderField: "Accept-Encoding"),
            "identity"
        )
    }

    // MARK: - The steps of a download

    private func running(_ steps: (RunningDownload) -> Void) -> [String] {
        var log: [String] = []
        steps(RunningDownload(
            take: { file, _ in
                log.append("take \(file?.lastPathComponent ?? "nothing")")
                return file == nil ? .success(.unchanged) : .success(.loaded(tag: "t"))
            },
            onAnswer: { log.append("answer") },
            completion: { log.append("\($0)") }
        ))
        return log
    }

    func testDownloadTellsOnceThatItsAnswerBegins() {
        let file = URL(fileURLWithPath: "/tmp/Datei.pdf")
        let loaded = "success(PaperlessCore.PaperlessAPIClient.Download.loaded(tag: Optional(\"t\")))"
        XCTAssertEqual(running {
            $0.answerBegins()
            $0.answerBegins()
            $0.finish(file: file, answer: nil)
            $0.complete(answer: nil, error: nil)
        }, ["answer", "take Datei.pdf", loaded])
        // A small file is there before anybody hears of its first bytes.
        XCTAssertEqual(running {
            $0.finish(file: file, answer: nil)
            $0.complete(answer: nil, error: nil)
        }, ["take Datei.pdf", "answer", loaded])
    }

    func testDownloadWithoutAFileOrWithAnErrorEndsTheWaitingAsWell() {
        XCTAssertEqual(running { $0.complete(answer: nil, error: nil) }, [
            "answer", "take nothing", "success(PaperlessCore.PaperlessAPIClient.Download.unchanged)"
        ])
        XCTAssertEqual(running {
            $0.answerBegins()
            $0.complete(answer: nil, error: .timeout)
        }, ["answer", "failure(PaperlessCore.PaperlessAPIError.timeout)"])
    }

    func testOnlyAMissingAnswerIsTemporary() {
        XCTAssertTrue(PaperlessAPIError.timeout.isTemporary)
        XCTAssertTrue(PaperlessAPIError.http(status: 502, message: "").isTemporary)
        XCTAssertFalse(PaperlessAPIError.http(status: 404, message: "").isTemporary)
        XCTAssertFalse(PaperlessAPIError.unauthorized.isTemporary)
    }

    // MARK: - Copying over a file (D19)

    func testCopyReplacesAFileOnlyWhenItIsComplete() throws {
        let source = try put("Neu", "quelle"), destination = try put("Alt", "ziel", "Export.pdf")
        try FileReplacement.copy(source, to: destination)
        XCTAssertEqual(text(destination), "Neu")
        XCTAssertEqual(text(source), "Neu")

        XCTAssertThrowsError(try FileReplacement.copy(root.appendingPathComponent("fehlt.pdf"), to: destination))
        XCTAssertEqual(text(destination), "Neu", "Ohne Quelle bleibt die alte Datei.")

        let fresh = destination.deletingLastPathComponent().appendingPathComponent("Neu.pdf")
        try FileReplacement.copy(source, to: fresh)
        XCTAssertEqual(text(fresh), "Neu")
        let left = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        XCTAssertEqual(left.sorted(), ["Export.pdf", "Neu.pdf"], "Nichts Halbfertiges bleibt liegen.")
    }
}
