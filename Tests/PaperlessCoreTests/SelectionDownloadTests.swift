import XCTest
@testable import PaperlessCore

final class SelectionDownloadTests: XCTestCase {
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

    private func put(_ text: String, _ name: String) throws -> URL {
        let file = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func text(_ name: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() }

    // MARK: - Names

    func testNoNameIsUsedTwice() {
        var names = FreeFileNames(taken: ["Rechnung.pdf", "rechnung 2.PDF"])
        XCTAssertEqual(names.take("Rechnung.pdf"), "Rechnung 3.pdf", "Groß und klein ist für die meisten Platten dasselbe.")
        XCTAssertEqual(names.take("Rechnung.pdf"), "Rechnung 4.pdf")
        XCTAssertEqual(names.take("Vertrag.pdf"), "Vertrag.pdf")
        XCTAssertEqual(names.take("VERTRAG.pdf"), "VERTRAG 2.pdf")
        XCTAssertEqual(names.take("Ohne Endung"), "Ohne Endung")
        XCTAssertEqual(names.take("Ohne Endung"), "Ohne Endung 2")
    }

    func testBothWaysToWriteAnUmlautAreTheSameName() {
        var names = FreeFileNames(taken: ["Übung.pdf".decomposedStringWithCanonicalMapping])
        XCTAssertEqual(names.take("Übung.pdf"), "Übung 2.pdf")
    }

    func testFilesInAFolderAreNeverReplaced() throws {
        _ = try put("alt", "Rechnung.pdf")
        let new = try put("neu", "quelle.bin")
        // The list of names is older than the file.
        var names = FreeFileNames()
        let saved = try FileReplacement.add(new, named: "Rechnung.pdf", to: root, names: &names)
        XCTAssertEqual(saved.lastPathComponent, "Rechnung 2.pdf")
        XCTAssertEqual(text("Rechnung.pdf"), "alt")
        XCTAssertEqual(text("Rechnung 2.pdf"), "neu")
        XCTAssertEqual(try self.names(), ["Rechnung 2.pdf", "Rechnung.pdf", "quelle.bin"], "Nichts Halbes bleibt liegen.")
    }

    func testATemporaryFileIsMovedAndGoneInAnyCase() throws {
        let file = try put("neu", "temp.bin")
        var names = FreeFileNames()
        try FileReplacement.add(file, named: "a.pdf", to: root, names: &names, isTemporary: true)
        XCTAssertEqual(try self.names(), ["a.pdf"])

        let other = try put("neu", "temp.bin")
        let missing = root.appendingPathComponent("gibt es nicht")
        XCTAssertThrowsError(try FileReplacement.add(other, named: "b.pdf", to: missing, names: &names, isTemporary: true))
        XCTAssertEqual(try self.names(), ["a.pdf"])
    }

    func testFilesOfADocument() {
        let scan = PaperlessDocument(id: 1, title: "Brief", originalFileName: "scan.jpg", archivedFileName: "brief.pdf")
        XCTAssertEqual(DownloadContent.archive.files(of: scan), [DownloadFile(isOriginal: false, name: "brief.pdf")])
        XCTAssertEqual(DownloadContent.originals.files(of: scan), [DownloadFile(isOriginal: true, name: "scan.jpg")])
        XCTAssertEqual(DownloadContent.both.files(of: scan).map { $0.name }, ["brief.pdf", "scan (Original).jpg"])
        let plain = PaperlessDocument(id: 2, title: "Notiz", originalFileName: "notiz.txt")
        XCTAssertEqual(DownloadContent.both.files(of: plain), [DownloadFile(isOriginal: true, name: "notiz.txt")])
    }

    // MARK: - Texts

    func testProgressIsToldInWords() {
        XCTAssertEqual(SelectionDownloadText.receiving(DownloadProgress(bytesReceived: 3_400_000, bytesExpected: 12_000_000)), "3,4 MB von 12,0 MB")
        XCTAssertEqual(SelectionDownloadText.receiving(DownloadProgress(bytesReceived: 999_600, bytesExpected: -1)), "1,0 MB geladen")
        XCTAssertEqual(SelectionDownloadText.size(0), "0 KB")
        XCTAssertEqual(SelectionDownloadText.size(123_456_789), "123 MB")
        XCTAssertNil(DownloadProgress(bytesReceived: 5, bytesExpected: -1).fraction)
        XCTAssertEqual(DownloadProgress(bytesReceived: 5, bytesExpected: 10).fraction, 0.5)
        XCTAssertEqual(DownloadProgress(bytesReceived: 15, bytesExpected: 10).fraction, 1)
    }

    func testResultTellsWhatIsMissing() {
        XCTAssertEqual(SelectionDownloadResult(savedCount: 1).message, "1 Dokument gesichert.")
        XCTAssertTrue(SelectionDownloadResult(savedCount: 3).isComplete)
        let partly = SelectionDownloadResult(savedCount: 2, leftOutCount: 1, failures: ["A", "B", "C", "D"])
        XCTAssertFalse(partly.isComplete)
        XCTAssertEqual(
            partly.message,
            "2 Dokumente gesichert. 1 Dokument fehlt: Es ist gelöscht, oder du darfst es nicht mehr ansehen. "
                + "Nicht geladen: „A“, „B“, „C“ und 1 weitere."
        )
        XCTAssertEqual(
            SelectionDownloadResult(savedCount: 2, isCancelled: true).message, "Abgebrochen. Vorher wurden 2 Dokumente gesichert."
        )
        XCTAssertEqual(SelectionDownloadResult(isCancelled: true).message, "Abgebrochen. Es wurde nichts gesichert.")
    }

    // MARK: - Server

    func testAsksForAllDocumentsAtOnce() throws {
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        var sent: URLRequest?
        CountingMockURLProtocol.handler = { request in
            sent = request
            return (HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: [:])!, Data())
        }
        let session = PaperlessSession(serverURL: "https://mock.paperless.invalid/", token: "unit-test-token")
        let client = PaperlessAPIClient(urlSession: URLSession(configuration: config), sessionProvider: { session })
        let done = expectation(description: "download")
        client.downloadDocuments(
            documentIds: [4, 9], content: .both, destinationURL: root.appendingPathComponent("Auswahl.zip")
        ) { result in
            if case .failure(.http(status: 403, message: _)) = result {} else { XCTFail("\(result)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(try names(), [])

        let request = try XCTUnwrap(sent)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://mock.paperless.invalid/api/documents/bulk_download/")
        XCTAssertGreaterThan(request.timeoutInterval, 600, "Der Server packt erst alles, bevor er antwortet.")
        let body = try JSONSerialization.jsonObject(with: CountingMockURLProtocol.bodyData(from: request)) as? [String: Any]
        XCTAssertEqual(body?["documents"] as? [Int], [4, 9])
        XCTAssertEqual(body?["content"] as? String, "both")
    }

    func testNothingButAZipFileIsSaved() throws {
        let target = root.appendingPathComponent("Auswahl.zip")
        func take(_ bytes: [UInt8], status: Int = 200) throws -> Bool {
            let loaded = root.appendingPathComponent("geladen")
            try Data(bytes).write(to: loaded)
            let answer = HTTPURLResponse(
                url: URL(string: "https://mock.paperless.invalid")!, statusCode: status, httpVersion: nil, headerFields: nil
            )!
            if case .success = PaperlessAPIClient.takeZipFile(loaded, answer: answer, to: target) { return true }
            return false
        }
        XCTAssertFalse(try take(Array("<html>Anmeldung</html>".utf8)))
        XCTAssertFalse(try take([]))
        XCTAssertFalse(try take([0x50, 0x4B, 0x03, 0x04], status: 403))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(try take([0x50, 0x4B, 0x03, 0x04, 1, 2]))
        XCTAssertEqual(try Data(contentsOf: target).count, 6)
    }

    func testProgressArrivesWithTheFirstBytes() {
        var seen: [DownloadProgress] = [], begun = 0
        let running = RunningDownload(
            take: { _, _ in .success(.unchanged) }, onAnswer: { begun += 1 }, onProgress: { seen.append($0) }, completion: { _ in }
        )
        running.receive(5, of: 10)
        running.receive(10, of: -1)
        XCTAssertEqual(begun, 1)
        XCTAssertEqual(seen, [DownloadProgress(bytesReceived: 5, bytesExpected: 10), DownloadProgress(bytesReceived: 10, bytesExpected: nil)])
    }
}
