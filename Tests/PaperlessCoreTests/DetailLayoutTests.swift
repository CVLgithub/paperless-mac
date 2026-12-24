import XCTest
@testable import PaperlessCore

final class GermanDateInputTests: XCTestCase {
    private func iso(_ text: String) -> String? { GermanDateInput.isoDate(from: text, currentYear: 2026) }

    func testReadsWhatPeopleType() {
        XCTAssertEqual(iso("22.12.2026"), "2026-12-22")
        XCTAssertEqual(iso(" 1.2.2026 "), "2026-02-01")
        XCTAssertEqual(iso("1. 2. 2026"), "2026-02-01")
        XCTAssertEqual(iso("01.02.26"), "2026-02-01")
        XCTAssertEqual(iso("22.12."), "2026-12-22")
        XCTAssertEqual(iso("22.12"), "2026-12-22")
        XCTAssertEqual(iso("22122026"), "2026-12-22")
        XCTAssertEqual(iso("2026-12-22"), "2026-12-22")
    }

    func testRejectsUnfinishedAndImpossibleDates() {
        for text in ["", "22", "22.", "22.12.202", "22.13.2026", "31.02.2026", "0.1.2026", "29.02.2025", "abc", "2026-12",
                     "22/12/2026", "-1.12.2026", "22.12.2026.1", "12-22-2026", "٢٢.١٢.٢٠٢٦"] {
            XCTAssertNil(iso(text), text)
        }
        XCTAssertEqual(iso("29.02.2028"), "2028-02-29")
    }

    func testShowsServerDatesInGermanAndKeepsEverythingElse() {
        XCTAssertEqual(GermanDateInput.displayText(for: "2026-12-22"), "22.12.2026")
        XCTAssertEqual(GermanDateInput.displayText(for: ""), "")
        XCTAssertEqual(GermanDateInput.displayText(for: "22.1"), "22.1")
        XCTAssertEqual(GermanDateInput.displayText(for: "2026-02-31"), "2026-02-31")
        XCTAssertEqual(iso(GermanDateInput.displayText(for: "2026-01-05")), "2026-01-05")
    }

    func testValidity() {
        XCTAssertTrue(GermanDateInput.isValid(iso: "2026-12-22"))
        XCTAssertFalse(GermanDateInput.isValid(iso: "22.12.2026"))
        XCTAssertFalse(GermanDateInput.isValid(iso: "2026-2-1"))
        XCTAssertFalse(GermanDateInput.isValid(iso: ""))
    }

    func testDateWithTime() {
        XCTAssertEqual(DateFormatting.formatGermanDateTime("2026-12-22"), "22.12.2026")
        XCTAssertEqual(DateFormatting.formatGermanDateTime(nil), "–")
        let text = DateFormatting.formatGermanDateTime("2026-06-15T12:30:00Z")
        XCTAssertEqual(text.count, "15.06.2026, 12:30".count)
        XCTAssertTrue(text.hasSuffix(":30") || text.hasSuffix(":00") || text.hasSuffix(":15"), text)
    }
}

final class ChoiceFilterTests: XCTestCase {
    private let entries = ["Bescheid", "Elektro Kästner", "Kasten", "Steuer 2026", "Umsatzsteuer", "Vor-Steuer"]
        .enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element) }

    private func titles(_ query: String) -> [String] {
        ChoiceFilter.matches(entries, query: query).map { $0.title }
    }

    func testEmptyQueryShowsEverythingInOrder() {
        XCTAssertEqual(ChoiceFilter.matches(entries, query: "  "), entries)
    }

    func testBestMatchesComeFirst() {
        XCTAssertEqual(titles("steuer"), ["Steuer 2026", "Vor-Steuer", "Umsatzsteuer"])
        XCTAssertEqual(titles("kast"), ["Kasten", "Elektro Kästner"])
        XCTAssertEqual(titles("xyz"), [])
    }

    func testNewEntryOnlyForUnknownNames() {
        XCTAssertEqual(ChoiceFilter.newName(for: " Reise ", existing: entries), "Reise")
        XCTAssertNil(ChoiceFilter.newName(for: "bescheid", existing: entries))
        XCTAssertNil(ChoiceFilter.newName(for: "   ", existing: entries))
        XCTAssertEqual(ChoiceFilter.newName(for: "Beschei", existing: entries), "Beschei")
    }

    func testKeyboardStopsAtBothEnds() {
        XCTAssertEqual(ChoiceFilter.movedHighlight(nil, by: 1, count: 3), 0)
        XCTAssertEqual(ChoiceFilter.movedHighlight(nil, by: -1, count: 3), 2)
        XCTAssertEqual(ChoiceFilter.movedHighlight(2, by: 1, count: 3), 2)
        XCTAssertEqual(ChoiceFilter.movedHighlight(0, by: -1, count: 3), 0)
        XCTAssertEqual(ChoiceFilter.movedHighlight(8, by: 0, count: 3), 2)
        XCTAssertNil(ChoiceFilter.movedHighlight(0, by: 1, count: 0))
    }

    func testSortingIgnoresCapitals() {
        let mixed = [ChoiceEntry(id: 1, title: "b"), ChoiceEntry(id: 2, title: "A"), ChoiceEntry(id: 3, title: "C")]
        XCTAssertEqual(ChoiceEntry.sorted(mixed).map { $0.id }, [2, 1, 3])
    }
}

final class DetailLayoutTests: XCTestCase {
    func testInspectorFloatsBelowThresholdAndStartsClosed() {
        var inspector = InspectorVisibility()
        inspector.setWindowWidth(1100)
        XCTAssertFalse(inspector.isFloating)
        XCTAssertTrue(inspector.isOpen)

        inspector.setWindowWidth(1099)
        XCTAssertTrue(inspector.isFloating)
        XCTAssertFalse(inspector.isOpen)
        inspector.setOpen(true)
        inspector.setWindowWidth(1000)
        XCTAssertTrue(inspector.isOpen, "Resizing alone must not close it")

        inspector.documentClosed()
        XCTAssertFalse(inspector.isOpen)
        inspector.setWindowWidth(1320)
        XCTAssertTrue(inspector.isOpen, "The column is still the way it was left")
    }

    func testClosedColumnStaysClosed() {
        var inspector = InspectorVisibility()
        inspector.setWindowWidth(1320)
        inspector.setOpen(false)
        inspector.setWindowWidth(960)
        inspector.setOpen(true)
        inspector.setWindowWidth(1320)
        XCTAssertFalse(inspector.isOpen)
        inspector.documentClosed()
        XCTAssertFalse(inspector.isOpen)
    }

    private func layout(_ width: CGFloat, isOpen: Bool, isFloating: Bool) -> DetailLayout {
        DetailLayout.compute(
            size: CGSize(width: width, height: 784), inspectorWidth: 332, isInspectorOpen: isOpen, isFloating: isFloating
        )
    }

    func testStripPushesDocumentAndInspectorDown() {
        func layout(isOpen: Bool, isFloating: Bool, strip: CGFloat) -> DetailLayout {
            DetailLayout.compute(
                size: CGSize(width: 960, height: 560), inspectorWidth: 332, isInspectorOpen: isOpen, isFloating: isFloating,
                stripHeight: strip
            )
        }
        let column = layout(isOpen: true, isFloating: false, strip: 44)
        XCTAssertEqual(column.strip, CGRect(x: 14, y: 8, width: 930, height: 44))
        XCTAssertEqual(column.stage, CGRect(x: 14, y: 62, width: 584, height: 484))
        XCTAssertEqual(column.inspector, CGRect(x: 612, y: 62, width: 332, height: 484))
        let floating = layout(isOpen: true, isFloating: true, strip: 44)
        XCTAssertEqual(floating.stage, CGRect(x: 14, y: 62, width: 930, height: 484))
        XCTAssertEqual(floating.inspector, CGRect(x: 602, y: 72, width: 332, height: 464))
        XCTAssertEqual(layout(isOpen: false, isFloating: false, strip: 0).stage, CGRect(x: 14, y: 8, width: 930, height: 538))
    }

    func testColumnTakesRoomFromTheDocument() {
        let open = layout(1064, isOpen: true, isFloating: false)
        XCTAssertEqual(open.stage, CGRect(x: 14, y: 8, width: 688, height: 762))
        XCTAssertEqual(open.inspector, CGRect(x: 716, y: 8, width: 332, height: 762))
        XCTAssertEqual(layout(1064, isOpen: false, isFloating: false).stage.width, 1034)
    }

    func testFloatingInspectorLeavesTheDocumentAlone() {
        let open = layout(704, isOpen: true, isFloating: true), closed = layout(704, isOpen: false, isFloating: true)
        XCTAssertEqual(open.stage, closed.stage)
        XCTAssertEqual(open.stage.width, 674)
        XCTAssertTrue(open.stage.contains(open.inspector))
        XCTAssertEqual(open.inspector.width, 332)
        XCTAssertGreaterThanOrEqual(layout(200, isOpen: true, isFloating: true).inspector.width, 0)
        XCTAssertGreaterThanOrEqual(layout(10, isOpen: true, isFloating: false).stage.width, 0)
    }

    func testBreadcrumbGivesWayStepByStep() {
        func crumbs(_ available: CGFloat) -> BreadcrumbLayout {
            BreadcrumbLayout.compute(available: available, parentWidth: 120, titleWidth: 240)
        }
        XCTAssertEqual(crumbs(400), BreadcrumbLayout(showsParent: true, titleWidth: 240))
        XCTAssertEqual(crumbs(300), BreadcrumbLayout(showsParent: true, titleWidth: 180))
        XCTAssertEqual(crumbs(200), BreadcrumbLayout(showsParent: false, titleWidth: 200))
        XCTAssertEqual(crumbs(40), BreadcrumbLayout(showsParent: false, titleWidth: 0))
        XCTAssertEqual(crumbs(-20), BreadcrumbLayout(showsParent: false, titleWidth: 0))
        XCTAssertEqual(
            BreadcrumbLayout.compute(available: 160, parentWidth: 120, titleWidth: 30),
            BreadcrumbLayout(showsParent: true, titleWidth: 30)
        )
    }

    func testOnlyVisiblePagesAreFilled() {
        func rows(_ offset: CGFloat, count: Int = 50) -> Range<Int> {
            VisibleRows.range(offset: offset, height: 300, firstRowTop: 18, rowPitch: 100, count: count)
        }
        XCTAssertEqual(rows(0), 0..<3)
        XCTAssertEqual(rows(18), 0..<3)
        XCTAssertEqual(rows(20), 0..<4)
        XCTAssertEqual(rows(1000), 9..<13)
        XCTAssertEqual(rows(0, count: 2), 0..<2)
        XCTAssertEqual(rows(-500), 0..<0)
        XCTAssertEqual(rows(99_999), 50..<50)
        XCTAssertEqual(rows(0, count: 0), 0..<0)
    }

    func testTagsWrap() {
        let frames = WrappingRows.frames(widths: [120, 120, 110, 400], available: 296, height: 27, spacing: 6, lineSpacing: 6)
        XCTAssertEqual(frames, [
            CGRect(x: 0, y: 0, width: 120, height: 27), CGRect(x: 126, y: 0, width: 120, height: 27),
            CGRect(x: 0, y: 33, width: 110, height: 27), CGRect(x: 0, y: 66, width: 296, height: 27)
        ])
        XCTAssertEqual(WrappingRows.frames(widths: [], available: 296, height: 27, spacing: 6, lineSpacing: 6), [])
    }

    func testFileSummary() {
        XCTAssertEqual(
            FileSummary.text(mimeType: "application/pdf", fileName: "a.pdf", pageCount: 2, size: "180 KB"),
            "PDF · 2 Seiten · 180 KB"
        )
        XCTAssertEqual(FileSummary.text(mimeType: "application/pdf", fileName: nil, pageCount: 1, size: nil), "PDF · 1 Seite")
        XCTAssertEqual(FileSummary.text(mimeType: "application/x-odt", fileName: "Brief.odt", pageCount: nil, size: ""), "ODT")
        XCTAssertEqual(FileSummary.text(mimeType: nil, fileName: nil, pageCount: 0, size: nil), "Datei")
    }
}
