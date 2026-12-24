import Foundation
import PDFKit

/// Searches the text of a document away from the main thread, one search at a time. A new one takes the
/// place of the one before, and only the matches of the last one are handed on.
///
/// `PDFDocument.beginFindString` could be stopped halfway, but takes about 0.8 s for 300 pages.
/// `findString` finds the same in 0.05 s, so waiting for its end is the shorter way.
/// Main thread only.
final class PDFTextSearch {
    private static let queue = DispatchQueue(label: "de.cvl.paperless-mac.pdf-search", qos: .userInitiated)

    /// What the threads share: whether anybody still waits for the matches.
    private final class Search {
        let isRunning = DispatchGroup()
        private let lock = NSLock()
        private var isUnwanted = false

        var isWanted: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !isUnwanted
        }

        func drop() {
            lock.lock()
            defer { lock.unlock() }
            isUnwanted = true
        }
    }

    /// Every search that may still read a document, the wanted one last.
    private var searches: [Search] = []

    deinit { searches.forEach { $0.drop() } }

    /// `completion` gets all matches at once, unless the search was cancelled or replaced.
    func start(_ query: String, in document: PDFDocument, completion: @escaping ([PDFSelection]) -> Void) {
        drop()
        let search = Search()
        searches.append(search)
        search.isRunning.enter()
        Self.queue.async {
            // Letters typed in the meantime make this one useless before it has begun.
            let matches = search.isWanted ? document.findString(query, withOptions: .caseInsensitive) : []
            search.isRunning.leave()
            // The document stays until here, so that its last owner is never this queue.
            DispatchQueue.main.async { [weak self] in
                withExtendedLifetime(document) {
                    self?.searches.removeAll { $0 === search }
                    if search.isWanted { completion(matches) }
                }
            }
        }
    }

    /// The matches are no longer needed. The search may still read the document for a moment.
    func drop() { searches.forEach { $0.drop() } }

    /// Call before anything that changes the document: it returns when nothing reads it any more.
    func cancel() {
        drop()
        // Never for ever, should PDFKit itself wait for the main thread.
        let end = DispatchTime.now() + 1
        searches.forEach { _ = $0.isRunning.wait(timeout: end) }
        searches = []
    }
}
