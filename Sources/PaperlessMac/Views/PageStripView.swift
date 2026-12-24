import AppKit
import PaperlessCore

/// Previews of the pages next to the document (D7). Only pages on screen have a view, and their
/// pictures are drawn in the background as they come into sight.
final class PageStripView: NSView {
    static let width: CGFloat = 82
    static let pageSize = NSSize(width: 54, height: 74)
    private static let firstRowTop: CGFloat = 18
    private static let numberHeight: CGFloat = 19
    private static let rowPitch: CGFloat = pageSize.height + numberHeight + 14

    var onSelect: ((Int) -> Void)?

    private let scroll = OverlayScrollView()
    private let content = FlippedContentView()
    private var worker: PDFPageWorker?
    private let images = NSCache<NSNumber, NSImage>()
    private var jobs: [Int: Operation] = [:]
    private var cells: [Int: PageStripCell] = [:]
    private var spareCells: [PageStripCell] = []
    private var pageCount = 0
    private var currentPage = 0
    /// Pixels per point the pictures were drawn for.
    private var drawnScale: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        images.countLimit = 200
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        setAccessibilityLabel("Seitenvorschau")
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView
        )
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        jobs.values.forEach { $0.cancel() }
    }

    override var isFlipped: Bool { true }

    // MARK: - Contents

    /// Starts with a new file; whatever is still being drawn for the former one is dropped.
    func show(_ source: PDFPageWorker.Source, pageCount: Int) {
        clear()
        self.pageCount = pageCount
        worker = PDFPageWorker(source: source, pageCount: pageCount)
        placeContent()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        showVisiblePages()
    }

    func clear() {
        jobs.values.forEach { $0.cancel() }
        jobs = [:]
        worker = nil
        images.removeAllObjects()
        for index in Array(cells.keys) { recycle(index) }
        pageCount = 0
        currentPage = 0
    }

    func setCurrentPage(_ index: Int) {
        guard index != currentPage, index >= 0, index < pageCount else { return }
        cells[currentPage]?.isCurrent = false
        currentPage = index
        cells[index]?.isCurrent = true
        let row = NSRect(x: 0, y: rowTop(index) - 14, width: 1, height: Self.rowPitch + 14)
        content.scrollToVisible(row)
    }

    /// For the check in the demo: pages with a view and pages with a picture.
    var demoState: (visible: [Int], drawn: [Int], current: Int) {
        (cells.keys.sorted(), cells.filter { $0.value.hasImage }.keys.sorted(), currentPage)
    }

    // MARK: - Layout

    /// On another screen all pages are drawn again. Those in sight stay until the new ones are there.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard drawnScale != 0, drawnScale != pixelsPerPoint else { return }
        jobs.values.forEach { $0.cancel() }
        jobs = [:]
        images.removeAllObjects()
        cells.keys.forEach(draw)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNew = newSize != frame.size
        super.setFrameSize(newSize)
        guard isNew else { return }
        scroll.frame = bounds
        placeContent()
        showVisiblePages()
    }

    private func rowTop(_ index: Int) -> CGFloat { Self.firstRowTop + CGFloat(index) * Self.rowPitch }

    private func placeContent() {
        content.frame = NSRect(x: 0, y: 0, width: Self.width, height: max(rowTop(pageCount), scroll.contentSize.height))
    }

    @objc private func scrolled() { showVisiblePages() }

    private func showVisiblePages() {
        guard pageCount > 0, bounds.height > 0 else { return }
        let visible = scroll.contentView.bounds
        let range = VisibleRows.range(
            offset: visible.minY, height: visible.height,
            firstRowTop: Self.firstRowTop, rowPitch: Self.rowPitch, count: pageCount
        )
        for index in cells.keys.filter({ !range.contains($0) }) { recycle(index) }
        for index in range where cells[index] == nil { addCell(for: index) }
    }

    private func recycle(_ index: Int) {
        jobs.removeValue(forKey: index)?.cancel()
        guard let cell = cells.removeValue(forKey: index) else { return }
        cell.isHidden = true
        cell.show(nil)
        spareCells.append(cell)
    }

    private func addCell(for index: Int) {
        let cell: PageStripCell
        if let spare = spareCells.popLast() {
            cell = spare
            cell.isHidden = false
        } else {
            cell = PageStripCell(pageSize: Self.pageSize)
            cell.target = self
            cell.action = #selector(cellClicked(_:))
            content.addSubview(cell)
        }
        cells[index] = cell
        cell.page = index
        cell.isCurrent = index == currentPage
        cell.frame = NSRect(
            x: (Self.width - Self.pageSize.width) / 2, y: rowTop(index),
            width: Self.pageSize.width, height: Self.pageSize.height + Self.numberHeight
        )
        if let known = images.object(forKey: NSNumber(value: index)) {
            cell.show(known)
        } else {
            draw(index)
        }
    }

    private func draw(_ index: Int) {
        let scale = pixelsPerPoint
        drawnScale = scale
        // Pages are taller than the frame, so their width decides about the sharpness.
        let size = NSSize(width: Self.pageSize.width * scale * 1.1, height: Self.pageSize.height * scale * 1.1)
        jobs[index] = worker?.renderThumbnail(ofPage: index, size: size) { [weak self] image in
            guard let self = self else { return }
            self.jobs[index] = nil
            guard let image = image else { return }
            self.images.setObject(image, forKey: NSNumber(value: index))
            self.cells[index]?.show(image)
        }
    }

    @objc private func cellClicked(_ sender: PageStripCell) { onSelect?(sender.page) }
}

private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

private final class PageStripCell: NSButton {
    private static let currentFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let otherFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static let radius: CGFloat = 7

    var page = 0 {
        didSet {
            number.setText(String(page + 1))
            toolTip = "Seite \(page + 1)"
            setAccessibilityLabel("Seite \(page + 1)")
        }
    }

    var isCurrent = false {
        didSet { if isCurrent != oldValue { applyColors() } }
    }

    private(set) var hasImage = false
    private let pageSize: NSSize
    private let paper = CardShadowView(cornerRadius: PageStripCell.radius)
    private let picture = AspectFillTopImageView(cornerRadius: PageStripCell.radius)
    private let outline = CAShapeLayer()
    private let ring = CAShapeLayer()
    /// Holds both lines above the page.
    private let marks = NSView()
    private let number = NSTextField(labelWithString: "")

    init(pageSize: NSSize) {
        self.pageSize = pageSize
        super.init(frame: .zero)
        isBordered = false
        title = ""
        imagePosition = .noImage
        focusRingType = .none
        wantsLayer = true

        let paperFrame = NSRect(origin: .zero, size: pageSize)
        paper.frame = paperFrame
        paper.layer?.cornerRadius = Self.radius
        paper.layer?.backgroundColor = NSColor.white.cgColor
        addSubview(paper)
        picture.frame = paperFrame
        paper.addSubview(picture)

        marks.frame = paperFrame
        marks.wantsLayer = true
        for (shape, width) in [(ring, 3), (outline, 2)] as [(CAShapeLayer, CGFloat)] {
            shape.fillColor = nil
            shape.lineWidth = width
            marks.layer?.addSublayer(shape)
        }
        // The blue line lies on the edge of the page, the soft ring around it.
        outline.path = Self.outline(paperFrame, radius: Self.radius)
        ring.path = Self.outline(paperFrame.insetBy(dx: -2.5, dy: -2.5), radius: Self.radius + 2.5)
        addSubview(marks)

        number.alignment = .center
        addSubview(number)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func outline(_ rect: NSRect, radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func show(_ image: NSImage?) {
        hasImage = image != nil
        picture.image = image
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        number.place(NSRect(x: 0, y: pageSize.height + 5, width: newSize.width, height: 14))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func layout() {
        super.layout()
        marks.letOverflow()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.lineWidth = isCurrent ? 2 : 1
        outline.strokeColor = RedesignTheme.resolveCGColor(
            isCurrent ? RedesignTheme.accent : RedesignTheme.borderSubtle, for: appearance
        )
        ring.isHidden = !isCurrent
        ring.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.accentRing, for: appearance)
        CATransaction.commit()
        number.font = isCurrent ? Self.currentFont : Self.otherFont
        number.textColor = isCurrent ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
        setAccessibilityValue(isCurrent ? "Aktuelle Seite" : nil)
    }
}
