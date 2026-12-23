import Foundation

/// Interactive tool active in the standalone PDF editor window (X6).
public enum PDFEditorTool: String, Equatable, CaseIterable {
    case select
    case freeText
    case highlight
    case underline
    case ink
    case square

    public var germanTitle: String {
        switch self {
        case .select: return "Auswählen"
        case .freeText: return "Text"
        case .highlight: return "Textmarker"
        case .underline: return "Unterstreichen"
        case .ink: return "Freihand"
        case .square: return "Rechteck"
        }
    }
}

/// Fixed Catalina-safe palette for PDF annotations (X6).
public enum PDFAnnotationColor: String, Equatable, CaseIterable {
    case yellow
    case blue
    case green
    case red
    case black

    public var germanName: String {
        switch self {
        case .yellow: return "Gelb"
        case .blue: return "Blau"
        case .green: return "Grün"
        case .red: return "Rot"
        case .black: return "Schwarz"
        }
    }

    /// sRGB, 0…1.
    public var components: (red: Double, green: Double, blue: Double) {
        switch self {
        case .yellow: return (0.961, 0.722, 0.000)
        case .blue: return (0.024, 0.443, 0.890)
        case .green: return (0.086, 0.639, 0.290)
        case .red: return (0.851, 0.188, 0.145)
        case .black: return (0.110, 0.110, 0.118)
        }
    }

    /// The palette colour that comes closest, for text notes that are already in the file.
    public static func nearest(red: Double, green: Double, blue: Double) -> PDFAnnotationColor {
        func distance(_ color: PDFAnnotationColor) -> Double {
            let c = color.components
            return pow(c.red - red, 2) + pow(c.green - green, 2) + pow(c.blue - blue, 2)
        }
        return allCases.min { distance($0) < distance($1) } ?? .black
    }
}

public struct PDFPoint: Equatable, Hashable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct PDFRect: Equatable, Hashable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    /// Union bounding box of non-empty rects, padded symmetrically by `inset`.
    public static func union(of rects: [PDFRect], padding: Double = 0) -> PDFRect? {
        guard let first = rects.first else { return nil }
        var minX = first.minX
        var minY = first.minY
        var maxX = first.maxX
        var maxY = first.maxY
        for r in rects.dropFirst() {
            minX = min(minX, r.minX)
            minY = min(minY, r.minY)
            maxX = max(maxX, r.maxX)
            maxY = max(maxY, r.maxY)
        }
        return PDFRect(
            x: minX - padding,
            y: minY - padding,
            width: max(1, (maxX - minX) + padding * 2),
            height: max(1, (maxY - minY) + padding * 2)
        )
    }

    /// Bounding box around a set of ink strokes, padded by stroke thickness.
    public static func boundingBox(of strokes: [[PDFPoint]], padding: Double) -> PDFRect? {
        let allPoints = strokes.flatMap { $0 }
        guard let first = allPoints.first else { return nil }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for p in allPoints.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return PDFRect(
            x: minX - padding,
            y: minY - padding,
            width: max(4, (maxX - minX) + padding * 2),
            height: max(4, (maxY - minY) + padding * 2)
        )
    }
}

public enum PDFAnnotationKind: Hashable {
    case freeText(text: String, fontSize: Double)
    case highlight(quadRects: [PDFRect])
    case underline(quadRects: [PDFRect])
    case ink(strokes: [[PDFPoint]], lineWidth: Double)
    case square(lineWidth: Double)
}

/// Pure, immutable representation of an annotation created in the PDF editor.
/// Anchored to the original page ID (`PageArrangement.Page.id`) so annotations automatically
/// follow their page through rotations, drag-reordering, and document splits.
public struct PDFAnnotationRecord: Hashable, Identifiable {
    public let id: UUID
    public let pageID: Int
    public let bounds: PDFRect
    public let color: PDFAnnotationColor
    public let kind: PDFAnnotationKind

    public init(
        id: UUID = UUID(),
        pageID: Int,
        bounds: PDFRect,
        color: PDFAnnotationColor,
        kind: PDFAnnotationKind
    ) {
        self.id = id
        self.pageID = pageID
        self.bounds = bounds
        self.color = color
        self.kind = kind
    }

    public func withText(
        _ newText: String, bounds newBounds: PDFRect? = nil, color newColor: PDFAnnotationColor? = nil,
        fontSize newSize: Double? = nil
    ) -> PDFAnnotationRecord {
        guard case .freeText(_, let fontSize) = kind else { return self }
        return PDFAnnotationRecord(
            id: id,
            pageID: pageID,
            bounds: newBounds ?? bounds,
            color: newColor ?? color,
            kind: .freeText(text: newText, fontSize: newSize ?? fontSize)
        )
    }

    public func withColor(_ newColor: PDFAnnotationColor) -> PDFAnnotationRecord {
        PDFAnnotationRecord(id: id, pageID: pageID, bounds: bounds, color: newColor, kind: kind)
    }

    /// Size of the letters of a text note.
    public var fontSize: Double? {
        if case .freeText(_, let size) = kind { return size }
        return nil
    }
}

/// An annotation that was already in the file when it was opened: page and position on that page.
public struct PDFOriginalAnnotation: Hashable {
    public let pageID: Int
    public let index: Int

    public init(pageID: Int, index: Int) {
        self.pageID = pageID
        self.index = index
    }
}

/// Everything drawn on one page. Two equal contents look the same, so a preview can be reused.
public struct PDFPageContent: Hashable {
    public let page: PageArrangement.Page
    public let annotations: [PDFAnnotationRecord]
    public let removedOriginals: Set<Int>

    /// The split marker is not part of the picture.
    public static func == (lhs: PDFPageContent, rhs: PDFPageContent) -> Bool {
        lhs.page.id == rhs.page.id && lhs.page.rotation == rhs.page.rotation
            && lhs.annotations == rhs.annotations && lhs.removedOriginals == rhs.removedOriginals
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(page.id)
        hasher.combine(page.rotation)
        hasher.combine(annotations)
        hasher.combine(removedOriginals)
    }
}

/// Complete editable state of a PDF editing session (pages + annotations).
public struct PDFEditorSnapshot: Equatable {
    public var arrangement: PageArrangement
    public var annotations: [PDFAnnotationRecord]
    /// Annotations of the opened file that the user deleted.
    public private(set) var removedOriginals: Set<PDFOriginalAnnotation> = []

    public init(arrangement: PageArrangement, annotations: [PDFAnnotationRecord] = []) {
        self.arrangement = arrangement
        self.annotations = annotations
    }

    public func content(of page: PageArrangement.Page) -> PDFPageContent {
        PDFPageContent(
            page: page,
            annotations: annotations(forPageID: page.id),
            removedOriginals: Set(removedOriginals.filter { $0.pageID == page.id }.map { $0.index })
        )
    }

    public mutating func removeOriginal(_ original: PDFOriginalAnnotation) {
        removedOriginals.insert(original)
    }

    /// Annotations belonging to currently surviving pages (deleted pages drop their annotations on export).
    public func annotations(forPageID pageID: Int) -> [PDFAnnotationRecord] {
        annotations.filter { $0.pageID == pageID }
    }

    public mutating func addAnnotation(_ record: PDFAnnotationRecord) {
        annotations.append(record)
    }

    @discardableResult
    public mutating func removeAnnotation(id: UUID) -> Bool {
        guard let idx = annotations.firstIndex(where: { $0.id == id }) else { return false }
        annotations.remove(at: idx)
        return true
    }

    @discardableResult
    public mutating func updateAnnotation(_ updated: PDFAnnotationRecord) -> Bool {
        guard let idx = annotations.firstIndex(where: { $0.id == updated.id }) else { return false }
        annotations[idx] = updated
        return true
    }

    /// Removes annotations targeting pages no longer present in `arrangement`.
    public mutating func pruneOrphanedAnnotations() {
        let liveIDs = Set(arrangement.pages.map { $0.id })
        annotations.removeAll { !liveIDs.contains($0.pageID) }
        removedOriginals = removedOriginals.filter { liveIDs.contains($0.pageID) }
    }
}

/// Pure Undo/Redo history for the PDF editor (X6).
/// Dirty state is exact (`current != baseline`), so undoing all changes clears `isDirty`.
public struct PDFEditorHistory: Equatable {
    public private(set) var baseline: PDFEditorSnapshot
    public private(set) var current: PDFEditorSnapshot
    public private(set) var undoStack: [PDFEditorSnapshot] = []
    public private(set) var redoStack: [PDFEditorSnapshot] = []
    /// Sent to the server, which may still turn it down.
    public private(set) var sent: PDFEditorSnapshot?
    public let maxDepth: Int

    public init(initial: PDFEditorSnapshot, maxDepth: Int = 100) {
        self.baseline = initial
        self.current = initial
        self.maxDepth = max(1, maxDepth)
    }

    /// Something would be lost without this history.
    public var isDirty: Bool { sent != nil || current != baseline }
    /// Something is not even on its way to the server.
    public var hasUnsentChanges: Bool { current != (sent ?? baseline) }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public mutating func commit(_ next: PDFEditorSnapshot) {
        guard next != current else { return }
        undoStack.append(current)
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        redoStack.removeAll()
        current = next
    }

    @discardableResult
    public mutating func undo() -> PDFEditorSnapshot? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        current = previous
        return current
    }

    @discardableResult
    public mutating func redo() -> PDFEditorSnapshot? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        current = next
        return current
    }

    /// This state is on its way; editing goes on.
    public mutating func markSent(_ snapshot: PDFEditorSnapshot) {
        sent = snapshot
    }

    /// The server is done with what was sent. If it took that, it is the saved state from now on. Undo
    /// and redo stay usable.
    public mutating func finishSending(isSaved: Bool) {
        if isSaved, let sent = sent { baseline = sent }
        sent = nil
    }
}
