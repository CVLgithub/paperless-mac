import Foundation

/// What a list of documents is sorted by.
public enum SortField: RawRepresentable, CaseIterable, Hashable {
    case created
    case title
    case documentType
    case added
    /// A field the app has no button for, as saved views may use it. It goes to the server as it is.
    case other(String)

    public static let allCases: [SortField] = [.created, .title, .documentType, .added]

    /// The three quick-sort buttons shown in the filter bar (`Datum · Name · Typ`, F2).
    public static let barCases: [SortField] = [.created, .title, .documentType]

    public init?(rawValue: String) {
        guard !rawValue.isEmpty else { return nil }
        self = SortField.allCases.first { $0.rawValue == rawValue } ?? .other(rawValue)
    }

    public var rawValue: String {
        switch self {
        case .created: return "created"
        case .title: return "title"
        case .documentType: return "document_type__name"
        case .added: return "added"
        case .other(let field): return field
        }
    }

    public var title: String {
        switch self {
        case .created: return "Datum"
        case .title: return "Name"
        case .documentType: return "Typ"
        case .added: return "Hinzugefügt"
        case .other("correspondent__name"): return "Korrespondent"
        case .other("storage_path__name"): return "Speicherpfad"
        case .other("modified"): return "Geändert"
        case .other("archive_serial_number"): return "ASN"
        case .other("num_notes"): return "Notizen"
        case .other("page_count"): return "Seitenzahl"
        case .other("owner"): return "Besitzer"
        case .other(let field): return field.hasPrefix("custom_field_") ? "Benutzerdefiniertes Feld" : field
        }
    }

    public var defaultDescending: Bool {
        switch self {
        case .created, .added, .other: return true
        case .title, .documentType: return false
        }
    }
}
