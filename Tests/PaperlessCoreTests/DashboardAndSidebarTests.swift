import XCTest
@testable import PaperlessCore

final class DashboardAndSidebarTests: XCTestCase {
    // MARK: - Icons (G6)

    private func box(_ text: String, size: CGFloat = 16, scale: CGFloat = 1) throws -> CGRect {
        try XCTUnwrap(IconOutline(text)).path(size: size, scale: scale, lineWidth: 1.1).boundingBoxOfPath
    }

    func testLevelAndUprightLinesLieOnPixels() throws {
        for size in [CGFloat(11), 12, 13, 14, 15, 16] {
            let frame = try box("M1.5 2.5 H14.5 V13.5 H1.5 Z", size: size)
            for edge in [frame.minX, frame.maxX, frame.minY, frame.maxY] {
                XCTAssertEqual(edge - edge.rounded(.down), 0.5, accuracy: 0.001, "\(size)")
            }
        }
        // With Retina the line is two pixels wide and belongs between them.
        let retina = try box("M1.5 2.5 H14.5 V13.5 H1.5 Z", size: 15, scale: 2)
        for edge in [retina.minX, retina.maxX, retina.minY, retina.maxY] {
            XCTAssertEqual((edge * 2).rounded(), edge * 2, accuracy: 0.001)
        }
    }

    func testCirclesStayRound() throws {
        for size in [CGFloat(11), 13, 14, 16] {
            let frame = try box("O6.5 7 5", size: size)
            XCTAssertEqual(frame.width, frame.height, accuracy: 0.001)
            XCTAssertEqual(frame.width, frame.width.rounded(), accuracy: 0.001)
        }
    }

    func testSlantedLinesFollowTheirNeighbours() throws {
        // The tip lies halfway between the walls, which both move by half a pixel.
        let path = try XCTUnwrap(IconOutline("M2 8 V2 M10 8 V2 M2 2 L6 0 L10 2")).path(size: 16, scale: 1, lineWidth: 1.1)
        XCTAssertEqual(path.boundingBoxOfPath.minX, 2.5, accuracy: 0.001)
        XCTAssertEqual(path.boundingBoxOfPath.maxX, 10.5, accuracy: 0.001)
        XCTAssertTrue(path.contains(CGPoint(x: 6.5, y: 0.1)))
    }

    func testRoundedCornersStayInside() throws {
        let path = try XCTUnwrap(IconOutline("R2 M2.5 2.5 H12.5 V12.5 H2.5 Z")).path(size: 16, scale: 1, lineWidth: 1.1)
        let frame = path.boundingBoxOfPath
        for (edge, expected) in [(frame.minX, 2.5), (frame.minY, 2.5), (frame.maxX, 12.5), (frame.maxY, 12.5)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(edge, expected, accuracy: 0.001)
        }
        XCTAssertFalse(path.contains(CGPoint(x: 2.6, y: 2.6)))
        XCTAssertTrue(path.contains(CGPoint(x: 7.5, y: 2.6)))
    }

    func testArcRunsClockwiseFromTheRight() throws {
        let frame = try box("A8 8 5 0 90")
        XCTAssertEqual(frame.minX, 8, accuracy: 0.01)
        XCTAssertEqual(frame.maxX, 13, accuracy: 0.01)
        XCTAssertEqual(frame.minY, 8, accuracy: 0.01)
        XCTAssertEqual(frame.maxY, 13, accuracy: 0.01)
    }

    func testUnreadableOutlinesAreRefused() {
        for text in ["", "M1", "H5", "M1 2 L3", "M1 2 Q3 4", "M1 2 L3 x4", "O1 2"] {
            XCTAssertNil(IconOutline(text), text)
        }
        XCTAssertNotNil(IconOutline("M1 2 L-3 4.5"))
    }

    // MARK: - Sidebar (N1, N7)

    func testOneLetterIsEnoughForDifferentNames() {
        XCTAssertEqual(
            SavedViewInitials.labels(for: ["Steuerbelege 2026", "Verträge & Policen", "Wichtige Dokumente"]), ["S", "V", "W"]
        )
        XCTAssertEqual(SavedViewInitials.labels(for: ["ärzte"]), ["Ä"])
        XCTAssertEqual(SavedViewInitials.labels(for: ["", "– –"]), ["?", "?"])
        XCTAssertEqual(SavedViewInitials.labels(for: []), [])
        // Nothing can tell two views with the same name apart.
        XCTAssertEqual(SavedViewInitials.labels(for: ["Steuer", "Steuer"]), ["St", "St"])
    }

    func testSimilarNamesGetASecondCharacter() {
        XCTAssertEqual(SavedViewInitials.labels(for: ["Rechnungen", "Rezepte", "Arzt"]), ["Rc", "Rz", "A"])
        XCTAssertEqual(SavedViewInitials.labels(for: ["Rechnungen", "Reise Italien"]), ["Re", "RI"])
        XCTAssertEqual(SavedViewInitials.labels(for: ["Steuer 2025", "Steuer 2026"]), ["25", "26"])
        XCTAssertEqual(SavedViewInitials.labels(for: ["Ansicht 1", "Ansicht 2", "Ansicht 14"]), ["A1", "A2", "14"])
        XCTAssertEqual(SavedViewInitials.labels(for: ["Rechnungen Bank", "Rechnungen Bus"]), ["Ra", "Ru"])
    }

    private func view(_ id: Int, tag: String = "2") -> SavedView {
        SavedView(id: id, name: "Ansicht \(id)", filterRules: [FilterRule(ruleType: FilterRuleID.hasTagsAll, value: tag)])
    }

    func testCountIsKnownUntilTheViewChanges() {
        var counts = SavedViewCounts()
        XCTAssertNil(counts.count(for: view(1)))
        XCTAssertTrue(counts.record(5, for: view(1), generation: counts.generation))
        XCTAssertFalse(counts.record(5, for: view(1), generation: counts.generation))
        XCTAssertEqual(counts.count(for: view(1)), 5)
        XCTAssertNil(counts.count(for: view(1, tag: "3")))
        XCTAssertNil(counts.count(for: view(2)))

        let asked = counts.generation
        counts.documentsDidChange()
        XCTAssertEqual(counts.count(for: view(1)), 5)
        XCTAssertFalse(counts.record(6, for: view(1), generation: asked), "an answer from before the change")
        XCTAssertEqual(counts.count(for: view(1)), 5)
        counts.removeAll()
        XCTAssertNil(counts.count(for: view(1)))
        XCTAssertFalse(counts.record(5, for: view(1), generation: asked), "an answer for another account")
    }

    func testDemoCountsFollowTheDocuments() throws {
        let store = DemoStore()
        let taxes = try XCTUnwrap(store.savedViews.first { $0.id == 101 })
        let before = store.documentCount(for: taxes)
        XCTAssertEqual(before, store.filterDocuments(savedView: taxes).count)
        XCTAssertGreaterThan(before, 0)
        let document = try XCTUnwrap(store.filterDocuments(savedView: taxes).first)
        _ = store.moveToTrash(documentId: document.id)
        XCTAssertEqual(store.documentCount(for: taxes), before - 1)
    }

    // MARK: - Dashboard (H1, H3)

    func testFiguresInTheOrderOfTheWebInterface() {
        let statistics = Statistics(
            documentsTotal: 1234, documentsInbox: 3, tagCount: 6, correspondentCount: 5, documentTypeCount: 4,
            storagePathCount: 0, characterCount: 18420, currentAsn: 1413
        )
        let figures = DashboardFigure.all(statistics: statistics, known: [:])
        XCTAssertEqual(figures.map { $0.kind }, [
            .inbox, .documents, .tags, .correspondents, .documentTypes, .characters, .archiveNumber
        ])
        XCTAssertEqual(figures.map { $0.value }, ["3", "1.234", "6", "5", "4", "18.420", "1413"])
        XCTAssertEqual(figures.filter { $0.isHighlighted }.map { $0.kind }, [.inbox])
    }

    func testFiguresWithoutStatistics() {
        XCTAssertEqual(DashboardFigure.all(statistics: nil, known: [:]), [])
        let figures = DashboardFigure.all(statistics: nil, known: [.inbox: 0, .documents: 12, .tags: 0, .storagePaths: 2])
        XCTAssertEqual(figures.map { $0.kind }, [.inbox, .documents, .storagePaths])
        XCTAssertFalse(figures[0].isHighlighted)
    }

    func testCardColumns() {
        // Content of the dashboard in windows of 1320 and 960 points with the wide sidebar.
        XCTAssertEqual(CardGridLayout(available: 1016).columns, 5)
        XCTAssertEqual(CardGridLayout(available: 656).columns, 3)
        XCTAssertEqual([1119, 1120, 879, 680, 479].map { CardGridLayout(available: $0).columns }, [5, 6, 4, 4, 2])
        let layout = CardGridLayout(available: 1016)
        XCTAssertEqual(layout.cardSize, CGSize(width: 188, height: 248 + 74))
        XCTAssertLessThanOrEqual(5 * layout.cardSize.width + 4 * CardGridLayout.spacing, 1016)
    }
}
