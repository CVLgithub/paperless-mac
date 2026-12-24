import XCTest
@testable import PaperlessCore

final class WatchProgressTests: XCTestCase {
    private func record(_ state: WatchRecord.State) throws -> WatchRecord {
        var memory = WatchMemory()
        let file = WatchedFile(name: "Rechnung.pdf", size: 10, modified: 1000, number: 1)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        guard case .upload(let record) = memory.begin(file, folder: "/Beispiel", checksum: "a", now: date) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try XCTUnwrap(memory.set(state, for: record.id, now: date))
    }

    private func documents() throws -> [PaperlessDocument] {
        let json = """
        [{"id": 1, "versions": [{"id": 1, "checksum": "x", "is_root": true}]},
         {"id": 2, "versions": [{"id": 5, "checksum": "b", "is_root": false}, {"id": 2, "checksum": "a", "is_root": true}]}]
        """
        return try JSONDecoder().decode([PaperlessDocument].self, from: Data(json.utf8))
    }

    // MARK: - Steps

    func testBeforeUpload() throws {
        func first(_ result: Result<[PaperlessDocument], PaperlessAPIError>, _ checksum: String = "a") -> WatchStep.First {
            WatchStep.beforeUpload(result, checksum: checksum)
        }
        let found = try documents()
        XCTAssertEqual(first(.success(found)), .isThere(document: 2))
        XCTAssertEqual(first(.success([])), .upload)
        XCTAssertEqual(first(.success(found), "c"), .upload, "a server that ignores the question sends everything")
        for status in [400, 403, 404, 422] {
            XCTAssertEqual(first(.failure(.http(status: status, message: ""))), .upload, "it does not know the question: \(status)")
        }
        XCTAssertEqual(first(.failure(.unauthorized)), .pause(.signedOut))
        XCTAssertEqual(first(.failure(.missingSession)), .pause(.signedOut))
        let away: [PaperlessAPIError] = [
            .timeout, .network("weg"), .tlsError("?"), .parse("Anmeldung im Hotel"), .cancelled,
            .http(status: 408, message: ""), .http(status: 429, message: ""), .http(status: 502, message: "")
        ]
        for error in away { XCTAssertEqual(first(.failure(error)), .pause(.serverAway), "nobody knows: \(error)") }
    }

    func testAfterUpload() {
        XCTAssertEqual(WatchStep.afterUpload(.success("t")), [.set(.processing(task: "t"))])
        XCTAssertEqual(WatchStep.afterUpload(.success("")), [.ask(after: 10)], "no number to ask for")
        XCTAssertEqual(WatchStep.afterUpload(.failure(.cancelled)), [.nothing], "another account")
        XCTAssertEqual(WatchStep.afterUpload(.failure(.unauthorized)), [.takeBack, .pause(.signedOut)])
        XCTAssertEqual(WatchStep.afterUpload(.failure(.http(status: 403, message: ""))), [.takeBack, .pause(.notAllowed)])
        for error in [.timeout, .network("weg"), .parse("?"), .http(status: 502, message: ""), PaperlessAPIError.http(status: 404, message: "")] {
            XCTAssertEqual(WatchStep.afterUpload(.failure(error)), [.pause(.serverAway)], "it may have arrived: \(error)")
        }
        XCTAssertEqual(
            WatchStep.afterUpload(.failure(.http(status: 413, message: "Zu groß"))), [.set(.rejected(reason: "Zu groß"))]
        )
    }

    func testAfterProcessing() {
        func step(_ result: Result<Void, PaperlessAPIError>, _ document: Int? = nil) -> WatchStep {
            WatchStep.afterProcessing(UploadOutcome(result, document: document))
        }
        XCTAssertEqual(step(.success(()), 7), .set(.done(document: 7)))
        XCTAssertEqual(step(.failure(.http(status: 422, message: "Dublette"))), .set(.rejected(reason: "Dublette")))
        XCTAssertEqual(step(.failure(.cancelled)), .nothing)
        XCTAssertEqual(step(.failure(.http(status: 403, message: ""))), .ask(after: 0), "no right to see tasks")
        XCTAssertEqual(step(.failure(.http(status: 408, message: ""))), .ask(after: 0))
    }

    func testInterruptedUpload() throws {
        let sending = try record(.sending)
        XCTAssertEqual(WatchStep.after(.found(document: 7), for: sending, questions: 0), .set(.done(document: 7)))
        XCTAssertEqual(
            WatchStep.after(.running(task: "t"), for: sending, questions: 50), .ask(after: 60), "others may scan a Scan.pdf, too"
        )
        XCTAssertEqual(WatchStep.after(.missing, for: sending, questions: 0), .takeBack)
        XCTAssertEqual(WatchStep.after(.failed(.timeout), for: sending, questions: 0), .pause(.serverAway))
        XCTAssertEqual(WatchStep.after(.failed(.parse("Anmeldung im Hotel")), for: sending, questions: 0), .pause(.serverAway))
        XCTAssertEqual(WatchStep.after(.failed(.unauthorized), for: sending, questions: 0), .pause(.signedOut))
        XCTAssertEqual(WatchStep.after(.failed(.cancelled), for: sending, questions: 0), .nothing)
        let hidden = WatchStep.Answer.failed(.http(status: 403, message: ""))
        XCTAssertEqual(WatchStep.after(hidden, for: sending, questions: 0), .ask(after: 10), "a document may still show up")
        XCTAssertEqual(
            WatchStep.after(hidden, for: sending, questions: 99), .set(.unconfirmed), "not a second time if nobody can tell"
        )
    }

    func testServerDoesNotSayWhatBecameOfIt() throws {
        let processing = try record(.processing(task: "t"))
        var questions = 0, waited: TimeInterval = 0
        while case .ask(let pause) = WatchStep.after(.missing, for: processing, questions: questions) {
            questions += 1
            waited += pause
        }
        XCTAssertEqual(WatchStep.after(.missing, for: processing, questions: questions), .set(.unconfirmed))
        XCTAssertEqual(
            WatchStep.after(.running(task: "t"), for: processing, questions: questions), .set(.processing(task: "t")),
            "text recognition may take hours"
        )
        XCTAssertGreaterThan(waited, 3000)
        XCTAssertLessThan(questions, 12)
    }

    func testPausesGrow() {
        let pauses = (0...8).map { WatchPause.length(afterFailures: $0) }
        XCTAssertEqual(pauses, pauses.sorted())
        XCTAssertEqual(pauses.first, 30)
        XCTAssertEqual(pauses.last, 900)
    }

    func testDocumentWithTheSameContents() throws {
        let found = try documents()
        XCTAssertEqual(WatchStep.document(with: "a", in: found), 2)
        XCTAssertEqual(WatchStep.document(with: "b", in: found), 2, "a later version")
        XCTAssertNil(WatchStep.document(with: "c", in: found), "a server that ignores the question sends everything")
    }

    // MARK: - Texts

    func testStatus() {
        XCTAssertEqual(WatchText.status(.watching(open: 0)), "Der Ordner wird überwacht")
        XCTAssertEqual(WatchText.status(.watching(open: 1)), "Der Ordner wird überwacht · 1 Datei ist unterwegs")
        XCTAssertEqual(WatchText.status(.watching(open: 4)), "Der Ordner wird überwacht · 4 Dateien sind unterwegs")
        XCTAssertTrue(WatchStatus.folderMissing.isProblem)
        XCTAssertTrue(WatchStatus.paused(.signedOut).isProblem)
        XCTAssertFalse(WatchStatus.off.isProblem)
    }

    func testLastFileText() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let done = try record(.done(document: 7))
        XCTAssertEqual(WatchText.last(done, timeZone: zone, now: done.date), "22:13 · ist in Paperless")
        let later = done.date.addingTimeInterval(86_400)
        XCTAssertTrue(WatchText.last(done, timeZone: zone, now: later).hasPrefix("14. Nov"))
        XCTAssertNil(WatchText.problem(done))
        XCTAssertEqual(WatchText.problem(try record(.rejected(reason: "Dublette"))), "Dublette")
        XCTAssertNotNil(WatchText.problem(try record(.unconfirmed)))
    }

    func testFileThatWasThereBefore() throws {
        var memory = WatchMemory()
        let file = WatchedFile(name: "Rechnung.pdf", size: 10, modified: 1000, number: 1)
        let date = Date(timeIntervalSince1970: 1_700_000_000), zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        _ = memory.begin(file, folder: "/Beispiel", checksum: "a", document: 7, now: date)
        let there = try XCTUnwrap(memory.lastRecord)
        XCTAssertEqual(WatchText.last(there, timeZone: zone, now: date), "22:13 · war schon in Paperless")
        XCTAssertNil(WatchText.problem(there))
        memory.moved(there.id, .failed)
        let stuck = try XCTUnwrap(memory.lastRecord)
        XCTAssertEqual(WatchText.last(stuck, timeZone: zone, now: date), "22:13 · ist in Paperless, ließ sich aber nicht verschieben")
        XCTAssertNotNil(WatchText.problem(stuck))
    }

    func testQuestion() {
        XCTAssertEqual(WatchText.existingFiles(1).title, "Im Ordner liegt schon eine Datei")
        XCTAssertEqual(WatchText.existingFiles(3).title, "Im Ordner liegen schon 3 Dateien")
    }
}

final class UploadNewsTests: XCTestCase {
    func testPermission() {
        func permission(_ isAllowed: Bool, _ isDenied: Bool, _ isAsking: Bool = false) -> NoticePermission {
            NoticePermission(isAllowed: isAllowed, isDenied: isDenied, isAsking: isAsking)
        }
        XCTAssertEqual(permission(true, false, true), .allowed)
        XCTAssertEqual(permission(false, true, true), .denied, "macOS does not ask twice")
        XCTAssertEqual(permission(false, false, true), .asking)
        XCTAssertEqual(permission(false, false), .missing, "neither yes nor no is no")
        XCTAssertEqual([NoticePermission.unknown, .asking, .allowed, .denied, .missing].filter { $0.isProblem }, [.denied, .missing])
        XCTAssertEqual(NoticePermission.missing.text(isOn: true), "macOS hat sie noch nicht erlaubt")
        XCTAssertEqual(NoticePermission.missing.text(isOn: false), NoticePermission.allowed.text(isOn: true))
        XCTAssertEqual(NoticePermission.denied.text(isOn: false), NoticePermission.allowed.text(isOn: true))
    }

    func testOneDocument() {
        var box = UploadNewsBox()
        XCTAssertNil(box.pause(at: 0))
        box.add(.ready(name: "Rechnung.pdf", document: 7), at: 10)
        XCTAssertEqual(box.pause(at: 11), 2)
        XCTAssertEqual(box.notices(at: 11), [], "others may follow")
        let notices = box.notices(at: 13)
        XCTAssertEqual(notices.map { $0.title }, ["Rechnung.pdf ist fertig"])
        XCTAssertEqual(notices.first?.document, 7)
        XCTAssertNil(box.pause(at: 14))
        XCTAssertEqual(box.notices(at: 14), [], "told once")
    }

    func testSeveralAtOnce() {
        var box = UploadNewsBox()
        for number in 1...4 { box.add(.ready(name: "\(number).pdf", document: number), at: 0) }
        box.add(.problem(name: "Kopie.pdf", reason: "Dublette"), at: 1)
        let notices = box.notices(at: 3)
        XCTAssertEqual(notices.map { $0.title }, ["4 Dokumente sind fertig", "Problem mit Kopie.pdf"])
        XCTAssertEqual(notices.first?.body, "„1.pdf“, „2.pdf“ und 2 weitere")
        XCTAssertNil(notices.first?.document)
        XCTAssertEqual(notices.last?.body, "Dublette")
    }

    func testLaterNewsWaitAndIncludeTheEarlierOnes() {
        var box = UploadNewsBox()
        box.add(.ready(name: "a.pdf", document: 1), at: 0)
        XCTAssertEqual(box.notices(at: 3).count, 1)
        box.add(.ready(name: "b.pdf", document: 2), at: 10)
        XCTAssertEqual(box.pause(at: 10), 53, "at most once a minute")
        box.add(.problem(name: "c.pdf", reason: "Leer"), at: 20)
        let notices = box.notices(at: 63)
        XCTAssertEqual(notices.map { $0.title }, ["2 Dokumente sind fertig", "Problem mit c.pdf"])
        box.add(.problem(name: "d.pdf", reason: "Kaputt"), at: 200)
        XCTAssertEqual(box.notices(at: 203).map { $0.title }, ["Bei 2 Dateien gibt es ein Problem"], "nothing new about the others")
    }

    func testManyProblems() {
        var box = UploadNewsBox()
        for name in ["a", "b", "c"] { box.add(.problem(name: "\(name).pdf", reason: "Dublette"), at: 0) }
        XCTAssertEqual(box.notices(at: 3).first?.body, "a.pdf: Dublette\nDazu 2 weitere")
    }

    func testComingBackEndsIt() {
        var box = UploadNewsBox()
        box.add(.ready(name: "a.pdf", document: 1), at: 0)
        box.clear()
        XCTAssertNil(box.pause(at: 1))
        box.add(.ready(name: "b.pdf", document: nil), at: 2)
        let notice = box.notices(at: 5).first
        XCTAssertEqual(notice?.title, "b.pdf ist fertig")
        XCTAssertEqual(notice?.body, "")
    }
}
