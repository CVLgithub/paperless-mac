import CoreGraphics
import Foundation

/// A number at the top of the dashboard (H1).
public struct DashboardFigure: Equatable {
    public enum Kind: Hashable, CaseIterable {
        case inbox, documents, tags, correspondents, documentTypes, storagePaths, characters, archiveNumber

        public var title: String {
            switch self {
            case .inbox: return "Dokumente im Posteingang"
            case .documents: return "Dokumente insgesamt"
            case .tags: return "Tags"
            case .correspondents: return "Korrespondenten"
            case .documentTypes: return "Dokumenttypen"
            case .storagePaths: return "Speicherpfade"
            case .characters: return "Zeichen insgesamt"
            case .archiveNumber: return "Aktuelle ASN"
            }
        }
    }

    public let kind: Kind
    public let value: String
    /// Something waits in the inbox.
    public let isHighlighted: Bool

    /// - Parameter known: Counts the app has itself, for numbers the server has not told yet.
    ///
    /// Numbers nobody knows are left out, as are empty kinds of base data and the archive number
    /// before the first one was given.
    public static func all(statistics: Statistics?, known: [Kind: Int]) -> [DashboardFigure] {
        Kind.allCases.compactMap { kind in
            guard let number = number(of: kind, in: statistics) ?? known[kind] else { return nil }
            switch kind {
            case .inbox: return DashboardFigure(kind: kind, value: format(number), isHighlighted: number > 0)
            case .documents, .characters: return DashboardFigure(kind: kind, value: format(number), isHighlighted: false)
            // A number that is read, not counted: no dots in it.
            case .archiveNumber:
                return number > 0 ? DashboardFigure(kind: kind, value: String(number), isHighlighted: false) : nil
            case .tags, .correspondents, .documentTypes, .storagePaths:
                return number > 0 ? DashboardFigure(kind: kind, value: format(number), isHighlighted: false) : nil
            }
        }
    }

    private static func number(of kind: Kind, in statistics: Statistics?) -> Int? {
        switch kind {
        case .inbox: return statistics?.documentsInbox
        case .documents: return statistics?.documentsTotal
        case .tags: return statistics?.tagCount
        case .correspondents: return statistics?.correspondentCount
        case .documentTypes: return statistics?.documentTypeCount
        case .storagePaths: return statistics?.storagePathCount
        case .characters: return statistics?.characterCount
        case .archiveNumber: return statistics?.currentAsn
        }
    }

    /// `18.420`
    public static func format(_ number: Int) -> String {
        formatter.string(from: NSNumber(value: number)) ?? String(number)
    }

    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.numberStyle = .decimal
        return formatter
    }()
}

/// Columns and sizes of the document cards, the same in the grid and on the dashboard.
public struct CardGridLayout: Equatable {
    public static let spacing: CGFloat = 18
    /// Two lines of title and one of badges below the sheet.
    public static let textHeight: CGFloat = 74

    public let columns: Int
    public let cardSize: CGSize

    /// - Parameter mostColumns: Only a row that is short enough to stay in one line has more than six.
    public init(available: CGFloat, mostColumns: Int = 6) {
        switch available {
        case 1460... where mostColumns >= 8: columns = 8
        case 1280... where mostColumns >= 7: columns = 7
        case 1120...: columns = 6
        case 880...: columns = 5
        case 680...: columns = 4
        case 480...: columns = 3
        default: columns = 2
        }
        let width = ((available - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
        cardSize = CGSize(width: width, height: Self.sheetHeight(width: width) + Self.textHeight)
    }

    public static func sheetHeight(width: CGFloat) -> CGFloat { (width * 1.32).rounded(.down) }
}
