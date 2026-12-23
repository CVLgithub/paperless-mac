import Foundation
import XCTest
@testable import PaperlessCore

final class StudiumTests: XCTestCase {
    private var urlSession: URLSession!
    private let mockSession = PaperlessSession(
        serverURL: "https://mock.paperless.invalid/",
        token: "studium-unit-test-token"
    )

    override func setUp() {
        super.setUp()
        StudiumMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StudiumMockURLProtocol.self]
        urlSession = URLSession(configuration: config)
    }

    override func tearDown() {
        StudiumMockURLProtocol.reset()
        urlSession.invalidateAndCancel()
        urlSession = nil
        super.tearDown()
    }

    // MARK: - Calendar title and offered events

    func testRuleTimeFromWhatPeopleType() {
        for (typed, time) in [
            ("8", "08:00"), ("08:15", "08:15"), (" 8:15 ", "08:15"), ("8.15 Uhr", "08:15"), ("8 uhr", "08:00"),
            ("0:00", "00:00"), ("23:59", "23:59")
        ] {
            XCTAssertEqual(StudiumLogic.ruleTime(from: typed), time, typed)
        }
        for typed in ["", "Uhr", "24:00", "8:60", "8:5", "8:15:00", "acht", "-8", "8:", ":15", "815", "٨:١٥"] {
            XCTAssertNil(StudiumLogic.ruleTime(from: typed), typed)
        }
    }

    func testCalendarTitleHasShorterFormsForNarrowWindows() throws {
        func heading(_ day: String) throws -> StudiumCalendarHeading {
            let date = try XCTUnwrap(StudiumLogic.parseDateKey(day))
            return StudiumLogic.calendarHeading(view: .week, date: date, today: date)
        }
        let plain = try heading("2026-12-22")
        XCTAssertEqual(plain.main, "Dezember 2026")
        XCTAssertEqual(plain.shorter, [])
        XCTAssertEqual([plain.week, plain.days, plain.relative], ["KW 52", "21.–27. Dez.", "diese Woche"])

        let twoMonths = try heading("2026-12-01")
        XCTAssertEqual(twoMonths.main, "November / Dezember 2026")
        XCTAssertEqual(twoMonths.shorter, ["Nov. / Dez. 2026"])

        let twoYears = try heading("2026-12-31")
        XCTAssertEqual(twoYears.main, "Dezember 2026 / Januar 2027")
        XCTAssertEqual(twoYears.shorter, ["Dez. 2026 / Jan. 2027", "Dez. / Jan. 2027"])
    }

    func testProblemsOfferEventsOfTheirModule() throws {
        let store = StudiumDemoStore()
        let problems = StudiumLogic.splitProblemItems(store.problems()).problems
        let modules = Dictionary(uniqueKeysWithValues: store.demoModules.map { ($0.name, $0.id) })
        let documents = problems.map { item in
            StudiumCandidateDocument(
                id: item.document.id, documentType: item.document.documentType, tags: [],
                correspondent: item.document.correspondentName.flatMap { modules[$0] }
            )
        }
        let period = try XCTUnwrap(StudiumLogic.suggestionPeriod(for: problems))
        XCTAssertEqual(StudiumLogic.dayDistance(from: period.start, to: period.end), 15)

        let offered = StudiumLogic.problemSuggestions(
            items: problems, documents: documents, events: store.events(), series: store.allSeries()
        )
        // Two events of the module on that day; the third one belongs to another module.
        XCTAssertEqual(offered[1010]?.map { $0.id }, [213, 215])
        XCTAssertEqual(offered[1009], [])
        XCTAssertNil(StudiumLogic.suggestionPeriod(for: []))
    }

    func testOfferedEventsSayWhatSpeaksAgainstThem() throws {
        let store = StudiumDemoStore()
        let exercise = try XCTUnwrap(store.event(id: 213)), cancelled = try XCTUnwrap(store.event(id: 212))
        let documented = try XCTUnwrap(store.event(id: 201))
        XCTAssertEqual(StudiumLogic.suggestionTitle(exercise, for: .ambiguous), "AuD · ÜB 05 · 14:00–15:30")
        let day = StudiumLogic.eventDayLabel(exercise)
        XCTAssertEqual(StudiumLogic.suggestionTitle(exercise, for: .noEvent), "AuD · ÜB 05 · \(day) · 14:00–15:30")
        XCTAssertNil(StudiumLogic.suggestionNote(exercise, documentId: 1010))
        XCTAssertEqual(StudiumLogic.suggestionNote(cancelled, documentId: 1010), "ausgefallen")
        XCTAssertEqual(StudiumLogic.suggestionNote(documented, documentId: 1010), "hat schon Mitschrift")
        XCTAssertNil(StudiumLogic.suggestionNote(documented, documentId: 1001))
    }

    // MARK: - API Level Gate: apiStateFromMeta

    func testApiStateFromMetaAllCases() {
        let jsonType = "application/json; charset=utf-8"

        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: true, status: 200, contentType: jsonType, body: ["api_level": 2]),
            StudiumApiState(status: .ok, apiLevel: 2)
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: true, status: 200, contentType: jsonType, body: ["api_level": 3]),
            StudiumApiState(status: .ok, apiLevel: 3)
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: true, status: 200, contentType: jsonType, body: ["api_level": 1]),
            StudiumApiState(status: .outdated, apiLevel: 1)
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: true, status: 200, contentType: jsonType, body: ["api_level": "2"]),
            StudiumApiState(status: .outdated, apiLevel: 1)
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: true, status: 200, contentType: jsonType, body: ["api_level": true]),
            StudiumApiState(status: .outdated, apiLevel: 1)
        )
        // Old servers respond with the SPA HTML and status 200
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: true, status: 200, contentType: "text/html; charset=utf-8", body: nil),
            StudiumApiState(status: .outdated, apiLevel: 1)
        )
        // 404 without meta endpoint -> outdated level 1
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: false, status: 404, contentType: jsonType, body: ["detail": "Not found"]),
            StudiumApiState(status: .outdated, apiLevel: 1)
        )
        // Server / auth / network errors stay unknown
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: false, status: 500, contentType: "text/html", body: nil),
            StudiumApiState.unknown
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: false, status: 502, contentType: "text/html", body: nil),
            StudiumApiState.unknown
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: false, status: 401, contentType: jsonType, body: nil),
            StudiumApiState.unknown
        )
        XCTAssertEqual(
            StudiumLogic.apiStateFromMeta(ok: false, status: 0, contentType: "", body: nil),
            StudiumApiState.unknown
        )
    }

    // MARK: - API Level-2 Gating

    func testLevel2GatingOnOutdatedHTMLServer() {
        var observedStates: [StudiumApiState] = []
        let stateLock = NSLock()
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession },
            onApiStateChange: { state in
                stateLock.lock()
                observedStates.append(state)
                stateLock.unlock()
            }
        )

        StudiumMockURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/html; charset=utf-8"]
            )!
            return (response, Data("<html><body>Old SPA</body></html>".utf8))
        }

        let payload = StudiumSeriesPayload(correspondent: 1, shortName: "VL", code: "VL", name: "Vorlesung")

        let expPreviewSeries = expectation(description: "previewCreateSeries returns nil")
        client.previewCreateSeries(payload) { result in
            if case .success(let preview) = result {
                XCTAssertNil(preview)
            } else {
                XCTFail("Expected nil preview, got \(result)")
            }
            expPreviewSeries.fulfill()
        }
        wait(for: [expPreviewSeries], timeout: 2.0)

        let expPreviewPeriod = expectation(description: "previewDeleteLectureFreePeriod returns nil")
        client.previewDeleteLectureFreePeriod(id: 4) { result in
            if case .success(let preview) = result {
                XCTAssertNil(preview)
            } else {
                XCTFail("Expected nil preview, got \(result)")
            }
            expPreviewPeriod.fulfill()
        }

        let expManual = expectation(description: "fetchManualAssignments returns []")
        client.fetchManualAssignments { result in
            if case .success(let items) = result {
                XCTAssertEqual(items, [])
            } else {
                XCTFail("Expected empty list, got \(result)")
            }
            expManual.fulfill()
        }

        let expDismissed = expectation(description: "fetchDismissedHints returns []")
        client.fetchDismissedHints { result in
            if case .success(let items) = result {
                XCTAssertEqual(items, [])
            } else {
                XCTFail("Expected empty list, got \(result)")
            }
            expDismissed.fulfill()
        }

        let expSetDismissed = expectation(description: "setDocumentDismissedHints fails with outdatedMessage")
        client.setDocumentDismissedHints(documentId: 1, hints: [.duplicate]) { result in
            if case .failure(.http(let status, let message)) = result {
                XCTAssertEqual(status, 404)
                XCTAssertEqual(message, StudiumConstants.outdatedMessage)
            } else {
                XCTFail("Expected outdated error, got \(result)")
            }
            expSetDismissed.fulfill()
        }

        wait(for: [expPreviewPeriod, expManual, expDismissed, expSetDismissed], timeout: 2.0)

        let recorded = StudiumMockURLProtocol.recordedRequests()
        let nonMeta = recorded.filter { !$0.url.rawPath.hasSuffix("/meta/") }
        XCTAssertTrue(nonMeta.isEmpty, "Level-2 endpoints must never be called on outdated servers")
        XCTAssertEqual(recorded.count, 1, "meta/ should only be queried once while cached as outdated")
        XCTAssertEqual(client.apiState, StudiumApiState(status: .outdated, apiLevel: 1))
        stateLock.lock()
        let lastObserved = observedStates.last?.status
        stateLock.unlock()
        XCTAssertEqual(lastObserved, .outdated)
    }

    func testLevel2GatingOnOfflineServerFailsWithUnknownMessage() {
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession }
        )

        StudiumMockURLProtocol.handler = { _ in
            throw NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        }

        let exp = expectation(description: "setDocumentDismissedHints fails with unknownMessage")
        client.setDocumentDismissedHints(documentId: 1, hints: [.dateMismatch]) { result in
            if case .failure(.http(let status, let message)) = result {
                XCTAssertEqual(status, 0)
                XCTAssertEqual(message, StudiumConstants.unknownMessage)
            } else {
                XCTFail("Expected unknown error, got \(result)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        let recorded = StudiumMockURLProtocol.recordedRequests()
        XCTAssertEqual(recorded.count, 1)
        XCTAssertTrue(recorded[0].url.rawPath.hasSuffix("/api/studium/meta/"))
        XCTAssertEqual(client.apiState, .unknown)
    }

    func testLevel2ServerSendsDryRunAndLevel2RequestsAndCachesMeta() {
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession }
        )

        StudiumMockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token studium-unit-test-token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), PaperlessAPIClient.acceptHeader)

            let path = request.url?.rawPath ?? ""
            let body: String
            if path.hasSuffix("/api/studium/meta/") {
                body = #"{"api_level":2}"#
            } else if request.url?.query?.contains("dry_run=1") == true {
                body = #"{"preview":{"renumbered":[],"renumbered_count":0,"unnumbered":[],"unnumbered_count":0,"pending":[],"pending_count":0,"title_outdated":0}}"#
            } else if path.hasSuffix("/assignment/") {
                body = #"{"document":5,"event":null,"source":"manual","part":"","problem":null,"hints":["duplicate"],"dismissed_hints":["duplicate"]}"#
            } else {
                body = "[]"
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(body.utf8))
        }

        let exp1 = expectation(description: "previewUpdateSeries")
        client.previewUpdateSeries(id: 3, patch: StudiumSeriesPatch(name: "VL")) { result in
            if case .success(let preview) = result {
                XCTAssertNotNil(preview)
                XCTAssertEqual(preview?.renumberedCount, 0)
            } else {
                XCTFail("Expected preview, got \(result)")
            }
            exp1.fulfill()
        }
        wait(for: [exp1], timeout: 2.0)

        let exp2 = expectation(description: "fetchManualAssignments")
        client.fetchManualAssignments { result in
            if case .success(let items) = result {
                XCTAssertEqual(items.count, 0)
            } else {
                XCTFail("Expected success, got \(result)")
            }
            exp2.fulfill()
        }

        let exp3 = expectation(description: "fetchDismissedHints")
        client.fetchDismissedHints { result in
            if case .success(let items) = result {
                XCTAssertEqual(items.count, 0)
            } else {
                XCTFail("Expected success, got \(result)")
            }
            exp3.fulfill()
        }

        let exp4 = expectation(description: "setDocumentDismissedHints")
        client.setDocumentDismissedHints(documentId: 5, hints: [.duplicate]) { result in
            if case .success(let assignment) = result {
                XCTAssertEqual(assignment.dismissedHints, [.duplicate])
            } else {
                XCTFail("Expected success, got \(result)")
            }
            exp4.fulfill()
        }

        wait(for: [exp2, exp3, exp4], timeout: 2.0)

        let recorded = StudiumMockURLProtocol.recordedRequests()
        let metaCalls = recorded.filter { $0.url.rawPath == "/api/studium/meta/" }
        XCTAssertEqual(metaCalls.count, 1)

        let dryRunCall = recorded.first { $0.url.rawPath == "/api/studium/series/3/" }
        XCTAssertEqual(dryRunCall?.method, "PATCH")
        XCTAssertTrue(dryRunCall?.url.query?.contains("dry_run=1") == true)

        XCTAssertTrue(recorded.contains { $0.url.rawPath == "/api/studium/assignments/manual/" && $0.method == "GET" })
        XCTAssertTrue(recorded.contains {
            $0.url.rawPath == "/api/studium/problems/" && $0.url.query?.contains("dismissed=1") == true
        })

        // resetApiState forces a fresh meta/ query next time
        client.resetApiState()
        XCTAssertEqual(client.apiState, .unknown)

        let expReload = expectation(description: "reload meta after reset")
        client.loadApiState { state in
            XCTAssertEqual(state, StudiumApiState(status: .ok, apiLevel: 2))
            expReload.fulfill()
        }
        wait(for: [expReload], timeout: 2.0)

        let metaCallsAfterReset = StudiumMockURLProtocol.recordedRequests().filter { $0.url.rawPath == "/api/studium/meta/" }
        XCTAssertEqual(metaCallsAfterReset.count, 2)
    }

    func testPreviewMissingTriggersParseError() {
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession }
        )

        StudiumMockURLProtocol.handler = { request in
            let path = request.url?.rawPath ?? ""
            let body = path.hasSuffix("/meta/") ? #"{"api_level":2}"# : "{}"
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(body.utf8))
        }

        let exp = expectation(description: "missing preview returns parse error")
        client.previewDeleteSeries(id: 9) { result in
            if case .failure(.parse(let msg)) = result {
                XCTAssertEqual(msg, StudiumConstants.previewMissingMessage)
            } else {
                XCTFail("Expected previewMissingMessage parse error, got \(result)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }

    func testConcurrentLoadApiStateCoalescesToSingleMetaRequest() {
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession }
        )

        StudiumMockURLProtocol.handler = { request in
            Thread.sleep(forTimeInterval: 0.05)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(#"{"api_level":2}"#.utf8))
        }

        let expectations = (0..<5).map { expectation(description: "loadApiState-\($0)") }
        for exp in expectations {
            client.loadApiState { state in
                XCTAssertEqual(state, StudiumApiState(status: .ok, apiLevel: 2))
                exp.fulfill()
            }
        }
        wait(for: expectations, timeout: 3.0)

        let metaCalls = StudiumMockURLProtocol.recordedRequests().filter { $0.url.rawPath == "/api/studium/meta/" }
        XCTAssertEqual(metaCalls.count, 1)
    }

    // MARK: - Batching & Deduplication

    func testFetchAssignmentsBatchesAndDeduplicates250Ids() {
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession }
        )

        StudiumMockURLProtocol.handler = { request in
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            let docsParam = components?.queryItems?.first(where: { $0.name == "documents" })?.value ?? ""
            let ids = docsParam.split(separator: ",").compactMap { Int($0) }
            let badges = ids.map { id in
                ["document": id, "label": "AuD · VL \(id)", "hints": [String]()] as [String: Any]
            }
            let data = try JSONSerialization.data(withJSONObject: badges, options: [])
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, data)
        }

        let inputIds = Array(1...250) + [1, 2, 50, 200, 250]
        let exp = expectation(description: "Batched assignments")
        client.fetchAssignments(documentIds: inputIds) { result in
            switch result {
            case .success(let badges):
                XCTAssertEqual(badges.count, 250)
                XCTAssertEqual(badges.first?.document, 1)
                XCTAssertEqual(badges.last?.document, 250)
            case .failure(let error):
                XCTFail("Unexpected error: \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 3.0)

        let requests = StudiumMockURLProtocol.recordedRequests()
        XCTAssertEqual(requests.count, 2)
        let batchSizes = requests.compactMap { req -> Int? in
            let comps = URLComponents(url: req.url, resolvingAgainstBaseURL: false)
            let param = comps?.queryItems?.first(where: { $0.name == "documents" })?.value ?? ""
            return param.split(separator: ",").count
        }.sorted()
        XCTAssertEqual(batchSizes, [50, 200])
    }

    // MARK: - StudiumEventPatch Encoding & Request Bodies

    func testStudiumEventPatchEncodingTriStateAttendance() throws {
        let encoder = JSONEncoder()

        // 1. .unchanged omits "attendance"
        let unchangedPatch = StudiumEventPatch(cancelled: true, done: nil, attendance: .unchanged)
        let unchangedData = try encoder.encode(unchangedPatch)
        let unchangedDict = try JSONSerialization.jsonObject(with: unchangedData) as? [String: Any]
        XCTAssertEqual(unchangedDict?["cancelled"] as? Bool, true)
        XCTAssertNil(unchangedDict?["attendance"])
        XCTAssertFalse(unchangedDict?.keys.contains("attendance") == true)

        // 2. .clear encodes explicit "attendance": null
        let clearPatch = StudiumEventPatch(done: false, attendance: .clear)
        let clearData = try encoder.encode(clearPatch)
        let clearDict = try JSONSerialization.jsonObject(with: clearData) as? [String: Any]
        XCTAssertEqual(clearDict?["done"] as? Bool, false)
        XCTAssertTrue(clearDict?.keys.contains("attendance") == true)
        XCTAssertTrue(clearDict?["attendance"] is NSNull)

        // 3. .value(.present) encodes "attendance": "present"
        let presentPatch = StudiumEventPatch(attendance: .value(.present), indexAction: .insert)
        let presentData = try encoder.encode(presentPatch)
        let presentDict = try JSONSerialization.jsonObject(with: presentData) as? [String: Any]
        XCTAssertEqual(presentDict?["attendance"] as? String, "present")
        XCTAssertEqual(presentDict?["index_action"] as? String, "insert")

        // Round-trip decode verification
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(StudiumEventPatch.self, from: unchangedData), unchangedPatch)
        XCTAssertEqual(try decoder.decode(StudiumEventPatch.self, from: clearData), clearPatch)
        XCTAssertEqual(try decoder.decode(StudiumEventPatch.self, from: presentData), presentPatch)
    }

    func testSetDocumentAssignmentWithNilEventAndSyncTimeout() {
        let client = StudiumAPIClient(
            urlSession: urlSession,
            sessionProvider: { [mockSession] in mockSession }
        )

        StudiumMockURLProtocol.handler = { request in
            let path = request.url?.rawPath ?? ""
            let body: String
            if path.hasSuffix("/sync/") {
                XCTAssertEqual(request.timeoutInterval, StudiumConstants.syncTimeoutSeconds, accuracy: 0.1)
                body = #"{"last_attempt":"2026-12-22T10:00:00Z","last_success":"2026-12-22T10:00:00Z","last_error":"","event_count":10,"unmapped":[],"enabled":true}"#
            } else {
                body = #"{"document":42,"event":null,"source":"manual","part":"","problem":null,"hints":[]}"#
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(body.utf8))
        }

        let expSet = expectation(description: "setDocumentAssignment nil event")
        client.setDocumentAssignment(documentId: 42, eventId: nil, renameTitle: false) { result in
            if case .success(let assignment) = result {
                XCTAssertEqual(assignment.document, 42)
                XCTAssertNil(assignment.event)
                XCTAssertEqual(assignment.source, .manual)
            } else {
                XCTFail("Expected success, got \(result)")
            }
            expSet.fulfill()
        }

        let expSync = expectation(description: "runSync")
        client.runSync { result in
            if case .success(let syncState) = result {
                XCTAssertTrue(syncState.enabled)
                XCTAssertEqual(syncState.eventCount, 10)
            } else {
                XCTFail("Expected sync success, got \(result)")
            }
            expSync.fulfill()
        }

        wait(for: [expSet, expSync], timeout: 2.0)

        let setCall = StudiumMockURLProtocol.recordedRequests().first { $0.url.rawPath == "/api/studium/documents/42/assignment/" }
        XCTAssertEqual(setCall?.method, "PUT")
        if let bodyData = setCall?.body,
           let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
            XCTAssertTrue(json.keys.contains("event"))
            XCTAssertTrue(json["event"] is NSNull)
            XCTAssertEqual(json["rename_title"] as? Bool, false)
        } else {
            XCTFail("Expected JSON body on PUT assignment")
        }
    }

    // MARK: - StudiumLogic Tests

    func testStudiumLogicActiveHintsProblemsAndChunking() {
        XCTAssertEqual(
            StudiumLogic.activeHints(hints: [.dateMismatch, .duplicate, .titleNumber], dismissed: [.duplicate]),
            [.dateMismatch, .titleNumber]
        )
        XCTAssertEqual(
            StudiumLogic.activeHints(hints: [.dateMismatch], dismissed: nil),
            [.dateMismatch]
        )

        let doc1 = StudiumDocumentSummary(id: 1, title: "A", created: "2026-11-10")
        let doc2 = StudiumDocumentSummary(id: 2, title: "B", created: "2026-11-11")
        let items = [
            StudiumProblemItem(document: doc1, problem: .noEvent, hints: []),
            StudiumProblemItem(document: doc2, problem: nil, hints: [.dateMismatch])
        ]
        XCTAssertEqual(StudiumLogic.countProblems(items), 1)
        let split = StudiumLogic.splitProblemItems(items)
        XCTAssertEqual(split.problems.count, 1)
        XCTAssertEqual(split.hints.count, 1)

        XCTAssertEqual(StudiumLogic.chunk([1, 2, 3, 4, 5], size: 2), [[1, 2], [3, 4], [5]])
        XCTAssertEqual(StudiumLogic.chunk([Int](), size: 200), [])

        let ref = StudiumSeriesRef(
            id: 1,
            shortName: "",
            code: "VL",
            name: "Vorlesung",
            kind: .lecture,
            color: "",
            correspondent: 101,
            correspondentName: "AuD"
        )
        XCTAssertEqual(StudiumLogic.seriesDisplayShortName(ref), "VL")
        XCTAssertEqual(StudiumLogic.seriesColor(ref), StudiumLogic.moduleColor(correspondentId: 101))
        XCTAssertEqual(StudiumLogic.seriesColor(nil), StudiumConstants.neutralSeriesColor)
    }

    func testStudiumLogicCalendarWeekAndMonthMath() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!

        // 2026-11-18 is a Wednesday
        let wednesday = StudiumLogic.parseDateKey("2026-11-18", calendar: cal)!
        XCTAssertEqual(StudiumLogic.weekdayIndex(wednesday, calendar: cal), 2)
        XCTAssertEqual(StudiumLogic.toDateKey(StudiumLogic.startOfWeek(wednesday, calendar: cal), calendar: cal), "2026-11-16")
        XCTAssertEqual(StudiumLogic.isoWeek(wednesday, calendar: cal), 47)

        let days = StudiumLogic.weekDays(wednesday, calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(StudiumLogic.toDateKey(days.first!, calendar: cal), "2026-11-16")
        XCTAssertEqual(StudiumLogic.toDateKey(days.last!, calendar: cal), "2026-11-22")

        let grid = StudiumLogic.monthGrid(wednesday, calendar: cal)
        XCTAssertEqual(grid.count, 6) // Nov 2026 starts on Sunday (2026-11-01) -> 6 rows Mon..Sun
        XCTAssertEqual(StudiumLogic.toDateKey(grid.first!.first!, calendar: cal), "2026-10-26")
        XCTAssertEqual(StudiumLogic.toDateKey(grid.last!.last!, calendar: cal), "2026-12-06")

        XCTAssertNil(StudiumLogic.parseDateKey("2026-02-31", calendar: cal))
        XCTAssertEqual(StudiumLogic.formatWeekdayDate(wednesday, calendar: cal), "Mi 18.11.2026")

        let timedEvent = StudiumEvent(
            id: 1,
            summary: "VL",
            start: "2026-11-18T10:00:00Z",
            end: "2026-11-18T11:30:00Z",
            status: .upcoming
        )
        XCTAssertEqual(StudiumLogic.formatTimeRange(timedEvent, calendar: cal), "10:00–11:30")

        let allDayEvent = StudiumEvent(
            id: 2,
            summary: "Blatt 1",
            start: "2026-11-18T00:00:00Z",
            end: "2026-11-18T23:59:59Z",
            allDay: true,
            status: .upcoming
        )
        XCTAssertEqual(StudiumLogic.formatTimeRange(allDayEvent, calendar: cal), "ganztägig")
    }

    func testStudiumLogicCandidatesFilteringAndPreviewSummary() {
        let s1 = StudiumSeries(
            id: 1,
            correspondent: 101,
            correspondentName: "AuD",
            shortName: "VL",
            code: "VL",
            name: "Vorlesung",
            kind: .lecture,
            noteDocumentTypes: [1],
            assignBy: .note
        )
        let s2 = StudiumSeries(
            id: 2,
            correspondent: 102,
            correspondentName: "LA2",
            shortName: "VL",
            code: "VL",
            name: "Vorlesung",
            kind: .lecture,
            noteDocumentTypes: [1],
            assignBy: .note
        )

        let eNear = StudiumEvent(
            id: 10,
            series: s1.seriesRef,
            number: 1,
            label: "AuD · VL 01",
            summary: "AuD VL",
            start: "2026-11-17T10:00:00Z",
            end: "2026-11-17T11:30:00Z",
            status: .gap
        )
        let eFar = StudiumEvent(
            id: 11,
            series: s1.seriesRef,
            number: 2,
            label: "AuD · VL 02",
            summary: "AuD VL",
            start: "2026-11-22T10:00:00Z",
            end: "2026-11-22T11:30:00Z",
            status: .gap
        )
        let eOtherModule = StudiumEvent(
            id: 12,
            series: s2.seriesRef,
            number: 1,
            label: "LA2 · VL 01",
            summary: "LA2 VL",
            start: "2026-11-18T08:00:00Z",
            end: "2026-11-18T09:30:00Z",
            status: .gap
        )

        let doc = StudiumCandidateDocument(
            id: 500,
            documentType: 1,
            tags: [],
            created: "2026-11-18",
            correspondent: 101
        )

        // dateCandidates picks nearest days within 7-day window (excluding same day)
        let dateCands = StudiumLogic.dateCandidates(events: [eFar, eNear], series: [s1], document: doc)
        XCTAssertEqual(dateCands.map { $0.id }, [10, 11])

        // rankAssignmentCandidates puts same module (AuD) before other module (LA2), then nearest date
        let ranked = StudiumLogic.rankAssignmentCandidates(
            events: [eOtherModule, eFar, eNear],
            document: doc,
            series: [s1, s2]
        )
        XCTAssertEqual(ranked.map { $0.id }, [10, 11, 12])

        // Filter events by module & status
        let filtered = StudiumLogic.filterEvents(
            [eNear, eFar, eOtherModule],
            state: StudiumEventFilterState(correspondent: 101, statuses: [.gap], sort: .asc)
        )
        XCTAssertEqual(filtered.map { $0.id }, [10, 11])
        XCTAssertEqual(
            StudiumLogic.activeQuickFilter(statuses: [.gap], attendance: .all, onlyPast: false),
            .gaps
        )

        // Preview summary
        let emptySummary = StudiumLogic.summarizePreview(StudiumPreview())
        XCTAssertFalse(emptySummary.hasChanges)
        XCTAssertEqual(emptySummary.totalAffected, 0)

        let changedSummary = StudiumLogic.summarizePreview(StudiumPreview(
            renumberedCount: 3,
            unnumberedCount: 1,
            pendingCount: 0,
            titleOutdated: 2
        ))
        XCTAssertTrue(changedSummary.hasChanges)
        XCTAssertEqual(changedSummary.totalAffected, 6)
        XCTAssertEqual(changedSummary.details.count, 3)
        XCTAssertTrue(changedSummary.summaryText.contains("3 Termine werden neu nummeriert."))

        XCTAssertEqual(StudiumLogic.parseTitleCodes("VL, S; vl  ÜB"), ["VL", "S", "ÜB"])
    }

    // MARK: - StudiumDemoStore Tests

    func testStudiumDemoStoreInitialDataAndMutations() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let refDate = StudiumLogic.parseDateKey("2026-12-22", calendar: cal)!.addingTimeInterval(12 * 3600)
        let store = StudiumDemoStore(referenceDate: refDate, calendar: cal)

        // Initial dataset sanity
        XCTAssertEqual(store.demoModules.count, 3)
        XCTAssertEqual(store.allSeries().count, 5)
        XCTAssertEqual(store.allLectureFreePeriods().count, 1)

        let allEvents = store.events()
        XCTAssertGreaterThanOrEqual(allEvents.count, 18)
        let statuses = Set(allEvents.map { $0.status })
        XCTAssertEqual(statuses, Set(StudiumEventStatus.allCases), "Demo store should cover all 8 event statuses")

        // Badges for demo documents 1001–1012
        let badges = store.badges(for: Array(1001...1012))
        XCTAssertEqual(badges.count, 12)
        XCTAssertNotNil(badges.first(where: { $0.document == 1001 })?.label)
        XCTAssertEqual(badges.first(where: { $0.document == 1009 })?.problem, .noEvent)
        XCTAssertEqual(badges.first(where: { $0.document == 1010 })?.problem, .ambiguous)

        // Problems, dismissed hints, manual assignments
        XCTAssertGreaterThanOrEqual(StudiumLogic.countProblems(store.problems()), 2)
        XCTAssertFalse(store.dismissedHints().isEmpty)
        XCTAssertFalse(store.manualAssignments().isEmpty)
        XCTAssertTrue(store.syncState().enabled)

        // Patch event: attendance set & clear, pending resolution
        let gapId = 211
        let patchedAtt = store.patchEvent(id: gapId, patch: StudiumEventPatch(done: true, attendance: .value(.excused)))
        XCTAssertEqual(patchedAtt?.status, .done)
        XCTAssertEqual(patchedAtt?.effectiveAttendance, .excused)

        let clearedAtt = store.patchEvent(id: gapId, patch: StudiumEventPatch(attendance: .clear))
        XCTAssertNil(clearedAtt?.attendance)

        let resolvedPending = store.patchEvent(id: 215, patch: StudiumEventPatch(indexAction: .append))
        XCTAssertEqual(resolvedPending?.indexPending, false)
        XCTAssertNotNil(resolvedPending?.number)

        // Set / reset document assignment & dismiss hints
        let assigned = store.setDocumentAssignment(documentId: 1009, eventId: 210, renameTitle: true)
        XCTAssertEqual(assigned.event?.id, 210)
        XCTAssertEqual(assigned.source, .manual)
        XCTAssertNil(assigned.problem)
        XCTAssertEqual(store.event(id: 210)?.status, .documented)

        let reset = store.resetDocumentAssignment(documentId: 1009)
        XCTAssertNil(reset.event)
        XCTAssertEqual(reset.problem, .noEvent)
        XCTAssertEqual(store.event(id: 210)?.status, .gap)

        let dismissed = store.setDismissedHints(documentId: 1002, hints: [.dateMismatch])
        XCTAssertEqual(dismissed.activeHints, [])

        // Series CRUD
        let createdSeries = store.createSeries(StudiumSeriesPayload(
            correspondent: 103,
            shortName: "ÜB",
            code: "UE",
            name: "Übung Betriebssysteme"
        ))
        XCTAssertEqual(store.allSeries().count, 6)
        let updatedSeries = store.updateSeries(id: createdSeries.id, patch: StudiumSeriesPatch(name: "BS Übung"))
        XCTAssertEqual(updatedSeries?.name, "BS Übung")
        XCTAssertTrue(store.deleteSeries(id: createdSeries.id))
        XCTAssertEqual(store.allSeries().count, 5)

        // Lecture-free period CRUD
        let createdPeriod = store.createLectureFreePeriod(StudiumLectureFreePeriodPayload(
            startDate: "2027-02-15",
            endDate: "2027-03-31",
            label: "Vorlesungsfreie Zeit Frühjahr"
        ))
        XCTAssertEqual(store.allLectureFreePeriods().count, 2)
        let updatedPeriod = store.updateLectureFreePeriod(
            id: createdPeriod.id,
            patch: StudiumLectureFreePeriodPatch(label: "Semesterferien")
        )
        XCTAssertEqual(updatedPeriod?.label, "Semesterferien")
        XCTAssertTrue(store.deleteLectureFreePeriod(id: createdPeriod.id))
        XCTAssertEqual(store.allLectureFreePeriods().count, 1)

        // Sync run
        let syncAfter = store.runSync(now: refDate.addingTimeInterval(600))
        XCTAssertTrue(syncAfter.enabled)
        XCTAssertEqual(syncAfter.lastError, "")
        XCTAssertEqual(syncAfter.eventCount, store.events().count)
    }
}

// MARK: - Private Mock URLProtocol (Isolated from other test files)

private final class StudiumMockURLProtocol: URLProtocol {
    struct RecordedRequest {
        let url: URL
        let method: String
        let headers: [String: String]
        let body: Data?
    }

    private static let lock = NSLock()
    private static var _requests: [RecordedRequest] = []
    private static var _handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _handler
        }
        set {
            lock.lock()
            _handler = newValue
            lock.unlock()
        }
    }

    static func reset() {
        lock.lock()
        _requests.removeAll()
        _handler = nil
        lock.unlock()
    }

    static func recordedRequests() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bodyData = Self.extractBody(from: request)
        if let url = request.url {
            Self.lock.lock()
            Self._requests.append(RecordedRequest(
                url: url,
                method: request.httpMethod ?? "GET",
                headers: request.allHTTPHeaderFields ?? [:],
                body: bodyData
            ))
            Self.lock.unlock()
        }

        guard let currentHandler = Self.handler else {
            client?.urlProtocol(
                self,
                didFailWithError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)
            )
            return
        }

        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func extractBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return nil }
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
        return data.isEmpty ? nil : data
    }
}

private extension URL {
    var rawPath: String {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.path ?? path
    }
}
