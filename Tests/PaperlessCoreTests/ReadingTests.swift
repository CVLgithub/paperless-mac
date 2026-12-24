import CoreGraphics
import Foundation
import XCTest
@testable import PaperlessCore

final class ReadingTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var waiting: [() -> Void] = []
    private let home = VersionReadMarks.account(serverURL: "https://a.example", username: "erika")
    private let work = VersionReadMarks.account(serverURL: "https://b.example", username: "erika")

    override func setUp() {
        super.setUp()
        suiteName = "paperless-mac-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        waiting = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeMemory(_ account: ReadingAccount) -> ReadingMemory {
        let memory = ReadingMemory(defaults: defaults, schedule: { [weak self] in self?.waiting.append($0) })
        memory.select(account)
        return memory
    }

    private func day(_ number: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(number) * 86_400) }

    // MARK: - Where to go on

    func testReadingGoesOnWhereItStopped() {
        let mark = ReadingMark(documentID: 7, page: 12, pageCount: 48, openedAt: nil)
        XCTAssertEqual(mark.startPage(of: 48), 12)
        XCTAssertEqual(mark.progressText, "Seite 12 von 48")
    }

    func testFirstAndLastPageBeginAtTheFront() {
        for page in [1, 48] {
            let mark = ReadingMark(documentID: 7, page: page, pageCount: 48, openedAt: nil)
            XCTAssertNil(mark.startPage(of: 48))
            XCTAssertNil(mark.progressText)
        }
        XCTAssertNil(ReadingMark(documentID: 7, page: 1, pageCount: 1, openedAt: nil).startPage(of: 1))
    }

    func testNewVersionWithFewerPagesEndsAtItsLastPage() {
        let mark = ReadingMark(documentID: 7, page: 40, pageCount: 48, openedAt: nil)
        XCTAssertEqual(mark.startPage(of: 30), 30)
        XCTAssertEqual(mark.startPage(of: 60), 40)
        XCTAssertNil(mark.startPage(of: 1))
        XCTAssertNil(mark.startPage(of: 0))
    }

    func testImpossiblePagesAreCorrected() {
        let mark = ReadingMark(documentID: 7, page: 90, pageCount: 48, openedAt: nil)
        XCTAssertEqual(mark.page, 48)
        XCTAssertEqual(ReadingMark(documentID: 7, page: -3, pageCount: 0, openedAt: nil).page, 1)
    }

    // MARK: - List of opened documents

    func testLastOpenedDocumentComesFirst() {
        var history = ReadingHistory()
        for id in [1, 2, 3] { history.open(id, page: 1, pageCount: 5, at: day(id)) }
        history.open(1, page: 2, pageCount: 5, at: day(4))
        XCTAssertEqual(history.recentIDs, [1, 3, 2])
        XCTAssertTrue(history.read(3, page: 4, pageCount: 5))
        XCTAssertFalse(history.read(3, page: 4, pageCount: 5))
        XCTAssertEqual(history.recentIDs, [1, 3, 2], "Blättern ändert die Reihenfolge nicht.")
        XCTAssertEqual(history.mark(for: 3)?.page, 4)
    }

    func testEmptiedListKeepsThePages() {
        var history = ReadingHistory()
        history.open(1, page: 3, pageCount: 5, at: day(1))
        history.open(2, page: 1, pageCount: 5, at: day(2))
        history.removeFromList { _ in true }
        XCTAssertEqual(history.recentIDs, [])
        XCTAssertEqual(history.mark(for: 1)?.startPage(of: 5), 3)
        XCTAssertNil(history.mark(for: 2), "Ohne Seite und ohne Liste gibt es nichts zu merken.")

        XCTAssertTrue(history.read(1, page: 4, pageCount: 5))
        XCTAssertEqual(history.recentIDs, [], "Weiterlesen im offenen Dokument füllt die Liste nicht wieder.")
        history.open(1, page: 4, pageCount: 5, at: day(3))
        XCTAssertEqual(history.recentIDs, [1])
    }

    func testOnlyTheLatestMarksStay() {
        var history = ReadingHistory()
        for id in 1...(ReadingHistory.limit + 20) { history.open(id, page: 2, pageCount: 9, at: day(id)) }
        XCTAssertEqual(history.marks.count, ReadingHistory.limit)
        XCTAssertNil(history.mark(for: 20))
        XCTAssertNotNil(history.mark(for: 21))
        XCTAssertTrue(history.read(5, page: 3, pageCount: 9))
        XCTAssertEqual(history.marks.count, ReadingHistory.limit)
        XCTAssertEqual(history.mark(for: 5)?.page, 3)
    }

    func testOnlyNumbersAreStored() {
        var history = ReadingHistory()
        history.open(1, page: 3, pageCount: 5, at: day(1))
        history.open(2, page: 1, pageCount: 1, at: day(2))
        history.removeFromList { $0 == 1 }
        XCTAssertEqual(history.stored, [[2, 1, 1, 172_800], [1, 3, 5, 0]])
        XCTAssertEqual(ReadingHistory(stored: history.stored), history)
    }

    func testDamagedEntriesAreLeftOut() {
        let history = ReadingHistory(stored: [[1, 3, 5, 86_400], [], [2, 3], [0, 1, 1, 1], [1, 4, 5, 86_400], [3, 9, 4, -5]])
        XCTAssertEqual(history.marks, [
            ReadingMark(documentID: 1, page: 3, pageCount: 5, openedAt: day(1)),
            ReadingMark(documentID: 3, page: 4, pageCount: 4, openedAt: nil)
        ])
    }

    // MARK: - Accounts and storage

    func testManyPagesAreWrittenOnce() {
        let memory = makeMemory(.user(home))
        let bookmark = memory.bookmark(for: 7)
        bookmark?.open(page: 1, of: 48)
        for page in 2...12 { bookmark?.read(page: page, of: 48) }
        XCTAssertEqual(waiting.count, 1)
        XCTAssertNil(makeMemory(.user(home)).history.mark(for: 7), "Noch nicht geschrieben.")
        XCTAssertEqual(memory.bookmark(for: 7)?.startPage(of: 48), 12, "Ein zweites Fenster weiß es sofort.")

        waiting.removeFirst()()
        XCTAssertEqual(makeMemory(.user(home)).history.mark(for: 7)?.page, 12)
        bookmark?.read(page: 13, of: 48)
        XCTAssertEqual(waiting.count, 1)
    }

    func testThePageTheViewCameToByItselfIsNotRead() {
        let memory = makeMemory(.user(home))
        let bookmark = memory.bookmark(for: 7)
        bookmark?.open(page: 8, of: 48)
        // Page 8 is at the top, but page 9 lies in the middle.
        bookmark?.arrive(at: 9, of: 48)
        bookmark?.read(page: 9, of: 48)
        XCTAssertEqual(memory.history.mark(for: 7)?.page, 8)
        bookmark?.read(page: 10, of: 48)
        bookmark?.read(page: 9, of: 48)
        XCTAssertEqual(memory.history.mark(for: 7)?.page, 9)
    }

    func testAWindowThatStandsStillDoesNotSetTheOtherBack() {
        let memory = makeMemory(.user(home))
        let main = memory.bookmark(for: 7), other = memory.bookmark(for: 7)
        main?.open(page: 1, of: 48)
        other?.open(page: 1, of: 48)
        other?.read(page: 30, of: 48)
        main?.read(page: 1, of: 48)
        XCTAssertEqual(memory.history.mark(for: 7)?.page, 30)
        main?.read(page: 2, of: 48)
        XCTAssertEqual(memory.history.mark(for: 7)?.page, 2)
    }

    func testQuittingWritesWhatIsWaiting() {
        let memory = makeMemory(.user(home))
        memory.bookmark(for: 7)?.open(page: 5, of: 48)
        memory.save()
        XCTAssertEqual(makeMemory(.user(home)).history.mark(for: 7)?.page, 5)
    }

    func testAccountsDoNotMix() {
        let memory = makeMemory(.user(home))
        let former = memory.bookmark(for: 7)
        former?.open(page: 5, of: 48)
        memory.select(.user(work))
        XCTAssertNil(memory.bookmark(for: 7)?.startPage(of: 48))

        // The page turns once more while the old document is taken off the screen.
        former?.read(page: 1, of: 48)
        former?.open(page: 1, of: 48)
        XCTAssertNil(former?.startPage(of: 48))
        XCTAssertTrue(memory.history.marks.isEmpty)
        memory.select(.user(home))
        XCTAssertEqual(memory.bookmark(for: 7)?.startPage(of: 48), 5)
    }

    func testDemoStaysInMemory() {
        let memory = makeMemory(.demo)
        memory.bookmark(for: 7)?.open(page: 5, of: 48)
        XCTAssertEqual(memory.history.recentIDs, [7])
        XCTAssertTrue(waiting.isEmpty)
        memory.save()
        memory.select(.user(home))
        XCTAssertTrue(memory.history.marks.isEmpty)
        memory.select(.demo)
        XCTAssertTrue(memory.history.marks.isEmpty)
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?.keys.first { $0.hasPrefix(ReadingMemory.keyPrefix) })
    }

    func testNobodyIsRemembered() {
        XCTAssertNil(makeMemory(.nobody).bookmark(for: 7))
    }

    func testSigningOutDeletesTheMarksOfTheAccount() {
        let other = makeMemory(.user(work))
        other.bookmark(for: 3)?.open(page: 2, of: 9)
        other.save()

        let memory = makeMemory(.user(home))
        let bookmark = memory.bookmark(for: 7)
        bookmark?.open(page: 5, of: 48)
        memory.save()
        bookmark?.read(page: 6, of: 48)
        memory.forget(accounts: [home])
        bookmark?.read(page: 7, of: 48)
        waiting.forEach { $0() }
        memory.save()
        XCTAssertTrue(makeMemory(.user(home)).history.marks.isEmpty)
        XCTAssertEqual(makeMemory(.user(work)).history.recentIDs, [3])
    }

    func testDeletedDocumentsLeaveTheList() {
        let memory = makeMemory(.user(home))
        for id in [1, 2, 3] { memory.bookmark(for: id)?.open(page: 2, of: 9) }
        memory.removeFromList([2])
        XCTAssertEqual(memory.history.recentIDs, [3, 1])
        XCTAssertEqual(memory.bookmark(for: 2)?.startPage(of: 9), 2, "Aus dem Papierkorb zurück geht es dort weiter.")
        memory.clearList()
        XCTAssertEqual(memory.history.recentIDs, [])
        memory.save()
        XCTAssertEqual(makeMemory(.user(home)).history.recentIDs, [])
    }

    // MARK: - Two pages

    func testTwoPagesNeedRoomAndPages() {
        XCTAssertTrue(TwoPageLayout.fits(width: 500, pageCount: 3))
        XCTAssertFalse(TwoPageLayout.fits(width: 499, pageCount: 3))
        XCTAssertFalse(TwoPageLayout.fits(width: 900, pageCount: 2))
    }

    func testLastPageCountsBesideTheOneBefore() {
        // 1 · 2 3 · 4 5
        XCTAssertEqual(TwoPageLayout.pageRead(current: 4, of: 5, isTwoUp: true, isAtEnd: false), 5)
        XCTAssertEqual(TwoPageLayout.pageRead(current: 2, of: 5, isTwoUp: true, isAtEnd: false), 2)
        XCTAssertEqual(TwoPageLayout.pageRead(current: 1, of: 5, isTwoUp: true, isAtEnd: false), 1)
        XCTAssertEqual(TwoPageLayout.pageRead(current: 4, of: 5, isTwoUp: false, isAtEnd: false), 4)
        // 1 · 2 3 · 4
        XCTAssertEqual(TwoPageLayout.pageRead(current: 4, of: 4, isTwoUp: true, isAtEnd: false), 4)
        XCTAssertEqual(TwoPageLayout.pageRead(current: 2, of: 4, isTwoUp: true, isAtEnd: false), 2)
    }

    func testTheEndInViewIsTheLastPage() {
        // Slides are so low that the last one stays below the middle of the view.
        XCTAssertEqual(TwoPageLayout.pageRead(current: 46, of: 48, isTwoUp: false, isAtEnd: true), 48)
        XCTAssertEqual(TwoPageLayout.pageRead(current: 44, of: 48, isTwoUp: true, isAtEnd: true), 48)
    }

    func testTwoPagesAreRememberedForAllDocuments() {
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertFalse(preferences.pdfTwoPages)
        preferences.pdfTwoPages = true
        XCTAssertTrue(AppPreferences(defaults: defaults).pdfTwoPages)
    }

    // MARK: - Table of contents

    private final class Node {
        let title: String?
        let page: Int?
        var children: [Node]
        init(_ title: String?, _ page: Int?, _ children: [Node] = []) {
            self.title = title
            self.page = page
            self.children = children
        }
    }

    private func flatten(_ nodes: [Node], limit: Int = 100) -> [OutlineEntry] {
        OutlineRows.flatten(nodes, limit: limit, children: { $0.children }, entry: { node, level in
            OutlineRows.title(node.title, page: node.page).map { OutlineEntry(title: $0, level: level, page: node.page) }
        })
    }

    func testSectionsFollowTheirChapter() {
        let rows = flatten([
            Node("1  Grundlagen\n", 2, [Node("1.1 Begriffe", 3), Node(nil, nil, [Node("1.2 Beispiele", 5)])]),
            Node("", 7)
        ])
        XCTAssertEqual(rows, [
            OutlineEntry(title: "1 Grundlagen", level: 0, page: 2),
            OutlineEntry(title: "1.1 Begriffe", level: 1, page: 3),
            OutlineEntry(title: "1.2 Beispiele", level: 1, page: 5),
            OutlineEntry(title: "Seite 7", level: 0, page: 7)
        ])
    }

    func testContentsThatLeadNowhereAreNone() {
        XCTAssertEqual(flatten([Node("Anhang", nil), Node("Mehr", nil, [Node("Noch mehr", nil)])]), [])
        XCTAssertEqual(flatten([]), [])
    }

    func testContentsThatLeadBackToThemselvesEnd() {
        let node = Node("Kreis", 1)
        node.children = [node, node]
        XCTAssertEqual(flatten([node], limit: 50).count, 50)
        node.children = []
    }

    func testCurrentSection() {
        let entries = [(2, 0), (3, 1), (3, 1), (nil, 0), (7, 0), (9, 1)].map { (page: Int?, level: Int) in
            OutlineEntry(title: "T", level: level, page: page)
        }
        XCTAssertNil(OutlineRows.currentRow(in: entries, page: 1))
        XCTAssertEqual(OutlineRows.currentRow(in: entries, page: 2), 0)
        XCTAssertEqual(OutlineRows.currentRow(in: entries, page: 3), 1, "Auf einer Seite gilt der erste Abschnitt.")
        XCTAssertEqual(OutlineRows.currentRow(in: entries, page: 5), 2)
        XCTAssertEqual(OutlineRows.currentRow(in: entries, page: 8), 4)
        XCTAssertEqual(OutlineRows.currentRow(in: entries, page: 40), 5)
    }

    func testClickedSectionStaysMarkedWhileItsPageIsInView() {
        let entries = [2, 3, 3, 7].map { OutlineEntry(title: "T", level: 0, page: $0) }
        var selection = OutlineSelection()
        selection.click(2, page: 3, landing: 3)
        XCTAssertEqual(selection.row(in: entries, page: 3), 2)
        XCTAssertEqual(selection.row(in: entries, page: 4), 2)
        XCTAssertEqual(selection.row(in: entries, page: 3), 1, "Später zählt wieder nur die Seite.")

        // The end of the document: page 6 still fills most of the view.
        selection.click(3, page: 7, landing: 6)
        XCTAssertEqual(selection.row(in: entries, page: 6), 3)
        XCTAssertEqual(selection.row(in: entries, page: 5), 2)
    }

    // MARK: - Windows

    private let builtIn = CGRect(x: 0, y: 70, width: 1440, height: 807)
    private let second = CGRect(x: 1440, y: 0, width: 2560, height: 1417)
    private let smallest = CGSize(width: 960, height: 620)

    func testWindowOpensWhereItWas() {
        let onSecond = CGRect(x: 1800, y: 200, width: 1500, height: 1000)
        XCTAssertEqual(WindowPlacement.frame(remembered: onSecond, screens: [builtIn, second], minSize: smallest), onSecond)
    }

    func testWindowOfAMissingScreenOpensInTheMiddle() {
        let onSecond = CGRect(x: 1800, y: 200, width: 1200, height: 700)
        XCTAssertEqual(
            WindowPlacement.frame(remembered: onSecond, screens: [builtIn], minSize: smallest),
            CGRect(x: 120, y: 124, width: 1200, height: 700)
        )
        let large = CGRect(x: 1800, y: 200, width: 2000, height: 1300)
        XCTAssertEqual(
            WindowPlacement.frame(remembered: large, screens: [builtIn], minSize: smallest), builtIn,
            "Größer als der Bildschirm wird es nicht."
        )
    }

    func testWindowKeepsItsTitleBarInReach() {
        // Pushed out to the right and to the bottom, but the title bar can be taken hold of.
        let pushed = CGRect(x: 1200, y: -300, width: 1000, height: 700)
        XCTAssertEqual(WindowPlacement.frame(remembered: pushed, screens: [builtIn], minSize: smallest), pushed)
        // Only the lower part is in sight.
        let tooHigh = CGRect(x: 200, y: 800, width: 1000, height: 700)
        XCTAssertEqual(
            WindowPlacement.frame(remembered: tooHigh, screens: [builtIn], minSize: smallest),
            CGRect(x: 220, y: 124, width: 1000, height: 700)
        )
    }

    func testDamagedFramesAreNotUsed() {
        for frame in [CGRect.zero, .null, .infinite, CGRect(x: CGFloat.nan, y: 0, width: 900, height: 700)] {
            XCTAssertNil(WindowPlacement.frame(remembered: frame, screens: [builtIn], minSize: smallest))
        }
        XCTAssertNil(WindowPlacement.frame(remembered: builtIn, screens: [], minSize: smallest))
        XCTAssertEqual(
            WindowPlacement.frame(remembered: CGRect(x: 100, y: 100, width: 300, height: 200), screens: [builtIn], minSize: smallest)?.size,
            smallest
        )
    }

    func testShortRowHasMoreCardsInWideWindows() {
        XCTAssertEqual(CardGridLayout(available: 1700).columns, 6)
        XCTAssertEqual(CardGridLayout(available: 1700, mostColumns: 8).columns, 8)
        XCTAssertEqual(CardGridLayout(available: 1300, mostColumns: 8).columns, 7)
        XCTAssertEqual(CardGridLayout(available: 900, mostColumns: 8).columns, 5)
    }
}
