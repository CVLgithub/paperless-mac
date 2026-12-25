import CoreGraphics
import Foundation

/// Position of a document row inside its time group card (L1).
public enum RowGroupPosition: Equatable {
    case single
    case first
    case middle
    case last

    public static func forIndex(_ index: Int, count: Int) -> RowGroupPosition {
        guard count > 1 else { return .single }
        if index <= 0 { return .first }
        if index >= count - 1 { return .last }
        return .middle
    }
}

/// Pure column geometry and responsive hiding calculator for document list rows (L4, L6).
/// Every row at the same width receives identical column X positions so columns align vertically.
public struct ListRowLayout: Equatable {
    public struct Column: Equatable {
        public let x: CGFloat
        public let width: CGFloat
        public var maxX: CGFloat { x + width }

        public init(x: CGFloat, width: CGFloat) {
            self.x = x
            self.width = width
        }
    }

    public struct TagFitResult: Equatable {
        public let visibleCount: Int
        public let overflowCount: Int

        public init(visibleCount: Int, overflowCount: Int) {
            self.visibleCount = visibleCount
            self.overflowCount = overflowCount
        }
    }

    public static let horizontalPadding: CGFloat = 14
    /// The circle only comes with the mouse. Its column is no wider than it needs, so that no gap is seen without it.
    public static let checkInset: CGFloat = 10
    public static let checkWidth: CGFloat = 20
    public static let thumbWidth: CGFloat = 34
    public static let typeWidth: CGFloat = 116
    public static let pagesWidth: CGFloat = 50
    public static let dateWidth: CGFloat = 96
    public static let eyeWidth: CGFloat = 30
    public static let minTitleWidth: CGFloat = 220
    public static let titleWeight: CGFloat = 1.8
    public static let tagsWeight: CGFloat = 1.1

    public let check: Column
    public let thumb: Column
    public let title: Column
    public let tags: Column?
    public let type: Column?
    public let pages: Column?
    public let date: Column
    public let eye: Column
    public let gap: CGFloat

    /// Computes fixed, aligned columns for `rowWidth`.
    /// Priority as space shrinks (L6):
    /// 1. Shorten Tags column (tags collapse to `+N`),
    /// 2. Hide Pages,
    /// 3. Hide Type,
    /// 4. Keep Title at least `minTitleWidth` (220 pt) wherever physically possible.
    public static func compute(rowWidth: CGFloat) -> ListRowLayout {
        let inner = max(0, rowWidth - checkInset - horizontalPadding)
        let fullFixed = checkWidth + thumbWidth + typeWidth + pagesWidth + dateWidth + eyeWidth
        let noPagesFixed = checkWidth + thumbWidth + typeWidth + dateWidth + eyeWidth
        let baseFixed = checkWidth + thumbWidth + dateWidth + eyeWidth

        let showTags: Bool
        let showType: Bool
        let showPages: Bool
        let gap: CGFloat
        let titleW: CGFloat
        let tagsW: CGFloat

        let fullFlex = inner - fullFixed - 7 * 12
        let compactFullFlex = inner - fullFixed - 7 * 10
        let noPagesFlex = inner - noPagesFixed - 6 * 10
        let noTypeNoPagesFlex = inner - baseFixed - 5 * 10

        let minFullTags: CGFloat = 120
        let minCompactTags: CGFloat = 68
        let totalWeight = titleWeight + tagsWeight

        if fullFlex >= minTitleWidth + minFullTags {
            showTags = true
            showType = true
            showPages = true
            gap = 12
            titleW = max(minTitleWidth, floor(fullFlex * titleWeight / totalWeight))
            tagsW = max(0, fullFlex - titleW)
        } else if compactFullFlex >= minTitleWidth + minCompactTags {
            showTags = true
            showType = true
            showPages = true
            gap = 10
            let proportionalTitle = floor(compactFullFlex * titleWeight / totalWeight)
            titleW = min(compactFullFlex - minCompactTags, max(minTitleWidth, proportionalTitle))
            tagsW = max(0, compactFullFlex - titleW)
        } else if noPagesFlex >= minTitleWidth + minCompactTags {
            showTags = true
            showType = true
            showPages = false
            gap = 10
            let proportionalTitle = floor(noPagesFlex * titleWeight / totalWeight)
            titleW = min(noPagesFlex - minCompactTags, max(minTitleWidth, proportionalTitle))
            tagsW = max(0, noPagesFlex - titleW)
        } else if noTypeNoPagesFlex >= minTitleWidth + minCompactTags {
            showTags = true
            showType = false
            showPages = false
            gap = 10
            let proportionalTitle = floor(noTypeNoPagesFlex * titleWeight / totalWeight)
            titleW = min(noTypeNoPagesFlex - minCompactTags, max(minTitleWidth, proportionalTitle))
            tagsW = max(0, noTypeNoPagesFlex - titleW)
        } else {
            showTags = false
            showType = false
            showPages = false
            gap = 8
            titleW = max(80, inner - baseFixed - 4 * gap)
            tagsW = 0
        }

        var cursor = checkInset
        let checkCol = Column(x: cursor, width: checkWidth)
        cursor += checkWidth + gap

        let thumbCol = Column(x: cursor, width: thumbWidth)
        cursor += thumbWidth + gap

        let titleCol = Column(x: cursor, width: titleW)
        cursor += titleW + gap

        let tagsCol: Column?
        if showTags {
            tagsCol = Column(x: cursor, width: tagsW)
            cursor += tagsW + gap
        } else {
            tagsCol = nil
        }

        let typeCol: Column?
        if showType {
            typeCol = Column(x: cursor, width: typeWidth)
            cursor += typeWidth + gap
        } else {
            typeCol = nil
        }

        let pagesCol: Column?
        if showPages {
            pagesCol = Column(x: cursor, width: pagesWidth)
            cursor += pagesWidth + gap
        } else {
            pagesCol = nil
        }

        let dateCol = Column(x: cursor, width: dateWidth)
        cursor += dateWidth + gap

        let eyeCol = Column(x: cursor, width: eyeWidth)

        return ListRowLayout(
            check: checkCol,
            thumb: thumbCol,
            title: titleCol,
            tags: tagsCol,
            type: typeCol,
            pages: pagesCol,
            date: dateCol,
            eye: eyeCol,
            gap: gap
        )
    }

    /// Computes how many left-aligned tag pills fit in `availableWidth` before collapsing the rest into `+N`.
    public static func fitTags(
        widths: [CGFloat],
        availableWidth: CGFloat,
        gap: CGFloat = 5,
        overflowPillWidth: (Int) -> CGFloat
    ) -> TagFitResult {
        guard !widths.isEmpty, availableWidth > 0 else {
            return TagFitResult(visibleCount: 0, overflowCount: 0)
        }

        let allWidth = widths.reduce(CGFloat(0), +) + gap * CGFloat(max(0, widths.count - 1))
        if allWidth <= availableWidth {
            return TagFitResult(visibleCount: widths.count, overflowCount: 0)
        }

        var used: CGFloat = 0
        var bestVisible = 0
        for index in 0..<widths.count {
            let nextUsed = (index == 0) ? widths[index] : (used + gap + widths[index])
            let remaining = widths.count - (index + 1)
            let needed = nextUsed + gap + overflowPillWidth(remaining)
            if needed <= availableWidth {
                used = nextUsed
                bestVisible = index + 1
            } else {
                break
            }
        }
        return TagFitResult(visibleCount: bestVisible, overflowCount: widths.count - bestVisible)
    }
}
