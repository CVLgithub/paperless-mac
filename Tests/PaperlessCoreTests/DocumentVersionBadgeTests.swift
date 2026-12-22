import XCTest
@testable import PaperlessCore

final class DocumentVersionBadgeTests: XCTestCase {
    func testSingleVersionProducesNoBadge() {
        XCTAssertNil(DocumentVersionBadge.make(versionCount: 0, latestVersionID: nil, latestLabel: nil, readVersionID: nil))
        XCTAssertNil(DocumentVersionBadge.make(versionCount: 1, latestVersionID: 1001, latestLabel: "Erstfassung", readVersionID: nil))
    }

    func testMultipleVersionsUnreadStateAndTooltip() {
        let unread = DocumentVersionBadge.make(
            versionCount: 2,
            latestVersionID: 2001,
            latestLabel: "Korrekturfassung mit Zählerstand",
            readVersionID: nil
        )
        XCTAssertEqual(unread?.shortText, "v2")
        XCTAssertEqual(unread?.hasUnread, true)
        XCTAssertEqual(unread?.tooltip, "2 Versionen · Korrekturfassung mit Zählerstand · Neue Version")

        let read = DocumentVersionBadge.make(
            versionCount: 2,
            latestVersionID: 2001,
            latestLabel: "Korrekturfassung mit Zählerstand",
            readVersionID: 2001
        )
        XCTAssertEqual(read?.shortText, "v2")
        XCTAssertEqual(read?.hasUnread, false)
        XCTAssertEqual(read?.tooltip, "2 Versionen · Korrekturfassung mit Zählerstand")
    }

    func testBlankLabelIsOmittedFromTooltip() {
        let badge = DocumentVersionBadge.make(
            versionCount: 3,
            latestVersionID: 3001,
            latestLabel: "   ",
            readVersionID: 3001
        )
        XCTAssertEqual(badge?.shortText, "v3")
        XCTAssertNil(badge?.latestLabel)
        XCTAssertEqual(badge?.tooltip, "3 Versionen")
    }
}
