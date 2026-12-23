import Foundation
import XCTest
@testable import PaperlessCore

final class RequestSupportTests: XCTestCase {
    func testOneRequestServesAllWaiters() {
        let bundler = RequestBundler<String, Int>()
        var answers: [Int] = []
        XCTAssertTrue(bundler.join("pdf-1") { answers.append($0) })
        XCTAssertFalse(bundler.join("pdf-1") { answers.append($0 * 10) })
        XCTAssertTrue(bundler.join("pdf-2") { answers.append($0 * 100) })

        bundler.finish("pdf-1", with: 1)
        XCTAssertEqual(answers.sorted(), [1, 10])
        XCTAssertFalse(bundler.isRunning("pdf-1"))
        XCTAssertTrue(bundler.isRunning("pdf-2"))
        XCTAssertTrue(bundler.join("pdf-1") { _ in }, "Danach beginnt ein neuer Download.")
    }

    func testRequestStopsOnlyWhenTheLastWaiterLeaves() {
        let bundler = RequestBundler<String, Int>()
        let first = UUID()
        let second = UUID()
        var answered = false
        bundler.join("pdf", id: first) { _ in answered = true }
        bundler.join("pdf", id: second) { _ in answered = true }
        XCTAssertFalse(bundler.leave("pdf", id: first))
        XCTAssertFalse(bundler.leave("pdf", id: first))
        XCTAssertTrue(bundler.leave("pdf", id: second))
        bundler.finish("pdf", with: 1)
        XCTAssertFalse(answered)
    }

    func testFailureIsForgottenAfterAWhile() {
        let memo = FailureMemo<String>(lifetime: 60, limit: 2)
        let start = Date()
        memo.recordFailure("a", now: start)
        XCTAssertTrue(memo.failedRecently("a", now: start.addingTimeInterval(59)))
        XCTAssertFalse(memo.failedRecently("b", now: start))
        XCTAssertFalse(memo.failedRecently("a", now: start.addingTimeInterval(60)))

        for key in ["a", "b", "c"] { memo.recordFailure(key, now: start) }
        XCTAssertTrue(memo.failedRecently("c", now: start))
        memo.removeAll()
        XCTAssertFalse(memo.failedRecently("c", now: start))
    }

    func testLimiterKeepsOrderAndLimit() {
        let limiter = JobLimiter(limit: 2)
        var started: [Int] = []
        var finish: [Int: () -> Void] = [:]
        for number in 1...4 {
            limiter.add { done in
                started.append(number)
                finish[number] = done
            }
        }
        XCTAssertEqual(started, [1, 2])
        XCTAssertEqual(limiter.waitingCount, 2)
        finish[2]?()
        finish[2]?()
        XCTAssertEqual(started, [1, 2, 3])
        finish[1]?()
        finish[3]?()
        finish[4]?()
        XCTAssertEqual(started, [1, 2, 3, 4])
        XCTAssertEqual(limiter.runningCount, 0)
    }

    func testRefreshRunsOnceMoreAfterCallsInBetween() {
        let gate = RefreshGate()
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.begin())
        XCTAssertFalse(gate.begin())
        XCTAssertTrue(gate.finish())
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.finish())
        XCTAssertTrue(gate.begin())
        gate.reset()
        XCTAssertTrue(gate.begin())
    }

    func testRetryWaitsLongerEveryTime() {
        var delay = RetryDelay(first: 4, longest: 10)
        let start = Date()
        XCTAssertTrue(delay.allowsAttempt(now: start))
        delay.recordFailure(now: start)
        XCTAssertFalse(delay.allowsAttempt(now: start.addingTimeInterval(3.9)))
        XCTAssertTrue(delay.allowsAttempt(now: start.addingTimeInterval(4)))
        delay.recordFailure(now: start)
        XCTAssertFalse(delay.allowsAttempt(now: start.addingTimeInterval(7.9)))
        delay.recordFailure(now: start)
        XCTAssertTrue(delay.allowsAttempt(now: start.addingTimeInterval(10)))
        delay.reset()
        XCTAssertTrue(delay.allowsAttempt(now: start))
    }

    func testAnswerOfFormerSessionIsRecognised() {
        let epoch = SessionEpoch()
        let ticket = epoch.current
        XCTAssertTrue(epoch.isCurrent(ticket))
        epoch.advance()
        XCTAssertFalse(epoch.isCurrent(ticket))
        XCTAssertTrue(epoch.isCurrent(epoch.current))
    }
}

final class SessionChangeTests: XCTestCase {
    private var urlSession: URLSession!

    override func setUp() {
        super.setUp()
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        urlSession = URLSession(configuration: config)
    }

    private func loadDocuments(loginDuringRequest: Bool) -> Int {
        let box = SessionBox()
        box.session = PaperlessSession(serverURL: "https://alt.invalid", token: "erfunden-alt")
        var refusals = 0
        let client = PaperlessAPIClient(
            urlSession: urlSession,
            sessionProvider: { box.session },
            onUnauthorized: { refusals += 1 }
        )
        CountingMockURLProtocol.handler = { request in
            if loginDuringRequest {
                box.session = PaperlessSession(serverURL: "https://neu.invalid", token: "erfunden-neu")
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, Data())
        }
        let done = expectation(description: "Antwort")
        client.fetchDocuments(page: 1, pageSize: 5, ordering: "-created") { result in
            if case .success = result { XCTFail("401 darf kein Erfolg sein.") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return refusals
    }

    func testRefusalOfCurrentLoginIsReported() {
        XCTAssertEqual(loadDocuments(loginDuringRequest: false), 1)
    }

    func testLateRefusalOfFormerLoginDoesNotEndTheNewOne() {
        XCTAssertEqual(loadDocuments(loginDuringRequest: true), 0)
    }

    func testOwnSessionsKeepNoAnswersOnDisk() {
        XCTAssertNil(PaperlessAPIClient.makeDefaultURLSession().configuration.urlCache)
        XCTAssertEqual(
            PaperlessAPIClient.makeDefaultURLSession(maximumConnections: 4).configuration.httpMaximumConnectionsPerHost,
            4
        )
    }

    func testUploadFromDiskSendsFileAndFields() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).txt")
        try Data("Erfundener Inhalt".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        var type: String?
        CountingMockURLProtocol.handler = { request in
            type = request.value(forHTTPHeaderField: "Content-Type")
            XCTAssertEqual(request.httpMethod, "POST")
            return (
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(#""aufgabe-1""#.utf8)
            )
        }
        let session = PaperlessSession(serverURL: "https://mock.invalid", token: "erfunden")
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })
        let done = expectation(description: "Upload")
        client.uploadDocument(fileURL: file, fileName: "test.txt") { result in
            XCTAssertEqual(try? result.get(), "aufgabe-1")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(type?.hasPrefix("multipart/form-data; boundary=") == true)
    }

    func testUploadOfMissingFileFails() {
        let session = PaperlessSession(serverURL: "https://mock.invalid", token: "erfunden")
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })
        let done = expectation(description: "Fehler")
        client.uploadDocument(fileURL: URL(fileURLWithPath: "/gibt/es/nicht.pdf"), fileName: "nicht.pdf") { result in
            if case .success = result { XCTFail("Die Datei gibt es nicht.") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(CountingMockURLProtocol.requestCount, 0)
    }

    func testCancelledUploadSendsNothing() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).txt")
        try Data("Erfundener Inhalt".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = PaperlessSession(serverURL: "https://mock.invalid", token: "erfunden")
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })
        let cancellation = UploadCancellation()
        cancellation.cancel()
        let done = expectation(description: "Abbruch")
        client.uploadDocument(fileURL: file, fileName: "test.txt", cancellation: cancellation) { result in
            if case .failure(.cancelled) = result {} else { XCTFail("Nicht abgebrochen: \(result)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(CountingMockURLProtocol.requestCount, 0)
    }

    /// The file of an upload is prepared in the background; whoever signs out meanwhile must not send it.
    func testEndingAllUploadsReachesOneThatIsStillPrepared() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).bin")
        try Data(count: 30_000_000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = PaperlessSession(serverURL: "https://mock.invalid", token: "erfunden")
        let client = PaperlessAPIClient(urlSession: urlSession, sessionProvider: { session })
        let done = expectation(description: "Abbruch")
        client.uploadDocument(fileURL: file, fileName: "test.bin") { result in
            if case .failure(.cancelled) = result {} else { XCTFail("Nicht abgebrochen: \(result)") }
            done.fulfill()
        }
        client.cancelUploads()
        wait(for: [done], timeout: 10)
        XCTAssertEqual(CountingMockURLProtocol.requestCount, 0)
    }

    func testCancellationRunsOnlyTheLatestActionAndOnlyOnce() {
        let cancellation = UploadCancellation()
        var calls: [String] = []
        XCTAssertTrue(cancellation.onCancel { calls.append("wartet") })
        XCTAssertTrue(cancellation.onCancel { calls.append("läuft") })
        XCTAssertFalse(cancellation.isCancelled)
        cancellation.cancel()
        cancellation.cancel()
        XCTAssertTrue(cancellation.isCancelled)
        XCTAssertFalse(cancellation.onCancel { calls.append("zu spät") })
        XCTAssertEqual(calls, ["läuft"])
    }
}

final class CacheTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cache-test-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func session(_ server: String = "https://mock.invalid", user: String? = "erika") -> PaperlessSession {
        PaperlessSession(serverURL: server, token: "erfundenes-token", username: user)
    }

    func testKeysSeparateServersUsersAndVersions() {
        XCTAssertNotEqual(CacheKey.server(session()), CacheKey.server(session("https://anderer.invalid")))
        XCTAssertNotEqual(CacheKey.server(session()), CacheKey.server(session(user: "max")))
        XCTAssertEqual(CacheKey.server(session()), CacheKey.server(session("https://MOCK.invalid/")))
        XCTAssertNotEqual(CacheKey.server(nil), CacheKey.server(session()))
        XCTAssertFalse(CacheKey.server(session()).contains("erika"))

        let key = CacheKey.thumbnail(server: "a", documentId: 1, version: "2026-01-01T10:00:00Z")
        XCTAssertNotEqual(key, CacheKey.thumbnail(server: "b", documentId: 1, version: "2026-01-01T10:00:00Z"))
        XCTAssertNotEqual(key, CacheKey.thumbnail(server: "a", documentId: 1, version: "2026-01-02T10:00:00Z"))
        XCTAssertNil(key.rangeOfCharacter(from: CharacterSet(charactersIn: "/:")))
    }

    func testLongestUnusedFilesLeaveFirst() {
        let entries = (1...5).map {
            CacheLimit.Entry(url: URL(fileURLWithPath: "/\($0)"), size: 10, lastUse: Date(timeIntervalSince1970: Double($0)))
        }
        XCTAssertEqual(CacheLimit.entriesToRemove(entries, limit: 50, target: 20), [])
        XCTAssertEqual(
            CacheLimit.entriesToRemove(entries.reversed(), limit: 49, target: 25).map { $0.url.path },
            ["/1", "/2", "/3"]
        )
    }

    func testLimitIsEnforcedOnDisk() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for number in 1...4 {
            let url = directory.appendingPathComponent("\(number)")
            try Data(count: 1000).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(number) * 1000)], ofItemAtPath: url.path)
        }
        CacheLimit.enforce(in: directory, limit: 3500, target: 2000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["3", "4"])
    }

    // MARK: - Folder cache

    private func folderCache(limit: Int64, target: Int64) -> FolderCache {
        FolderCache(directory: directory, limit: limit, target: target, keepTime: 600)
    }

    /// Writes one entry that was last used `age` seconds ago.
    @discardableResult
    private func addEntry(_ name: String, bytes: Int?, age: TimeInterval) throws -> URL {
        let folder = directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Größe \(name).pdf")
        if let bytes = bytes { try Data(count: bytes).write(to: file) }
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: folder.path
        )
        return file
    }

    private func entryNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    func testFileLargerThanTheLimitStaysAfterLoading() throws {
        let cache = folderCache(limit: 3000, target: 1500)
        try addEntry("alt", bytes: 1000, age: 5000)
        let large = try addEntry("neu", bytes: 9000, age: 0)
        cache.removeExcess()
        XCTAssertEqual(try entryNames(), ["neu"])
        XCTAssertTrue(FolderCache.contains(large))

        cache.removeExcess(now: Date().addingTimeInterval(3600))
        XCTAssertEqual(try entryNames(), [], "Später zählt das Limit wieder.")
    }

    func testOldFileStaysOnceItIsUsedAgain() throws {
        let cache = folderCache(limit: 3500, target: 2000)
        let oldest = try addEntry("1", bytes: 1000, age: 9000)
        for number in 2...4 { try addEntry("\(number)", bytes: 1000, age: 9000 - Double(number) * 1000) }
        XCTAssertTrue(cache.use(oldest))
        cache.removeExcess()
        XCTAssertEqual(try entryNames(), ["1", "4"])
    }

    func testUseIsRememberedOnDisk() throws {
        let cache = folderCache(limit: 3500, target: 2000)
        let oldest = try addEntry("1", bytes: 1000, age: 9000)
        for number in 2...4 { try addEntry("\(number)", bytes: 1000, age: 9000 - Double(number) * 1000) }
        XCTAssertTrue(cache.use(oldest))
        let isDated = expectation(for: NSPredicate { _, _ in
            let folder = oldest.deletingLastPathComponent().path
            let date = (try? FileManager.default.attributesOfItem(atPath: folder))?[.modificationDate] as? Date
            return date.map { Date().timeIntervalSince($0) < 600 } ?? false
        }, evaluatedWith: nil)
        wait(for: [isDated], timeout: 5)

        // As after a new launch, which knows nothing but the files.
        folderCache(limit: 3500, target: 2000).removeExcess()
        XCTAssertEqual(try entryNames(), ["1", "4"])
    }

    func testHeldFileStaysUntilItIsReleased() throws {
        let cache = folderCache(limit: 500, target: 0)
        let shown = try addEntry("offen", bytes: 1000, age: 9000)
        try addEntry("alt", bytes: 1000, age: 5000)
        cache.hold(shown)
        cache.hold(shown)
        cache.release(shown)
        cache.removeExcess()
        XCTAssertEqual(try entryNames(), ["offen"])

        cache.release(shown)
        cache.removeExcess()
        XCTAssertEqual(try entryNames(), [])
    }

    func testEmptyFoldersLeaveUnlessSomethingIsLoadedIntoThem() throws {
        let cache = folderCache(limit: 5000, target: 2500)
        try addEntry("leer", bytes: nil, age: 5000)
        try addEntry("gerade-angelegt", bytes: nil, age: 0)
        let loading = try addEntry("laedt", bytes: nil, age: 5000)
        try addEntry("voll", bytes: 1000, age: 9000)
        cache.hold(loading)
        cache.removeExcess()
        XCTAssertEqual(try entryNames(), ["gerade-angelegt", "laedt", "voll"])
    }

    func testMissingFileIsNoHit() throws {
        let cache = folderCache(limit: 5000, target: 2500)
        XCTAssertFalse(cache.use(directory.appendingPathComponent("weg/Datei.pdf")))
        let empty = try addEntry("leer", bytes: nil, age: 0)
        XCTAssertFalse(cache.use(empty))
    }

    func testSnapshotIsPrivateAndHoldsNoTokenAndNoText() throws {
        let store = ServerSnapshotStore(directory: directory)
        let document = PaperlessDocument(id: 3, title: "Erfundene Rechnung", content: "Geheimer Volltext", tags: [2])
        let snapshot = ServerSnapshot(documents: [document], documentCount: 12)
        try store.save(snapshot, for: session())
        try store.save(snapshot, for: session())

        let url = store.fileURL(for: session())
        let rights = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(rights, 0o600)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("Volltext"))
        XCTAssertFalse(text.contains("erfundenes-token"))
        XCTAssertFalse(url.lastPathComponent.contains("erika"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)

        let loaded = store.load(for: session())
        XCTAssertEqual(loaded, snapshot)
        XCTAssertEqual(loaded?.documents.first?.title, "Erfundene Rechnung")
        XCTAssertNil(loaded?.documents.first?.content)
    }

    func testSnapshotBelongsToOneServerAndUserAndCanBeRemoved() throws {
        let store = ServerSnapshotStore(directory: directory)
        try store.save(ServerSnapshot(documentCount: 1), for: session())
        XCTAssertNil(store.load(for: session(user: "max")))
        XCTAssertNil(store.load(for: session("https://anderer.invalid")))
        store.removeAll()
        XCTAssertNil(store.load(for: session()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testBrokenSnapshotIsIgnored() throws {
        let store = ServerSnapshotStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("kaputt".utf8).write(to: store.fileURL(for: session()))
        XCTAssertNil(store.load(for: session()))
    }

    func testMultipartFileMatchesBodyInMemory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("quelle.bin")
        let target = directory.appendingPathComponent("ziel")
        let content = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0) })
        try content.write(to: source)

        var builder = MultipartFormDataBuilder(boundary: "grenze")
        builder.appendField(name: "title", value: "Müll & Mehr")
        try builder.write(to: target, fieldName: "document", fileName: "a\"b.pdf", mimeType: "application/pdf", contentsOf: source)

        var expected = Data("--grenze\r\nContent-Disposition: form-data; name=\"document\"; filename=\"a_b.pdf\"\r\nContent-Type: application/pdf\r\n\r\n".utf8)
        expected.append(content)
        expected.append(Data("\r\n--grenze\r\nContent-Disposition: form-data; name=\"title\"\r\n\r\nMüll & Mehr\r\n--grenze--\r\n".utf8))
        XCTAssertEqual(try Data(contentsOf: target), expected)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int, 0o600)
    }
}

final class DateAndDemoTests: XCTestCase {
    func testRememberedDatesEqualFreshOnes() {
        let raw = "2026-03-04T05:06:07Z"
        let first = DateFormatting.parsePaperlessDate(raw)
        XCTAssertNotNil(first)
        XCTAssertEqual(DateFormatting.parsePaperlessDate(raw), first)
        XCTAssertNil(DateFormatting.parsePaperlessDate("kein Datum"))
        XCTAssertNil(DateFormatting.parsePaperlessDate("kein Datum"))
        XCTAssertEqual(DateFormatting.formatMediumGermanDate("kein Datum"), "kein Datum")
        XCTAssertEqual(DateFormatting.formatMediumGermanDate(nil), "–")
        XCTAssertEqual(DateFormatting.formatMediumGermanDate("2026-03-04"), DateFormatting.formatMediumGermanDate("2026-03-04"))
    }

    func testDateMemoryStaysBounded() {
        for number in 0..<(DateFormatting.cacheLimit + 10) {
            _ = DateFormatting.parsePaperlessDate("ungültig-\(number)")
        }
        XCTAssertLessThanOrEqual(DateFormatting.cachedDateCount, DateFormatting.cacheLimit)
    }

    func testDemoListIsSorted() {
        let data = DemoStore()
        let byDate = data.filterDocuments(sortField: "created", sortReverse: true)
            .map { DateFormatting.parsePaperlessDate($0.effectiveCreatedDateString) ?? .distantPast }
        XCTAssertEqual(byDate, byDate.sorted(by: >))
        let byTitle = data.filterDocuments(sortField: "title", sortReverse: false).map { $0.displayTitle }
        XCTAssertEqual(byTitle, byTitle.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        XCTAssertEqual(Set(byTitle).isEmpty, false)
    }

    func testDemoSearchFindsTitleTextAndNames() throws {
        let data = DemoStore()
        let document = try XCTUnwrap(data.documents.first { !($0.title ?? "").isEmpty })
        let title = document.displayTitle
        XCTAssertTrue(data.filterDocuments(searchText: title.uppercased()).contains { $0.id == document.id })
        XCTAssertTrue(data.filterDocuments(searchText: "gibt-es-nicht-xyz").isEmpty)
        if let name = data.correspondents.first(where: { $0.id == document.correspondent })?.name {
            XCTAssertTrue(data.filterDocuments(searchText: name).contains { $0.id == document.id })
        }
    }

    func testDemoStatisticsFollowChanges() throws {
        let store = DemoStore()
        let before = store.statistics()
        XCTAssertEqual(store.statistics(), before)
        let id = try XCTUnwrap(store.documents.first?.id)
        XCTAssertTrue(store.moveToTrash(documentId: id))
        XCTAssertEqual(store.statistics().documentsTotal, before.documentsTotal.map { $0 - 1 })
    }
}
