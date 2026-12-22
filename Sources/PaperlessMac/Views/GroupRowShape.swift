import AppKit
import PaperlessCore

/// Rows of a table that look like one card (L1): only the outer ones are round, a hairline between them.
enum GroupRowShape {
    static func corners(_ position: RowGroupPosition, isFlipped: Bool) -> CACornerMask {
        let low: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let high: CACornerMask = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        switch position {
        case .single: return low.union(high)
        case .first: return isFlipped ? low : high
        case .middle: return []
        case .last: return isFlipped ? high : low
        }
    }

    /// Builds a crisp 1 pt border path per group position without doubled seams between rows (L1).
    static func borderPath(
        bounds: CGRect,
        position: RowGroupPosition,
        closed: Bool,
        radius: CGFloat
    ) -> CGPath {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let r = min(radius - 0.5, rect.width / 2, rect.height / 2)
        let minX = rect.minX, maxX = rect.maxX
        let minY = rect.minY, maxY = rect.maxY
        let path = CGMutablePath()

        if closed {
            let roundTop = (position == .single || position == .first)
            let roundBottom = (position == .single || position == .last)
            let topR = roundTop ? r : 0
            let botR = roundBottom ? r : 0

            path.move(to: CGPoint(x: minX, y: minY + botR))
            if topR > 0 {
                path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: maxX, y: maxY), radius: topR)
                path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX, y: minY), radius: topR)
            } else {
                path.addLine(to: CGPoint(x: minX, y: maxY))
                path.addLine(to: CGPoint(x: maxX, y: maxY))
            }
            if botR > 0 {
                path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: minX, y: minY), radius: botR)
                path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX, y: maxY), radius: botR)
            } else {
                path.addLine(to: CGPoint(x: maxX, y: minY))
                path.addLine(to: CGPoint(x: minX, y: minY))
            }
            path.closeSubpath()
            return path
        }

        switch position {
        case .single:
            return path
        case .first:
            // Left + rounded top + right edge, plus 1 pt bottom divider separating from next row.
            path.move(to: CGPoint(x: minX, y: bounds.minY))
            path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: maxX, y: maxY), radius: r)
            path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX, y: bounds.minY), radius: r)
            path.addLine(to: CGPoint(x: maxX, y: bounds.minY))
            path.move(to: CGPoint(x: minX, y: minY))
            path.addLine(to: CGPoint(x: maxX, y: minY))
        case .middle:
            // Left + right edges, plus 1 pt bottom divider.
            path.move(to: CGPoint(x: minX, y: bounds.minY))
            path.addLine(to: CGPoint(x: minX, y: bounds.maxY))
            path.move(to: CGPoint(x: maxX, y: bounds.minY))
            path.addLine(to: CGPoint(x: maxX, y: bounds.maxY))
            path.move(to: CGPoint(x: minX, y: minY))
            path.addLine(to: CGPoint(x: maxX, y: minY))
        case .last:
            // Left + rounded bottom + right edge (row above already draws the 1 pt divider).
            path.move(to: CGPoint(x: minX, y: bounds.maxY))
            path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: maxX, y: minY), radius: r)
            path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: bounds.maxY), radius: r)
            path.addLine(to: CGPoint(x: maxX, y: bounds.maxY))
        }
        return path
    }
}

/// Ground of a row in such a card. The contents go on top of it.
final class GroupRowView: NSView {
    private let borderLayer = CAShapeLayer()

    var position = RowGroupPosition.single {
        didSet { if position != oldValue { needsLayout = true } }
    }
    var isHovered = false {
        didSet { if isHovered != oldValue { applyColors() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusMD
        // Only the ground is round; the line at the sides runs through all rows.
        layer?.masksToBounds = false
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1
        borderLayer.zPosition = 2
        layer?.addSublayer(borderLayer)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.maskedCorners = GroupRowShape.corners(position, isFlipped: isFlipped)
        borderLayer.frame = bounds
        borderLayer.path = GroupRowShape.borderPath(
            bounds: bounds, position: position, closed: position == .single, radius: RedesignTheme.radiusMD
        )
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = RedesignTheme.resolveCGColor(
            isHovered ? RedesignTheme.bgSurfaceHover : RedesignTheme.bgSurface, for: appearance
        )
        borderLayer.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: appearance)
        CATransaction.commit()
    }
}
