import PDFKit
import PaperlessCore

/// The document the editor shows: copies of the opened pages, brought to the state of a snapshot.
/// Only what differs from the state shown before is touched. Main thread only.
final class PDFEditorDocument {
    /// The opened file. Its own pages are never changed.
    let source: PDFDocument
    private(set) var document = PDFDocument()

    private var shown: PDFEditorSnapshot?
    private var pages: [Int: PDFPage] = [:]
    private var pageIDs: [ObjectIdentifier: Int] = [:]
    /// Annotations added in the editor, by record.
    private var added: [UUID: (record: PDFAnnotationRecord, annotation: PDFAnnotation)] = [:]
    /// Annotations that were in the file, by page and position; read when first needed.
    private var originals: [Int: [PDFAnnotation]] = [:]
    private var originalIDs: [PDFOriginalAnnotation: UUID] = [:]
    private var annotationIDs: [ObjectIdentifier: UUID] = [:]

    init(source: PDFDocument) {
        self.source = source
    }

    /// Returns `true` if the pages are different ones now, so that the viewer needs the new `document`.
    func show(_ snapshot: PDFEditorSnapshot) -> Bool {
        let isNewDocument = shown?.arrangement.pages.map { $0.id } != snapshot.arrangement.pages.map { $0.id }
        if isNewDocument {
            makeDocument(for: snapshot)
        } else {
            for page in snapshot.arrangement.pages where pages[page.id]?.rotation != page.rotation {
                pages[page.id]?.rotation = page.rotation
            }
        }
        syncAdded(snapshot.annotations)
        syncRemovedOriginals(from: isNewDocument ? [] : shown?.removedOriginals ?? [], to: snapshot.removedOriginals)
        shown = snapshot
        return isNewDocument
    }

    func pageID(of page: PDFPage) -> Int? { pageIDs[ObjectIdentifier(page)] }
    func page(withID id: Int) -> PDFPage? { pages[id] }

    /// Identity of an annotation that can be selected, no matter whether it is new or from the file.
    func id(of annotation: PDFAnnotation, on page: PDFPage) -> UUID? {
        if let known = annotationIDs[ObjectIdentifier(annotation)] { return known }
        guard PDFAnnotationBuilder.isDeletable(annotation), let pageID = pageID(of: page),
              let index = originalAnnotations(onPage: pageID).firstIndex(where: { $0 === annotation }) else { return nil }
        let original = PDFOriginalAnnotation(pageID: pageID, index: index)
        let id = originalIDs[original] ?? UUID()
        originalIDs[original] = id
        annotationIDs[ObjectIdentifier(annotation)] = id
        return id
    }

    func annotation(withID id: UUID) -> (annotation: PDFAnnotation, page: PDFPage)? {
        if let new = added[id], let page = pages[new.record.pageID] { return (new.annotation, page) }
        guard let original = original(withID: id), let page = pages[original.pageID],
              shown?.removedOriginals.contains(original) != true,
              let annotation = originalAnnotations(onPage: original.pageID).element(at: original.index) else { return nil }
        return (annotation, page)
    }

    func original(withID id: UUID) -> PDFOriginalAnnotation? {
        originalIDs.first { $0.value == id }?.key
    }

    /// What can be changed of an annotation: everything about new ones, and text notes of the file.
    func record(withID id: UUID) -> PDFAnnotationRecord? {
        added[id]?.record ?? textRecord(withID: id)
    }

    /// The text note behind an annotation, if it is one.
    func textRecord(withID id: UUID) -> PDFAnnotationRecord? {
        if let record = added[id]?.record {
            if case .freeText = record.kind { return record }
            return nil
        }
        guard let original = original(withID: id), let found = annotation(withID: id) else { return nil }
        return PDFAnnotationBuilder.textRecord(from: found.annotation, id: id, pageID: original.pageID)
    }

    // MARK: - Bringing the pages up to date

    private func makeDocument(for snapshot: PDFEditorSnapshot) {
        document = PDFDocument()
        pages = [:]
        pageIDs = [:]
        added = [:]
        originals = [:]
        annotationIDs = [:]
        for spec in snapshot.arrangement.pages {
            guard let page = source.page(at: spec.id)?.copy() as? PDFPage else { continue }
            page.rotation = spec.rotation
            document.insert(page, at: document.pageCount)
            pages[spec.id] = page
            pageIDs[ObjectIdentifier(page)] = spec.id
        }
    }

    private func syncAdded(_ records: [PDFAnnotationRecord]) {
        let wanted = Set(records)
        for (id, old) in added where !wanted.contains(old.record) {
            pages[old.record.pageID]?.removeAnnotation(old.annotation)
            annotationIDs[ObjectIdentifier(old.annotation)] = nil
            added[id] = nil
        }
        for record in records where added[record.id] == nil {
            guard let page = pages[record.pageID] else { continue }
            // Positions of the file's own annotations have to be known before others join them.
            _ = originalAnnotations(onPage: record.pageID)
            let annotation = PDFAnnotationBuilder.makePDFAnnotation(from: record)
            page.addAnnotation(annotation)
            added[record.id] = (record, annotation)
            annotationIDs[ObjectIdentifier(annotation)] = record.id
        }
    }

    private func syncRemovedOriginals(from old: Set<PDFOriginalAnnotation>, to new: Set<PDFOriginalAnnotation>) {
        for original in new.subtracting(old) {
            guard let annotation = originalAnnotations(onPage: original.pageID).element(at: original.index) else { continue }
            pages[original.pageID]?.removeAnnotation(annotation)
        }
        for original in old.subtracting(new) {
            guard let annotation = originalAnnotations(onPage: original.pageID).element(at: original.index) else { continue }
            pages[original.pageID]?.addAnnotation(annotation)
        }
    }

    private func originalAnnotations(onPage pageID: Int) -> [PDFAnnotation] {
        if let known = originals[pageID] { return known }
        let found = pages[pageID]?.annotations ?? []
        originals[pageID] = found
        return found
    }
}

private extension Array {
    func element(at index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
