import XCTest
@testable import PaperlessCore

final class PDFTextNoteTests: XCTestCase {
    func testNextSizeStopsAtBothEnds() {
        XCTAssertEqual(PDFTextNote.size(from: 13, larger: true), 14)
        XCTAssertEqual(PDFTextNote.size(from: 13, larger: false), 12)
        XCTAssertEqual(PDFTextNote.size(from: 11.5, larger: true), 12, "from a size of another app to the next own one")
        XCTAssertEqual(PDFTextNote.size(from: 72, larger: true), 72)
        XCTAssertEqual(PDFTextNote.size(from: 100, larger: true), 100)
        XCTAssertEqual(PDFTextNote.size(from: 8, larger: false), 8)
    }

    func testChoicesKeepAnOddSizeAndStayAPlainMenu() {
        XCTAssertEqual(PDFTextNote.choices(including: 13).count, PDFTextNote.sizes.count)
        let entries = PDFTextNote.choices(including: 11.5)
        XCTAssertEqual(entries.map { $0.title }.prefix(4), ["8 pt", "10 pt", "11,5 pt", "12 pt"])
        XCTAssertLessThanOrEqual(entries.count, ChoiceFilter.menuLimit)
        XCTAssertEqual(entries.map { PDFTextNote.size(forChoice: $0.id) }[2], 11.5)
    }

    func testSizeIsReadFromTheAppearance() {
        XCTAssertEqual(PDFTextNote.size(inAppearance: "/Helv 24 Tf 0 0 1 rg"), 24)
        XCTAssertEqual(PDFTextNote.size(inAppearance: "0 g\n/.AppleSystemUIFont 9.5 Tf"), 9.5)
        XCTAssertNil(PDFTextNote.size(inAppearance: "/Helv 0 Tf"), "0 means: as large as fits")
        XCTAssertNil(PDFTextNote.size(inAppearance: "Tf"))
        XCTAssertNil(PDFTextNote.size(inAppearance: "/Helv nan Tf"))
        XCTAssertNil(PDFTextNote.size(inAppearance: ""))
    }

    func testLinesEndBeforeTheEdgeOfThePage() {
        XCTAssertEqual(PDFTextNote.lineWidth(size: 13, left: 100, pageRight: 595), 300)
        XCTAssertEqual(PDFTextNote.lineWidth(size: 26, left: 0, pageRight: 2000), 600)
        XCTAssertEqual(PDFTextNote.lineWidth(size: 13, left: 400, pageRight: 595), 175)
        XCTAssertEqual(PDFTextNote.lineWidth(size: 20, left: 590, pageRight: 595), 120, "room for a few letters")
    }

    func testFrameGrowsWithTheSize() {
        let small = PDFTextNote.frameSize(width: 100.2, height: 15.1, size: 13)
        XCTAssertEqual(small.width, 121)
        XCTAssertEqual(small.height, 26)
        let large = PDFTextNote.frameSize(width: 400, height: 58, size: 48)
        XCTAssertEqual(large.width, 448)
        XCTAssertEqual(large.height, 77.2, accuracy: 0.001)
        XCTAssertEqual(PDFTextNote.frameSize(width: 5, height: 5, size: 8).width, 48)
    }

    func testSizeOfARecordCanBeChangedAndUndone() {
        let note = PDFAnnotationRecord(
            pageID: 0, bounds: PDFRect(x: 10, y: 10, width: 60, height: 24), color: .blue,
            kind: .freeText(text: "Bezahlt", fontSize: 13)
        )
        XCTAssertEqual(note.withText("Bezahlt").fontSize, 13)
        XCTAssertEqual(note.withColor(.red).fontSize, 13)

        var snapshot = PDFEditorSnapshot(arrangement: PageArrangement(rotations: [0]))
        snapshot.addAnnotation(note)
        var history = PDFEditorHistory(initial: snapshot)
        let larger = note.withText("Bezahlt", bounds: PDFRect(x: 10, y: 0, width: 90, height: 34), fontSize: 24)
        XCTAssertEqual(larger.id, note.id)
        XCTAssertTrue(snapshot.updateAnnotation(larger))
        history.commit(snapshot)
        XCTAssertTrue(history.isDirty)
        XCTAssertEqual(history.current.annotations.first?.fontSize, 24)
        history.undo()
        XCTAssertEqual(history.current.annotations, [note])

        let frame = PDFAnnotationRecord(pageID: 0, bounds: note.bounds, color: .red, kind: .square(lineWidth: 2))
        XCTAssertNil(frame.fontSize)
        XCTAssertEqual(frame.withText("x", fontSize: 24), frame)
    }

    func testLastSizeIsRememberedAndChecked() throws {
        let name = "PDFTextNoteTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.pdfTextSize, 13)
        preferences.pdfTextSize = 24
        XCTAssertEqual(AppPreferences(defaults: defaults).pdfTextSize, 24)
        defaults.set(-4.0, forKey: "paperless.pdfTextSize")
        XCTAssertEqual(preferences.pdfTextSize, 13)
    }
}
