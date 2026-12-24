import AppKit
import PaperlessCore

/// "Weiter auf Seite 12" with a way back to the front. It leaves by itself after a few seconds.
final class ResumeHint {
    private static let duration: TimeInterval = 6

    let view = ResumeHintView()
    /// The button was pressed.
    var onRestart: (() -> Void)?
    private lazy var presenter = FadingPresenter(view, travel: CGPoint(x: 0, y: -8))
    private var timer: DispatchWorkItem?

    var isVisible: Bool { presenter.isVisible }

    init() {
        view.isHidden = true
        view.button.onClick = { [weak self] in
            self?.hide()
            self?.onRestart?()
        }
    }

    deinit { timer?.cancel() }

    func show(page: Int) {
        view.show(page: page)
        presenter.setVisible(true)
        leave(after: Self.duration)
        let speaker: NSResponder = NSApp.keyWindow ?? view
        NSAccessibility.post(element: speaker, notification: .announcementRequested, userInfo: [
            .announcement: view.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    func hide() {
        timer?.cancel()
        timer = nil
        if presenter.isVisible { presenter.setVisible(false) }
    }

    private func leave(after delay: TimeInterval) {
        timer?.cancel()
        let next = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            // Not while somebody is about to press the button.
            if self.view.isInUse { self.leave(after: 1) } else { self.hide() }
        }
        timer = next
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next)
    }
}

/// An opaque capsule like the one for loading, as it lies on a page.
final class ResumeHintView: PresentableView {
    static let height: CGFloat = 36
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
    private static let left: CGFloat = 16, gap: CGFloat = 12, right: CGFloat = 5

    let button = PillTextButton(title: "Zum Anfang", style: .accentSoft, height: 26)
    private let label = NSTextField(labelWithString: "")

    var text: String { label.stringValue }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        layer?.borderWidth = 1
        label.font = Self.font
        label.textColor = RedesignTheme.textPrimary
        addSubview(label)
        button.toolTip = "Von vorn beginnen"
        addSubview(button)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    fileprivate func show(page: Int) {
        label.setText("Weiter auf Seite \(page)")
        invalidateIntrinsicContentSize()
        needsLayout = true
        superview?.needsLayout = true
    }

    fileprivate var isInUse: Bool { isUnderMouse || button.hasKeyboardFocus }

    override var intrinsicContentSize: NSSize {
        let text = ValueStyle.width(of: label.stringValue, font: Self.font)
        return NSSize(width: ceil(Self.left + text + Self.gap + button.intrinsicContentSize.width + Self.right), height: Self.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let size = button.intrinsicContentSize
        button.frame = roundedToPixels(NSRect(
            x: bounds.width - Self.right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height
        ))
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(
            x: Self.left, y: (bounds.height - height) / 2,
            width: max(0, button.frame.minX - Self.gap - Self.left), height: height
        ))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: effectiveAppearance)
    }
}
