import AppKit
import PDFKit
import PaperlessCore

/// Own copy of a PDF that is only touched in the background, one task after the other: PDFKit
/// objects must not be used by two threads at once.
final class PDFPageWorker {
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    // Used on `queue` only.
    private var document: PDFDocument?
    /// Original page numbers in the order the copy has at the moment.
    private var order: [Int] = []

    /// Call on the main thread; the original stays with the viewer.
    init(copying original: PDFDocument) {
        let pageCount = original.pageCount
        // The file is the quick way. It is missing for images, and a protected file would be
        // locked again.
        let fileURL = original.isEncrypted ? nil : original.documentURL
        let copy = fileURL == nil ? Self.copy(of: original) : nil

        queue.addOperation { [weak self] in
            var document = copy
            if let url = fileURL, let data = try? Data(contentsOf: url) { document = PDFDocument(data: data) }
            if document?.pageCount != pageCount {
                document = DispatchQueue.main.sync { Self.copy(of: original) }
            }
            self?.document = document
            self?.order = Array(0..<pageCount)
        }
    }

    deinit {
        queue.cancelAllOperations()
    }

    /// `completion` runs on the main thread, unless the returned operation was cancelled.
    func renderThumbnail(
        of page: PageArrangement.Page,
        size: NSSize,
        completion: @escaping (NSImage?) -> Void
    ) -> Operation {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self = self, let operation = operation, !operation.isCancelled else { return }
            let image = self.thumbnail(of: page, size: size)
            DispatchQueue.main.async {
                if !operation.isCancelled { completion(image) }
            }
        }
        queue.addOperation(operation)
        return operation
    }

    /// Writes the pages in their new order. `completion` runs on the main thread.
    func makeData(for arrangement: PageArrangement, completion: @escaping (Data?) -> Void) {
        let operation = BlockOperation { [weak self] in
            let data = self?.data(for: arrangement)
            DispatchQueue.main.async { completion(data) }
        }
        operation.queuePriority = .veryHigh
        queue.addOperation(operation)
    }

    private func thumbnail(of page: PageArrangement.Page, size: NSSize) -> NSImage? {
        guard let index = order.firstIndex(of: page.id), let pdfPage = document?.page(at: index) else { return nil }
        if pdfPage.rotation != page.rotation { pdfPage.rotation = page.rotation }
        return pdfPage.thumbnail(of: size, for: .mediaBox)
    }

    private func data(for arrangement: PageArrangement) -> Data? {
        guard let document = document else { return nil }
        let wanted = Set(arrangement.pages.map { $0.id })
        for index in order.indices.reversed() where !wanted.contains(order[index]) {
            document.removePage(at: index)
            order.remove(at: index)
        }
        for (index, page) in arrangement.pages.enumerated() {
            if order.indices.contains(index), order[index] != page.id,
               let former = order.firstIndex(of: page.id), let pdfPage = document.page(at: former) {
                document.removePage(at: former)
                document.insert(pdfPage, at: index)
                order.remove(at: former)
                order.insert(page.id, at: index)
            }
            if let pdfPage = document.page(at: index), pdfPage.rotation != page.rotation {
                pdfPage.rotation = page.rotation
            }
        }
        guard document.pageCount == arrangement.pages.count,
              let data = document.dataRepresentation(), !data.isEmpty else { return nil }
        return data
    }

    private static func copy(of original: PDFDocument) -> PDFDocument {
        if let data = original.dataRepresentation(), let copy = PDFDocument(data: data),
           !copy.isLocked, copy.pageCount == original.pageCount {
            return copy
        }
        let copy = PDFDocument()
        for index in 0..<original.pageCount {
            if let page = original.page(at: index)?.copy() as? PDFPage { copy.insert(page, at: copy.pageCount) }
        }
        return copy
    }
}
