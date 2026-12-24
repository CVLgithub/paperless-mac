import XCTest
@testable import PaperlessCore

final class QuickLookModelTests: XCTestCase {
    private let file = URL(fileURLWithPath: "/tmp/Beispiel.pdf")
    private let newerFile = URL(fileURLWithPath: "/tmp/Beispiel neu.pdf")

    private func marked(_ id: Int, in list: [Int] = [1, 2, 3, 4, 5]) throws -> QuickLookModel {
        try XCTUnwrap(QuickLookModel(marked: id, list: list, checked: []))
    }

    private func checked(_ ids: Set<Int>, marked id: Int? = nil, in list: [Int] = [1, 2, 3, 4, 5]) throws -> QuickLookModel {
        try XCTUnwrap(QuickLookModel(marked: id, list: list, checked: ids))
    }

    // MARK: - Opening

    func testSpaceShowsTheMarkedDocumentAlone() throws {
        let model = try marked(3)
        XCTAssertEqual(model.scope, .marked)
        XCTAssertEqual(model.shownIDs, [3])
        XCTAssertEqual(model.currentIndex, 0)
        XCTAssertEqual(model.content, .loading)
    }

    func testNothingToLookAt() {
        XCTAssertNil(QuickLookModel(marked: nil, list: [1, 2], checked: []))
        XCTAssertNil(QuickLookModel(marked: 9, list: [1, 2], checked: []), "not on the list any more")
        XCTAssertNil(QuickLookModel(marked: nil, list: [1, 2], checked: [9]))
        XCTAssertNil(QuickLookModel(marked: nil, list: [], checked: []))
    }

    func testCheckedDocumentsComeInTheOrderOfTheList() throws {
        let model = try checked([2, 9, 4, 5], in: [5, 4, 3, 2, 1])
        XCTAssertEqual(model.scope, .checked)
        XCTAssertEqual(model.shownIDs, [5, 4, 2])
        XCTAssertEqual(model.currentID, 5)
    }

    func testCheckedDocumentsBeginWithTheMarkedOne() throws {
        XCTAssertEqual(try checked([2, 4], marked: 4).currentIndex, 1)
        XCTAssertEqual(try checked([2, 4], marked: 3).currentIndex, 0, "the marked one is not checked")
    }

    func testMenuShowsTheClickedDocument() throws {
        let one = try XCTUnwrap(QuickLookModel(clicked: 3, list: [1, 2, 3, 4], checked: [1, 2]))
        XCTAssertEqual(one.shownIDs, [3], "it is not one of the checked ones")
        let all = try XCTUnwrap(QuickLookModel(clicked: 2, list: [1, 2, 3, 4], checked: [1, 2]))
        XCTAssertEqual(all.shownIDs, [1, 2])
        XCTAssertEqual(all.currentID, 2)
        XCTAssertNil(QuickLookModel(clicked: 7, list: [1, 2], checked: []))
    }

    // MARK: - Moving on

    func testMarkedDocumentFollowsTheList() throws {
        var model = try marked(2)
        XCTAssertTrue(model.move(to: 5))
        XCTAssertEqual(model.shownIDs, [5])
        XCTAssertFalse(model.move(to: 5), "it is shown already")
        XCTAssertFalse(model.move(to: 9), "it is not on the list")
        XCTAssertFalse(model.step(forward: true), "the list itself moves on")
    }

    func testCheckedDocumentsEndAtBothSides() throws {
        var model = try checked([1, 3, 5])
        XCTAssertFalse(model.step(forward: false))
        XCTAssertTrue(model.step(forward: true))
        XCTAssertEqual(model.currentID, 3)
        XCTAssertTrue(model.step(forward: true))
        XCTAssertFalse(model.step(forward: true))
        XCTAssertEqual(model.currentID, 5)
        XCTAssertFalse(model.move(to: 2), "it is not checked")
        XCTAssertTrue(model.move(to: 1))
        XCTAssertEqual(model.shownIDs, [1, 3, 5])
    }

    // MARK: - Changes of the list

    func testNextDocumentTakesThePlaceOfADeletedOne() throws {
        var model = try marked(3)
        XCTAssertEqual(model.update(list: [1, 2, 4, 5], checked: []), .document)
        XCTAssertEqual(model.currentID, 4)
        XCTAssertEqual(model.update(list: [1, 2], checked: []), .document, "several are gone at once")
        XCTAssertEqual(model.currentID, 2, "nothing follows, so it is the one before")
        XCTAssertEqual(model.update(list: [], checked: []), .closed)
    }

    func testAnotherListOnlyKeepsWhatIsOnIt() throws {
        var model = try marked(3)
        XCTAssertEqual(model.update(list: [8, 3, 7], checked: []), .none)
        XCTAssertEqual(model.currentID, 3)
        XCTAssertEqual(model.update(list: [21, 22], checked: []), .closed)
    }

    func testNewDocumentsChangeNothing() throws {
        var model = try marked(5)
        _ = model.finishLoading(model.startLoading(), with: .success(file))
        XCTAssertEqual(model.update(list: [0, 1, 2, 3, 4, 5, 6, 7], checked: []), .none)
        XCTAssertEqual(model.content, .file(file))
        XCTAssertTrue(model.move(to: 7), "the next page of the list has arrived")
    }

    func testCheckingWhileOneDocumentIsShownKeepsTheListBehindIt() throws {
        var model = try marked(2)
        XCTAssertEqual(model.update(list: [1, 2, 3, 4, 5], checked: [2, 4]), .none)
        XCTAssertEqual(model.scope, .marked)
        XCTAssertTrue(model.move(to: 3))
    }

    func testCheckedDocumentsChange() throws {
        var model = try checked([2, 3, 4], marked: 3)
        XCTAssertEqual(model.update(list: [1, 2, 3, 4, 5], checked: [2, 3, 4, 5]), .others)
        XCTAssertEqual(model.shownIDs, [2, 3, 4, 5])
        XCTAssertEqual(model.currentID, 3)
        XCTAssertEqual(model.update(list: [1, 2, 3, 4, 5], checked: [2, 5]), .document, "it is no longer checked")
        XCTAssertEqual(model.currentID, 5, "the next one that still is")
        XCTAssertEqual(model.currentIndex, 1)
    }

    func testEndOfTheSelection() throws {
        var model = try checked([2, 4], marked: 4)
        _ = model.finishLoading(model.startLoading(), with: .success(file))
        XCTAssertEqual(model.update(list: [1, 2, 3, 4, 5], checked: []), .others)
        XCTAssertEqual(model.scope, .marked)
        XCTAssertEqual(model.shownIDs, [4])
        XCTAssertEqual(model.content, .file(file), "the document stays as it is")

        var deleted = try checked([2, 4], marked: 4)
        XCTAssertEqual(deleted.update(list: [1, 3, 5], checked: []), .closed, "all of them were deleted")
    }

    // MARK: - File

    func testLateFileDoesNotReplaceTheDocumentInView() throws {
        var model = try marked(1)
        let first = model.startLoading()
        XCTAssertTrue(model.move(to: 2))
        let second = model.startLoading()
        XCTAssertFalse(model.finishLoading(first, with: .success(file)))
        XCTAssertEqual(model.content, .loading)
        XCTAssertTrue(model.finishLoading(second, with: .success(newerFile)))
        XCTAssertEqual(model.content, .file(newerFile))
        XCTAssertFalse(model.finishLoading(first, with: .failure(.timeout)))
        XCTAssertEqual(model.content, .file(newerFile))
    }

    func testLateFileIsNotTakenBeforeTheNextOneIsAskedFor() throws {
        var model = try marked(1)
        let request = model.startLoading()
        XCTAssertEqual(model.update(list: [2, 3], checked: []), .document)
        XCTAssertFalse(model.finishLoading(request, with: .success(file)), "it belongs to the deleted document")
        XCTAssertEqual(model.content, .loading)
    }

    func testLateFileIsNotTakenByAWindowOpenedAnew() throws {
        var closed = try marked(1)
        let request = closed.startLoading()
        var opened = try marked(2)
        _ = opened.startLoading()
        XCTAssertFalse(opened.finishLoading(request, with: .success(file)))
        XCTAssertEqual(opened.content, .loading)
    }

    func testComingBackAsksAgain() throws {
        var model = try marked(1)
        let first = model.startLoading()
        XCTAssertTrue(model.finishLoading(first, with: .failure(.timeout)))
        XCTAssertEqual(model.content, .failed(.timeout))
        XCTAssertTrue(model.move(to: 2))
        XCTAssertTrue(model.move(to: 1))
        XCTAssertEqual(model.content, .loading)
        XCTAssertFalse(model.finishLoading(first, with: .success(file)), "answered already")
        XCTAssertTrue(model.finishLoading(model.startLoading(), with: .success(file)))
    }

    func testNewVersionComesWithoutAGap() throws {
        var model = try marked(1)
        XCTAssertTrue(model.finishLoading(model.startLoading(), with: .success(file)))
        var request = model.startLoading(keepingContent: true)
        XCTAssertEqual(model.content, .file(file))
        XCTAssertFalse(model.finishLoading(request, with: .failure(.timeout)), "the former file is better than none")
        XCTAssertEqual(model.content, .file(file))
        request = model.startLoading(keepingContent: true)
        XCTAssertTrue(model.finishLoading(request, with: .success(file)), "the same place, but something else is in it")
        XCTAssertTrue(model.finishLoading(model.startLoading(keepingContent: true), with: .success(newerFile)))
        XCTAssertEqual(model.content, .file(newerFile))
    }

    // MARK: - Keyboard

    func testKeys() throws {
        let one = try marked(2), several = try checked([1, 2, 3])
        for model in [one, several] {
            XCTAssertEqual(model.action(forKey: 49), .close)
            XCTAssertEqual(model.action(forKey: 53), .close)
            XCTAssertEqual(model.action(forKey: 36), .pressReturn)
            XCTAssertNil(model.action(forKey: 0))
        }
        for arrow: UInt16 in 123...126 { XCTAssertEqual(one.action(forKey: arrow), .moveInList) }
        XCTAssertEqual(several.action(forKey: 123), .step(forward: false))
        XCTAssertEqual(several.action(forKey: 126), .step(forward: false))
        XCTAssertEqual(several.action(forKey: 124), .step(forward: true))
        XCTAssertEqual(several.action(forKey: 125), .step(forward: true))
    }
}
