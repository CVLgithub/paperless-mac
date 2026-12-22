import CoreGraphics
import Foundation

/// Grey cards while the first documents are on their way (R8).
public enum LoadingPlaceholder {
    /// How often the shimmer passes before the cards rest. An endless animation costs power.
    public static let shimmerPasses = 3

    public static func shimmerPasses(isMotionReduced: Bool) -> Int { isMotionReduced ? 0 : shimmerPasses }

    /// Places of the cards that are at least partly visible, from the top left corner.
    public static func cards(in size: CGSize, margin: CGFloat, top: CGFloat, lineSpacing: CGFloat) -> [CGRect] {
        guard size.width > 2 * margin, size.height > top else { return [] }
        let layout = CardGridLayout(available: size.width - 2 * margin)
        let card = layout.cardSize
        guard card.width > 0 else { return [] }
        let pitch = card.height + lineSpacing
        let lines = Int(((size.height - top) / pitch).rounded(.up))
        return (0..<lines * layout.columns).map { index in
            CGRect(
                x: margin + CGFloat(index % layout.columns) * (card.width + CardGridLayout.spacing),
                y: top + CGFloat(index / layout.columns) * pitch,
                width: card.width, height: card.height
            )
        }
    }
}
