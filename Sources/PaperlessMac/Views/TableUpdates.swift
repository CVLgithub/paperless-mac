import AppKit

/// Table view whose cells always cover the full row width without macOS 11+ side insets (L5).
class FullWidthTableView: NSTableView {
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        rect(ofRow: row).insetBy(dx: 0, dy: intercellSpacing.height / 2)
    }
}

extension NSTableView {
    /// Shows new rows after the data source has them. Rows whose content is the same are left
    /// alone; changed ones are filled again in place, so nothing flickers and the position stays.
    func showRows<Row: Equatable>(
        _ rows: [Row],
        replacing old: [Row],
        hasVariableHeights: Bool = false,
        configure: (NSView, Int) -> Void
    ) {
        guard rows.count == old.count, numberOfRows == rows.count else {
            reloadData()
            return
        }
        let changed = IndexSet(rows.indices.filter { rows[$0] != old[$0] })
        guard !changed.isEmpty else { return }
        for row in changed {
            if let cell = view(atColumn: 0, row: row, makeIfNecessary: false) { configure(cell, row) }
        }
        guard hasVariableHeights else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            noteHeightOfRows(withIndexesChanged: changed)
        }
    }
}
