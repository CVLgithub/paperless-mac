import XCTest
@testable import PaperlessCore

final class DocumentMergeTests: XCTestCase {
    private func document(_ id: Int, _ title: String?, asn: Int? = nil) -> PaperlessDocument {
        PaperlessDocument(
            id: id, correspondent: id * 10, documentType: id * 100, storagePath: id * 1000, title: title, tags: [id, 7],
            created: "2024-03-0\(id)T00:00:00+01:00", archiveSerialNumber: asn,
            customFields: [CustomFieldInstance(field: id, value: .string("Wert \(id)"), document: id)]
        )
    }

    private func ids(_ merge: DocumentMerge) -> [Int] { merge.documents.map { $0.id } }

    func testOrderChangesAndStopsAtTheEnds() {
        var merge = DocumentMerge(documents: [document(1, "A"), document(2, "B"), document(3, "C")])
        merge.move(3, up: true)
        XCTAssertEqual(ids(merge), [1, 3, 2])
        merge.move(1, up: true)
        merge.move(2, up: false)
        merge.move(9, up: true)
        XCTAssertEqual(ids(merge), [1, 3, 2])
        XCTAssertFalse(merge.canMove(1, up: true))
        XCTAssertTrue(merge.canMove(1, up: false))
        XCTAssertFalse(merge.canMove(2, up: false))
        merge.move(1, up: false)
        XCTAssertEqual(ids(merge), [3, 1, 2])
    }

    func testRemovingLeavesNoDetailsBehind() {
        var merge = DocumentMerge(documents: [document(1, "A"), document(2, "B"), document(3, "C")])
        merge.detailsID = 2
        merge.remove(2)
        XCTAssertNil(merge.detailsID)
        XCTAssertTrue(merge.isPossible)
        merge.remove(1)
        XCTAssertFalse(merge.isPossible)
    }

    func testNameIsSuggestedAndAnEmptyOneMeansTheSuggestion() {
        var merge = DocumentMerge(documents: [document(1, "Vertrag"), document(2, "Anlage")])
        XCTAssertEqual(merge.title, "Vertrag (zusammengeführt)")
        merge.move(2, up: true)
        XCTAssertEqual(merge.title, "Anlage (zusammengeführt)", "follows the first document")
        merge.detailsID = 1
        XCTAssertEqual(merge.title, "Vertrag (zusammengeführt)", "or the one with the details")
        merge.name = "  Mietvertrag\n2024 "
        XCTAssertEqual(merge.title, "Mietvertrag 2024")
        merge.name = " \n "
        XCTAssertEqual(merge.title, "Vertrag (zusammengeführt)")
        merge.name = String(repeating: "x", count: 200)
        XCTAssertEqual(merge.title.count, 127)

        let long = DocumentMerge(documents: [document(1, String(repeating: "ä", count: 200)), document(2, nil)])
        XCTAssertEqual(long.title.count, 127)
        XCTAssertTrue(long.title.hasSuffix("ä (zusammengeführt)"))
        XCTAssertEqual(DocumentMerge(documents: [document(2, nil)]).title, "Unbenanntes Dokument (zusammengeführt)")
    }

    func testFileIsNamedAfterTheTitleAndStaysShort() {
        var merge = DocumentMerge(documents: [document(1, "Vertrag"), document(2, nil)])
        XCTAssertEqual(merge.fileName, "Vertrag (zusammengeführt).pdf")
        merge.name = "Miete 2024/25: Anlage"
        XCTAssertEqual(merge.fileName, "Miete 2024_25_ Anlage.pdf")
        merge.name = String(repeating: "ä", count: 127)
        XCTAssertEqual(merge.fileName, String(repeating: "ä", count: 60) + ".pdf")
    }

    func testEveryDocumentCanGiveItsDetails() {
        let merge = DocumentMerge(documents: [document(2, "Anlage"), document(1, nil)])
        XCTAssertEqual(merge.detailsChoices, [
            ChoiceEntry(id: 2, title: "Anlage (#2)"), ChoiceEntry(id: 1, title: "Unbenanntes Dokument (#1)")
        ])
    }

    func testDetailsComeFromTheChosenDocumentOnly() {
        var merge = DocumentMerge(documents: [document(1, "A", asn: 41), document(2, "B")])
        merge.name = "Neu"
        XCTAssertEqual(merge.fields, PostDocumentFields(title: "Neu"))
        merge.detailsID = 2
        XCTAssertEqual(merge.fields, PostDocumentFields(
            title: "Neu", created: "2024-03-02", correspondent: 20, documentType: 200, storagePath: 2000, tags: [2, 7],
            customFieldValues: [CustomFieldInstance(field: 2, value: .string("Wert 2"), document: 2)]
        ))
        XCTAssertNil(merge.fields.archiveSerialNumber, "still in use")
    }

    /// The list leaves out own fields; the new document has to get them all the same.
    func testFullDocumentBringsTheOwnFieldsAndKeepsTheShownName() {
        let entry = PaperlessDocument(id: 2, title: "Anlage", tags: [2])
        var merge = DocumentMerge(documents: [document(1, "Vertrag"), entry])
        merge.detailsID = 2
        XCTAssertNil(merge.fields.customFieldValues)
        merge.complete(with: document(2, "Anderswo umbenannt", asn: 8))
        XCTAssertEqual(merge.fields.customFieldValues?.map { $0.value }, [.string("Wert 2")])
        XCTAssertEqual(merge.fields.tags, [2, 7])
        XCTAssertEqual(merge.title, "Anlage (zusammengeführt)")
        XCTAssertEqual(ids(merge), [1, 2])
        merge.complete(with: document(9, "Fremd"))
        XCTAssertEqual(ids(merge), [1, 2])
    }

    func testArchiveNumberIsOnlyHandedOverIfTheOriginalsGo() {
        var merge = DocumentMerge(documents: [document(1, "A"), document(2, "B", asn: 52), document(3, "C", asn: 53)])
        XCTAssertNil(merge.archiveNumber)
        merge.deletesOriginals = true
        XCTAssertEqual(merge.archiveNumber?.number, 52)
        XCTAssertEqual(merge.archiveNumber?.documentID, 2)
        merge.detailsID = 3
        XCTAssertEqual(merge.archiveNumber?.number, 53)
        merge.detailsID = 1
        XCTAssertEqual(merge.archiveNumber?.number, 52, "the chosen one has none")
        XCTAssertNil(DocumentMerge(documents: [document(1, "A")]).archiveNumber)
    }

    func testValuesOfOwnFieldsAreSentAsJSON() throws {
        func parts(_ fields: PostDocumentFields) -> [String] {
            var builder = MultipartFormDataBuilder(boundary: "b")
            builder.appendPostDocumentFields(fields)
            let start = "Content-Disposition: form-data; name=\"custom_fields\"\r\n\r\n"
            return String(decoding: builder.finalize(), as: UTF8.self).components(separatedBy: "--b")
                .filter { $0.contains(start) }
                .map { $0.components(separatedBy: start)[1].trimmingCharacters(in: .newlines) }
        }
        let values: [Int: AnyCodableValue] = [12: .array([.int(3), .int(4)]), 5: .string("Größe \"M\"/2"), 9: .null]
        let sent = parts(PostDocumentFields(
            title: "Neu", customFields: [1], customFieldValues: values.map { CustomFieldInstance(field: $0.key, value: $0.value) }
        ))
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(
            try JSONDecoder().decode([String: AnyCodableValue].self, from: Data(sent[0].utf8)),
            ["12": .array([.int(3), .int(4)]), "5": .string("Größe \"M\"/2"), "9": .null]
        )
        XCTAssertEqual(parts(PostDocumentFields(title: "Neu", customFieldValues: [])), [])
    }

    func testDemoMakesTheDocumentWithItsDetails() throws {
        let store = DemoStore()
        var merge = DocumentMerge(documents: [document(1, "A"), document(2, "B")])
        merge.name = "Neu"
        merge.detailsID = 2
        let result = store.uploadDocument(fileName: "Neu.pdf", fields: merge.fields, pageCount: 5)
        XCTAssertEqual(result.document.title, "Neu")
        XCTAssertEqual(result.document.pageCount, 5)
        XCTAssertEqual(result.document.correspondent, 20)
        XCTAssertEqual(result.document.customFields?.map { $0.value }, [.string("Wert 2")])
        var wait = ServerTaskWait(taskIds: [result.task.taskId])
        wait.update(with: store.tasks)
        XCTAssertEqual(wait.newDocumentIDs, [result.document.id])
    }

    func testNewDocumentsAreCollectedInTheOrderOfTheUploads() {
        func done(_ id: String, _ data: [String: AnyCodableValue]?) -> PaperlessTask {
            PaperlessTask(id: 1, taskId: id, taskType: "consume_file", status: .success, dateCreated: "", resultData: data)
        }
        var wait = ServerTaskWait(taskIds: ["a", "b", "c"])
        wait.update(with: [done("b", ["document_id": .int(8)])])
        XCTAssertEqual(wait.newDocumentIDs, [8])
        wait.update(with: [done("c", nil), done("a", ["document_id": .int(7), "duplicate_of": .null])])
        XCTAssertEqual(wait.outcome, .succeeded)
        XCTAssertEqual(wait.newDocumentIDs, [7, 8])
    }
}
