import AppKit
import PDFKit
import PaperlessCore

/// Shared builder converting pure `PDFAnnotationRecord` models into PDFKit `PDFAnnotation` objects.
/// Used both for live WYSIWYG rendering in `PreviewWindowController` and background export in `PDFPageWorker`.
enum PDFAnnotationBuilder {
    /// Kinds of annotations of a file that can be selected and deleted. Links, form fields and
    /// the like stay as they are.
    private static let deletableTypes: Set<String> = [
        "FreeText", "Highlight", "Underline", "StrikeOut", "Ink", "Square", "Circle", "Line", "Text", "Stamp"
    ]

    static func isDeletable(_ annotation: PDFAnnotation) -> Bool {
        deletableTypes.contains((annotation.type ?? "").replacingOccurrences(of: "/", with: ""))
    }

    /// A text note of the file as a record, so that it can be edited like a new one.
    static func textRecord(from annotation: PDFAnnotation, id: UUID, pageID: Int) -> PDFAnnotationRecord? {
        guard annotation.type?.hasSuffix("FreeText") == true else { return nil }
        let bounds = annotation.bounds
        let color = annotation.fontColor?.usingColorSpace(.sRGB)
        // PDFKit only knows the size if it finds the font.
        let size = (annotation.value(forAnnotationKey: .defaultAppearance) as? String).flatMap(PDFTextNote.size(inAppearance:))
            ?? annotation.font.map { Double($0.pointSize) } ?? PDFTextNote.defaultSize
        return PDFAnnotationRecord(
            id: id,
            pageID: pageID,
            bounds: PDFRect(
                x: Double(bounds.minX), y: Double(bounds.minY), width: Double(bounds.width), height: Double(bounds.height)
            ),
            color: PDFAnnotationColor.nearest(
                red: Double(color?.redComponent ?? 0),
                green: Double(color?.greenComponent ?? 0),
                blue: Double(color?.blueComponent ?? 0)
            ),
            kind: .freeText(text: annotation.contents ?? "", fontSize: size)
        )
    }

    /// Brings a fresh copy of a page to what the user made of it.
    static func apply(_ content: PDFPageContent, to page: PDFPage) {
        page.rotation = content.page.rotation
        if !content.removedOriginals.isEmpty {
            for (index, annotation) in page.annotations.enumerated() where content.removedOriginals.contains(index) {
                page.removeAnnotation(annotation)
            }
        }
        for record in content.annotations {
            page.addAnnotation(makePDFAnnotation(from: record))
        }
    }

    static func nsColor(for color: PDFAnnotationColor) -> NSColor {
        let c = color.components
        return NSColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: 1)
    }

    static func makePDFAnnotation(from record: PDFAnnotationRecord) -> PDFAnnotation {
        let bounds = NSRect(
            x: record.bounds.x,
            y: record.bounds.y,
            width: max(1, record.bounds.width),
            height: max(1, record.bounds.height)
        )
        let baseColor = nsColor(for: record.color)
        let annotation: PDFAnnotation

        switch record.kind {
        case .freeText(let text, let fontSize):
            annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            annotation.contents = text
            annotation.font = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .medium)
            annotation.fontColor = baseColor
            annotation.color = .clear
            let border = PDFBorder()
            border.lineWidth = 0
            annotation.border = border

        case .highlight(let quadRects):
            annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
            annotation.color = baseColor.withAlphaComponent(0.38)
            if !quadRects.isEmpty {
                annotation.quadrilateralPoints = makeQuadPoints(quadRects, relativeTo: bounds.origin)
            }

        case .underline(let quadRects):
            annotation = PDFAnnotation(bounds: bounds, forType: .underline, withProperties: nil)
            annotation.color = baseColor
            if !quadRects.isEmpty {
                annotation.quadrilateralPoints = makeQuadPoints(quadRects, relativeTo: bounds.origin)
            }

        case .ink(let strokes, let lineWidth):
            annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
            annotation.color = baseColor
            let border = PDFBorder()
            border.lineWidth = CGFloat(max(1.0, lineWidth))
            annotation.border = border
            for stroke in strokes where !stroke.isEmpty {
                let path = NSBezierPath()
                let first = NSPoint(x: stroke[0].x - Double(bounds.minX), y: stroke[0].y - Double(bounds.minY))
                path.move(to: first)
                if stroke.count == 1 {
                    path.line(to: NSPoint(x: first.x + 1.5, y: first.y + 0.5))
                } else {
                    for pt in stroke.dropFirst() {
                        path.line(to: NSPoint(x: pt.x - Double(bounds.minX), y: pt.y - Double(bounds.minY)))
                    }
                }
                annotation.add(path)
            }

        case .square(let lineWidth):
            annotation = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
            annotation.color = baseColor
            annotation.interiorColor = baseColor.withAlphaComponent(0.08)
            let border = PDFBorder()
            border.lineWidth = CGFloat(max(1.0, lineWidth))
            annotation.border = border
        }

        return annotation
    }

    /// Z-pattern quad points (`topLeft, topRight, bottomLeft, bottomRight`) in annotation-local coordinates.
    private static func makeQuadPoints(_ rects: [PDFRect], relativeTo origin: NSPoint) -> [NSValue] {
        var values: [NSValue] = []
        values.reserveCapacity(rects.count * 4)
        for r in rects {
            let x0 = CGFloat(r.minX) - origin.x
            let x1 = CGFloat(r.maxX) - origin.x
            let y0 = CGFloat(r.minY) - origin.y
            let y1 = CGFloat(r.maxY) - origin.y
            values.append(NSValue(point: NSPoint(x: x0, y: y1)))
            values.append(NSValue(point: NSPoint(x: x1, y: y1)))
            values.append(NSValue(point: NSPoint(x: x0, y: y0)))
            values.append(NSValue(point: NSPoint(x: x1, y: y0)))
        }
        return values
    }
}

/// Own copy of a PDF that is only touched on its own background queue: PDFKit objects must not be
/// used by several threads at once. The copy is never changed, so previews and repeated saves
/// always start from the opened file.
final class PDFPageWorker {
    /// Where the opened document comes from. It is read again here, never taken from the viewer.
    /// Files are only mapped: their pages come from the disk as needed. The app never writes into a
    /// file that is there, it only replaces it, so an open one keeps its content.
    enum Source {
        case file(URL)
        case data(Data)
        /// For previews only.
        case mappedFile(URL, password: String?)
    }

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    // Used on `queue` only.
    private var sourceDocument: PDFDocument?
    /// Read when something is written, once for all parts.
    private lazy var sourceOutline = sourceDocument?.outlineBranches() ?? []

    /// - Parameter pageCount: Pages the viewer shows. If the file has others by now, nothing is written.
    init(source: Source, pageCount: Int) {
        queue.addOperation { [weak self] in
            let document: PDFDocument?
            switch source {
            case .file(let url): document = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { PDFDocument(data: $0) }
            case .data(let data): document = PDFDocument(data: data)
            case .mappedFile(let url, let password):
                document = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { PDFDocument(data: $0) }
                if document?.isLocked == true, let password = password { document?.unlock(withPassword: password) }
            }
            guard let opened = document, !opened.isLocked, opened.pageCount == pageCount else { return }
            self?.sourceDocument = opened
        }
    }

    deinit {
        queue.cancelAllOperations()
    }

    /// `completion` runs on the main thread, unless the returned operation was cancelled.
    func renderThumbnail(
        of content: PDFPageContent,
        size: NSSize,
        completion: @escaping (NSImage?) -> Void
    ) -> Operation {
        render(completion) { $0.editedPage(content)?.thumbnail(of: size, for: .cropBox) }
    }

    /// Preview of a page as it is in the file.
    func renderThumbnail(ofPage index: Int, size: NSSize, completion: @escaping (NSImage?) -> Void) -> Operation {
        render(completion) { $0.sourceDocument?.page(at: index)?.thumbnail(of: size, for: .cropBox) }
    }

    private func render(_ completion: @escaping (NSImage?) -> Void, _ draw: @escaping (PDFPageWorker) -> NSImage?) -> Operation {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self = self, let operation = operation, !operation.isCancelled else { return }
            let image = draw(self)
            DispatchQueue.main.async {
                if !operation.isCancelled { completion(image) }
            }
        }
        queue.addOperation(operation)
        return operation
    }

    /// Writes one PDF per part (`arrangement.splitParts()`), so exactly one without splits.
    /// `completion` runs on the main thread; it gets nothing if any part failed.
    func makeData(for snapshot: PDFEditorSnapshot, completion: @escaping ([Data]?) -> Void) {
        let operation = BlockOperation { [weak self] in
            let parts = snapshot.arrangement.splitParts()
            var files: [Data] = []
            for pages in parts {
                guard let data = self?.data(of: pages.map(snapshot.content(of:))) else { break }
                files.append(data)
            }
            let isComplete = !parts.isEmpty && files.count == parts.count
            DispatchQueue.main.async { completion(isComplete ? files : nil) }
        }
        operation.queuePriority = .veryHigh
        queue.addOperation(operation)
    }

    private func editedPage(_ content: PDFPageContent) -> PDFPage? {
        guard let page = sourceDocument?.page(at: content.page.id)?.copy() as? PDFPage else { return nil }
        PDFAnnotationBuilder.apply(content, to: page)
        return page
    }

    private func data(of contents: [PDFPageContent]) -> Data? {
        let output = PDFDocument()
        var places: [Int: Int] = [:]
        for content in contents {
            guard let page = editedPage(content) else { return nil }
            places[content.page.id] = output.pageCount
            output.insert(page, at: output.pageCount)
        }
        guard output.pageCount == contents.count else { return nil }
        // Not every page of the file may be here, and those that are may be in another place.
        output.setOutline(OutlineBranch.placed(sourceOutline, at: places))
        if let source = sourceDocument { output.takeDetails(of: source) }
        guard let data = output.dataRepresentation(), !data.isEmpty else { return nil }
        return data
    }
}
