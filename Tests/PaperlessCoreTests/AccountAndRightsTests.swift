import Foundation
import XCTest
@testable import PaperlessCore

final class AccountAndRightsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "paperless-mac-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Login name and shown name

    func testShownNameStaysApartFromTheLoginName() {
        let preferences = AppPreferences(defaults: defaults)
        preferences.rememberAccount(serverURL: "https://paperless.example/", username: "erika")
        preferences.displayName = "Erika Mustermann"
        XCTAssertEqual(preferences.username, "erika")

        preferences.rememberAccount(serverURL: "https://paperless.example", username: "Erika")
        XCTAssertEqual(preferences.displayName, "Erika Mustermann", "Dasselbe Konto behält seinen Namen.")
    }

    func testShownNameDoesNotMoveToAnotherAccount() {
        let preferences = AppPreferences(defaults: defaults)
        preferences.rememberAccount(serverURL: "https://paperless.example", username: "erika")
        preferences.displayName = "Erika Mustermann"
        preferences.rememberAccount(serverURL: "https://paperless.example", username: "max")
        XCTAssertNil(preferences.displayName)

        preferences.displayName = "Max Beispiel"
        preferences.rememberAccount(serverURL: "https://andere.example", username: "max")
        XCTAssertNil(preferences.displayName)
        XCTAssertEqual(preferences.serverURL, "https://andere.example")
    }

    // MARK: - Read marks of new versions

    func testReadMarksAreKeptPerServerAndUser() {
        let marks = VersionReadMarks(defaults: defaults)
        let home = VersionReadMarks.account(serverURL: "https://a.example", username: "erika")
        let work = VersionReadMarks.account(serverURL: "https://b.example", username: "erika")
        let other = VersionReadMarks.account(serverURL: "https://a.example", username: "max")
        marks.save(["12": 40], for: home)
        XCTAssertEqual(marks.marks(for: home), ["12": 40])
        XCTAssertEqual(marks.marks(for: work), [:])
        XCTAssertEqual(marks.marks(for: other), [:])
        XCTAssertEqual(
            marks.marks(for: VersionReadMarks.account(serverURL: "https://A.example/", username: "Erika")), ["12": 40]
        )
    }

    func testOldSharedMarksGoToTheFirstAccountThatSaves() {
        defaults.set(["12": 40], forKey: VersionReadMarks.sharedKey)
        let marks = VersionReadMarks(defaults: defaults)
        let home = VersionReadMarks.account(serverURL: "https://a.example", username: "erika")
        let work = VersionReadMarks.account(serverURL: "https://b.example", username: "erika")
        XCTAssertEqual(marks.marks(for: home), ["12": 40], "Nach dem Update ist nicht alles wieder neu.")
        XCTAssertEqual(marks.marks(for: VersionReadMarks.demoAccount), [:])

        var read = marks.marks(for: home)
        read["13"] = 41
        marks.save(read, for: home)
        XCTAssertEqual(marks.marks(for: home), ["12": 40, "13": 41])
        XCTAssertEqual(marks.marks(for: work), [:])
    }

    func testDemoLeavesTheOldMarksAlone() {
        defaults.set(["12": 40], forKey: VersionReadMarks.sharedKey)
        let marks = VersionReadMarks(defaults: defaults)
        marks.save(["1": 2], for: VersionReadMarks.demoAccount)
        let home = VersionReadMarks.account(serverURL: "https://a.example", username: "erika")
        XCTAssertEqual(marks.marks(for: home), ["12": 40])
    }

    // MARK: - Right to change a document

    func testMissingRightKeepsWhatWasKnown() {
        let locked = PaperlessDocument(id: 7, title: "Alt", userCanChange: false)
        let answer = PaperlessDocument(id: 7, title: "Neu", content: "Text")
        let merged = answer.keepingChangeRight(of: locked)
        XCTAssertTrue(merged.isReadOnly)
        XCTAssertEqual(merged.title, "Neu")
        XCTAssertEqual(merged.content, "Text")

        let allowed = PaperlessDocument(id: 7, userCanChange: true)
        XCTAssertFalse(allowed.keepingChangeRight(of: locked).isReadOnly, "Der Server hat das letzte Wort.")
        XCTAssertFalse(PaperlessDocument(id: 8).keepingChangeRight(of: locked).isReadOnly)
        XCTAssertFalse(PaperlessDocument(id: 7).isReadOnly, "Ohne Angabe entscheidet der Server beim Speichern.")
    }
}
