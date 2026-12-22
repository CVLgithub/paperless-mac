import XCTest
@testable import PaperlessCore

final class NavigationHistoryTests: XCTestCase {
    private struct PageState: Equatable {
        let page: String
        let filter: String
        let documentID: Int?

        init(_ page: String, filter: String = "", documentID: Int? = nil) {
            self.page = page
            self.filter = filter
            self.documentID = documentID
        }
    }

    func testEmptyHistoryCannotNavigate() {
        var history = NavigationHistory<PageState>()
        XCTAssertNil(history.current)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertNil(history.goBack())
        XCTAssertNil(history.goForward())
    }

    func testPushBackForwardAcrossPagesFiltersAndDocuments() {
        var history = NavigationHistory<PageState>()
        let list = PageState("all")
        let filtered = PageState("all", filter: "type=1")
        let doc = PageState("all", filter: "type=1", documentID: 42)
        let settings = PageState("settings")

        XCTAssertTrue(history.push(list))
        XCTAssertFalse(history.canGoBack)
        XCTAssertTrue(history.push(filtered))
        XCTAssertTrue(history.push(doc))
        XCTAssertTrue(history.push(settings))

        XCTAssertEqual(history.current, settings)
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        XCTAssertEqual(history.peekBack, doc)
        XCTAssertEqual(history.goBack(), doc)
        XCTAssertEqual(history.goBack(), filtered)
        XCTAssertEqual(history.goBack(), list)
        XCTAssertFalse(history.canGoBack)
        XCTAssertNil(history.goBack())

        XCTAssertTrue(history.canGoForward)
        XCTAssertEqual(history.peekForward, filtered)
        XCTAssertEqual(history.goForward(), filtered)
        XCTAssertEqual(history.goForward(), doc)
    }

    func testConsecutiveDuplicatePushIsIgnored() {
        var history = NavigationHistory<PageState>()
        let state = PageState("all", filter: "tag=3")
        XCTAssertTrue(history.push(state))
        XCTAssertFalse(history.push(state))
        XCTAssertEqual(history.entries.count, 1)
    }

    func testPushingAfterGoingBackDropsForwardBranch() {
        var history = NavigationHistory<PageState>()
        history.push(PageState("dashboard"))
        history.push(PageState("all"))
        history.push(PageState("all", documentID: 10))
        XCTAssertEqual(history.goBack(), PageState("all"))
        XCTAssertTrue(history.canGoForward)

        let branch = PageState("inbox")
        XCTAssertTrue(history.push(branch))
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.entries, [PageState("dashboard"), PageState("all"), branch])
        XCTAssertEqual(history.goBack(), PageState("all"))
    }

    func testCapacityTrimsOldestEntries() {
        var history = NavigationHistory<Int>(maxEntries: 3)
        for i in 1...5 { history.push(i) }
        XCTAssertEqual(history.entries, [3, 4, 5])
        XCTAssertEqual(history.current, 5)
        XCTAssertEqual(history.goBack(), 4)
        XCTAssertEqual(history.goBack(), 3)
        XCTAssertFalse(history.canGoBack)
    }

    func testReplaceCurrentAndReset() {
        var history = NavigationHistory<PageState>()
        history.push(PageState("all", filter: "q=a"))
        history.push(PageState("all", filter: "q=ab"))
        XCTAssertTrue(history.replaceCurrent(PageState("all", filter: "q=abc")))
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertEqual(history.current, PageState("all", filter: "q=abc"))

        history.reset(to: PageState("dashboard"))
        XCTAssertEqual(history.entries, [PageState("dashboard")])
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
    }

    func testDemoStoreSortsByDocumentTypeName() {
        let store = DemoStore()
        let asc = store.filteredDocuments(
            searchText: "",
            inboxOnly: false,
            savedView: nil,
            selectedTagIDs: [],
            selectedCorrespondentIDs: [],
            excludedCorrespondentIDs: [],
            selectedDocumentTypeIDs: [],
            excludedDocumentTypeIDs: [],
            advancedFilter: nil,
            sortField: "document_type__name",
            sortReverse: false
        )
        let typeByID = Dictionary(uniqueKeysWithValues: store.dataset.documentTypes.map { ($0.id, $0.name) })
        let names = asc.map { $0.documentType.flatMap { typeByID[$0] } ?? "" }
        XCTAssertGreaterThan(names.count, 2)
        for pair in zip(names, names.dropFirst()) {
            if !pair.0.isEmpty && !pair.1.isEmpty {
                XCTAssertTrue(pair.0.localizedCaseInsensitiveCompare(pair.1) != .orderedDescending, "\(pair.0) > \(pair.1)")
            }
        }
        let desc = store.filteredDocuments(
            searchText: "",
            inboxOnly: false,
            savedView: nil,
            selectedTagIDs: [],
            selectedCorrespondentIDs: [],
            excludedCorrespondentIDs: [],
            selectedDocumentTypeIDs: [],
            excludedDocumentTypeIDs: [],
            advancedFilter: nil,
            sortField: "document_type__name",
            sortReverse: true
        )
        let descNames = desc.map { $0.documentType.flatMap { typeByID[$0] } ?? "" }
        XCTAssertNotEqual(names, descNames)
    }
}
