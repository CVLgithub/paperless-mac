import XCTest
@testable import PaperlessCore

final class VersionInboxTests: XCTestCase {
    private func document(
        _ id: Int, file: String? = nil, added: String = "2026-01-01", modified: String = "2026-06-01",
        versions: [DocumentVersionInfo]? = nil
    ) -> PaperlessDocument {
        PaperlessDocument(
            id: id, title: "Dokument \(id)", modified: modified, added: added, originalFileName: file, versions: versions
        )
    }

    private func version(_ id: Int, _ added: String, label: String? = nil, isRoot: Bool = false) -> DocumentVersionInfo {
        DocumentVersionInfo(id: id, added: added, versionLabel: label, isRoot: isRoot)
    }

    func testNameOfAFileTheServerPutTogether() {
        XCTAssertEqual(MergedFileName("12_7_130_merged.pdf")?.documentCount, 3)
        XCTAssertEqual(MergedFileName("12_7_130_merged.pdf")?.countText, "3")
        XCTAssertEqual(MergedFileName("12_merged.pdf")?.documentCount, 1, "the others could not be read")
        for other in ["Vertrag_merged.pdf", "_merged.pdf", "merged.pdf", "12_7.pdf", "12_7_merged.png", "12-7_merged.pdf", ""] {
            XCTAssertNil(MergedFileName(other), other)
        }
    }

    func testLongNamesAreCutOff() {
        let numbers = (1000..<1040).map { String($0) }.joined(separator: "_").prefix(100)
        XCTAssertEqual(MergedFileName(numbers + "_merged.pdf")?.countText, "20+")
    }

    func testMergedDocumentIsNewUntilItWasSeen() throws {
        let merged = document(40, file: "12_7_merged.pdf", added: "2026-05-01", versions: [version(40, "2026-05-01", isRoot: true)])
        let item = try XCTUnwrap(VersionInboxItem(merged, readVersionID: nil))
        XCTAssertTrue(item.isMerged)
        XCTAssertTrue(item.unread)
        XCTAssertEqual(item.latestVersionId, 40)
        XCTAssertEqual(item.latestAdded, "2026-05-01")
        XCTAssertEqual(item.versionCount, 1, "no badge for versions")
        XCTAssertEqual(VersionInboxItem(merged, readVersionID: 40)?.unread, false)
    }

    func testNewVersionOfAMergedDocument() {
        let changed = document(40, file: "12_7_merged.pdf", versions: [version(41, "2026-05-02"), version(40, "2026-05-01", isRoot: true)])
        let item = VersionInboxItem(changed, readVersionID: 40)
        XCTAssertEqual(item?.kind, .version(count: 2))
        XCTAssertEqual(item?.unread, true)
    }

    func testOtherDocumentsAreLeftOut() {
        XCTAssertNil(VersionInboxItem(document(1), readVersionID: nil))
        XCTAssertNil(VersionInboxItem(document(1, file: "Scan.pdf", versions: [version(1, "2026-01-01", isRoot: true)]), readVersionID: nil))
    }

    /// The server puts a document that was merged as a version in front, whatever its number and date.
    func testDocumentMergedAsVersionIsTheNewest() {
        let versions = [
            version(10, "2025-01-01", label: "Zusammengeführt"), version(60, "2026-03-01"), version(50, "2026-02-01", isRoot: true)
        ]
        let item = VersionInboxItem(document(50, modified: "2026-06-01", versions: versions), readVersionID: 60)
        XCTAssertEqual(item?.latestVersionId, 10)
        XCTAssertEqual(item?.latestVersionLabel, "Zusammengeführt")
        XCTAssertEqual(item?.latestAdded, "2026-06-01")
        XCTAssertEqual(item?.unread, true)
        XCTAssertEqual(VersionInboxItem(document(50, versions: versions), readVersionID: 10)?.unread, false)
    }

    func testDeletingTheVersionSeenLastMakesNothingNew() {
        let versions = [version(60, "2026-03-01"), version(50, "2026-02-01", isRoot: true)]
        XCTAssertEqual(VersionInboxItem(document(50, versions: versions), readVersionID: 70)?.unread, false)
        XCTAssertEqual(VersionInboxItem(document(50, versions: versions), readVersionID: 60)?.unread, false)
        XCTAssertEqual(VersionInboxItem(document(50, versions: versions), readVersionID: 50)?.unread, true)
    }

    func testEveryDocumentOnceAndTheNewestFirst() {
        let merged = document(40, file: "12_7_merged.pdf", added: "2026-05-01")
        let changed = document(8, versions: [version(8, "2026-01-01", isRoot: true), version(45, "2026-05-03")])
        let older = document(30, file: "1_2_merged.pdf", added: "2026-04-01")
        let items = VersionInboxItem.items(from: [merged, changed, older, merged, document(9)], readMarks: ["30": 30])
        XCTAssertEqual(items.map { $0.id }, [8, 40, 30])
        XCTAssertEqual(items.map { $0.unread }, [true, true, false])
    }

    func testDemoHasBoth() {
        let items = VersionInboxItem.items(from: DemoStore().documents, readMarks: [:])
        XCTAssertEqual(items.map { $0.isMerged }.filter { $0 }.count, 1)
        XCTAssertGreaterThan(items.count, 1)
    }
}
