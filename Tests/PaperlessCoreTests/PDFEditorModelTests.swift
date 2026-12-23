import XCTest
@testable import PaperlessCore

final class PDFEditorModelTests: XCTestCase {
    private func ids(_ arrangement: PageArrangement) -> [Int] {
        arrangement.pages.map { $0.id }
    }

    func testDragReorderForwardBackwardAndMultiSelect() {
        var arrangement = PageArrangement(rotations: [0, 0, 0, 0, 0])

        // Drag page 0 to after page 2 (destination index 3) -> [1, 2, 0, 3, 4]
        let moved1 = arrangement.move(indices: [0], toDestination: 3)
        XCTAssertEqual(ids(arrangement), [1, 2, 0, 3, 4])
        XCTAssertEqual(moved1, [2])

        // Drag page 4 to front (destination 0) -> [4, 1, 2, 0, 3]
        let moved2 = arrangement.move(indices: [4], toDestination: 0)
        XCTAssertEqual(ids(arrangement), [4, 1, 2, 0, 3])
        XCTAssertEqual(moved2, [0])

        // Drag non-contiguous multi-selection [0, 2] to end (destination 5) -> [1, 0, 3, 4, 2]
        let moved3 = arrangement.move(indices: [2, 0], toDestination: 5)
        XCTAssertEqual(ids(arrangement), [1, 0, 3, 4, 2])
        XCTAssertEqual(moved3, [3, 4])
    }

    func testSplitPartitioningAndTrailingNormalization() {
        var arrangement = PageArrangement(rotations: [0, 90, 0, 180])
        XCTAssertFalse(arrangement.hasSplits)
        XCTAssertEqual(arrangement.splitPartCount, 1)

        // Cannot split after the last page
        XCTAssertFalse(arrangement.toggleSplit(after: 3))
        XCTAssertFalse(arrangement.hasSplits)

        // Split after page 0 and page 2 -> [[0], [1, 2], [3]]
        XCTAssertTrue(arrangement.toggleSplit(after: 0))
        XCTAssertTrue(arrangement.toggleSplit(after: 2))
        XCTAssertTrue(arrangement.hasSplits)
        let parts = arrangement.splitParts()
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0].map { $0.id }, [0])
        XCTAssertEqual(parts[1].map { $0.id }, [1, 2])
        XCTAssertEqual(parts[2].map { $0.id }, [3])

        // Deleting the last page clears splitAfter on the new last page (index 2)
        let nextSel = arrangement.delete([3])
        XCTAssertEqual(nextSel, 2)
        XCTAssertEqual(arrangement.splitParts().map { $0.map { $0.id } }, [[0], [1, 2]])
        XCTAssertFalse(arrangement.pages.last?.splitAfter ?? true)

        // Cannot delete all remaining pages
        XCTAssertNil(arrangement.delete(arrangement.allIndices))
        XCTAssertEqual(arrangement.pages.count, 3)
    }

    func testUndoRedoHistoryAndDirtyTracking() {
        let initial = PDFEditorSnapshot(arrangement: PageArrangement(rotations: [0, 0, 0]))
        var history = PDFEditorHistory(initial: initial, maxDepth: 5)

        XCTAssertFalse(history.isDirty)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)

        // Step 1: rotate page 0
        var s1 = history.current
        s1.arrangement.rotate([0], by: 90)
        history.commit(s1)
        XCTAssertTrue(history.isDirty)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)

        // Step 2: add an annotation
        var s2 = history.current
        let note = PDFAnnotationRecord(
            pageID: 0,
            bounds: PDFRect(x: 40, y: 500, width: 140, height: 32),
            color: .blue,
            kind: .freeText(text: "Prüfen", fontSize: 13)
        )
        s2.addAnnotation(note)
        history.commit(s2)
        XCTAssertEqual(history.current.annotations.count, 1)

        // Undo annotation -> rotation remains, still dirty
        let afterUndo1 = history.undo()
        XCTAssertEqual(afterUndo1?.annotations.count, 0)
        XCTAssertEqual(afterUndo1?.arrangement.pages[0].rotation, 90)
        XCTAssertTrue(history.isDirty)
        XCTAssertTrue(history.canRedo)

        // Undo rotation -> back to baseline, no longer dirty!
        let afterUndo2 = history.undo()
        XCTAssertEqual(afterUndo2, initial)
        XCTAssertFalse(history.isDirty)
        XCTAssertFalse(history.canUndo)

        // Redo restores rotation & annotation
        _ = history.redo()
        let afterRedo2 = history.redo()
        XCTAssertEqual(afterRedo2?.annotations, [note])
        XCTAssertTrue(history.isDirty)
        XCTAssertFalse(history.canRedo)

        // New commit clears redo stack
        _ = history.undo()
        var s3 = history.current
        s3.arrangement.toggleSplit(after: 0)
        history.commit(s3)
        XCTAssertFalse(history.canRedo)

        // Saving clears the dirty flag while keeping the undo stack usable
        history.markSent(history.current)
        history.finishSending(isSaved: true)
        XCTAssertFalse(history.isDirty)
        XCTAssertTrue(history.canUndo)
    }

    func testChangesStayUnsavedUntilTheServerIsDone() {
        let initial = PDFEditorSnapshot(arrangement: PageArrangement(rotations: [0, 0]))
        var turned = initial, turnedTwice = initial
        turned.arrangement.rotate([0], by: 90)
        turnedTwice.arrangement.rotate([0], by: 180)
        var history = PDFEditorHistory(initial: initial)
        history.commit(turned)
        XCTAssertTrue(history.hasUnsentChanges)

        history.markSent(turned)
        XCTAssertTrue(history.isDirty, "accepted is not processed")
        XCTAssertFalse(history.hasUnsentChanges)

        // Editing goes on meanwhile.
        history.commit(turnedTwice)
        XCTAssertTrue(history.hasUnsentChanges)
        var refused = history
        history.finishSending(isSaved: true)
        XCTAssertEqual(history.baseline, turned)
        XCTAssertTrue(history.isDirty)
        history.undo()
        XCTAssertFalse(history.isDirty)
        history.undo()
        XCTAssertTrue(history.isDirty, "the file on the server is the turned one now")

        // Turned down: everything since the opened file is unsaved again.
        refused.finishSending(isSaved: false)
        XCTAssertEqual(refused.baseline, initial)
        refused.undo()
        XCTAssertTrue(refused.hasUnsentChanges)
        refused.undo()
        XCTAssertFalse(refused.isDirty)
    }

    func testAnnotationsTrackOriginalPageIDAcrossReorderingAndDeletion() {
        var snapshot = PDFEditorSnapshot(arrangement: PageArrangement(rotations: [0, 0, 0]))
        let ink = PDFAnnotationRecord(
            pageID: 1,
            bounds: PDFRect(x: 20, y: 20, width: 100, height: 50),
            color: .red,
            kind: .ink(strokes: [[PDFPoint(x: 20, y: 20), PDFPoint(x: 120, y: 70)]], lineWidth: 2.5)
        )
        snapshot.addAnnotation(ink)

        // Move page 1 to index 0 -> annotation still belongs to pageID 1
        snapshot.arrangement.move(indices: [1], toDestination: 0)
        XCTAssertEqual(snapshot.arrangement.pages[0].id, 1)
        XCTAssertEqual(snapshot.annotations(forPageID: 1), [ink])

        // Delete page at index 0 (which is pageID 1) and prune -> annotation removed
        _ = snapshot.arrangement.delete([0])
        snapshot.pruneOrphanedAnnotations()
        XCTAssertTrue(snapshot.annotations.isEmpty)
    }

    func testGeometryHelpersComputePaddedBounds() {
        let box = PDFRect.boundingBox(
            of: [[PDFPoint(x: 10, y: 20), PDFPoint(x: 50, y: 80)]],
            padding: 4
        )
        XCTAssertEqual(box, PDFRect(x: 6, y: 16, width: 48, height: 68))

        let union = PDFRect.union(
            of: [PDFRect(x: 10, y: 10, width: 20, height: 10), PDFRect(x: 25, y: 5, width: 30, height: 25)],
            padding: 2
        )
        XCTAssertEqual(union, PDFRect(x: 8, y: 3, width: 49, height: 29))
    }

    func testDragWithoutMovementOrValidPagesChangesNothing() {
        var arrangement = PageArrangement(rotations: [0, 0, 0])
        XCTAssertEqual(arrangement.move(indices: [1], toDestination: 1), [1])
        XCTAssertEqual(arrangement.move(indices: [1], toDestination: 2), [1])
        XCTAssertEqual(arrangement.move(indices: [], toDestination: 0), [])
        XCTAssertEqual(arrangement.move(indices: [7], toDestination: 0), [])
        XCTAssertEqual(arrangement.move(indices: [0], toDestination: 99), [2])
        XCTAssertEqual(ids(arrangement), [1, 2, 0])
    }

    func testSplittingAfterSelectedPages() {
        var arrangement = PageArrangement(rotations: [0, 0, 0, 0])
        arrangement.toggleSplits(after: arrangement.allIndices)
        XCTAssertEqual(arrangement.splitParts().map { $0.map { $0.id } }, [[0], [1], [2], [3]])
        XCTAssertTrue(arrangement.splitsAfterAll([0, 3]), "Nach der letzten Seite kann nicht geteilt werden.")

        arrangement.toggleSplits(after: [1])
        XCTAssertEqual(arrangement.splitParts().map { $0.map { $0.id } }, [[0], [1, 2], [3]])
        XCTAssertFalse(arrangement.splitsAfterAll([0, 1]))
        arrangement.toggleSplits(after: [0, 1])
        XCTAssertEqual(arrangement.splitPartCount, 4, "Gemischte Auswahl: überall teilen.")
        arrangement.toggleSplits(after: arrangement.allIndices)
        XCTAssertFalse(arrangement.hasSplits)

        var single = PageArrangement(rotations: [0])
        single.toggleSplits(after: [0])
        XCTAssertEqual(single.splitPartCount, 1)
        XCTAssertFalse(single.splitsAfterAll([0]))
        XCTAssertTrue(PageArrangement(rotations: []).splitParts().isEmpty)
    }

    func testDeletingAnnotationsOfTheFileCanBeUndone() {
        let initial = PDFEditorSnapshot(arrangement: PageArrangement(rotations: [0, 0]))
        var history = PDFEditorHistory(initial: initial)
        var next = history.current
        next.removeOriginal(PDFOriginalAnnotation(pageID: 1, index: 2))
        history.commit(next)
        XCTAssertTrue(history.isDirty)
        XCTAssertEqual(history.current.content(of: next.arrangement.pages[1]).removedOriginals, [2])
        XCTAssertTrue(history.current.content(of: next.arrangement.pages[0]).removedOriginals.isEmpty)
        history.undo()
        XCTAssertFalse(history.isDirty)

        _ = next.arrangement.delete([1])
        next.pruneOrphanedAnnotations()
        XCTAssertTrue(next.removedOriginals.isEmpty)
    }

    func testPagePreviewDependsOnlyOnWhatIsVisible() {
        var snapshot = PDFEditorSnapshot(arrangement: PageArrangement(rotations: [0, 0]))
        let before = snapshot.content(of: snapshot.arrangement.pages[0])
        snapshot.arrangement.toggleSplit(after: 0)
        XCTAssertEqual(snapshot.content(of: snapshot.arrangement.pages[0]), before)
        let note = PDFAnnotationRecord(
            pageID: 0, bounds: PDFRect(x: 0, y: 0, width: 80, height: 24), color: .red,
            kind: .freeText(text: "Eins", fontSize: 13)
        )
        snapshot.addAnnotation(note)
        let noted = snapshot.content(of: snapshot.arrangement.pages[0])
        XCTAssertNotEqual(noted, before)
        snapshot.updateAnnotation(note.withText("Zwei"))
        XCTAssertEqual(note.withText("Zwei").color, note.color)
        let recolored = note.withText("Zwei", color: .blue)
        XCTAssertEqual(recolored.color, .blue)
        XCTAssertEqual(recolored.bounds, note.bounds)
        XCTAssertNotEqual(snapshot.content(of: snapshot.arrangement.pages[0]), noted)
    }

    func testNearestPaletteColor() {
        for color in PDFAnnotationColor.allCases {
            let c = color.components
            XCTAssertEqual(PDFAnnotationColor.nearest(red: c.red, green: c.green, blue: c.blue), color)
        }
        XCTAssertEqual(PDFAnnotationColor.nearest(red: 1, green: 0, blue: 0), .red)
        XCTAssertEqual(PDFAnnotationColor.nearest(red: 0, green: 0, blue: 0), .black)
    }
}

final class ServerTaskWaitTests: XCTestCase {
    private func task(_ id: String, _ status: PaperlessTaskStatus, result: [String: AnyCodableValue]? = nil) -> PaperlessTask {
        PaperlessTask(id: 1, taskId: id, taskType: "consume_file", status: status, dateCreated: "", resultData: result)
    }

    func testWaitsForEveryPart() {
        var wait = ServerTaskWait(taskIds: ["a", "b"])
        wait.update(with: [])
        XCTAssertEqual(wait.outcome, .waiting, "Der Server kennt den Auftrag vielleicht noch nicht.")
        wait.update(with: [task("a", .success), task("b", .started), task("x", .failure)])
        XCTAssertEqual(wait.outcome, .waiting)
        XCTAssertEqual(wait.open, ["b"])
        wait.update(with: [task("b", .success)])
        XCTAssertEqual(wait.outcome, .succeeded)
    }

    func testOneFailureKeepsTheOriginal() {
        for failed in [task("b", .failure), task("b", .revoked), task("b", .success, result: ["duplicate_of": .int(7)])] {
            var wait = ServerTaskWait(taskIds: ["a", "b"])
            wait.update(with: [task("a", .success), failed])
            XCTAssertEqual(wait.outcome, .failed(failed))
            wait.update(with: [task("b", .success)])
            XCTAssertEqual(wait.outcome, .failed(failed))
        }
    }
}
