import CoreGraphics
import Foundation

/// One line of the table of contents of a PDF.
public struct OutlineEntry: Equatable {
    public let title: String
    /// 0 for a chapter, 1 for a section in it and so on.
    public let level: Int
    /// From 1. Some lines lead nowhere.
    public let page: Int?
    /// Height on the page, in its own points from below; nothing for the top of the page.
    public let top: CGFloat?

    public init(title: String, level: Int, page: Int?, top: CGFloat? = nil) {
        self.title = title
        self.level = level
        self.page = page
        self.top = top
    }
}

public enum OutlineRows {
    /// Far more than any script has. Broken files can lead back to themselves.
    public static let limit = 3000
    /// Deeper lines are not moved in any further, so that their text keeps some room.
    public static let deepestIndent = 4
    private static let deepestLevel = 12

    /// All lines from top to bottom, or none at all if they lead nowhere.
    public static func flatten<Node>(
        _ nodes: [Node], limit: Int = OutlineRows.limit,
        children: (Node) -> [Node], entry: (Node, _ level: Int) -> OutlineEntry?
    ) -> [OutlineEntry] {
        var rows: [OutlineEntry] = []
        var visited = 0
        func add(_ nodes: [Node], level: Int) {
            for node in nodes {
                guard visited < limit else { return }
                visited += 1
                let row = entry(node, level)
                if let row = row { rows.append(row) }
                // Without a line of its own the lines below it move up.
                if level < deepestLevel { add(children(node), level: row == nil ? level : level + 1) }
            }
        }
        add(nodes, level: 0)
        return rows.contains { $0.page != nil } ? rows : []
    }

    /// A title in one line; without any text the page has to do.
    public static func title(_ raw: String?, page: Int?) -> String? {
        let text = (raw ?? "").components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
            .filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? page.map { "Seite \($0)" } : text
    }

    /// The section a page belongs to: the first one that begins on it, or the last one before it.
    public static func currentRow(in entries: [OutlineEntry], page: Int) -> Int? {
        var last: (row: Int, page: Int)?
        for (row, entry) in entries.enumerated() {
            guard let start = entry.page, start <= page else { continue }
            if start == page { return row }
            if last.map({ start >= $0.page }) ?? true { last = (row, start) }
        }
        return last?.row
    }
}

/// The marked line. After a click it is the clicked one for as long as its page stays in view, also if
/// several sections begin there or the end of the document keeps the page from reaching the top.
public struct OutlineSelection {
    private var clicked: (row: Int, page: Int, landing: Int)?

    public init() {}

    /// - Parameter landing: The page PDFKit names after the jump.
    public mutating func click(_ row: Int, page: Int, landing: Int) {
        clicked = (row, page, landing)
    }

    public mutating func row(in entries: [OutlineEntry], page: Int) -> Int? {
        if let clicked = clicked {
            if page == clicked.page || page == clicked.landing { return clicked.row }
            self.clicked = nil
        }
        return OutlineRows.currentRow(in: entries, page: page)
    }
}
