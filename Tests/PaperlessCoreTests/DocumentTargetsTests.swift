import XCTest
@testable import PaperlessCore

final class DocumentTargetsTests: XCTestCase {
    private func document(
        _ id: Int, tags: [Int]? = nil, correspondent: Int? = nil, type: Int? = nil, path: Int? = nil, isReadOnly: Bool = false,
        owner: Int? = nil
    ) -> PaperlessDocument {
        PaperlessDocument(
            id: id, correspondent: correspondent, documentType: type, storagePath: path, title: "Dokument \(id)", tags: tags,
            userCanChange: !isReadOnly, owner: owner
        )
    }

    // MARK: - Which documents

    func testAClickOnACheckedDocumentMeansTheWholeSelection() {
        let selection = [document(3), document(1), document(2)]
        let all = DocumentTargets(clicked: document(1), selection: selection)
        XCTAssertEqual(all.ids, [3, 1, 2], "In der Reihenfolge der Liste.")
        XCTAssertEqual(all.menuTitle, "3 ausgewählte Dokumente")

        let other = DocumentTargets(clicked: document(7), selection: selection)
        XCTAssertEqual(other.ids, [7], "Daneben geklickt gilt nur das eine.")
        XCTAssertNil(other.menuTitle)
        XCTAssertNil(DocumentTargets(clicked: document(1), selection: [document(1)]).menuTitle)
    }

    func testDocumentsThatMayOnlyBeLookedAtAreLeftOut() {
        let targets = DocumentTargets([document(1), document(2, isReadOnly: true), document(3)])
        XCTAssertEqual(targets.changeable.map { $0.id }, [1, 3])
        XCTAssertEqual(targets.readOnlyCount, 1)
        XCTAssertNil(DocumentText.leftOut(readOnly: 0))
        XCTAssertEqual(DocumentText.leftOut(readOnly: 1), "1 Dokument darfst du nur ansehen, es bleibt, wie es ist.")
        XCTAssertEqual(DocumentText.leftOut(readOnly: 4), "4 Dokumente darfst du nur ansehen, sie bleiben, wie sie sind.")
    }

    func testOnlyOwnDocumentsGoToTheTrashTogether() {
        let targets = DocumentTargets([document(1, owner: 5), document(2, owner: 6), document(3), document(4, isReadOnly: true)])
        XCTAssertEqual(targets.deletable(by: 5).map { $0.id }, [1, 3])
        XCTAssertEqual(targets.deletable(by: nil).map { $0.id }, [1, 2, 3])
        XCTAssertEqual(DocumentTargets([document(2, owner: 6)]).deletable(by: 5).map { $0.id }, [2], "Bei einem entscheidet der Server.")
    }

    func testTheQuestionBeforeTheTrashNamesWhatStays() {
        XCTAssertEqual(
            DocumentText.trashQuestion(1), "Möchtest du 1 Dokument in den Papierkorb verschieben? Du kannst es dort wiederherstellen."
        )
        XCTAssertEqual(
            DocumentText.trashQuestion(3, notDeletable: 2),
            "Möchtest du 3 Dokumente in den Papierkorb verschieben? Du kannst sie dort wiederherstellen. "
                + "2 Dokumente darfst du nicht löschen, sie bleiben, wo sie sind."
        )
    }

    // MARK: - Assigning

    func testAssignmentsAreSentTheWayTheServerExpectsThem() {
        XCTAssertEqual(DocumentAssignment.addTag(4).method, .addTag)
        XCTAssertEqual(DocumentAssignment.addTag(4).parameters, ["tag": .int(4)])
        XCTAssertEqual(DocumentAssignment.removeTag(4).method, .removeTag)
        XCTAssertEqual(DocumentAssignment.correspondent(8).parameters, ["correspondent": .int(8)])
        XCTAssertEqual(DocumentAssignment.correspondent(nil).parameters, ["correspondent": .null])
        XCTAssertEqual(DocumentAssignment.documentType(nil).parameters, ["document_type": .null])
        XCTAssertEqual(DocumentAssignment.documentType(3).method, .setDocumentType)
        XCTAssertEqual(DocumentAssignment.storagePath(2).method, .setStoragePath)
        XCTAssertEqual(DocumentAssignment.storagePath(2).parameters, ["storage_path": .int(2)])
        XCTAssertEqual(DocumentAssignment.storagePath(nil).parameters, ["storage_path": .null])
        XCTAssertEqual(DocumentAssignment.storagePath(nil).patch, DocumentPatch(storagePath: .null))
    }

    private let inbox = InboxTags([Tag(id: 1, name: "Eingang", isInboxTag: true), Tag(id: 2, name: "Muster")])

    func testLeavingTheInboxTouchesNoOtherTag() {
        let leaving = DocumentAssignment.leaveInbox(inbox)
        XCTAssertEqual(leaving.method, .modifyTags)
        XCTAssertEqual(leaving.parameters, ["add_tags": .array([]), "remove_tags": .array([.int(1)])])
        XCTAssertEqual(leaving.patch, DocumentPatch(removeInboxTags: .value(true)), "Keine Liste der Tags.")
    }

    func testALockedDocumentDoesNotKeepTheOthersInTheInbox() {
        let leaving = DocumentAssignment.leaveInbox(inbox)
        let targets = DocumentTargets([
            document(1, tags: [1, 2]), document(2, tags: [1], isReadOnly: true), document(3, tags: [2]),
            document(4, tags: [2], isReadOnly: true)
        ])
        XCTAssertEqual(leaving.pending(in: targets).map { $0.id }, [1])
        XCTAssertEqual(leaving.lockedCount(in: targets), 1, "Nummer 4 ist gar nicht im Posteingang.")
        XCTAssertEqual(
            leaving.doneMessage(name: "", count: 1, readOnly: 1),
            "1 Dokument aus dem Posteingang genommen. 1 Dokument darfst du nur ansehen, es bleibt, wie es ist."
        )

        let rest = leaving.nothingToDo(for: DocumentTargets(Array(targets.documents[1...])), name: "")
        XCTAssertEqual(rest.text, "1 Dokument darfst du nur ansehen, es bleibt, wie es ist.")
        XCTAssertTrue(rest.isError)
        let outside = leaving.nothingToDo(for: DocumentTargets([document(3, tags: [2])]), name: "")
        XCTAssertEqual(outside.text, "Das Dokument ist nicht im Posteingang.")
        XCTAssertFalse(outside.isError)
    }

    func testOnlyTagsAreNeverSentAsAWholeList() {
        XCTAssertNil(DocumentAssignment.addTag(4).patch)
        XCTAssertNil(DocumentAssignment.removeTag(4).patch)
        XCTAssertEqual(DocumentAssignment.correspondent(8).patch, DocumentPatch(correspondent: .value(8)))
        XCTAssertEqual(DocumentAssignment.documentType(nil).patch, DocumentPatch(documentType: .null))
    }

    func testOnlyDocumentsThatChangeAreSent() {
        let targets = DocumentTargets([
            document(1, tags: [4]), document(2, tags: [5], correspondent: 8), document(3, isReadOnly: true), document(4)
        ])
        XCTAssertEqual(DocumentAssignment.addTag(4).pending(in: targets).map { $0.id }, [2, 4])
        XCTAssertEqual(DocumentAssignment.removeTag(4).pending(in: targets).map { $0.id }, [1])
        XCTAssertEqual(DocumentAssignment.correspondent(8).pending(in: targets).map { $0.id }, [1, 4])
        XCTAssertEqual(DocumentAssignment.correspondent(nil).pending(in: targets).map { $0.id }, [2])
        XCTAssertEqual(DocumentAssignment.documentType(nil).pending(in: targets).map { $0.id }, [])
        XCTAssertEqual(DocumentAssignment.storagePath(6).pending(in: targets).map { $0.id }, [1, 2, 4])
        XCTAssertEqual(DocumentAssignment.storagePath(6).pending(in: DocumentTargets([document(1, path: 6)])), [])
    }

    func testMessagesNameTheChangeAndWhatWasLeftOut() {
        XCTAssertEqual(DocumentAssignment.addTag(4).doneMessage(name: "Muster", count: 1), "Tag „Muster“ hinzugefügt.")
        XCTAssertEqual(
            DocumentAssignment.addTag(4).doneMessage(name: "Muster", count: 3, readOnly: 1),
            "Tag „Muster“ zu 3 Dokumenten hinzugefügt. 1 Dokument darfst du nur ansehen, es bleibt, wie es ist."
        )
        XCTAssertEqual(DocumentAssignment.removeTag(4).doneMessage(name: "Muster", count: 2), "Tag „Muster“ bei 2 Dokumenten entfernt.")
        XCTAssertEqual(DocumentAssignment.correspondent(1).doneMessage(name: "Beispiel", count: 1), "Korrespondent „Beispiel“ gesetzt.")
        XCTAssertEqual(DocumentAssignment.documentType(nil).doneMessage(name: "", count: 5), "Dokumenttyp bei 5 Dokumenten entfernt.")
        XCTAssertEqual(
            DocumentAssignment.storagePath(1).doneMessage(name: "Ablage", count: 2), "Speicherpfad „Ablage“ bei 2 Dokumenten gesetzt."
        )
    }

    func testTellsWhyNothingHappens() {
        let readOnly = DocumentTargets([document(1, isReadOnly: true)])
        XCTAssertTrue(DocumentAssignment.addTag(4).nothingToDo(for: readOnly, name: "Muster").isError)
        let done = DocumentTargets([document(1, tags: [4]), document(2, tags: [4])])
        let answer = DocumentAssignment.addTag(4).nothingToDo(for: done, name: "Muster")
        XCTAssertEqual(answer.text, "Die Dokumente haben das Tag „Muster“ schon.")
        XCTAssertFalse(answer.isError)

        let allLocked = DocumentTargets([document(1, isReadOnly: true), document(2, tags: [4], isReadOnly: true)])
        XCTAssertEqual(DocumentAssignment.addTag(4).nothingToDo(for: allLocked, name: "").text, "Du darfst diese Dokumente nur ansehen.")
        let mixed = DocumentAssignment.addTag(4).nothingToDo(for: DocumentTargets([done.documents[0], readOnly.documents[0]]), name: "")
        XCTAssertEqual(mixed.text, "1 Dokument darfst du nur ansehen, es bleibt, wie es ist.")
        XCTAssertTrue(mixed.isError)
    }

    // MARK: - Menu

    private func candidates(_ counts: [Int]) -> [(choice: ChoiceEntry, documentCount: Int)] {
        counts.enumerated().map { (ChoiceEntry(id: $0.offset, title: "T\(String(format: "%03d", $0.offset))"), $0.element) }
    }

    func testAShortListIsShownWhole() {
        let choices = AssignmentChoices(candidates: candidates([1, 9, 4]), used: [[1], [1, 2]], limit: 3)
        XCTAssertEqual(choices.entries.map { $0.choice.id }, [0, 1, 2])
        XCTAssertEqual(choices.entries.map { $0.mark }, [.none, .all, .some])
        XCTAssertFalse(choices.hasMore)
    }

    func testALongListBeginsWithWhatTheDocumentsHaveAndThenWhatIsUsedMost() {
        let counts = (0..<500).map { $0 % 100 }
        let choices = AssignmentChoices(candidates: candidates(counts), used: [[3, 7], [7]], limit: 5)
        XCTAssertEqual(choices.entries.map { $0.choice.id }, [7, 3, 99, 199, 299])
        XCTAssertEqual(choices.entries.map { $0.mark }, [.all, .some, .none, .none, .none])
        XCTAssertTrue(choices.hasMore)
    }

    func testAnEmptyListOfDocumentsMarksNothing() {
        XCTAssertEqual(AssignmentChoices(candidates: candidates([1]), used: [[]]).entries.map { $0.mark }, [.none])
        XCTAssertEqual(AssignmentChoices(candidates: [], used: [[1]]).entries, [])
    }
}
