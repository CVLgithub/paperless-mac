import AppKit
import PaperlessCore
import QuartzCore

/// R8: grey cards in the size of the real ones until the first documents arrive. A light passes over
/// them three times at most, then they rest; with reduced motion they never move.
final class LoadingPlaceholderView: NSView {
    private struct Card {
        let sheet = CAGradientLayer()
        let lines = [CALayer(), CALayer()]
        var layers: [CALayer] { [sheet] + lines }
    }

    private static let shimmerKey = "shimmer"
    private static let shimmerDuration: TimeInterval = 1.3
    private var cards: [Card] = []
    private let margin: CGFloat
    private let lineSpacing: CGFloat

    /// Where the first line of cards begins, from the top.
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { needsLayout = true } }
    }

    init(margin: CGFloat, lineSpacing: CGFloat) {
        self.margin = margin
        self.lineSpacing = lineSpacing
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Dokumente werden geladen")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - Showing

    func setVisible(_ isVisible: Bool) {
        guard isVisible == isHidden else { return }
        isHidden = !isVisible
        guard isVisible else {
            cards.forEach { $0.sheet.removeAnimation(forKey: Self.shimmerKey) }
            return
        }
        layoutSubtreeIfNeeded()
        cards.forEach(shimmer)
    }

    /// Ends by itself. The animations carry the only movement, so nothing runs in this process.
    private func shimmer(_ card: Card) {
        let passes = LoadingPlaceholder.shimmerPasses(isMotionReduced: Motion.isReduced)
        guard passes > 0, !isHidden else { return }
        let animation = CABasicAnimation(keyPath: "locations")
        animation.fromValue = [-0.8, -0.4, 0.0]
        animation.toValue = [1.0, 1.4, 1.8]
        animation.duration = Self.shimmerDuration
        animation.repeatCount = Float(passes)
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        card.sheet.add(animation, forKey: Self.shimmerKey)
    }

    /// For the check in CI.
    var shownCardCount: Int { cards.count }
    var shimmerRepeats: Float? { cards.first?.sheet.animation(forKey: Self.shimmerKey)?.repeatCount }

    // MARK: - Layout

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let places = LoadingPlaceholder.cards(in: bounds.size, margin: margin, top: topInset, lineSpacing: lineSpacing)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while cards.count > places.count { cards.removeLast().layers.forEach { $0.removeFromSuperlayer() } }
        while cards.count < places.count {
            let card = makeCard()
            cards.append(card)
            shimmer(card)
        }
        for (card, place) in zip(cards, places) {
            let sheetHeight = CardGridLayout.sheetHeight(width: place.width)
            card.sheet.frame = CGRect(x: place.minX, y: place.minY, width: place.width, height: sheetHeight)
            let widths: [CGFloat] = [0.78, 0.46]
            for (index, line) in card.lines.enumerated() {
                line.frame = CGRect(
                    x: place.minX + 2, y: place.minY + sheetHeight + 13 + CGFloat(index) * 18,
                    width: (place.width * widths[index]).rounded(), height: 10
                )
            }
        }
    }

    private func makeCard() -> Card {
        let card = Card()
        card.sheet.cornerRadius = RedesignTheme.radiusMD
        card.sheet.startPoint = CGPoint(x: 0, y: 0.4)
        card.sheet.endPoint = CGPoint(x: 1, y: 0.6)
        card.sheet.locations = [1.0, 1.4, 1.8]
        card.lines.forEach { $0.cornerRadius = 5 }
        card.layers.forEach { layer?.addSublayer($0) }
        applyColors(to: card)
        return card
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cards.forEach(applyColors)
        CATransaction.commit()
    }

    private func applyColors(to card: Card) {
        let appearance = effectiveAppearance
        let rest = RedesignTheme.resolveCGColor(RedesignTheme.bgPill, for: appearance)
        let light = RedesignTheme.resolveCGColor(RedesignTheme.bgSurfaceHover, for: appearance)
        card.sheet.colors = [rest, light, rest]
        card.lines.forEach { $0.backgroundColor = rest }
    }
}
