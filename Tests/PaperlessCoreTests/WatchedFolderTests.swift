import XCTest
@testable import PaperlessCore

final class WatchedFolderTests: XCTestCase {
    private var folder: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        folder = manager.temporaryDirectory.appendingPathComponent("watch-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? manager.removeItem(at: folder) }

    @discardableResult
    private func write(_ name: String, _ text: String = "Frei erfunden") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func file(_ name: String, size: Int = 10, modified: Int = 1000, number: UInt64 = 1) -> WatchedFile {
        WatchedFile(name: name, size: size, modified: modified, number: number)
    }

    private func names(_ names: [String], place: (String) -> FolderListing.Place = { _ in .here }) -> [String] {
        FolderListing(names: names, file: { self.file($0) }, place: place).files.map { $0.name }
    }

    // MARK: - What Counts

    func testOnlyPDFsPicturesAndText() {
        XCTAssertEqual(
            names(["a.PDF", "b.jpeg", "c.txt", "d.docx", "e.zip", "f", "g.md", "h.pdf.zip"]), ["a.PDF", "b.jpeg", "c.txt", "g.md"]
        )
    }

    func testUnfinishedDownloadsAreLeftAlone() {
        XCTAssertEqual(names(["a.pdf.crdownload", "b.pdf.download", "c.pdf.part"]), [])
        XCTAssertEqual(names(["Skript.pdf", "Skript.pdf.part", "Fertig.pdf"]), ["Fertig.pdf"], "still written by the browser")
        XCTAssertEqual(names(["Skript.pdf", "skript.PDF.download"]), [], "the drive does not tell capitals apart")
    }

    func testHiddenFilesAndLinksAreLeftAlone() {
        XCTAssertEqual(names([".a.pdf", "._b.pdf", "c.pdf"]), ["c.pdf"])
        XCTAssertEqual(names(["a.pdf", "b.pdf"]) { $0 == "a.pdf" ? .notMeant : .here }, ["b.pdf"])
    }

    func testFilesInTheCloudAreNotLoaded() {
        let listing = FolderListing(names: [".Alt.pdf.icloud", "Neu.pdf", "Weg.pdf"], file: { self.file($0) }) {
            $0 == "Weg.pdf" ? .away : .here
        }
        XCTAssertEqual(listing.files.map { $0.name }, ["Neu.pdf"])
        XCTAssertEqual(listing.awayNames, ["Alt.pdf", "Weg.pdf"])
        XCTAssertTrue(listing.contains(name: "Alt.pdf"))
        XCTAssertFalse(listing.contains(name: "Anders.pdf"))
    }

    func testListingOfAFolder() throws {
        let real = try write("Brief.pdf")
        try write("Leer.pdf", "")
        try manager.createDirectory(at: folder.appendingPathComponent("Ordner.pdf"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: folder.appendingPathComponent("Verweis.pdf"), withDestinationURL: real)
        let listing = try FolderListing(of: folder) { _ in .here }
        XCTAssertEqual(listing.files.map { $0.name }, ["Brief.pdf"], "neither empty files nor folders nor links")
        XCTAssertEqual(listing.files.first?.size, 13)
        XCTAssertNotEqual(listing.files.first?.number, 0)
        XCTAssertTrue(listing.contains(name: "Leer.pdf"))
        XCTAssertThrowsError(try FolderListing(of: folder.appendingPathComponent("Nichts")) { _ in .here })
    }

    func testSameFileUnderAnotherName() {
        let old = file("a.pdf")
        XCTAssertTrue(old.isSame(as: file("b.pdf")))
        XCTAssertFalse(old.isSame(as: file("b.pdf", number: 2)), "a copy")
        XCTAssertTrue(old.isSame(as: file("a.pdf", number: 2)), "network drives may count anew")
        XCTAssertFalse(old.isSame(as: file("a.pdf", size: 11)))
        XCTAssertFalse(old.isSame(as: file("a.pdf", modified: 1001)))
        XCTAssertFalse(file("a.pdf", number: 0).isSame(as: file("b.pdf", number: 0)), "0 is no number")
    }

    // MARK: - Written Completely

    func testFileIsReadyWhenItRests() {
        var settling = SettlingFiles()
        var answer = settling.update(with: [file("a.pdf", size: 10)], now: 100)
        XCTAssertEqual(answer.ready, [])
        XCTAssertEqual(answer.pause, 5)
        answer = settling.update(with: [file("a.pdf", size: 20)], now: 105)
        XCTAssertEqual(answer.ready, [], "it has grown")
        XCTAssertEqual(answer.pause, 5)
        answer = settling.update(with: [file("a.pdf", size: 20), file("b.pdf")], now: 107)
        XCTAssertEqual(answer.pause, 3, "the first one of them")
        answer = settling.update(with: [file("a.pdf", size: 20), file("b.pdf")], now: 110)
        XCTAssertEqual(answer.ready.map { $0.name }, ["a.pdf"])
        XCTAssertEqual(answer.pause, 2)
        answer = settling.update(with: [file("a.pdf", size: 20), file("b.pdf")], now: 112)
        XCTAssertEqual(answer.ready.count, 2)
        XCTAssertNil(answer.pause, "nothing to wait for, so nobody looks again")
    }

    func testOnlyTheDateChangesWhileSpaceIsReserved() {
        var settling = SettlingFiles()
        _ = settling.update(with: [file("a.pdf", modified: 1)], now: 0)
        XCTAssertEqual(settling.update(with: [file("a.pdf", modified: 2)], now: 5).ready, [])
    }

    func testRestlessFileIsLookedAtLessAndLess() {
        var settling = SettlingFiles()
        var size = 0, now: TimeInterval = 0, looks = 0
        while now < 3600 {
            size += 1
            now += settling.update(with: [file("Protokoll.txt", size: size)], now: now).pause ?? 0
            looks += 1
        }
        XCTAssertLessThan(looks, 90)
    }

    func testPDFWithoutItsEndWaitsLonger() {
        let pdf = file("a.pdf")
        XCTAssertFalse(pdf.seemsComplete(end: Data("%PDF-1.4".utf8)))
        XCTAssertTrue(pdf.seemsComplete(end: Data("startxref\n12\n%%EOF\n".utf8)))
        XCTAssertTrue(file("a.txt").seemsComplete(end: Data()), "only a PDF has such a mark")

        var settling = SettlingFiles()
        _ = settling.update(with: [pdf], now: 0)
        XCTAssertEqual(settling.update(with: [pdf], now: 5).ready, [pdf])
        XCTAssertFalse(settling.wasHeldBack(pdf))
        settling.holdBack(pdf)
        XCTAssertTrue(settling.wasHeldBack(pdf))
        let answer = settling.update(with: [pdf], now: 6)
        XCTAssertEqual(answer.ready, [])
        XCTAssertEqual(answer.pause, 54)
        XCTAssertEqual(settling.update(with: [pdf], now: 60).ready, [pdf], "it will not get any better")
        XCTAssertEqual(settling.update(with: [file("a.pdf", size: 11)], now: 61).pause, 6.1, "it goes on after all")
    }

    // MARK: - Putting Aside

    private func seen(_ name: String) throws -> WatchedFile {
        try XCTUnwrap(WatchedFile(at: folder.appendingPathComponent(name)))
    }

    private func text(_ path: String) -> String? {
        (try? Data(contentsOf: folder.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
    }

    func testMoveNeverOverwrites() throws {
        for number in 1...3 {
            try write("Scan.pdf", "Seite \(number)")
            XCTAssertEqual(FolderMove.move(try seen("Scan.pdf"), in: folder), .moved)
        }
        XCTAssertEqual(text("Hochgeladen/Scan.pdf"), "Seite 1")
        XCTAssertEqual(text("Hochgeladen/Scan (2).pdf"), "Seite 2")
        XCTAssertEqual(text("Hochgeladen/Scan (3).pdf"), "Seite 3")
        XCTAssertNil(text("Scan.pdf"))
    }

    func testChangedFileIsNotMoved() throws {
        try write("a.txt", "eins")
        let old = try seen("a.txt")
        try write("a.txt", "eins und zwei")
        XCTAssertEqual(FolderMove.move(old, in: folder), .changed)
        XCTAssertEqual(text("a.txt"), "eins und zwei")
        XCTAssertFalse(manager.fileExists(atPath: folder.appendingPathComponent("Hochgeladen").path))
    }

    func testMoveWithoutAFile() throws {
        try write("a.txt")
        let old = try seen("a.txt")
        try manager.removeItem(at: folder.appendingPathComponent("a.txt"))
        XCTAssertEqual(FolderMove.move(old, in: folder), .gone)
        XCTAssertEqual(
            FolderMove.move(old, in: folder.appendingPathComponent("Laufwerk")), .failed, "the drive may come back"
        )
    }

    func testMoveNeedsARealFolder() throws {
        try write("a.txt")
        let other = folder.appendingPathComponent("Anderswo")
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        let target = folder.appendingPathComponent("Hochgeladen")
        try manager.createSymbolicLink(at: target, withDestinationURL: other)
        XCTAssertEqual(FolderMove.move(try seen("a.txt"), in: folder), .failed)
        try manager.removeItem(at: target)
        try write("Hochgeladen", "eine Datei")
        XCTAssertEqual(FolderMove.move(try seen("a.txt"), in: folder), .failed)
        XCTAssertEqual(text("a.txt"), "Frei erfunden")
        XCTAssertEqual(text("Hochgeladen"), "eine Datei")
    }
}
