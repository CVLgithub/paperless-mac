import AppKit
import PaperlessCore

/// "Alle Dokumente › Titel" in the header of an open document (D9). The first part leads back.
final class BreadcrumbView: NSView {
    private static let parentFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let titleFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    private static let gap: CGFloat = 6

    var onOpenParent: (() -> Void)?

    private let parentButton = ParentButton()
    private let arrow = NSTextField(labelWithString: "›")
    private let titleLabel = NSTextField(labelWithString: "")
    private var parentTitle = ""
    private var isParentHovered = false { didSet { if isParentHovered != oldValue { styleParent() } } }

    init() {
        super.init(frame: .zero)
        parentButton.isBordered = false
        parentButton.toolTip = "Zurück zur Liste (Esc)"
        parentButton.target = self
        parentButton.action = #selector(parentClicked)
        parentButton.hover = HoverTracker(parentButton) { [weak self] in self?.isParentHovered = $0 }
        arrow.font = Self.parentFont
        arrow.textColor = RedesignTheme.textTertiary
        arrow.setAccessibilityElement(false)
        titleLabel.font = Self.titleFont
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        for view in [parentButton, arrow, titleLabel] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(parent: String, title: String) {
        if parent != parentTitle {
            parentTitle = parent
            styleParent()
            parentButton.setAccessibilityLabel("Zurück zu \(parent)")
            needsLayout = true
        }
        if title != titleLabel.stringValue {
            titleLabel.stringValue = title
            titleLabel.toolTip = title
            needsLayout = true
        }
    }

    private func styleParent() {
        parentButton.attributedTitle = NSAttributedString(string: parentTitle, attributes: [
            .font: Self.parentFont,
            .foregroundColor: isParentHovered ? RedesignTheme.textPrimary : RedesignTheme.textSecondary
        ])
    }

    /// The empty part of the header moves the window, so only the path itself takes clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === parentButton ? hit : nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let parentWidth = ValueStyle.width(of: parentTitle, font: Self.parentFont) + 4
        let arrowWidth = ValueStyle.width(of: arrow.stringValue, font: Self.parentFont)
        let titleWidth = ValueStyle.width(of: titleLabel.stringValue, font: Self.titleFont)
        let fit = BreadcrumbLayout.compute(
            available: bounds.width, parentWidth: parentWidth + arrowWidth + 2 * Self.gap, titleWidth: titleWidth
        )
        parentButton.setIsHidden(!fit.showsParent)
        arrow.setIsHidden(!fit.showsParent)
        titleLabel.setIsHidden(fit.titleWidth <= 0)

        func centered(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
            NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height)
        }
        var x: CGFloat = 0
        if fit.showsParent {
            parentButton.frame = roundedToPixels(centered(x, parentWidth, 24))
            x += parentWidth + Self.gap
            arrow.place(centered(x, arrowWidth, ValueStyle.lineHeight(of: Self.parentFont)))
            x += arrowWidth + Self.gap
        }
        titleLabel.place(centered(x, fit.titleWidth, ValueStyle.lineHeight(of: Self.titleFont)))
    }

    @objc private func parentClicked() { onOpenParent?() }

    var demoShowsParent: Bool { !parentButton.isHidden }
}

private final class ParentButton: NSButton {
    var hover: HoverTracker?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }
}
