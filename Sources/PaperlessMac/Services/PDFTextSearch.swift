import Foundation
import PDFKit

/// Searches the text of a document with PDFKit's own search in the background, one search at a time.
/// A new search or `cancel()` ends the one before; what that one still finds is never handed on.
/// Main thread only.
final class PDFTextSearch: NSObject, PDFDocumentDelegate {
    private var document: PDFDocument?
    private var matches: [PDFSelection] = []
    private var completion: (([PDFSelection]) -> Void)?
    /// Counts up whenever a search begins or ends.
    private var generation = 0

    deinit {
        document?.delegate = nil
        document?.cancelFindString()
    }

    /// `completion` gets all matches at once, unless the search was cancelled.
    func start(_ query: String, in document: PDFDocument, completion: @escaping ([PDFSelection]) -> Void) {
        cancel()
        self.completion = completion
        begin(query, in: document, generation: generation, attempts: 100)
    }

    /// Call before anything that changes the document.
    func cancel() {
        generation += 1
        completion = nil
        matches = []
        guard let running = document else { return }
        document = nil
        running.delegate = nil
        running.cancelFindString()
    }

    /// A cancelled search may need a moment to stop. The new one begins after it, and after whatever
    /// it has still sent.
    private func begin(_ query: String, in document: PDFDocument, generation: Int, attempts: Int) {
        guard !document.isFinding || attempts == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self, weak document] in
                guard let self = self, let document = document, generation == self.generation else { return }
                self.begin(query, in: document, generation: generation, attempts: attempts - 1)
            }
            return
        }
        DispatchQueue.main.async { [weak self, weak document] in
            guard let self = self, let document = document, generation == self.generation else { return }
            self.document = document
            document.delegate = self
            document.beginFindString(query, withOptions: .caseInsensitive)
        }
    }

    // MARK: - PDFDocumentDelegate

    func didMatchString(_ instance: PDFSelection) {
        guard let match = instance.copy() as? PDFSelection else { return }
        onMain { if $0.document != nil { $0.matches.append(match) } }
    }

    func documentDidEndDocumentFind(_ notification: Notification) {
        onMain { search in
            guard let ended = search.document else { return }
            let found = search.matches, completion = search.completion
            ended.delegate = nil
            search.document = nil
            search.matches = []
            search.completion = nil
            search.generation += 1
            completion?(found)
        }
    }

    /// PDFKit does not promise on which thread it reports.
    private func onMain(_ action: @escaping (PDFTextSearch) -> Void) {
        if Thread.isMainThread {
            action(self)
        } else {
            DispatchQueue.main.async { [weak self] in
                if let self = self { action(self) }
            }
        }
    }
}
