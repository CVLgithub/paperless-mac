import CoreGraphics
import Foundation

/// Pure wrapping layout calculation for the correspondents pill row (F3).
/// Ensures collapsed rows show only complete pills (never clipped on the right),
/// reserves space for the round expand button when overflowing, and reports hidden indices.
public struct PillRowLayout: Equatable {
    public let frames: [CGRect]
    public let firstRowCount: Int
    public let hasOverflow: Bool
    public let height: CGFloat

    /// Indices currently hidden because the row is collapsed.
    public var hiddenRange: Range<Int> {
        frames.count < totalCount ? frames.count..<totalCount : totalCount..<totalCount
    }

    private let totalCount: Int

    public static func compute(
        widths: [CGFloat],
        availableWidth: CGFloat,
        isExpanded: Bool,
        pillHeight: CGFloat = 29,
        horizontalSpacing: CGFloat = 7,
        verticalSpacing: CGFloat = 7,
        expandButtonWidth: CGFloat = 29,
        expandGap: CGFloat = 8
    ) -> PillRowLayout {
        guard !widths.isEmpty else {
            return PillRowLayout(frames: [], firstRowCount: 0, hasOverflow: false, height: 0, totalCount: 0)
        }
        let maxLineWidth = max(1, availableWidth)

        // Fast path: check if every pill fits cleanly on one line without needing the expand button.
        let singleLineWidth = widths.reduce(0, +) + horizontalSpacing * CGFloat(max(0, widths.count - 1))
        if singleLineWidth <= maxLineWidth + 0.5 {
            var x: CGFloat = 0
            let frames = widths.map { width -> CGRect in
                defer { x += width + horizontalSpacing }
                return CGRect(x: x, y: 0, width: width, height: pillHeight)
            }
            return PillRowLayout(
                frames: frames,
                firstRowCount: widths.count,
                hasOverflow: false,
                height: pillHeight,
                totalCount: widths.count
            )
        }

        // Overflow path: reserve space on the right for the round expand button.
        let usableWidth = max(1, maxLineWidth - expandButtonWidth - expandGap)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var row = 0
        var firstRowCount = 0
        var allFrames: [CGRect] = []
        allFrames.reserveCapacity(isExpanded ? widths.count : min(widths.count, 16))

        for width in widths {
            let clamped = min(width, usableWidth)
            if x > 0 && x + clamped > usableWidth + 0.5 {
                if !isExpanded {
                    break
                }
                x = 0
                y += pillHeight + verticalSpacing
                row += 1
            }
            allFrames.append(CGRect(x: x, y: y, width: clamped, height: pillHeight))
            if row == 0 {
                firstRowCount += 1
            }
            x += clamped + horizontalSpacing
        }

        let totalHeight = isExpanded ? (y + pillHeight) : pillHeight
        return PillRowLayout(
            frames: allFrames,
            firstRowCount: firstRowCount,
            hasOverflow: true,
            height: totalHeight,
            totalCount: widths.count
        )
    }
}
