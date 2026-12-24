import AppKit
import PaperlessCore
import PDFKit
import QuartzCore

/// The page view of the PDF window. While editing, the active tool decides what the mouse does:
/// select, write, mark, underline or draw directly on the page. Results are handed on as records;
/// the view itself never changes the document.
final class AnnotatingPDFView: ReadingPDFView, NSTextFieldDelegate {
    /// Set while editing; without it this is an ordinary `PDFView`.
    var editorDocument: PDFEditorDocument? {
        didSet {
            guard editorDocument !== oldValue else { return }
            closeTextField()
            resetDrag()
            selectAnnotation(nil)
        }
    }

    var activeTool: PDFEditorTool = .select {
        didSet {
            guard activeTool != oldValue else { return }
            commitText()
            resetDrag()
            if activeTool != .select { selectAnnotation(nil) }
        }
    }

    /// For the next annotation. An open text field follows at once.
    var activeColor: PDFAnnotationColor = .yellow {
        didSet {
            guard let field = textField else { return }
            pickedColor = activeColor
            field.textColor = PDFAnnotationBuilder.nsColor(for: activeColor)
            field.currentEditor()?.textColor = field.textColor
            onTextInput?()
        }
    }

    /// For the next text note, in points of the page. An open text field follows at once.
    var activeTextSize = PDFTextNote.defaultSize {
        didSet {
            guard textField != nil else { return }
            pickedSize = activeTextSize
            placeTextField()
            onTextInput?()
        }
    }

    /// Off while a save is running.
    var acceptsEdits = true
    /// Lets the runtime checks click although the app is not in front.
    var acceptsFirstClick = false

    var onAddAnnotations: (([PDFAnnotationRecord]) -> Void)?
    var onUpdateAnnotation: ((PDFAnnotationRecord) -> Void)?
    var onDeleteAnnotation: ((UUID) -> Void)?
    var onSelectionChanged: (() -> Void)?
    var onSelectAllPages: (() -> Void)?
    /// Escape, without anything left to deselect.
    var onEndTool: (() -> Void)?
    /// A text field was opened, typed into or closed.
    var onTextInput: (() -> Void)?

    private(set) var selectedAnnotationID: UUID?

    /// Text, a color or a size that is still in the field and not yet on the page.
    var hasPendingText: Bool {
        guard let field = textField else { return false }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let record = editedRecord else { return !text.isEmpty }
        return text != editedText || (pickedColor ?? record.color) != record.color
            || (pickedSize ?? record.fontSize) != record.fontSize
    }

    /// How the text in the open field will look on the page.
    var openTextStyle: (color: PDFAnnotationColor, size: Double)? {
        guard textField != nil else { return nil }
        return (pickedColor ?? editedRecord?.color ?? activeColor, pickedSize ?? editedRecord?.fontSize ?? activeTextSize)
    }

    /// The selected annotation, if it can be changed and not only deleted.
    var selectedRecord: PDFAnnotationRecord? {
        selectedAnnotationID.flatMap { editorDocument?.record(withID: $0) }
    }

    private var isEditing: Bool { editorDocument != nil }

    private let previewLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()

    // Running drag
    private var dragPage: PDFPage?
    private var dragPageID: Int?
    private var dragStart: NSPoint = .zero // on the page
    private var inkPoints: [PDFPoint] = []
    /// Preview of the line; new points are only added as long as the page stays where it is in the view.
    private var inkPath: (path: CGMutablePath, count: Int, place: [NSPoint])?

    // Text field on the page
    private var textField: NSTextField?
    /// White ground and frame of the field.
    private var textBox: NSView?
    private var textPageID: Int?
    private var textAnchor: NSPoint = .zero
    private var editedRecord: PDFAnnotationRecord?
    private var editedText: String? {
        guard let record = editedRecord, case .freeText(let text, _) = record.kind else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Chosen while the field was open.
    private var pickedColor: PDFAnnotationColor?
    private var pickedSize: Double?
    private weak var followedClipView: NSClipView?

    private static let inkWidth = 2.5
    private static let frameWidth = 2.0
    /// Letters in the field while the page is so small that nobody could read them, and so large that
    /// the field would cover everything.
    private static let shownTextSizes: ClosedRange<CGFloat> = 10...120
    private static let fieldPadding: CGFloat = 28

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    private func setupLayers() {
        wantsLayer = true
        previewLayer.fillColor = nil
        previewLayer.lineCap = .round
        previewLayer.lineJoin = .round
        previewLayer.zPosition = 20
        previewLayer.isHidden = true
        layer?.addSublayer(previewLayer)

        selectionLayer.fillColor = nil
        selectionLayer.lineWidth = 1.5
        selectionLayer.lineDashPattern = [4, 3]
        selectionLayer.zPosition = 21
        selectionLayer.isHidden = true
        layer?.addSublayer(selectionLayer)
    }

    override func layout() {
        super.layout()
        withoutAnimation {
            previewLayer.frame = bounds
            selectionLayer.frame = bounds
        }
        updateSelectionFrame()
        placeTextField()
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: - Selection

    func selectAnnotation(_ id: UUID?) {
        let isNew = id != selectedAnnotationID
        selectedAnnotationID = id
        if id != nil { followScrolling() }
        updateSelectionFrame()
        if isNew { onSelectionChanged?() }
    }

    /// Call after scrolling, zooming and changes of the document.
    func updateSelectionFrame() {
        guard let id = selectedAnnotationID, let found = editorDocument?.annotation(withID: id) else {
            if !selectionLayer.isHidden { withoutAnimation { selectionLayer.isHidden = true } }
            return
        }
        let rect = convert(found.annotation.bounds, from: found.page).insetBy(dx: -3, dy: -3)
        withoutAnimation {
            selectionLayer.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: effectiveAppearance)
            selectionLayer.path = CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil)
            selectionLayer.isHidden = false
        }
    }

    /// Colors the text that is being written or the selected annotation, and what comes next.
    func pickColor(_ color: PDFAnnotationColor) {
        activeColor = color
        guard textField == nil, acceptsEdits, let record = selectedRecord, record.color != color else { return }
        onUpdateAnnotation?(record.withColor(color))
    }

    /// The same for the size of a text. The upper left corner of a note stays where it is.
    func pickTextSize(_ size: Double) {
        activeTextSize = size
        guard textField == nil, acceptsEdits, let record = selectedRecord, case .freeText(let text, let old) = record.kind,
              old != size else { return }
        onUpdateAnnotation?(record.withText(text, bounds: frame(for: text, size: size, below: NSPoint(
            x: record.bounds.minX, y: record.bounds.maxY
        ), pageID: record.pageID), fontSize: size))
    }

    private func annotationID(at point: NSPoint, on page: PDFPage) -> UUID? {
        for annotation in page.annotations.reversed()
        where annotation.bounds.insetBy(dx: -4, dy: -4).contains(point) {
            if let id = editorDocument?.id(of: annotation, on: page) { return id }
        }
        return nil
    }

    override func selectAll(_ sender: Any?) {
        if isEditing { onSelectAllPages?() } else { super.selectAll(sender) }
    }

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        acceptsFirstClick || super.acceptsFirstMouse(for: event)
    }

    /// PDFKit puts its own views on top. While editing, clicks for a tool or an annotation have to
    /// arrive here; scrolling, zooming and selecting text stay with PDFKit.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let found = super.hitTest(point)
        guard isEditing, let hit = found, let document = documentView, hit === self || hit.isDescendant(of: document) else {
            return found
        }
        switch NSApp.currentEvent?.type {
        case .scrollWheel, .magnify, .smartMagnify, .gesture, .beginGesture, .endGesture, .swipe: return found
        default: break
        }
        if activeTool != .select || textField != nil { return self }
        let viewPoint = convert(point, from: superview)
        guard let page = self.page(for: viewPoint, nearest: false),
              annotationID(at: convert(viewPoint, to: page), on: page) != nil else { return found }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard isEditing else {
            super.mouseDown(with: event)
            return
        }
        guard acceptsEdits else { return }
        let viewPoint = convert(event.locationInWindow, from: nil)
        if textField != nil {
            // The click only ends the input, it does not begin the next note.
            commitText()
            return
        }
        guard let page = self.page(for: viewPoint, nearest: true), let pageID = editorDocument?.pageID(of: page) else { return }
        let point = convert(viewPoint, to: page)
        window?.makeFirstResponder(self)

        switch activeTool {
        case .select:
            if let id = annotationID(at: point, on: page) {
                selectAnnotation(id)
                if event.clickCount == 2, let record = editorDocument?.textRecord(withID: id) {
                    openTextField(on: page, pageID: pageID, at: NSPoint(x: record.bounds.minX, y: record.bounds.maxY), editing: record)
                }
                return
            }
            selectAnnotation(nil)
            super.mouseDown(with: event)
        case .freeText:
            if let id = annotationID(at: point, on: page), let record = editorDocument?.textRecord(withID: id) {
                openTextField(on: page, pageID: pageID, at: NSPoint(x: record.bounds.minX, y: record.bounds.maxY), editing: record)
            } else {
                openTextField(on: page, pageID: pageID, at: point, editing: nil)
            }
        case .highlight, .underline, .ink, .square:
            dragPage = page
            dragPageID = pageID
            dragStart = point
            inkPoints = [PDFPoint(x: Double(point.x), y: Double(point.y))]
            inkPath = nil
            updatePreview(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEditing, activeTool != .select else {
            super.mouseDragged(with: event)
            return
        }
        guard let page = dragPage else { return }
        let point = convert(convert(event.locationInWindow, from: nil), to: page)
        switch activeTool {
        case .select, .freeText:
            return
        case .highlight, .underline:
            // Real text is marked line by line; a scan without text gets the dragged rectangle.
            if let selection = textSelection(to: event) {
                setCurrentSelection(selection, animate: false)
                clearPreview()
            } else {
                clearSelection()
                updatePreview(at: point)
            }
        case .ink:
            let new = PDFPoint(x: Double(point.x), y: Double(point.y))
            if let last = inkPoints.last, pow(new.x - last.x, 2) + pow(new.y - last.y, 2) < 1.5 { return }
            inkPoints.append(new)
            updatePreview(at: point)
        case .square:
            updatePreview(at: point)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isEditing, activeTool != .select else {
            super.mouseUp(with: event)
            return
        }
        guard let page = dragPage, let pageID = dragPageID else { return }
        let end = convert(convert(event.locationInWindow, from: nil), to: page)
        let rect = NSRect(
            x: min(dragStart.x, end.x), y: min(dragStart.y, end.y),
            width: abs(end.x - dragStart.x), height: abs(end.y - dragStart.y)
        )
        let selection = activeTool == .highlight || activeTool == .underline ? textSelection(to: event) : nil
        let points = inkPoints
        resetDrag()

        switch activeTool {
        case .select, .freeText:
            break
        case .highlight, .underline:
            if let selection = selection, mark(selection, with: activeTool) { return }
            guard rect.width >= 8 else { return }
            let height = max(14, rect.height)
            let band = PDFRect(
                x: Double(rect.minX), y: Double(rect.midY - height / 2), width: Double(rect.width), height: Double(height)
            )
            onAddAnnotations?([markup(activeTool, pageID: pageID, rects: [band], bounds: band)])
        case .ink:
            guard let bounds = PDFRect.boundingBox(of: [points], padding: Self.inkWidth + 3) else { return }
            onAddAnnotations?([PDFAnnotationRecord(
                pageID: pageID, bounds: bounds, color: activeColor,
                kind: .ink(strokes: [points], lineWidth: Self.inkWidth)
            )])
        case .square:
            guard rect.width >= 6, rect.height >= 6 else { return }
            onAddAnnotations?([PDFAnnotationRecord(
                pageID: pageID,
                bounds: PDFRect(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height)),
                color: activeColor,
                kind: .square(lineWidth: Self.frameWidth)
            )])
        }
    }

    override func setCursorFor(_ area: PDFAreaOfInterest) {
        guard isEditing, area.contains(.pageArea) || area.contains(.textArea) else {
            super.setCursorFor(area)
            return
        }
        switch activeTool {
        case .select: super.setCursorFor(area)
        case .freeText, .highlight, .underline: NSCursor.iBeam.set()
        case .ink, .square: NSCursor.crosshair.set()
        }
    }

    // MARK: - Text marker and underline

    /// Marks text that was selected before the tool was chosen. `false` if there is none.
    func markCurrentSelection(with tool: PDFEditorTool) -> Bool {
        guard isEditing, acceptsEdits, let selection = currentSelection else { return false }
        return mark(selection, with: tool)
    }

    private func textSelection(to event: NSEvent) -> PDFSelection? {
        guard let start = dragPage else { return nil }
        let viewPoint = convert(event.locationInWindow, from: nil)
        guard let end = self.page(for: viewPoint, nearest: true) else { return nil }
        let selection = document?.selection(from: start, at: dragStart, to: end, at: convert(viewPoint, to: end))
        let text = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : selection
    }

    private func mark(_ selection: PDFSelection, with tool: PDFEditorTool) -> Bool {
        var rects: [Int: [PDFRect]] = [:]
        for line in selection.selectionsByLine() {
            for page in line.pages {
                guard let pageID = editorDocument?.pageID(of: page) else { continue }
                let bounds = line.bounds(for: page)
                guard bounds.width > 1, bounds.height > 1 else { continue }
                rects[pageID, default: []].append(PDFRect(
                    x: Double(bounds.minX), y: Double(bounds.minY), width: Double(bounds.width), height: Double(bounds.height)
                ))
            }
        }
        clearSelection()
        let records = rects.sorted { $0.key < $1.key }.compactMap { pageID, rects in
            PDFRect.union(of: rects, padding: 1).map { markup(tool, pageID: pageID, rects: rects, bounds: $0) }
        }
        guard !records.isEmpty else { return false }
        onAddAnnotations?(records)
        return true
    }

    private func markup(_ tool: PDFEditorTool, pageID: Int, rects: [PDFRect], bounds: PDFRect) -> PDFAnnotationRecord {
        PDFAnnotationRecord(
            pageID: pageID, bounds: bounds, color: activeColor,
            kind: tool == .underline ? .underline(quadRects: rects) : .highlight(quadRects: rects)
        )
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let isDelete = event.keyCode == 51 || event.keyCode == 117
        if isEditing, isDelete {
            if acceptsEdits, let id = selectedAnnotationID { onDeleteAnnotation?(id) }
            return
        }
        if isEditing, event.keyCode == 53, selectedAnnotationID != nil || activeTool != .select { // Escape
            if selectedAnnotationID != nil { selectAnnotation(nil) } else { onEndTool?() }
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Text on the page

    private func openTextField(on page: PDFPage, pageID: Int, at point: NSPoint, editing record: PDFAnnotationRecord?) {
        closeTextField()
        selectAnnotation(nil)
        textPageID = pageID
        textAnchor = point
        editedRecord = record

        let box = NoteBoxView(frame: NSRect(x: 0, y: 0, width: 230, height: 28))
        // The page is white in the dark appearance too.
        box.appearance = NSAppearance(named: .aqua)
        box.wantsLayer = true
        box.layer?.cornerRadius = 7
        box.layer?.borderWidth = ValueBackdropView.focusWidth
        box.layer?.backgroundColor = NSColor.white.cgColor
        box.layer?.borderColor = NSAppearance(named: .aqua).map { RedesignTheme.resolveCGColor(RedesignTheme.accent, for: $0) }
        let field = NSTextField(frame: box.bounds)
        // Only what is typed is shown as large as it will be.
        field.placeholderAttributedString = NSAttributedString(string: "Text eingeben, dann Return", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0, alpha: 0.4)
        ])
        field.cell?.isScrollable = true
        field.textColor = PDFAnnotationBuilder.nsColor(for: record?.color ?? activeColor)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.setAccessibilityLabel("Text der Anmerkung")
        field.stringValue = editedText ?? ""
        field.delegate = self
        box.addSubview(field)
        addSubview(box)
        textField = field
        textBox = box
        placeTextField()
        followScrolling()
        window?.makeFirstResponder(field)
        onTextInput?()
    }

    /// The field stays at its place on the page, but always in sight. Its letters are as large as they
    /// will be on the page, and it grows with the text.
    private func placeTextField() {
        guard let field = textField, let box = textBox, let pageID = textPageID, let textSize = openTextStyle?.size,
              let page = editorDocument?.page(withID: pageID) else { return }
        let shownSize = min(max(CGFloat(textSize) * scaleFactor, Self.shownTextSizes.lowerBound), Self.shownTextSizes.upperBound)
        let font = NSFont.systemFont(ofSize: shownSize, weight: .medium)
        if field.font != font {
            field.font = font
            field.currentEditor()?.font = font
        }
        let text = (field.stringValue as NSString).size(withAttributes: [.font: font])
        let widest = CGFloat(PDFTextNote.lineWidth(
            size: textSize, left: Double(textAnchor.x), pageRight: Double(page.bounds(for: .cropBox).maxX)
        )) * scaleFactor
        let size = NSSize(
            width: min(max(230, min(ceil(text.width), widest) + Self.fieldPadding), max(230, bounds.width - 16)),
            // A note can have several lines, but at least one.
            height: min(max(28, ceil(max(text.height, font.ascender - font.descender)) + 10), max(28, bounds.height - 16))
        )
        if box.frame.size != size { box.setFrameSize(size) }
        let area = box.bounds.insetBy(dx: Self.fieldPadding / 2 - 4, dy: 4)
        if field.frame != area { field.frame = area }
        let origin = convert(textAnchor, from: page)
        box.setFrameOrigin(NSPoint(
            x: max(8, min(origin.x, bounds.width - size.width - 8)),
            y: max(8, min(isFlipped ? origin.y : origin.y - size.height, bounds.height - size.height - 8))
        ))
    }

    /// PDFKit brings a new scroll view with some documents, so this is looked up when it is needed.
    private func followScrolling() {
        guard let clipView = documentView?.enclosingScrollView?.contentView, clipView !== followedClipView else { return }
        let center = NotificationCenter.default
        if let former = followedClipView {
            center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: former)
        } else {
            center.addObserver(self, selector: #selector(pagesDidMove), name: .PDFViewScaleChanged, object: self)
        }
        followedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(pagesDidMove), name: NSView.boundsDidChangeNotification, object: clipView)
    }

    @objc private func pagesDidMove() {
        updateSelectionFrame()
        placeTextField()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            commitText()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            // Typed text is not thrown away; it can be undone on the page. An empty field removes nothing.
            if textField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                closeTextField()
            } else {
                commitText()
            }
            return true
        default:
            return false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        placeTextField()
        onTextInput?()
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    /// Puts typed text on the page. Call before anything that saves or leaves the page.
    func commitText() {
        guard let field = textField, let pageID = textPageID else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasChanged = hasPendingText
        let record = editedRecord
        let hasSameText = text == editedText
        let color = pickedColor
        let size = openTextStyle?.size ?? activeTextSize
        let anchor = textAnchor
        closeTextField()
        guard hasChanged else { return }

        if let record = record {
            guard !text.isEmpty else {
                onDeleteAnnotation?(record.id)
                return
            }
            let isSameSize = hasSameText && size == record.fontSize
            onUpdateAnnotation?(record.withText(text, bounds: isSameSize ? nil : frame(for: text, size: size, below: NSPoint(
                x: record.bounds.minX, y: record.bounds.maxY
            ), pageID: pageID), color: color, fontSize: size))
        } else {
            let new = PDFAnnotationRecord(
                pageID: pageID, bounds: frame(for: text, size: size, below: anchor, pageID: pageID), color: activeColor,
                kind: .freeText(text: text, fontSize: size)
            )
            onAddAnnotations?([new])
            // Size and color can still be changed without looking for the note first.
            if editorDocument?.annotation(withID: new.id) != nil { selectAnnotation(new.id) }
        }
    }

    /// The room a text takes on the page: one line as long as it fits, then as many as needed.
    private func frame(for text: String, size: Double, below corner: NSPoint, pageID: Int) -> PDFRect {
        let page = editorDocument?.page(withID: pageID)
        let lineWidth = PDFTextNote.lineWidth(
            size: size, left: Double(corner.x), pageRight: Double(page?.bounds(for: .cropBox).maxX ?? .greatestFiniteMagnitude)
        )
        let used = (text as NSString).boundingRect(
            with: NSSize(width: CGFloat(lineWidth), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: CGFloat(size), weight: .medium)]
        )
        let frame = PDFTextNote.frameSize(width: Double(used.width), height: Double(used.height), size: size)
        return PDFRect(x: Double(corner.x), y: Double(corner.y) - frame.height, width: frame.width, height: frame.height)
    }

    private func closeTextField() {
        guard let field = textField else { return }
        textField = nil
        textPageID = nil
        editedRecord = nil
        pickedColor = nil
        pickedSize = nil
        field.delegate = nil
        let hadFocus = field.currentEditor() != nil
        textBox?.removeFromSuperview()
        textBox = nil
        if hadFocus { window?.makeFirstResponder(self) }
        onTextInput?()
    }

    // MARK: - Preview of the running drag

    private func updatePreview(at point: NSPoint) {
        guard let page = dragPage else { return }
        let color = PDFAnnotationBuilder.nsColor(for: activeColor)
        let path: CGPath?
        var fill: CGColor?
        var width = Self.inkWidth
        if activeTool == .ink {
            path = inkPreview(on: page)
        } else {
            let start = convert(dragStart, from: page), end = convert(point, from: page)
            path = CGPath(rect: NSRect(
                x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)
            ), transform: nil)
            fill = color.withAlphaComponent(activeTool == .square ? 0.08 : 0.3).cgColor
            width = activeTool == .square ? Self.frameWidth : 0
        }
        withoutAnimation {
            previewLayer.strokeColor = color.cgColor
            previewLayer.fillColor = fill
            previewLayer.lineWidth = CGFloat(width) * scaleFactor
            previewLayer.path = path
            previewLayer.isHidden = false
        }
    }

    private func clearPreview() {
        guard !previewLayer.isHidden else { return }
        withoutAnimation {
            previewLayer.path = nil
            previewLayer.isHidden = true
        }
    }

    private func resetDrag() {
        clearPreview()
        if dragPage != nil, activeTool == .highlight || activeTool == .underline { clearSelection() }
        dragPage = nil
        dragPageID = nil
        inkPoints = []
        inkPath = nil
    }

    private func inkPreview(on page: PDFPage) -> CGPath? {
        // Two points of the page tell whether it was scrolled, zoomed or turned.
        let place = [convert(NSPoint.zero, from: page), convert(NSPoint(x: 1000, y: 1000), from: page)]
        var ink = inkPath ?? (path: CGMutablePath(), count: 0, place: place)
        if ink.place != place { ink = (path: CGMutablePath(), count: 0, place: place) }
        for index in ink.count..<inkPoints.count {
            let viewPoint = convert(NSPoint(x: inkPoints[index].x, y: inkPoints[index].y), from: page)
            if index == 0 { ink.path.move(to: viewPoint) } else { ink.path.addLine(to: viewPoint) }
        }
        ink.count = inkPoints.count
        inkPath = ink
        // The layer has to get an own path, or it does not see the change.
        return ink.path.copy()
    }
}

/// Ground of the text field on the page. A click beside the letters stays in the field.
private final class NoteBoxView: NSView {
    override func mouseDown(with event: NSEvent) {
        if let field = subviews.first as? NSTextField, field.currentEditor() == nil { window?.makeFirstResponder(field) }
    }
}
