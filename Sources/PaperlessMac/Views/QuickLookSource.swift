import AppKit

/// The grid or the list, as far as Quick Look needs it.
protocol QuickLookSource: AnyObject {
    /// The document the keyboard stands on.
    var markedDocumentID: Int? { get }
    /// Puts the keyboard on a document and scrolls just far enough to see it.
    func mark(documentID: Int)
    /// Lets an arrow key move the mark as usual. `false` if the key does nothing here.
    func moveMark(with event: NSEvent) -> Bool
    func pressReturn()
    /// Takes the keyboard, so that it is back here once Quick Look is closed.
    func focus()
    /// The first page of a document, if its card or row exists at the moment.
    func pageView(ofDocument id: Int) -> NSView?
    /// Tells which document Quick Look shows, for views that would not show their mark otherwise.
    func showPreviewed(documentID: Int?)
}

extension QuickLookSource {
    func showPreviewed(documentID: Int?) {}
}

extension NSMenuItem {
    /// The space bar only opens the preview in the grid or the list; here it is a hint.
    static func quickLook(target: AnyObject, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: "Vorschau", action: action, keyEquivalent: " ")
        item.keyEquivalentModifierMask = []
        item.target = target
        return item
    }
}

extension NSScrollView {
    /// Scrolls just far enough that a part of the documents is clear of the bars above and below.
    func reveal(_ rect: NSRect, topCover: CGFloat, bottomCover: CGFloat) {
        guard let document = documentView else { return }
        let clip = contentView.bounds
        let target: CGFloat
        if rect.minY < clip.minY + topCover {
            target = rect.minY - topCover
        } else if rect.maxY > clip.maxY - bottomCover {
            target = rect.maxY + bottomCover - clip.height
        } else {
            return
        }
        let lowest = -contentInsets.top
        let highest = max(lowest, document.frame.height + contentInsets.bottom - clip.height)
        contentView.scroll(to: NSPoint(x: clip.minX, y: min(max(target, lowest), highest)))
        reflectScrolledClipView(contentView)
    }
}

extension NSView {
    /// Its place on the screen, as long as a part of it is in sight below the top bar.
    var frameOnScreenInSight: NSRect? {
        guard let window = window, let content = window.contentView, window.isVisible, !window.isMiniaturized,
              !isHiddenOrHasHiddenAncestor, !visibleBounds.isEmpty else { return nil }
        let frame = convert(bounds, to: nil)
        guard frame.minY < content.bounds.height - RedesignTheme.topbarHeight else { return nil }
        return window.convertToScreen(frame)
    }

    /// A picture of the view as it looks now.
    var snapshotImage: NSImage? {
        guard !bounds.isEmpty, let picture = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: picture)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(picture)
        return image
    }
}
