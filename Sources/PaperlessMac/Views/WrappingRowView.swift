import AppKit
import PaperlessCore

/// Pills next to each other that go on in the next line instead of running out of the window.
final class WrappingRowView: NSView {
    private let rowHeight: CGFloat
    private let spacing: CGFloat
    private var views: [NSView] = []

    init(rowHeight: CGFloat, spacing: CGFloat) {
        self.rowHeight = rowHeight
        self.spacing = spacing
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ newViews: [NSView]) {
        views.forEach { $0.removeFromSuperview() }
        views = newViews
        views.forEach { addSubview($0) }
        placeViews()
    }

    private var frames: [NSRect] {
        WrappingRows.frames(
            widths: views.map { ceil($0.intrinsicContentSize.width) },
            available: bounds.width, height: rowHeight, spacing: spacing, lineSpacing: spacing
        )
    }

    /// Also for views that have become wider or narrower.
    func placeViews() {
        let height = intrinsicContentSize.height
        for (view, frame) in zip(views, frames) { view.frame = roundedToPixels(frame) }
        if height != shownHeight {
            shownHeight = height
            invalidateIntrinsicContentSize()
        }
    }

    private var shownHeight: CGFloat = 0

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: frames.last?.maxY ?? rowHeight)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNew = newSize.width != frame.width
        super.setFrameSize(newSize)
        if isNew { placeViews() }
    }

    /// Whether every view lies inside, for the check in CI.
    var isTidy: Bool { views.allSatisfy { bounds.insetBy(dx: -1, dy: -1).contains($0.frame) } }
}
