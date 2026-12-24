import Foundation
import XCTest
@testable import PaperlessCore

final class ChangeCoalescerTests: XCTestCase {
    private var passes: [() -> Void] = []
    private var delivered: [StateChange] = []

    private func makeCoalescer() -> ChangeCoalescer {
        passes = []
        delivered = []
        return ChangeCoalescer(
            schedule: { [weak self] pass in self?.passes.append(pass) },
            deliver: { [weak self] change in self?.delivered.append(change) }
        )
    }

    func testManyChangesInOnePassAreDeliveredOnce() {
        let coalescer = makeCoalescer()
        coalescer.add(.documents)
        coalescer.add(.selection)
        coalescer.add([.documents, .badges])
        XCTAssertEqual(passes.count, 1)
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertTrue(coalescer.hasPendingChanges)

        passes.removeFirst()()
        XCTAssertEqual(delivered, [[.documents, .selection, .badges]])
        XCTAssertFalse(coalescer.hasPendingChanges)
    }

    func testFlushDeliversAtOnceAndThePassHasNothingLeft() {
        let coalescer = makeCoalescer()
        coalescer.add(.tasks)
        coalescer.flush()
        XCTAssertEqual(delivered, [.tasks])

        passes.removeFirst()()
        XCTAssertEqual(delivered, [.tasks])
        coalescer.add(.uploads)
        XCTAssertEqual(passes.count, 1)
    }

    func testChangeMadeWhileDeliveringFormsTheNextPass() {
        var coalescer: ChangeCoalescer!
        var passes: [() -> Void] = []
        var delivered: [StateChange] = []
        coalescer = ChangeCoalescer(schedule: { passes.append($0) }, deliver: { change in
            delivered.append(change)
            if change == .navigation { coalescer.add(.documents) }
        })
        coalescer.add(.navigation)
        passes.removeFirst()()
        XCTAssertEqual(delivered, [.navigation])
        XCTAssertEqual(passes.count, 1)
        passes.removeFirst()()
        XCTAssertEqual(delivered, [.navigation, .documents])
    }

    func testEmptyChangeSchedulesNothing() {
        let coalescer = makeCoalescer()
        coalescer.add([])
        XCTAssertTrue(passes.isEmpty)
    }
}

final class DocumentListUpdateTests: XCTestCase {
    private func group(_ key: DocumentTimeGroup.Key, _ ids: [Int], title: String = "Dokument") -> DocumentTimeGroup {
        DocumentTimeGroup(
            key: key,
            label: key.rawValue,
            documents: ids.map { PaperlessDocument(id: $0, title: title) }
        )
    }

    /// Applies the changes the way AppKit does: deletions first, with the old positions.
    private func apply(_ update: DocumentListUpdate, old: [DocumentTimeGroup], new: [DocumentTimeGroup]) -> [[Int]]? {
        guard case .partial(let changes) = update else { return nil }
        var ids = old.map { $0.documents.map { $0.id } }
        for position in changes.deletedItems.sorted(by: { ($0.section, $0.item) > ($1.section, $1.item) }) {
            ids[position.section].remove(at: position.item)
        }
        for section in changes.deletedSections.reversed() { ids.remove(at: section) }
        for section in changes.insertedSections { ids.insert(new[section].documents.map { $0.id }, at: section) }
        for position in changes.insertedItems.sorted(by: { ($0.section, $0.item) < ($1.section, $1.item) }) {
            ids[position.section].insert(new[position.section].documents[position.item].id, at: position.item)
        }
        return ids
    }

    private func assertPartial(_ old: [DocumentTimeGroup], _ new: [DocumentTimeGroup], line: UInt = #line) {
        let result = apply(.between(old: old, new: new), old: old, new: new)
        XCTAssertEqual(result, new.map { $0.documents.map { $0.id } }, line: line)
    }

    func testSamePlacesAreUnchangedEvenWithOtherContent() {
        let old = [group(.today, [1, 2]), group(.older, [3])]
        let new = [group(.today, [1, 2], title: "Neu"), group(.older, [3])]
        XCTAssertEqual(DocumentListUpdate.between(old: old, new: new), .unchanged)
    }

    func testDeletionAndInsertionReachTheNewList() {
        assertPartial([group(.today, [1, 2, 3])], [group(.today, [1, 3])])
        assertPartial([group(.today, [1, 2])], [group(.today, [9, 1, 2])])
        assertPartial([group(.today, [1, 2, 3, 4])], [group(.today, [8, 1, 4, 9])])
    }

    func testMorePagesAreInsertedAtTheEnd() {
        assertPartial([group(.older, Array(1...50))], [group(.older, Array(1...100))])
    }

    func testSectionsComeAndGo() {
        assertPartial([group(.today, [1]), group(.older, [2, 3])], [group(.older, [2, 3])])
        assertPartial([group(.older, [2, 3])], [group(.today, [1]), group(.older, [2, 3])])
        assertPartial(
            [group(.today, [1]), group(.older, [2, 3])],
            [group(.week, [4, 5]), group(.older, [3, 6])]
        )
    }

    func testLargeOrUnclearChangesReload() {
        let many = Array(1...100)
        XCTAssertEqual(DocumentListUpdate.between(old: [], new: [group(.all, [1])]), .reload)
        XCTAssertEqual(DocumentListUpdate.between(old: [group(.all, [1])], new: []), .reload)
        XCTAssertEqual(DocumentListUpdate.between(old: [group(.all, [1, 2])], new: [group(.all, [2, 1])]), .reload)
        XCTAssertEqual(DocumentListUpdate.between(old: [group(.all, [1, 1])], new: [group(.all, [1])]), .reload)
        XCTAssertEqual(DocumentListUpdate.between(old: [group(.all, many)], new: [group(.all, Array(1...50))]), .reload)
        XCTAssertEqual(DocumentListUpdate.between(old: [group(.today, [1])], new: [group(.older, [1])]), .reload)
    }
}

final class DocumentGroupCacheTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar
    }()

    private func documents(_ range: ClosedRange<Int>, now: Date) -> [PaperlessDocument] {
        range.map { id in
            let day = calendar.date(byAdding: .day, value: -(id / 5), to: now) ?? now
            return PaperlessDocument(id: id, title: "Dokument \(id)", added: DateFormatting.formatISO8601(day))
        }
    }

    func testGrowingListMatchesFullGrouping() {
        let now = Date()
        let all = documents(1...80, now: now)
        var cache = DocumentGroupCache()
        for count in [20, 20, 45, 80, 30] {
            let part = Array(all.prefix(count))
            XCTAssertEqual(
                cache.grouped(documents: part, sortField: "-created", now: now, calendar: calendar),
                DocumentGrouper.groupByRecency(documents: part, sortField: "-created", now: now, calendar: calendar)
            )
        }
    }

    func testNewDayAndOtherSortingGroupAnew() {
        let now = Date()
        let list = documents(1...12, now: now)
        var cache = DocumentGroupCache()
        _ = cache.grouped(documents: list, sortField: "-created", now: now, calendar: calendar)

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        XCTAssertEqual(
            cache.grouped(documents: list, sortField: "-created", now: tomorrow, calendar: calendar),
            DocumentGrouper.groupByRecency(documents: list, sortField: "-created", now: tomorrow, calendar: calendar)
        )
        XCTAssertEqual(
            cache.grouped(documents: list, sortField: "title", now: tomorrow, calendar: calendar).map { $0.key },
            [.all]
        )
    }

    func testChangedDocumentIsShown() {
        let now = Date()
        var list = documents(1...3, now: now)
        var cache = DocumentGroupCache()
        _ = cache.grouped(documents: list, sortField: nil, now: now, calendar: calendar)
        list[1] = list[1].withTitle("Umbenannt")
        let shown = cache.grouped(documents: list, sortField: nil, now: now, calendar: calendar).flatMap { $0.documents }
        XCTAssertTrue(shown.contains { $0.title == "Umbenannt" })
    }
}

final class DocumentSelectionTests: XCTestCase {
    func testSelectionLosesDocumentsThatLeftTheList() {
        let documents = [1, 2, 3].map { PaperlessDocument(id: $0) }
        XCTAssertEqual(DocumentSelection.pruned([2, 3, 7], to: documents), [2, 3])
        XCTAssertEqual(DocumentSelection.pruned([7], to: documents), [])
        XCTAssertEqual(DocumentSelection.pruned([], to: documents), [])
    }

    func testPagesDoNotRepeatDocuments() {
        let first = [1, 2, 3].map { PaperlessDocument(id: $0) }
        let second = [3, 4].map { PaperlessDocument(id: $0) }
        XCTAssertEqual(DocumentSelection.appending(second, to: first).map { $0.id }, [1, 2, 3, 4])
    }
}

final class DocumentDraftTests: XCTestCase {
    private func draft(_ title: String, content: String = "", tags: [Int] = []) -> DocumentDraft {
        DocumentDraft.from(PaperlessDocument(id: 1, title: title, content: content, tags: tags))
    }

    func testInputDuringSaveIsKept() {
        let sent = draft("Rechnung", tags: [1])
        var current = sent
        current.title = "Rechnung Mai"
        // The server cleans up the title and adds a tag.
        let server = draft("Rechnung.", tags: [1, 5])

        let merged = DocumentDraft.merged(sent: sent, current: current, server: server)
        XCTAssertEqual(merged.title, "Rechnung Mai")
        XCTAssertEqual(merged.tags, [1, 5])
        XCTAssertNotEqual(merged, server, "Die neue Eingabe muss als ungespeichert gelten.")
    }

    func testWithoutInputTheServerWins() {
        let sent = draft("Alt")
        let server = draft("Neu", content: "Text")
        XCTAssertEqual(DocumentDraft.merged(sent: sent, current: sent, server: server), server)
    }

    func testClearedFieldIsKept() {
        var sent = draft("Titel")
        sent.correspondent = 4
        var current = sent
        current.correspondent = nil
        XCTAssertNil(DocumentDraft.merged(sent: sent, current: current, server: sent).correspondent)
    }

    /// Both are saved as whole lists. An undo while something else is picked must not be lost with the next save.
    func testPickedTagsAndFieldsDoNotUndoWhatTheServerGotSince() {
        func fields(_ values: [Int: String]) -> [CustomFieldInstance] {
            values.sorted { $0.key < $1.key }.map { CustomFieldInstance(field: $0.key, value: .string($0.value)) }
        }
        var sent = draft("Titel", tags: [1, 2, 3])
        sent.customFields = fields([1: "a", 2: "b", 3: "c"])
        var current = sent
        current.tags = [1, 3, 9]
        current.customFields = fields([1: "neu", 2: "b", 5: "e"])
        var server = draft("Titel", tags: [2, 3, 4])
        server.customFields = fields([1: "a", 2: "alt", 3: "c", 4: "d"])

        let merged = DocumentDraft.merged(sent: sent, current: current, server: server)
        XCTAssertEqual(merged.tags, [3, 4, 9])
        XCTAssertEqual(merged.customFields, fields([1: "neu", 2: "alt", 4: "d", 5: "e"]))
        // What went away on the server and was not touched here stays away.
        server.customFields = []
        XCTAssertEqual(DocumentDraft.merged(sent: sent, current: current, server: server).customFields, fields([1: "neu", 5: "e"]))
    }
}

final class PageArrangementTests: XCTestCase {
    private func ids(_ arrangement: PageArrangement) -> [Int] { arrangement.pages.map { $0.id } }

    func testMovingKeepsPageIdentityAndSelection() {
        var pages = PageArrangement(rotations: [0, 90, 0, 0])
        XCTAssertEqual(pages.moveLeft([1, 2]), [0, 1])
        XCTAssertEqual(ids(pages), [1, 2, 0, 3])
        XCTAssertEqual(pages.pages[0].rotation, 90)
        XCTAssertEqual(pages.moveRight([0, 2]), [1, 3])
        XCTAssertEqual(ids(pages), [2, 1, 3, 0])
    }

    func testMovingStopsAtTheEdges() {
        var pages = PageArrangement(rotations: [0, 0, 0])
        XCTAssertEqual(pages.moveLeft([0, 1]), [0, 1])
        XCTAssertEqual(pages.moveRight([2]), [2])
        XCTAssertEqual(ids(pages), [0, 1, 2])
    }

    func testRotationStaysWithinOneTurn() {
        var pages = PageArrangement(rotations: [0, 270])
        pages.rotate([0], by: -90)
        pages.rotate([1, 9], by: 90)
        XCTAssertEqual(pages.pages.map { $0.rotation }, [270, 0])
    }

    func testDeletedPageNeverGivesItsIdentityToAnother() {
        var pages = PageArrangement(rotations: [0, 0, 0])
        XCTAssertEqual(pages.delete([1]), 1)
        XCTAssertEqual(ids(pages), [0, 2])
        XCTAssertEqual(pages.delete([1]), 0)
        XCTAssertNil(pages.delete([0]), "Die letzte Seite bleibt.")
        XCTAssertEqual(ids(pages), [0])
    }
}
