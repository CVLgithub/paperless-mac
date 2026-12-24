import AppKit
import PDFKit
import PaperlessCore

/// Puts several files together to one PDF on its own queue: PDFKit objects must not be used by several
/// threads at once. The sources are only mapped and the result is a file, so long documents do not fill
/// the memory.
final class PDFMergeWorker {
    struct Part {
        let documentID: Int
        let file: URL
    }

    enum Problem: Error {
        case locked
        case unreadable
    }

    enum Outcome {
        /// Whoever gets the file deletes it.
        case merged(file: URL, document: PDFDocument)
        /// What is in the way, by document.
        case unsuitable([Int: Problem])
        case failed
    }

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    /// Counts the orders. Used on the main thread only.
    private var latestOrder = 0

    deinit {
        queue.cancelAllOperations()
    }

    /// Whatever is on its way does not arrive any more.
    func cancel() {
        latestOrder += 1
        queue.cancelAllOperations()
    }

    /// Takes the place of what was ordered before. `completion` runs on the main thread, but not after
    /// `cancel()` or another order.
    func merge(_ parts: [Part], completion: @escaping (Outcome) -> Void) {
        cancel()
        let order = latestOrder
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            let outcome = autoreleasepool { Self.outcome(of: parts) { operation?.isCancelled ?? true } }
            guard let result = outcome else { return }
            DispatchQueue.main.async {
                if let self = self, self.latestOrder == order {
                    completion(result)
                } else if case .merged(let file, _) = result {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
        queue.addOperation(operation)
    }

    // MARK: - On the Queue

    /// Nothing if it was cancelled.
    private static func outcome(of parts: [Part], isCancelled: () -> Bool) -> Outcome? {
        var sources: [PDFDocument] = []
        var problems: [Int: Problem] = [:]
        for part in parts {
            if isCancelled() { return nil }
            switch autoreleasepool(invoking: { open(part.file) }) {
            case .success(let source): sources.append(source)
            case .failure(let problem): problems[part.documentID] = problem
            }
        }
        guard problems.isEmpty else { return .unsuitable(problems) }
        // The pages need their documents until the file is written.
        return withExtendedLifetime(sources) { merge(sources, isCancelled: isCancelled) }
    }

    private static func merge(_ sources: [PDFDocument], isCancelled: () -> Bool) -> Outcome? {
        let output = PDFDocument()
        var outline: [OutlineBranch] = []
        for source in sources {
            let first = output.pageCount
            for index in 0..<source.pageCount {
                if isCancelled() { return nil }
                guard let page = autoreleasepool(invoking: { source.page(at: index)?.copy() as? PDFPage }) else { return .failed }
                output.insert(page, at: output.pageCount)
            }
            let places = Dictionary(uniqueKeysWithValues: (0..<source.pageCount).map { ($0, first + $0) })
            outline += OutlineBranch.placed(source.outlineBranches(), at: places)
        }
        output.setOutline(outline)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("paperless-merge-\(UUID().uuidString).pdf")
        // Read again as the server will: what is shown is what is sent.
        guard output.write(to: file), !isCancelled(), let document = PDFDocument(url: file),
              document.pageCount == output.pageCount else {
            try? FileManager.default.removeItem(at: file)
            return isCancelled() ? nil : .failed
        }
        return .merged(file: file, document: document)
    }

    private static func open(_ file: URL) -> Result<PDFDocument, Problem> {
        if let document = (try? Data(contentsOf: file, options: .mappedIfSafe)).flatMap({ PDFDocument(data: $0) }) {
            if document.isLocked { return .failure(.locked) }
            return document.pageCount > 0 ? .success(document) : .failure(.unreadable)
        }
        return document(ofImage: file).map { .success($0) } ?? .failure(.unreadable)
    }

    /// Images the server has not made a PDF of. Large ones become A4, as photos often have no useful size.
    private static func document(ofImage file: URL) -> PDFDocument? {
        guard let image = NSImage(contentsOf: file), image.size.width > 0, image.size.height > 0 else { return nil }
        let isWide = image.size.width > image.size.height
        let paper = isWide ? NSSize(width: 842, height: 595) : NSSize(width: 595, height: 842)
        let scale = min(1, paper.width / image.size.width, paper.height / image.size.height)
        image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let page = PDFPage(image: image) else { return nil }
        let document = PDFDocument()
        document.insert(page, at: 0)
        // A page of a file can be copied, one that only exists here might come without its image.
        return document.dataRepresentation().flatMap { PDFDocument(data: $0) }
    }
}
