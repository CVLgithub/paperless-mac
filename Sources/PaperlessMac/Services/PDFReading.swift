import AppKit
import PDFKit
import PaperlessCore

extension PDFDocument {
    /// The table of contents, or nothing if the file has none. In a long script this takes a moment, so
    /// it belongs next to opening the file, off the main thread.
    func outlineEntries() -> [OutlineEntry] {
        guard !isLocked, pageCount > 1, let root = outlineRoot else { return [] }
        return OutlineRows.flatten(root.children, children: { $0.children }, entry: { node, level in
            let target = node.destination ?? (node.action as? PDFActionGoTo)?.destination, page = target?.page
            let index = page.map { self.index(for: $0) }.flatMap { $0 == NSNotFound ? nil : $0 }
            return OutlineRows.title(node.label, page: index.map { $0 + 1 }).map {
                OutlineEntry(title: $0, level: level, page: index.map { $0 + 1 }, top: target.flatMap(Self.top))
            }
        })
    }

    /// Many files only name the page. Then the point is a number far away or lies on an edge.
    private static func top(of target: PDFDestination) -> CGFloat? {
        guard let page = target.page, page.rotation % 360 == 0 else { return nil }
        let bounds = page.bounds(for: .cropBox), y = target.point.y
        return y > bounds.minY + 1 && y < bounds.maxY - 1 ? y : nil
    }
}

extension PDFOutline {
    var children: [PDFOutline] { (0..<numberOfChildren).compactMap { child(at: $0) } }
}

extension PDFView {
    var isTwoUp: Bool { displayMode == .twoUpContinuous }

    /// The page in view, from 1, or nothing without a document.
    var currentPageNumber: Int? {
        guard let document = document, let page = currentPage else { return nil }
        let index = document.index(for: page)
        return index == NSNotFound ? nil : index + 1
    }

    /// How far somebody has read, from 1.
    var pageRead: Int? {
        currentPageNumber.map {
            TwoPageLayout.pageRead(current: $0, of: document?.pageCount ?? 1, isTwoUp: isTwoUp, isAtEnd: isAtEnd)
        }
    }

    /// The lower edge of the last page is in view.
    var isAtEnd: Bool {
        guard let document = document, document.pageCount > 0,
              let last = document.page(at: document.pageCount - 1) else { return false }
        let frame = convert(last.bounds(for: displayBox), from: last)
        return isFlipped ? frame.maxY <= bounds.maxY + 2 : frame.minY >= bounds.minY - 2
    }

    /// One page below the other, or two side by side with the first one alone. The page in view stays.
    func setTwoUp(_ isTwoUp: Bool) {
        guard isTwoUp != self.isTwoUp else { return }
        let page = currentPage, isFitted = autoScales, scale = scaleFactor
        displaysAsBook = isTwoUp
        displayMode = isTwoUp ? .twoUpContinuous : .singlePageContinuous
        if isFitted { autoScales = true } else { scaleFactor = scale }
        layoutDocumentView()
        if let page = page { go(to: page) }
    }

    /// Jumps to a line of the table of contents and says which page is in view then.
    func go(to entry: OutlineEntry) -> Int? {
        guard let number = entry.page, let page = document?.page(at: number - 1) else { return nil }
        if let top = entry.top {
            go(to: PDFDestination(page: page, at: NSPoint(x: page.bounds(for: .cropBox).minX, y: top)))
        } else {
            go(to: page)
        }
        return currentPageNumber
    }
}

/// With another size, PDFKit scales and moves the pages, and another one may come to the middle. Nobody
/// turned to that one.
class ReadingPDFView: PDFView {
    /// Until the pages are in their place again.
    private(set) var isSettling = false
    var onSettled: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { settle() }
        super.setFrameSize(newSize)
    }

    private func settle() {
        guard !isSettling else { return }
        isSettling = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.layoutSubtreeIfNeeded()
            self.isSettling = false
            self.onSettled?()
        }
    }
}

/// Tells when scrolling reaches the end of a document or leaves it. PDFKit is silent about it: with low
/// pages, such as slides, the last one never gets to the middle of the view.
final class DocumentEndWatcher {
    private weak var view: PDFView?
    private weak var clip: NSClipView?
    private let onChange: () -> Void
    private var observer: NSObjectProtocol?
    private var isAtEnd = false
    private var size = NSSize.zero

    init(_ view: PDFView, onChange: @escaping () -> Void) {
        self.view = view
        self.onChange = onChange
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    /// Whenever a document has just been shown.
    func begin() {
        guard let view = view, let clip = view.documentView?.enclosingScrollView?.contentView else { return }
        isAtEnd = view.isAtEnd
        size = clip.bounds.size
        guard clip !== self.clip else { return }
        observer.map(NotificationCenter.default.removeObserver)
        self.clip = clip
        clip.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: nil
        ) { [weak self] _ in self?.scrolled() }
    }

    private func scrolled() {
        guard let view = view, let clip = clip else { return }
        let now = view.isAtEnd, isSameSize = clip.bounds.size == size
        size = clip.bounds.size
        guard now != isAtEnd else { return }
        isAtEnd = now
        // Another size of the window is not scrolling.
        if isSameSize { onChange() }
    }
}
