import XCTest
@testable import PaperlessCore

final class SelectOptionChangeTests: XCTestCase {
    private let status = [option("a1", "Offen"), option("b2", "Bezahlt"), option("c3", "Geprüft")]
    private let firms = [option("m", "Müller, Schmidt & Co"), option("n", "Nord")]

    private static func option(_ id: String, _ label: String) -> CustomFieldSelectOption {
        CustomFieldSelectOption(id: id, label: label)
    }

    /// New options have a random id, shown as "+".
    private func pairs(_ change: SelectOptionChange, of existing: [CustomFieldSelectOption]? = nil) -> [String] {
        let known = Set((existing ?? status).map { $0.id })
        return change.options.map { "\(known.contains($0.id) ? $0.id : "+")=\($0.label)" }
    }

    func testUnchangedTextKeepsEverything() {
        for options in [status, firms, [Self.option("x", " Rand "), Self.option("y", "a,b")]] {
            let change = SelectOptionChange(existing: options, text: SelectOptionChange.text(for: options))
            XCTAssertEqual(change.options, options)
            XCTAssertTrue(change.removed.isEmpty)
        }
    }

    func testRenamedOptionKeepsItsID() {
        let change = SelectOptionChange(existing: status, text: "Offen, Beglichen, Geprüft")
        XCTAssertEqual(pairs(change), ["a1=Offen", "b2=Beglichen", "c3=Geprüft"])
        XCTAssertTrue(change.removed.isEmpty)
        XCTAssertEqual(pairs(SelectOptionChange(existing: status, text: "offen, bezahlt, geprüft")), ["a1=offen", "b2=bezahlt", "c3=geprüft"])
    }

    func testNewOrderFollowsTheNames() {
        let change = SelectOptionChange(existing: status, text: "Geprüft, Offen, Bezahlt")
        XCTAssertEqual(pairs(change), ["c3=Geprüft", "a1=Offen", "b2=Bezahlt"])
        XCTAssertTrue(change.removed.isEmpty)
    }

    func testNewOrderWithANewNameIsNotGuessed() {
        // Nobody can tell whether "Neu" was "Offen", so the loss has to be confirmed.
        let change = SelectOptionChange(existing: status, text: "Bezahlt, Neu, Geprüft")
        XCTAssertEqual(pairs(change), ["b2=Bezahlt", "+=Neu", "c3=Geprüft"])
        XCTAssertEqual(change.removed.map { $0.id }, ["a1"])
    }

    func testAddingKeepsTheOthers() {
        let change = SelectOptionChange(existing: status, text: "Storniert, Offen, Bezahlt, Geprüft,")
        XCTAssertEqual(pairs(change), ["+=Storniert", "a1=Offen", "b2=Bezahlt", "c3=Geprüft"])
        XCTAssertTrue(change.removed.isEmpty)
    }

    func testRemovedOptionsAreNamed() {
        let change = SelectOptionChange(existing: status, text: "Offen")
        XCTAssertEqual(pairs(change), ["a1=Offen"])
        XCTAssertEqual(change.removed.map { $0.label }, ["Bezahlt", "Geprüft"])
    }

    func testNameWithACommaStaysOneOption() {
        let added = SelectOptionChange(existing: firms, text: "Müller, Schmidt & Co, Nord, Süd")
        XCTAssertEqual(pairs(added, of: firms), ["m=Müller, Schmidt & Co", "n=Nord", "+=Süd"])
        XCTAssertTrue(added.removed.isEmpty)
        let moved = SelectOptionChange(existing: firms, text: "Nord, Müller, Schmidt & Co")
        XCTAssertEqual(pairs(moved, of: firms), ["n=Nord", "m=Müller, Schmidt & Co"])
        XCTAssertTrue(moved.removed.isEmpty)
        // Its own name was edited: it falls apart, which must not happen silently.
        let edited = SelectOptionChange(existing: firms, text: "Müller, Schmidt GmbH, Nord")
        XCTAssertEqual(edited.removed.map { $0.id }, ["m"])
    }

    func testIDOfARemovedOptionIsNotUsedAgain() {
        let options = [Self.option("bezahlt", "Beglichen"), Self.option("offen", "Offen")]
        let change = SelectOptionChange(existing: options, text: "Offen, Bezahlt, Neu")
        XCTAssertEqual(pairs(change, of: options), ["offen=Offen", "+=Bezahlt", "+=Neu"])
        XCTAssertEqual(change.removed.map { $0.id }, ["bezahlt"])
    }

    func testNewField() {
        let change = SelectOptionChange(existing: [], text: " Ja , Nein,, Ja, ?! ")
        XCTAssertEqual(change.options.map { $0.label }, ["Ja", "Nein", "Ja", "?!"])
        XCTAssertEqual(Set(change.options.map { $0.id }).count, 4)
        // The server cannot keep a longer one with a document.
        XCTAssertTrue(change.options.allSatisfy { $0.id.count == 16 })
        XCTAssertTrue(SelectOptionChange(existing: [], text: " , ").options.isEmpty)
    }

    func testDoubledNamesKeepBothIDs() {
        let options = [Self.option("1", "Gleich"), Self.option("2", "Gleich")]
        let change = SelectOptionChange(existing: options, text: "Gleich, Gleich, Neu")
        XCTAssertEqual(pairs(change, of: options), ["1=Gleich", "2=Gleich", "+=Neu"])
    }
}
