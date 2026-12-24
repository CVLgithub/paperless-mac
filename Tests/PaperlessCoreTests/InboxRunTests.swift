import XCTest
@testable import PaperlessCore

private func tag(_ id: Int, isInbox: Bool = false, parent: Int? = nil) -> Tag {
    Tag(id: id, name: "Tag \(id)", isInboxTag: isInbox, parent: parent)
}

private func document(_ id: Int, tags: [Int]?) -> PaperlessDocument {
    PaperlessDocument(id: id, title: "Dokument \(id)", tags: tags)
}

final class InboxTagsTests: XCTestCase {
    func testSeveralInboxTagsOrNone() {
        let several = InboxTags([tag(1, isInbox: true), tag(2), tag(3, isInbox: true)])
        XCTAssertEqual(several.ids, [1, 3])
        XCTAssertTrue(several.contain(document(10, tags: [2, 3])))
        XCTAssertFalse(several.contain(document(10, tags: [2])))
        XCTAssertFalse(several.contain(document(10, tags: nil)))
        let none = InboxTags([tag(1), tag(2)])
        XCTAssertTrue(none.ids.isEmpty)
        XCTAssertFalse(none.contain(document(10, tags: [1, 2])))
    }

    func testOneRequestSavesAndTakesOut() {
        let inbox = InboxTags([tag(1, isInbox: true), tag(2)])
        let patch = inbox.finishing(DocumentPatch(title: .value("Neu"), correspondent: .null))
        XCTAssertEqual(patch, DocumentPatch(title: .value("Neu"), correspondent: .null, removeInboxTags: .value(true)))
        XCTAssertEqual(inbox.finishing(DocumentPatch()), DocumentPatch(removeInboxTags: .value(true)))
    }

    /// The server keeps an inbox tag that comes with the request.
    func testSavedTagsDoNotBringTheInboxBack() {
        let inbox = InboxTags([tag(1, isInbox: true), tag(2), tag(3, isInbox: true)])
        XCTAssertEqual(inbox.finishing(DocumentPatch(tags: .value([1, 2, 3]))).tags, .value([2]))
        XCTAssertEqual(inbox.finishing(DocumentPatch(tags: .value([1]))).tags, .value([]))
    }

    func testTagsBelowTheInboxGoAsWell() {
        let inbox = InboxTags([tag(1, isInbox: true), tag(2, parent: 1), tag(3, parent: 2), tag(4), tag(5, parent: 4)])
        XCTAssertEqual(inbox.ids, [1])
        XCTAssertFalse(inbox.contain(document(10, tags: [3])))
        XCTAssertEqual(inbox.finishing(DocumentPatch(tags: .value([1, 2, 3, 4, 5]))).tags, .value([4, 5]))
        // Tags above it stay, and a circle does not go on forever.
        let nested = InboxTags([tag(4), tag(1, isInbox: true, parent: 4)])
        XCTAssertEqual(nested.finishing(DocumentPatch(tags: .value([1, 4]))).tags, .value([4]))
        XCTAssertEqual(InboxTags([tag(1, isInbox: true, parent: 2), tag(2, parent: 1)]).leaving, [1, 2])
    }

    func testBulkActionTakesDocumentsOffTheInbox() {
        let inbox = InboxTags([tag(3, isInbox: true), tag(1, isInbox: true), tag(2)])
        XCTAssertEqual(inbox.bulkRemoval, ["add_tags": .array([]), "remove_tags": .array([.int(1), .int(3)])])
        let known = DocumentTraits(document(10, tags: [1, 2, 3]))
        let new = known.applying(.modifyTags, inbox.bulkRemoval)
        XCTAssertEqual(new.tags, [2])
        let rules = DocumentListRules(request: DocumentQuery(page: .inbox).request, sortField: .created, inboxTagIDs: inbox.ids)
        XCTAssertEqual(rules.effect(from: known, to: new), .leaves)
        XCTAssertEqual(rules.effect(from: known, to: known.applying(.modifyTags, ["add_tags": .array([.int(7)])])), .stays)
        XCTAssertEqual(known.applying(.modifyTags, ["add_tags": .array([.int(7)]), "remove_tags": .array([.int(2)])]).tags, [1, 3, 7])
    }
}

final class InboxScopeTests: XCTestCase {
    private let inbox = InboxTags([tag(1, isInbox: true), tag(2)])

    private func scope(_ query: DocumentQuery, _ tags: InboxTags? = nil) -> InboxScope {
        InboxScope(query.request, inbox: tags ?? inbox)
    }

    func testListsThatAreTheInbox() {
        XCTAssertEqual(scope(DocumentQuery(page: .inbox)), .inbox)
        XCTAssertEqual(scope(DocumentQuery(page: .tag(1))), .inbox)
        XCTAssertEqual(scope(DocumentQuery(page: .inbox, tagIDs: [2])), .partOfInbox)
        XCTAssertEqual(scope(DocumentQuery(page: .inbox, searchText: "Rechnung")), .partOfInbox)
        XCTAssertEqual(scope(DocumentQuery(page: .tag(2), tagIDs: [1])), .partOfInbox)
        let two = InboxTags([tag(1, isInbox: true), tag(2, isInbox: true)])
        XCTAssertEqual(scope(DocumentQuery(page: .tag(1)), two), .partOfInbox)
    }

    func testOtherLists() {
        XCTAssertEqual(scope(DocumentQuery(page: .all)), .everything)
        XCTAssertEqual(InboxScope(nil, inbox: inbox), .everything)
        XCTAssertEqual(scope(DocumentQuery(page: .tag(2))), .selection)
        XCTAssertEqual(scope(DocumentQuery(page: .correspondent(1))), .selection)
        XCTAssertEqual(scope(DocumentQuery(page: .savedView(nil))), .selection)
    }

    func testOnlyListsOfTheInboxLoadMorePages() {
        XCTAssertTrue(InboxScope.inbox.isWorthLoadingMore)
        XCTAssertTrue(InboxScope.partOfInbox.isWorthLoadingMore)
        XCTAssertFalse(InboxScope.everything.isWorthLoadingMore)
        XCTAssertFalse(InboxScope.selection.isWorthLoadingMore)
    }
}

final class InboxRunTests: XCTestCase {
    private let inbox = InboxTags([tag(1, isInbox: true), tag(2)])
    private lazy var list = [11, 12, 13, 14].map { document($0, tags: [1]) }

    private func next(_ run: InboxRun, after id: Int?, in list: [PaperlessDocument], before: [PaperlessDocument]? = nil,
                      hasMore: Bool = false) -> InboxRun.Step {
        run.next(after: id.map { InboxPlace(of: $0, in: before ?? list) } ?? .start, in: list, inbox: inbox, hasMore: hasMore)
    }

    func testBeginsAtTheTop() {
        XCTAssertEqual(next(InboxRun(), after: nil, in: list), .open(11))
        XCTAssertEqual(next(InboxRun(), after: nil, in: []), .end)
        XCTAssertEqual(next(InboxRun(), after: nil, in: [document(5, tags: [2]), document(6, tags: [2, 1])]), .open(6))
    }

    /// The document is gone from the list by the time the next one is looked for.
    func testNextOneAfterTheDocumentLeftTheList() {
        var run = InboxRun()
        run.finish(12)
        XCTAssertEqual(next(run, after: 12, in: list.filter { $0.id != 12 }, before: list), .open(13))
        // In other lists it stays, only without its tag.
        var all = list
        all[1] = document(12, tags: [])
        XCTAssertEqual(next(run, after: 12, in: all, before: list), .open(13))
    }

    /// Undo puts it back, and it has to be done again.
    func testDocumentThatCameBackComesUpAgain() {
        var run = InboxRun()
        run.finish(12)
        run.finish(13)
        run.reopen(12)
        XCTAssertEqual(run.doneIDs, [13])
        XCTAssertEqual(next(run, after: 11, in: list), .open(12))
        XCTAssertTrue(InboxEnding(run: run, left: 1, isWholeInbox: true).message.contains("Du hast 1 Dokument erledigt."))
    }

    func testAfterTheLastOneComesWhatWasPassedAbove() {
        var run = InboxRun()
        run.finish(14)
        let rest = Array(list.prefix(3))
        XCTAssertEqual(next(run, after: 14, in: rest, before: list), .open(11))
        run.skip(11)
        run.finish(12)
        XCTAssertEqual(next(run, after: 14, in: rest, before: list), .open(13))
    }

    func testEndOfThePageLoadsMoreBeforeGoingBackUp() {
        var run = InboxRun()
        run.finish(14)
        let rest = Array(list.prefix(3))
        XCTAssertEqual(next(run, after: 14, in: rest, before: list, hasMore: true), .loadMore)
        let longer = rest + [document(15, tags: [1])]
        XCTAssertEqual(next(run, after: 14, in: longer, before: list, hasMore: true), .open(15))
        // A document of the next page can belong to a group further up. It was not seen before either.
        XCTAssertEqual(next(run, after: 14, in: [document(16, tags: [1])] + rest, before: list), .open(16))
    }

    func testSkippedOnesDoNotComeAgain() {
        var run = InboxRun()
        run.skip(11)
        XCTAssertEqual(next(run, after: 11, in: list), .open(12))
        for id in [12, 13, 14] { run.skip(id) }
        XCTAssertEqual(next(run, after: 14, in: list), .end)
        run.finish(12)
        XCTAssertEqual(run.skippedIDs, [11, 13, 14])
        XCTAssertEqual(run.doneIDs, [12])
    }

    /// Somebody or a workflow puts it back at once. It must not come up again and again.
    func testDocumentThatReturnsDoesNotKeepTheRunGoing() {
        var run = InboxRun()
        run.finish(11)
        XCTAssertEqual(next(run, after: 11, in: [document(11, tags: [1])]), .end)
        XCTAssertEqual(next(run, after: nil, in: [document(11, tags: [1])]), .end)
    }

    func testDocumentFromElsewhereGoesOnAtTheTop() {
        XCTAssertEqual(next(InboxRun(), after: 99, in: list), .open(11))
        XCTAssertEqual(InboxPlace(of: 99, in: list).above, [])
        XCTAssertEqual(InboxPlace(of: 13, in: list).above, [11, 12])
    }

    func testWithoutInboxTagsNothingComes() {
        XCTAssertEqual(InboxRun().next(after: .start, in: list, inbox: InboxTags([]), hasMore: false), .end)
    }

    // MARK: - Texts

    func testProgress() {
        XCTAssertEqual(InboxProgress.text(count: 4, skipped: 0), "Noch 4 im Posteingang")
        XCTAssertEqual(InboxProgress.text(count: 1, skipped: 0), "Letztes Dokument im Posteingang")
        XCTAssertEqual(InboxProgress.text(count: 0, skipped: 0), "Im Posteingang")
        XCTAssertEqual(InboxProgress.text(count: 4, skipped: 2), "Noch 4 im Posteingang · 2 übersprungen")
    }

    func testEndings() {
        var run = InboxRun()
        run.finish(1)
        let empty = InboxEnding(run: run, left: 0, isWholeInbox: true)
        XCTAssertEqual(empty.message, "Du hast 1 Dokument erledigt. Der Posteingang ist leer.")
        XCTAssertNil(empty.offer)
        XCTAssertEqual(InboxEnding(run: InboxRun(), left: 0, isWholeInbox: true).message, "Der Posteingang ist leer.")

        run.finish(2)
        run.skip(3)
        let through = InboxEnding(run: run, left: 1, isWholeInbox: true)
        XCTAssertEqual(through.message, "Du hast 2 Dokumente erledigt. 1 Dokument liegt noch im Posteingang.")
        XCTAssertEqual(through.offer, .again)
        XCTAssertEqual(InboxEnding(run: run, left: 1, isWholeInbox: false).offer, .again, "only the skipped one is left")

        let part = InboxEnding(run: run, left: 5, isWholeInbox: false)
        XCTAssertEqual(part.message, "Du hast 2 Dokumente erledigt. 5 Dokumente liegen noch im Posteingang.")
        XCTAssertEqual(part.offer, .restOfInbox)
        XCTAssertNotEqual(part.title, through.title)
    }
}

final class SuggestedValueTests: XCTestCase {
    private let inbox = InboxTags([tag(1, isInbox: true), tag(2)])

    private func draft(correspondent: Int? = nil, documentType: Int? = nil, tags: [Int] = [], date: String = "2026-05-02") -> DocumentDraft {
        DocumentDraft(
            title: "Rechnung", createdDate: date, correspondent: correspondent, documentType: documentType, storagePath: nil,
            archiveSerialNumberText: "", tags: tags, customFields: nil, content: nil
        )
    }

    func testFillsOnlyWhatIsEmpty() {
        let before = draft(correspondent: 3, tags: [1, 5])
        let after = before.filled(
            with: [.correspondent(9), .documentType(4), .documentType(7), .storagePath(6), .tag(2), .tag(5), .date("2026-06-06")], inbox: inbox
        )
        XCTAssertEqual(after.correspondent, 3)
        XCTAssertEqual(after.documentType, 4, "the first suggestion counts")
        XCTAssertEqual(after.storagePath, 6)
        XCTAssertEqual(after.tags, [1, 2, 5])
        XCTAssertEqual(after.createdDate, "2026-05-02")
        XCTAssertEqual(after.title, before.title)
        XCTAssertNil(after.customFields)
    }

    func testMissingDateIsFilled() {
        XCTAssertEqual(draft(date: " ").filled(with: [.date("2026-06-06"), .date("2026-07-07")], inbox: inbox).createdDate, "2026-06-06")
    }

    func testNothingFits() {
        let full = draft(correspondent: 3, documentType: 4, tags: [5, 2])
        XCTAssertEqual(full.filled(with: [.correspondent(9), .documentType(8), .tag(2), .tag(1)], inbox: inbox), full)
        XCTAssertEqual(full.filled(with: [], inbox: inbox), full)
    }
}
