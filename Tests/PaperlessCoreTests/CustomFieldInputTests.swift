import XCTest
@testable import PaperlessCore

final class CustomFieldInputTests: XCTestCase {
    private func field(_ type: CustomFieldDataType, currency: String? = nil) -> CustomField {
        CustomField(id: 7, name: "Feld", dataType: type, extraData: CustomFieldExtraData(defaultCurrency: currency))
    }

    private func value(_ text: String, _ type: CustomFieldDataType, currency: String? = nil) -> AnyCodableValue? {
        try? CustomFieldInput.check(text, for: field(type, currency: currency)).get()
    }

    private func problem(_ text: String, _ type: CustomFieldDataType) -> String? {
        guard case .failure(let problem) = CustomFieldInput.check(text, for: field(type)) else { return nil }
        return problem.message
    }

    func testNumbers() {
        XCTAssertEqual(value(" 12 ", .integer), .int(12))
        XCTAssertEqual(value("-3", .integer), .int(-3))
        XCTAssertNil(value("1,5", .integer))
        XCTAssertNil(value("2147483648", .integer), "Mehr nimmt der Server nicht.")
        XCTAssertEqual(value("2,5", .float), .double(2.5))
        XCTAssertEqual(value("1.234,5", .float), .double(1234.5))
        XCTAssertEqual(value("0.25", .float), .double(0.25))
        XCTAssertNil(value("zwei", .float))
        XCTAssertNil(value("1.2.3", .float))
        XCTAssertNil(value("nan", .float))
        XCTAssertEqual(problem("zwei", .integer), "Feld: „zwei“ ist keine ganze Zahl.")
    }

    func testAmountsKeepTheirCurrency() {
        XCTAssertEqual(value("12,5", .monetary), .string("EUR12.5"))
        XCTAssertEqual(value("12.50", .monetary, currency: "CHF"), .string("CHF12.50"))
        XCTAssertEqual(value("USD 1.234,56", .monetary), .string("USD1234.56"))
        XCTAssertEqual(value("99 €", .monetary, currency: "CHF"), .string("EUR99"))
        XCTAssertEqual(value("-3,00 eur", .monetary), .string("EUR-3.00"))
        XCTAssertNil(value("12,505", .monetary))
        XCTAssertNil(value("1.234", .monetary), "Lieber fragen als raten.")
        XCTAssertNil(value("12345678901", .monetary))
        XCTAssertNil(value("EUR", .monetary))
    }

    func testTextsAddressesAndDates() {
        XCTAssertEqual(value(" Muster ", .string), .string("Muster"))
        XCTAssertNil(value(String(repeating: "a", count: 129), .string))
        XCTAssertNotNil(value(String(repeating: "a", count: 129), .longtext))
        XCTAssertEqual(value("https://beispiel.invalid/a?b=1", .url), .string("https://beispiel.invalid/a?b=1"))
        XCTAssertNil(value("beispiel", .url))
        XCTAssertNil(value("https://", .url))
        XCTAssertNil(value("https://zwei worte", .url))
        XCTAssertEqual(value("2026-12-22", .date), .string("2026-12-22"))
        XCTAssertNil(value("2026-02-31", .date))
    }

    func testLinksToDocuments() {
        XCTAssertEqual(value("12, 18 12", .documentlink), .array([.int(12), .int(18)]), "Doppelte lehnt der Server ab.")
        XCTAssertEqual(problem("12, zwölf", .documentlink), "Feld: „zwölf“ ist keine Dokument-ID.")
        XCTAssertNil(value(" , ", .documentlink))
    }

    func testAnEmptyValueNeverReplacesOthers() {
        for type in CustomFieldDataType.allCases {
            XCTAssertEqual(problem("  ", type), CustomFieldInput.missing(field(type)).message, "\(type)")
        }
    }

    func testTheDocumentPageReadsAndShowsValuesAsBefore() {
        XCTAssertEqual(CustomFieldInput.value(of: "12, x, 18", .documentlink), .array([.int(12), .int(18)]))
        XCTAssertEqual(CustomFieldInput.value(of: "", .documentlink), .array([]))
        XCTAssertEqual(CustomFieldInput.value(of: " ", .string), .null)
        XCTAssertEqual(CustomFieldInput.value(of: "1,5", .float), .double(1.5))
        XCTAssertEqual(CustomFieldInput.value(of: "eins", .integer), .string("eins"))
        XCTAssertEqual(CustomFieldInput.text(of: .array([.int(1), .int(2)]), .documentlink), "1, 2")
        XCTAssertEqual(CustomFieldInput.text(of: .null, .string), "")
        XCTAssertEqual(CustomFieldInput.placeholder(for: field(.monetary, currency: "CHF")), "CHF0.00")
        XCTAssertEqual(CustomFieldInput.placeholder(for: nil), "Kein Wert")
    }

    // MARK: - Many documents

    func testChangeNamesBothPartsForTheServer() {
        let amount = CustomField(id: 3, name: "Betrag", dataType: .monetary)
        let note = CustomField(id: 5, name: "Notiz", dataType: .string)
        let change = CustomFieldChange(given: [(amount, .string("EUR5"))], removed: [note])
        XCTAssertEqual(change.parameters, [
            "add_custom_fields": .object(["3": .string("EUR5")]), "remove_custom_fields": .array([.int(5)])
        ])
        XCTAssertEqual(CustomFieldChange(removed: [note]).parameters["add_custom_fields"], .object([:]))
        XCTAssertTrue(CustomFieldChange().isEmpty)
        XCTAssertEqual(CustomFieldChange(removed: [note]).doneMessage(count: 2), "Feld „Notiz“ bei 2 Dokumenten entfernt.")
        XCTAssertEqual(
            CustomFieldChange(given: [(amount, .null)]).doneMessage(count: 1, readOnly: 1),
            "Feld „Betrag“ bei 1 Dokument gesetzt. 1 Dokument darfst du nur ansehen, es bleibt, wie es ist."
        )
        XCTAssertEqual(change.doneMessage(count: 4), "Eigene Felder bei 4 Dokumenten geändert.")
    }

    func testSaysBeforehandWhatGetsLost() {
        let amount = CustomField(id: 1, name: "Betrag", dataType: .monetary)
        let note = CustomField(id: 2, name: "Notiz", dataType: .longtext)
        let paid = CustomField(id: 3, name: "Bezahlt", dataType: .boolean)
        let change = CustomFieldChange(given: [(amount, .string("EUR5")), (paid, .bool(true))], removed: [note])
        XCTAssertEqual(change.warnings(present: [1: 3, 2: 1]), [
            "Vorhandene Werte werden ersetzt: „Betrag“ (3 Dokumente).", "Felder verschwinden mit ihrem Wert: „Notiz“ (1 Dokument)."
        ])
        XCTAssertEqual(change.warnings(present: [1: 0]), [])
        XCTAssertEqual(change.warnings(present: nil), [
            "Vorhandene Werte werden ersetzt: „Betrag“, „Bezahlt“.", "Felder verschwinden mit ihrem Wert: „Notiz“."
        ])
        XCTAssertEqual(CustomFieldChange().warnings(present: nil), [])
    }

    func testTheListKnowsWhatChangingFieldsMeans() {
        let document = PaperlessDocument(id: 1, customFields: [
            CustomFieldInstance(field: 3, value: .string("alt")), CustomFieldInstance(field: 5, value: .int(1))
        ])
        let change = CustomFieldChange(
            given: [(CustomField(id: 3, name: "A", dataType: .string), .string("neu"))],
            removed: [CustomField(id: 5, name: "B", dataType: .integer)]
        )
        let known = DocumentTraits(document)
        XCTAssertEqual(known.applying(.modifyCustomFields, change.parameters).customFields, [3: .string("neu")])
        XCTAssertEqual(
            known.applying(.modifyCustomFields, ["add_custom_fields": .array([.int(9)]), "remove_custom_fields": .array([])]).customFields?[9],
            .null
        )
        // List entries say nothing about own fields, and that stays so.
        XCTAssertNil(DocumentTraits(PaperlessDocument(id: 2)).applying(.modifyCustomFields, change.parameters).customFields)

        func effect(_ filter: String) -> DocumentListRules.Effect {
            let rules = DocumentListRules(request: .parameters([filter: "true"]), sortField: .created, inboxTagIDs: [])
            return rules.effect(from: known, to: known.applying(.modifyCustomFields, change.parameters))
        }
        XCTAssertEqual(effect("has_custom_fields"), .uncertain)
        XCTAssertEqual(effect("tags__id__all"), .stays)
    }

    func testDemoSetsAndRemovesFields() throws {
        let store = DemoStore()
        let ids = Array(store.documents.prefix(2).map { $0.id })
        let field = try XCTUnwrap(store.customFields.first { $0.dataType == .string || $0.dataType == .longtext } ?? store.customFields.first)
        let set = CustomFieldChange(given: [(field, .string("Neu"))])
        _ = store.bulkEdit(documentIds: ids, method: .modifyCustomFields, parameters: set.parameters)
        for id in ids {
            XCTAssertEqual(store.document(id: id)?.customFields?.first { $0.field == field.id }?.value, .string("Neu"))
        }
        _ = store.bulkEdit(documentIds: ids, method: .modifyCustomFields, parameters: CustomFieldChange(removed: [field]).parameters)
        for id in ids { XCTAssertNil(store.document(id: id)?.customFields?.first { $0.field == field.id }) }
    }
}
