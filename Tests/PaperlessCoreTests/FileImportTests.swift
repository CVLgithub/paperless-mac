import XCTest
@testable import PaperlessCore

final class FileImportTests: XCTestCase {
    private func file(_ name: String, _ origin: ImportFile.Origin = .disk) -> ImportFile {
        ImportFile(url: URL(fileURLWithPath: "/tmp/beispiel/\(name)"), origin: origin)
    }

    private func names(_ files: [ImportFile]) -> [String] { files.map { $0.url.lastPathComponent } }

    // MARK: - What Can Be Uploaded

    func testUploadableFilesHaveNoProblem() {
        for name in ["a.pdf", "a.PDF", "a.jpg", "a.Tiff", "a.md", "a.odt"] {
            XCTAssertNil(FileFacts.problem(with: URL(fileURLWithPath: "/x/\(name)"), facts: FileFacts(size: 1)), name)
        }
    }

    func testEveryProblemHasItsReason() {
        func reason(_ path: String, _ facts: FileFacts?) -> RejectedFile.Reason? {
            FileFacts.problem(with: URL(fileURLWithPath: path), facts: facts)
        }
        XCTAssertEqual(reason("/x/Urlaub", FileFacts(isDirectory: true)), .folder)
        XCTAssertEqual(reason("/x/ordner.pdf", FileFacts(isDirectory: true)), .folder, "whatever it is called")
        XCTAssertEqual(reason("/x/Brief.pages", FileFacts(isDirectory: true, isPackage: true)), .type)
        XCTAssertEqual(reason("/x/film.mov", FileFacts(size: 9)), .type)
        XCTAssertEqual(reason("/x/ohne", FileFacts(size: 9)), .type)
        XCTAssertEqual(reason("/x/a.pdf", nil), .missing)
        XCTAssertEqual(reason("/x/a.pdf", FileFacts(size: 0)), .empty)
        XCTAssertEqual(reason("/x/a.pdf", FileFacts(isReadable: false, size: 5)), .unreadable)
        XCTAssertNil(reason("/x/a.pdf", FileFacts(size: nil)), "an unknown size is no reason")
        XCTAssertEqual(reason("/c/\(FileFacts.dragFolder)/demo/a.pdf", FileFacts(size: 5)), .known)
    }

    // MARK: - Duplicates

    func testTheSameFileIsAddedOnce() {
        var list = [file("a.pdf")]
        let left = ImportFile.add([file("b.pdf"), file("a.pdf"), file("b.pdf")], to: &list)
        XCTAssertEqual(names(list), ["a.pdf", "b.pdf"])
        XCTAssertEqual(left, [], "nothing to delete: the same path is in the list")
        ImportFile.add([ImportFile(url: URL(fileURLWithPath: "/tmp/beispiel/x/../a.pdf"))], to: &list)
        XCTAssertEqual(list.count, 2, "the same place in other words")
    }

    func testTheSameClipboardIsAddedOnce() {
        var list: [ImportFile] = []
        let first = file("1/Bild.png", .clipboard(change: 7, item: 0))
        let again = file("2/Bild.png", .clipboard(change: 7, item: 0))
        ImportFile.add([first], to: &list)
        XCTAssertEqual(ImportFile.add([again], to: &list), [again], "its file has to be deleted")
        ImportFile.add([file("3/Bild.png", .clipboard(change: 7, item: 1)), file("4/Bild.png", .clipboard(change: 8, item: 0))], to: &list)
        XCTAssertEqual(list.count, 3)
    }

    func testTwoScansAreTwoFiles() {
        var list: [ImportFile] = []
        XCTAssertEqual(ImportFile.add([file("1/Scan.pdf", .device), file("2/Scan.pdf", .device)], to: &list), [])
        XCTAssertEqual(list.count, 2)
    }

    func testOnlyCopies() {
        XCTAssertFalse(file("a.pdf").isOnlyCopy)
        XCTAssertFalse(file("a.png", .clipboard(change: 1, item: 0)).isOnlyCopy, "it is still on the clipboard")
        XCTAssertTrue(file("a.pdf", .device).isOnlyCopy)
        XCTAssertFalse(file("a.pdf").afterFailedUpload.isOnlyCopy)
        XCTAssertTrue(file("a.png", .clipboard(change: 1, item: 0)).afterFailedUpload.isOnlyCopy)
        XCTAssertFalse(file("a.pdf").isTemporary)
        XCTAssertTrue(file("a.pdf", .device).isTemporary)
    }

    // MARK: - Waiting

    func testFilesWaitForTheWindowAndTheLogin() {
        var inbox = ImportInbox()
        XCTAssertEqual(inbox.next(in: .free), .nothing)
        _ = inbox.receive(ImportDelivery(files: [file("a.pdf")]))
        XCTAssertEqual(inbox.next(in: .starting), .nothing)
        XCTAssertEqual(
            inbox.next(in: .signedOut),
            .hint("1 Datei wartet. Melde dich an, dann kannst du sie hochladen.", isError: false)
        )
        XCTAssertEqual(inbox.next(in: .signedOut), .nothing, "said once")
        _ = inbox.receive(ImportDelivery(files: [file("b.pdf")]))
        XCTAssertEqual(inbox.next(in: .busy), .hint("2 Dateien warten, bis du hier fertig bist.", isError: false))
        XCTAssertFalse(inbox.isEmpty)
        XCTAssertEqual(inbox.next(in: .free), .openDialog(ImportDelivery(files: [file("a.pdf"), file("b.pdf")])))
        XCTAssertTrue(inbox.isEmpty)
        XCTAssertEqual(inbox.next(in: .free), .nothing, "handed out once")
    }

    func testWaitingScanIsKnownBeforeTheAppQuits() {
        var inbox = ImportInbox()
        let failed = file("Bild.png", .clipboard(change: 1, item: 0)).afterFailedUpload
        _ = inbox.receive(ImportDelivery(files: [file("a.pdf"), file("Scan.pdf", .device), failed]))
        XCTAssertEqual(inbox.waitingCount, 3)
        XCTAssertEqual(inbox.onlyCopies, [file("Scan.pdf", .device), failed])
        _ = inbox.next(in: .free)
        XCTAssertEqual(inbox.waitingCount, 0)
        XCTAssertTrue(inbox.onlyCopies.isEmpty)
    }

    func testOpenDialogGetsMoreFiles() {
        var inbox = ImportInbox()
        let delivery = ImportDelivery(files: [file("a.pdf")], rejected: [RejectedFile(name: "Urlaub", reason: .folder)])
        _ = inbox.receive(delivery)
        XCTAssertEqual(inbox.next(in: .uploadDialog), .addToDialog(delivery))
        XCTAssertTrue(inbox.isEmpty)
    }

    func testTheSameFileWaitsOnce() {
        var inbox = ImportInbox()
        let pasted = file("1/Bild.png", .clipboard(change: 3, item: 0))
        let again = file("2/Bild.png", .clipboard(change: 3, item: 0))
        _ = inbox.receive(ImportDelivery(files: [file("a.pdf"), pasted]))
        XCTAssertEqual(inbox.receive(ImportDelivery(files: [file("a.pdf"), again])), [again])
        XCTAssertEqual(inbox.next(in: .free), .openDialog(ImportDelivery(files: [file("a.pdf"), pasted])))
    }

    func testOnlyRejectedFilesAreToldAndForgotten() {
        let rejected = ImportDelivery(rejected: [RejectedFile(name: "Film.mov", reason: .type)])
        var inbox = ImportInbox()
        _ = inbox.receive(rejected)
        XCTAssertEqual(inbox.next(in: .free), .tell(rejected.message ?? "?"))
        XCTAssertTrue(inbox.isEmpty)
        _ = inbox.receive(rejected)
        XCTAssertEqual(inbox.next(in: .starting), .nothing)
        XCTAssertEqual(inbox.next(in: .busy), .hint(rejected.message ?? "?", isError: true))
        XCTAssertTrue(inbox.isEmpty, "nothing is left to wait for")
    }

    func testRejectedFilesAreMentionedTogetherWithTheOthers() {
        var inbox = ImportInbox()
        let folder = RejectedFile(name: "Urlaub", reason: .folder)
        _ = inbox.receive(ImportDelivery(files: [file("a.pdf")], rejected: [folder]))
        _ = inbox.next(in: .signedOut)
        _ = inbox.receive(ImportDelivery(rejected: [folder]))
        XCTAssertEqual(inbox.next(in: .free), .openDialog(ImportDelivery(files: [file("a.pdf")], rejected: [folder])))
    }

    func testAccountThatMayNotUpload() {
        var inbox = ImportInbox()
        let files = [file("a.pdf"), file("Bild.png", .clipboard(change: 1, item: 0))]
        _ = inbox.receive(ImportDelivery(files: files))
        XCTAssertEqual(inbox.next(in: .notAllowed), .refuse(ImportText.notAllowed, files))
        XCTAssertTrue(inbox.isEmpty)

        // A scan exists nowhere else: the dialog opens, from there it can be saved.
        _ = inbox.receive(ImportDelivery(files: [file("Scan.pdf", .device)]))
        guard case .openDialog(let delivery) = inbox.next(in: .notAllowed) else { return XCTFail("the scan is lost") }
        XCTAssertEqual(names(delivery.files), ["Scan.pdf"])
        XCTAssertEqual(delivery.message?.hasPrefix(ImportText.notAllowed), true)
    }

    func testFailedUploadComesBackWithItsReason() {
        var inbox = ImportInbox()
        let scan = file("Scan.pdf", .device).afterFailedUpload
        let note = ImportText.uploadFailed(count: 1, reason: "Server nicht erreichbar.")
        _ = inbox.receive(ImportDelivery(files: [scan], note: note))
        XCTAssertEqual(inbox.next(in: .free), .openDialog(ImportDelivery(files: [scan], note: note)))
        XCTAssertTrue(note.hasPrefix("Das Hochladen hat nicht geklappt: Server nicht erreichbar.\n"), note)
        XCTAssertFalse(note.contains(".."))
    }

    // MARK: - Clipboard and Devices

    private func contents(_ items: [[String]], isFromDevice: Bool = false) -> [ImportContent] {
        ImportContent.contents(in: items, isFromDevice: isFromDevice, readableImages: ["public.heic", "public.png", "com.microsoft.bmp"])
    }

    func testScreenshotIsTakenAsItIs() {
        XCTAssertEqual(contents([["public.png", "public.tiff"]]), [
            ImportContent(item: 0, type: "public.png", kind: .image, format: .asItIs(fileExtension: "png"))
        ])
    }

    func testClipboardPrefersWhatTheServerReads() {
        XCTAssertEqual(contents([["public.tiff", "com.adobe.pdf"]]).first?.kind, .pdf)
        XCTAssertEqual(contents([["public.tiff"]]).first?.format, .png)
        XCTAssertEqual(contents([["public.heic"]]), [ImportContent(item: 0, type: "public.heic", kind: .image, format: .jpeg)])
        XCTAssertEqual(contents([["public.heic", "public.jpeg"]]).first?.format, .asItIs(fileExtension: "jpg"))
    }

    func testTextIsNoDocument() {
        XCTAssertEqual(contents([["public.utf8-plain-text", "public.rtf"]]), [])
        XCTAssertEqual(contents([]), [])
    }

    func testEveryThingOnTheClipboardCounts() {
        XCTAssertEqual(contents([["public.png"], ["public.rtf"], ["public.jpeg"]]).map { $0.item }, [0, 2])
    }

    func testScansPhotosAndSketches() {
        XCTAssertEqual(contents([["public.tiff", "com.adobe.pdf"]], isFromDevice: true), [
            ImportContent(item: 0, type: "com.adobe.pdf", kind: .scan, format: .asItIs(fileExtension: "pdf"))
        ])
        XCTAssertEqual(contents([["public.jpeg"]], isFromDevice: true).first?.kind, .photo)
        XCTAssertEqual(contents([["public.png"]], isFromDevice: true).first?.kind, .sketch)
        XCTAssertEqual(contents([["public.tiff"]], isFromDevice: true).first?.format, .jpeg, "a photo as PNG would be huge")
    }

    // MARK: - Names

    func testNameHasDateAndTime() throws {
        let date = Date(timeIntervalSince1970: 1_709_802_330) // 2024-03-07 09:05:30 UTC
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(
            ImportName.fileName(.image, fileExtension: "png", date: date, timeZone: utc), "Bild 2024-03-07 um 09.05.30.png"
        )
        XCTAssertEqual(
            ImportName.fileName(
                .scan, fileExtension: "pdf", date: date, timeZone: utc,
                taken: ["Scan 2024-03-07 um 09.05.30.pdf", "Scan 2024-03-07 um 09.05.30 (2).pdf"]
            ),
            "Scan 2024-03-07 um 09.05.30 (3).pdf"
        )
    }

    func testFreeName() {
        XCTAssertEqual(ImportName.free("a.pdf") { _ in false }, "a.pdf")
        XCTAssertEqual(ImportName.free("a.pdf") { $0 == "a.pdf" }, "a (2).pdf")
        XCTAssertEqual(ImportName.free("ohne") { $0 == "ohne" }, "ohne (2)")
    }

    // MARK: - Temporary Files

    func testOnlyOwnFoldersAreDeleted() {
        let temporary = URL(fileURLWithPath: "/tmp/beispiel", isDirectory: true)
        let folder = ImportFolder.new(in: temporary)
        XCTAssertTrue(folder.lastPathComponent.hasPrefix(ImportFolder.prefix))
        XCTAssertNotEqual(folder, ImportFolder.new(in: temporary))
        let scan = folder.appendingPathComponent("Scan.pdf")
        XCTAssertEqual(ImportFolder.folder(of: scan, in: temporary)?.path, folder.path)
        XCTAssertNil(ImportFolder.folder(of: temporary.appendingPathComponent("a.pdf"), in: temporary))
        XCTAssertNil(ImportFolder.folder(of: URL(fileURLWithPath: "/Users/beispiel/a.pdf"), in: temporary))
        XCTAssertNil(ImportFolder.folder(of: scan, in: URL(fileURLWithPath: "/anders", isDirectory: true)))
        let deeper = folder.appendingPathComponent("tiefer", isDirectory: true).appendingPathComponent("a.pdf")
        XCTAssertNil(ImportFolder.folder(of: deeper, in: temporary))
    }

    // MARK: - Texts

    func testRejectedFilesAreNamed() {
        func text(_ names: [String], _ reason: RejectedFile.Reason) -> String? {
            ImportText.rejected(names.map { RejectedFile(name: $0, reason: reason) })
        }
        XCTAssertNil(ImportText.rejected([]))
        XCTAssertEqual(text(["Urlaub"], .folder), "„Urlaub“ ist ein Ordner. Öffne ihn und nimm die Dateien darin.")
        XCTAssertEqual(text(["a.txt", "b.txt"], .empty), "„a.txt“ und „b.txt“ sind leer.")
        XCTAssertEqual(text(["a", "b", "c"], .missing), "„a“, „b“ und „c“ gibt es nicht mehr.")
        XCTAssertEqual(text(["a", "b", "c", "d", "e"], .known), "„a“, „b“ und 3 weitere sind schon in Paperless.")
        let mixed = ImportText.rejected([RejectedFile(name: "f.mov", reason: .type), RejectedFile(name: "Alt", reason: .folder)])
        XCTAssertEqual(mixed?.components(separatedBy: "\n").count, 2, "one line per reason")
    }

    func testQuestionBeforeDiscarding() {
        XCTAssertEqual(ImportText.discardQuestion(["Scan.pdf"]).title, "„Scan.pdf“ verwerfen?")
        XCTAssertEqual(ImportText.discardQuestion(["a", "b"]).title, "2 Dateien verwerfen?")
    }
}
