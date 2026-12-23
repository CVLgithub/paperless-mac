import AppKit

/// A table whose rows are buttons and no selection: the arrow keys move the common focus ring from
/// row to row, Return and Space press the row.
class KeyboardRowTableView: FullWidthTableView {
    /// Whether the keyboard stops at this row.
    var canActivate: ((Int) -> Bool)?
    var onActivate: ((Int) -> Void)?
    /// The Delete key; without it the key does nothing.
    var onDelete: ((Int) -> Void)?
    /// Where the keyboard starts; without it at the first row.
    var firstRow: (() -> Int?)?
    /// Space between the ring and the edge of the row.
    var ringInset = NSSize(width: 3, height: 3)
    /// Set if only a part of the row can be seen.
    var ringWidth: CGFloat? {
        didSet { if ringWidth != oldValue, let row = ringRowView { showRing(on: row) } }
    }

    private let ring = FocusRing()
    private var keyboardRow: Int?
    private weak var ringRowView: NSTableRowView?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if FocusRing.isKeyboardInUse { moveKeyboard(to: startRow) }
        return true
    }

    override func resignFirstResponder() -> Bool {
        moveKeyboard(to: nil)
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        moveKeyboard(to: nil)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        let row = currentRow
        switch event.keyCode {
        case 125: moveKeyboard(to: row.map { nextRow(after: $0, step: 1) ?? $0 } ?? startRow)
        case 126: moveKeyboard(to: row.map { nextRow(after: $0, step: -1) ?? $0 } ?? startRow)
        case 36, 76, 49:
            if let row = row { onActivate?(row) } else { super.keyDown(with: event) }
        case 51, 117:
            if let row = row, let onDelete = onDelete { onDelete(row) } else { super.keyDown(with: event) }
        default:
            super.keyDown(with: event)
        }
    }

    // Row views come and go while scrolling and when the rows are filled again.
    override func didAdd(_ rowView: NSTableRowView, forRow row: Int) {
        super.didAdd(rowView, forRow: row)
        if row == keyboardRow { showRing(on: rowView) }
    }

    override func didRemove(_ rowView: NSTableRowView, forRow row: Int) {
        super.didRemove(rowView, forRow: row)
        if rowView === ringRowView { hideRing() }
    }

    /// Rows above may have come or gone; the ring moved along with its row.
    private var currentRow: Int? {
        if let view = ringRowView, row(for: view) >= 0 { keyboardRow = row(for: view) }
        guard let known = keyboardRow, known < numberOfRows, canActivate?(known) != false else { return nil }
        return known
    }

    private var startRow: Int? {
        if let row = firstRow?(), row >= 0, row < numberOfRows { return row }
        return nextRow(after: -1, step: 1)
    }

    private func nextRow(after row: Int, step: Int) -> Int? {
        var next = row + step
        while next >= 0, next < numberOfRows {
            if canActivate?(next) != false { return next }
            next += step
        }
        return nil
    }

    private func moveKeyboard(to row: Int?) {
        keyboardRow = row
        guard let row = row else {
            hideRing()
            return
        }
        scrollRowToVisible(row)
        if let view = rowView(atRow: row, makeIfNecessary: true) { showRing(on: view) }
    }

    private func showRing(on rowView: NSTableRowView) {
        ringRowView = rowView
        rowView.wantsLayer = true
        var place = rowView.bounds.insetBy(dx: ringInset.width, dy: ringInset.height)
        if let width = ringWidth { place.size.width = width }
        ring.show(on: rowView.layer, around: place, cornerRadius: RedesignTheme.radiusSM, appearance: effectiveAppearance)
    }

    private func hideRing() {
        ringRowView = nil
        ring.hide()
    }
}
