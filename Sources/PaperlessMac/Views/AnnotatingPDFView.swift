import AppKit
import PaperlessCore
import PDFKit
import QuartzCore

/// The page view of the PDF window. While editing, the active tool decides what the mouse does:
/// select, write, mark, underline or draw directly on the page. Results are handed on as records;
/// the view itself never changes the document.
final class AnnotatingPDFView: PDFView, NSTextFieldDelegate {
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

    var activeColor: PDFAnnotationColor = .yellow {
        didSet {
            guard let field = textField else { return }
            field.textColor = PDFAnnotationBuilder.nsColor(for: activeColor)
            pickedColor = activeColor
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
    /// A text field was opened, typed into or closed.
    var onTextInput: (() -> Void)?

    private(set) var selectedAnnotationID: UUID?

    /// Text or a color that is still in the field and not yet on the page.
    var hasPendingText: Bool {
        guard let field = textField else { return false }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let record = editedRecord else { return !text.isEmpty }
        return text != editedText || (pickedColor ?? record.color) != record.color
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
    private var textPageID: Int?
    private var textAnchor: NSPoint = .zero
    private var editedRecord: PDFAnnotationRecord?
    private var editedText: String? {
        guard let record = editedRecord, case .freeText(let text, _) = record.kind else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Chosen while the field was open.
    private var pickedColor: PDFAnnotationColor?
    private weak var followedClipView: NSClipView?

    private static let inkWidth = 2.5
    private static let frameWidth = 2.0
    private static let textSize = 13.0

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
        if isEditing, event.keyCode == 53, selectedAnnotationID != nil { // Escape
            selectAnnotation(nil)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Text on the page

    private func openTextField(on page: PDFPage, pageID: Int, at point: NSPoint, editing record: PDFAnnotationRecord?) {
        closeTextField()
        textPageID = pageID
        textAnchor = point
        editedRecord = record

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 28))
        field.placeholderString = "Text eingeben, dann Return"
        field.font = NSFont.systemFont(ofSize: CGFloat(Self.textSize), weight: .medium)
        field.textColor = PDFAnnotationBuilder.nsColor(for: record?.color ?? activeColor)
        // The page is white in the dark appearance too.
        field.appearance = NSAppearance(named: .aqua)
        field.backgroundColor = .white
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.setAccessibilityLabel("Text der Anmerkung")
        field.stringValue = editedText ?? ""
        field.delegate = self
        addSubview(field)
        textField = field
        placeTextField()
        followScrolling()
        window?.makeFirstResponder(field)
        onTextInput?()
    }

    /// The field stays at its place on the page, but always in sight.
    private func placeTextField() {
        guard let field = textField, let pageID = textPageID,
              let page = editorDocument?.page(withID: pageID) else { return }
        let origin = convert(textAnchor, from: page)
        let size = field.frame.size
        field.setFrameOrigin(NSPoint(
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
            closeTextField()
            return true
        default:
            return false
        }
    }

    func controlTextDidChange(_ obj: Notification) { onTextInput?() }
    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    /// Puts typed text on the page. Call before anything that saves or leaves the page.
    func commitText() {
        guard let field = textField, let pageID = textPageID else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasChanged = hasPendingText
        let record = editedRecord
        let hasSameText = text == editedText
        let color = pickedColor
        let anchor = textAnchor
        closeTextField()
        guard hasChanged else { return }

        let size = Self.boxSize(for: text)
        if let record = record {
            guard !text.isEmpty else {
                onDeleteAnnotation?(record.id)
                return
            }
            onUpdateAnnotation?(record.withText(text, bounds: hasSameText ? nil : PDFRect(
                x: record.bounds.x, y: record.bounds.maxY - size.height, width: size.width, height: size.height
            ), color: color))
        } else {
            onAddAnnotations?([PDFAnnotationRecord(
                pageID: pageID,
                bounds: PDFRect(x: Double(anchor.x), y: Double(anchor.y) - size.height, width: size.width, height: size.height),
                color: activeColor,
                kind: .freeText(text: text, fontSize: Self.textSize)
            )])
        }
    }

    /// Wide enough for one line up to 320 pt, then as many lines as needed.
    private static func boxSize(for text: String) -> (width: Double, height: Double) {
        let used = (text as NSString).boundingRect(
            with: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: CGFloat(textSize), weight: .medium)]
        )
        return (max(48, Double(ceil(used.width)) + 20), max(24, Double(ceil(used.height)) + 10))
    }

    private func closeTextField() {
        guard let field = textField else { return }
        textField = nil
        textPageID = nil
        editedRecord = nil
        pickedColor = nil
        field.delegate = nil
        let hadFocus = field.currentEditor() != nil
        field.removeFromSuperview()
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
