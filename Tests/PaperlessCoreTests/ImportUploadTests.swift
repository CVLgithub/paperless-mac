import XCTest
@testable import PaperlessCore

final class ImportUploadTests: XCTestCase {
    private let scan = ImportFile(url: URL(fileURLWithPath: "/tmp/beispiel/Scan.pdf"), origin: .device)
    private let photo = ImportFile(url: URL(fileURLWithPath: "/tmp/beispiel/Foto.jpg"), origin: .device)
    private let pasted = ImportFile(url: URL(fileURLWithPath: "/tmp/beispiel/Bild.png"), origin: .clipboard(change: 1, item: 0))
    private let own = ImportFile(url: URL(fileURLWithPath: "/tmp/beispiel/a.pdf"))
    private let epoch = SessionEpoch()

    private func returned(
        _ file: ImportFile, _ problem: UploadProblem = .unconfirmed, _ fields: PostDocumentFields = PostDocumentFields()
    ) -> ReturnedFiles {
        ReturnedFiles(file: file, problem: problem, fields: fields, account: epoch.current)
    }

    // MARK: - Keep, Give Back or Delete

    func testAcceptedScanWaitsForTheServer() {
        XCTAssertEqual(UploadFate.afterUpload(of: scan, .success("abc")), .waitForServer(task: "abc"))
        XCTAssertEqual(UploadFate.afterUpload(of: scan, .success("")), .giveBack(.unconfirmed), "nothing to ask for")
        XCTAssertEqual(
            UploadFate.afterUpload(of: pasted.afterFailedUpload, .success("abc")), .waitForServer(task: "abc"),
            "the clipboard may have other contents by now"
        )
    }

    func testOtherFilesAreDoneWhenAccepted() {
        XCTAssertEqual(UploadFate.afterUpload(of: pasted, .success("abc")), .done)
        XCTAssertEqual(UploadFate.afterUpload(of: own, .success("abc")), .done)
        XCTAssertEqual(UploadFate.afterUpload(of: own, .failure(.timeout)), .done, "it is still on the disk")
    }

    func testFailedUploadComesBack() {
        for file in [scan, pasted] {
            XCTAssertEqual(
                UploadFate.afterUpload(of: file, .failure(.network("Kein Netz."))), .giveBack(.failed(reason: "Kein Netz."))
            )
            XCTAssertEqual(UploadFate.afterUpload(of: file, .failure(.cancelled)), .giveBack(.accountLeft))
        }
    }

    func testProcessingDecidesAboutTheScan() {
        func fate(_ status: Int) -> UploadFate { .afterProcessing(.failure(.http(status: status, message: "Grund"))) }
        XCTAssertEqual(UploadFate.afterProcessing(.success(())), .done)
        XCTAssertEqual(fate(422), .giveBack(.rejected(reason: "Grund")))
        XCTAssertEqual(fate(403), .done, "this account never learns more")
        XCTAssertEqual(fate(408), .giveBack(.unconfirmed))
        XCTAssertEqual(UploadFate.afterProcessing(.failure(.cancelled)), .giveBack(.accountLeft))
        // Whatever else may come: a scan is never dropped without a word.
        for error in [PaperlessAPIError.timeout, .unauthorized, .missingSession, .parse("?"), .http(status: 500, message: "?")] {
            XCTAssertEqual(UploadFate.afterProcessing(.failure(error)), .giveBack(.unconfirmed), "\(error)")
        }
    }

    // MARK: - The Way Back

    func testReturnedScanOpensItsOwnDialog() {
        var inbox = ImportInbox()
        let fields = PostDocumentFields(title: "Mitschrift", tags: [3])
        let back = returned(scan, .rejected(reason: "Datei beschädigt."), fields)
        inbox.takeBack(back)
        XCTAssertFalse(inbox.isEmpty)
        XCTAssertEqual(inbox.onlyCopies, [scan])
        // The open dialog belongs to other files with other details.
        XCTAssertEqual(inbox.next(in: .uploadDialog), .hint("1 Datei wartet, bis du hier fertig bist.", isError: false))
        XCTAssertEqual(inbox.next(in: .uploadDialog), .nothing, "said once")
        XCTAssertEqual(inbox.next(in: .free), .reopenDialog(back, message: back.message))
        XCTAssertTrue(inbox.isEmpty)
    }

    func testPastedFileIsTheLastOneWhenItComesBack() {
        XCTAssertEqual(returned(pasted).files.map { $0.isOnlyCopy }, [true])
    }

    func testNewFilesComeFirst() {
        var inbox = ImportInbox()
        inbox.takeBack(returned(scan))
        _ = inbox.receive(ImportDelivery(files: [own]))
        XCTAssertEqual(inbox.waitingCount, 2)
        XCTAssertEqual(inbox.next(in: .signedOut), .hint("2 Dateien warten. Melde dich an, dann kannst du sie hochladen.", isError: false))
        XCTAssertEqual(inbox.next(in: .free), .openDialog(ImportDelivery(files: [own])))
        XCTAssertEqual(inbox.next(in: .free), .reopenDialog(returned(scan), message: returned(scan).message))
        XCTAssertEqual(inbox.next(in: .free), .nothing)
    }

    func testRejectedFileDoesNotHideTheScan() {
        var inbox = ImportInbox()
        inbox.takeBack(returned(scan))
        _ = inbox.receive(ImportDelivery(rejected: [RejectedFile(name: "Film.mov", reason: .type)]))
        guard case .hint(_, isError: false) = inbox.next(in: .busy) else { return XCTFail("the scan is not mentioned") }
        guard case .tell = inbox.next(in: .free) else { return XCTFail("the film is not mentioned") }
        guard case .reopenDialog = inbox.next(in: .free) else { return XCTFail("the scan is lost") }
    }

    func testFilesOfOneUploadComeBackTogether() {
        var inbox = ImportInbox()
        let fields = PostDocumentFields(title: "Mitschrift")
        inbox.takeBack(returned(scan, .unconfirmed, fields))
        inbox.takeBack(returned(photo, .unconfirmed, fields))
        inbox.takeBack(returned(pasted, .failed(reason: "Kein Netz."), fields))
        guard case .reopenDialog(let first, let message) = inbox.next(in: .free) else { return XCTFail("nothing comes back") }
        XCTAssertEqual(first.files, [scan, photo])
        XCTAssertTrue(message.contains("die Dateien"), message)
        guard case .reopenDialog(let second, _) = inbox.next(in: .free) else { return XCTFail("the picture is lost") }
        XCTAssertEqual(second.problem, .failed(reason: "Kein Netz."))
    }

    func testFilesForDifferentAccountsStayApart() {
        var inbox = ImportInbox()
        inbox.takeBack(returned(scan))
        epoch.advance()
        inbox.takeBack(returned(photo))
        guard case .reopenDialog(let first, _) = inbox.next(in: .free) else { return XCTFail("nothing comes back") }
        XCTAssertEqual(first.files, [scan])
        XCTAssertFalse(epoch.isCurrent(first.account), "its details do not belong to this account")
    }

    func testAccountThatMayNoLongerUpload() {
        var inbox = ImportInbox()
        inbox.takeBack(returned(scan))
        guard case .reopenDialog(let back, let message) = inbox.next(in: .notAllowed) else { return XCTFail("the scan is lost") }
        XCTAssertEqual(back.files, [scan])
        XCTAssertTrue(message.hasPrefix(ImportText.notAllowed), message)
    }

    // MARK: - Texts

    func testReasonIsPartOfTheMessage() {
        let failed = ImportText.returned(.failed(reason: "Server nicht erreichbar."), count: 1)
        XCTAssertTrue(failed.hasPrefix("Das Hochladen hat nicht geklappt: Server nicht erreichbar.\n"), failed)
        let rejected = ImportText.returned(.rejected(reason: "Datei beschädigt"), count: 1)
        XCTAssertTrue(rejected.hasPrefix("Der Server konnte die Datei nicht verarbeiten: Datei beschädigt.\n"), rejected)
        for text in [failed, rejected] { XCTAssertFalse(text.contains(".."), text) }
    }

    func testDocumentMayBeThereAlready() {
        for problem in [UploadProblem.unconfirmed, .accountLeft] {
            for count in [1, 2] {
                let text = ImportText.returned(problem, count: count)
                XCTAssertTrue(text.contains("ielleicht"), text)
                XCTAssertTrue(text.contains("schon da"), text)
                XCTAssertTrue(text.contains("auf dem Mac"), text)
            }
        }
    }

    func testQuestionBeforeQuitting() {
        XCTAssertNil(ImportText.quitQuestion(unsent: [], processing: []))
        let sent = ImportText.quitQuestion(unsent: [], processing: ["Scan.pdf"])
        XCTAssertEqual(sent?.title, "„Scan.pdf“ geht vielleicht verloren")
        XCTAssertEqual(sent?.message.contains("wird auf dem Server noch verarbeitet"), true)
        let both = ImportText.quitQuestion(unsent: ["a.pdf"], processing: ["b.pdf", "c.pdf"])
        XCTAssertEqual(both?.title, "3 Dateien gehen vielleicht verloren")
        XCTAssertEqual(both?.message.components(separatedBy: "\n").count, 2)
        XCTAssertEqual(both?.message.contains("„b.pdf“ und „c.pdf“ werden auf dem Server noch verarbeitet"), true)
    }
}
