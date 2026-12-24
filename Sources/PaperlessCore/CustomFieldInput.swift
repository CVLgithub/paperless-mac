import Foundation

/// Own fields as they are typed and shown in forms.
public enum CustomFieldInput {
    public static func placeholder(for field: CustomField?) -> String {
        switch field?.dataType ?? .string {
        case .integer: return "0"
        case .float: return "0.0"
        case .monetary: return "\(currency(of: field))0.00"
        case .url: return "https://"
        case .documentlink: return "Dokument-IDs, z. B. 12, 18"
        default: return "Kein Wert"
        }
    }

    private static func currency(of field: CustomField?) -> String {
        guard let currency = field?.extraData?.defaultCurrency, !currency.isEmpty else { return "EUR" }
        return currency
    }

    public static func text(of value: AnyCodableValue, _ dataType: CustomFieldDataType) -> String {
        switch dataType {
        case .integer: return value.intValue.map { String($0) } ?? value.stringValue ?? ""
        case .float: return value.doubleValue.map { String($0) } ?? value.stringValue ?? ""
        case .documentlink:
            return (value.arrayValue ?? []).compactMap { $0.intValue.map { String($0) } }.joined(separator: ", ")
        default: return value.isNull ? "" : value.displayString
        }
    }

    public static func value(of text: String, _ dataType: CustomFieldDataType) -> AnyCodableValue {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return dataType == .documentlink ? .array([]) : .null }
        switch dataType {
        case .integer:
            return Int(raw).map { .int($0) } ?? .string(raw)
        case .float:
            return Double(raw.replacingOccurrences(of: ",", with: ".")).map { .double($0) } ?? .string(raw)
        case .documentlink:
            return .array(raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.map { .int($0) })
        default:
            return .string(text)
        }
    }

    // MARK: - Checking

    public struct Problem: Error, Equatable {
        public let message: String
    }

    /// Longest text the server takes for the short kind.
    private static let longestText = 128

    /// Reads what was typed for many documents at once. It has to be right before it is sent: the server only
    /// tells later, in English, and an empty value would wipe out the ones that are there.
    public static func check(_ text: String, for field: CustomField) -> Result<AnyCodableValue, Problem> {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func problem(_ reason: String) -> Result<AnyCodableValue, Problem> {
            .failure(Problem(message: "\(field.name): \(reason)"))
        }
        guard !raw.isEmpty else { return .failure(missing(field)) }
        switch field.dataType {
        case .integer:
            guard let number = Int(raw), (-2_147_483_648...2_147_483_647).contains(number) else {
                return problem("„\(raw)“ ist keine ganze Zahl.")
            }
            return .success(.int(number))
        case .float:
            guard let number = decimal(raw).flatMap({ Double($0) }), number.isFinite else {
                return problem("„\(raw)“ ist keine Zahl. Bitte wie 12,5 eingeben.")
            }
            return .success(.double(number))
        case .monetary:
            guard let amount = amount(raw, currency: currency(of: field)) else {
                return problem("„\(raw)“ ist kein Betrag. Bitte wie 12,50 oder 12,50 EUR eingeben.")
            }
            return .success(.string(amount))
        case .url:
            guard isWebAddress(raw) else {
                return problem("„\(raw)“ ist keine Webadresse. Bitte wie https://beispiel.de eingeben.")
            }
            return .success(.string(raw))
        case .documentlink:
            var ids: [Int] = []
            for part in raw.split(whereSeparator: { ",; ".contains($0) }) {
                guard let id = Int(part), id > 0 else { return problem("„\(part)“ ist keine Dokument-ID.") }
                if !ids.contains(id) { ids.append(id) }
            }
            return ids.isEmpty ? .failure(missing(field)) : .success(.array(ids.map { .int($0) }))
        case .date:
            guard GermanDateInput.isValid(iso: raw) else {
                return problem("„\(raw)“ ist kein Datum. Bitte wie 22.12.2026 eingeben.")
            }
            return .success(.string(raw))
        case .string:
            guard raw.count <= longestText else { return problem("Der Text darf höchstens \(longestText) Zeichen haben.") }
            return .success(.string(raw))
        case .longtext, .select, .boolean:
            return .success(.string(raw))
        }
    }

    public static func missing(_ field: CustomField) -> Problem {
        Problem(message: "\(field.name): Bitte gib einen Wert ein, oder nimm das Feld wieder heraus.")
    }

    /// `1234.5` for `1.234,5`, `1234,5` and `1234.5`. The comma always is the German one.
    private static func decimal(_ text: String) -> String? {
        var number = text.replacingOccurrences(of: " ", with: "")
        if number.contains(",") {
            number = number.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        let digits = number.hasPrefix("-") ? String(number.dropFirst()) : number
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
        }) else { return nil }
        return number
    }

    /// `EUR12.50`, the way the server keeps amounts. The currency can be before or behind the number.
    private static func amount(_ text: String, currency: String) -> String? {
        var number = text.replacingOccurrences(of: "€", with: "EUR").replacingOccurrences(of: " ", with: "").uppercased()
        var code = currency
        func isCode(_ text: Substring) -> Bool { text.count == 3 && text.allSatisfy { ("A"..."Z").contains($0) } }
        if isCode(number.prefix(3)) {
            code = String(number.prefix(3))
            number.removeFirst(3)
        } else if isCode(number.suffix(3)) {
            code = String(number.suffix(3))
            number.removeLast(3)
        }
        guard let value = decimal(number) else { return nil }
        let parts = value.replacingOccurrences(of: "-", with: "").split(separator: ".")
        guard parts[0].count <= 10, parts.count < 2 || parts[1].count <= 2 else { return nil }
        return code + value
    }

    private static func isWebAddress(_ text: String) -> Bool {
        guard !text.contains(where: { $0.isWhitespace }), let parts = URLComponents(string: text),
              let scheme = parts.scheme, !scheme.isEmpty else { return false }
        return parts.host?.isEmpty == false || (scheme == "mailto" && !parts.path.isEmpty)
    }
}

// MARK: - Many Documents

/// Own fields that many documents get or lose at once.
public struct CustomFieldChange: Equatable {
    /// In the order they were picked.
    public var given: [(field: CustomField, value: AnyCodableValue)]
    public var removed: [CustomField]

    public init(given: [(field: CustomField, value: AnyCodableValue)] = [], removed: [CustomField] = []) {
        self.given = given
        self.removed = removed
    }

    public static func == (first: CustomFieldChange, second: CustomFieldChange) -> Bool {
        first.removed == second.removed && first.given.map { $0.field } == second.given.map { $0.field }
            && first.given.map { $0.value } == second.given.map { $0.value }
    }

    public var isEmpty: Bool { given.isEmpty && removed.isEmpty }

    /// The server wants both parts, also if one of them is empty.
    public var parameters: [String: AnyCodableValue] {
        var values: [String: AnyCodableValue] = [:]
        for (field, value) in given { values[String(field.id)] = value }
        return ["add_custom_fields": .object(values), "remove_custom_fields": .array(removed.map { .int($0.id) })]
    }

    public func doneMessage(count: Int, readOnly: Int = 0) -> String {
        let change: String
        let documents = DocumentText.dativeCount(count)
        switch (given.count, removed.count) {
        case (1, 0): change = "Feld „\(given[0].field.name)“ bei \(documents) gesetzt."
        case (0, 1): change = "Feld „\(removed[0].name)“ bei \(documents) entfernt."
        default: change = "Eigene Felder bei \(documents) geändert."
        }
        return DocumentText.joined([change, DocumentText.leftOut(readOnly: readOnly)])
    }

    /// What happens to the values that are there. Said before it happens.
    /// - Parameter counts: How many of the documents have a field, or nothing if that is not known.
    public func warnings(present counts: [Int: Int]?) -> [String] {
        func affected(_ fields: [CustomField]) -> String? {
            guard let counts = counts else { return fields.isEmpty ? nil : fields.map { "„\($0.name)“" }.joined(separator: ", ") }
            let named = fields.compactMap { field in
                counts[field.id].flatMap { $0 > 0 ? "„\(field.name)“ (\(DocumentText.count($0)))" : nil }
            }
            return named.isEmpty ? nil : named.joined(separator: ", ")
        }
        return [
            affected(given.map { $0.field }).map { "Vorhandene Werte werden ersetzt: \($0)." },
            affected(removed).map { "Felder verschwinden mit ihrem Wert: \($0)." }
        ].compactMap { $0 }
    }
}
