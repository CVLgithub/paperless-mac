import AppKit
import PDFKit
import PaperlessCore

/// Moves as a whole when the layout changes: its parts are not worth following one by one.
protocol MovesAsOne: AnyObject {}

/// Knows best how it gets from its former frame to the one it already has.
protocol GlidesByItself: AnyObject {
    func glide(from old: NSRect, with spring: Spring)
}

/// Where the views of a part of the window are. After the layout has changed they glide from there to their
/// new places, all with the same spring: what lies side by side moves together, and nothing jumps.
///
///     let trace = LayoutTrace(of: page)
///     // change and lay out
///     trace.glide(with: .shell)
///
/// The layout itself is done once. The way there is left to the window server.
struct LayoutTrace {
    private struct Mark {
        let view: NSView
        let frame: NSRect
        /// How a card or the pages are drawn if they are still on their way.
        let pose: SpringPose
        let pageScale: Double
    }

    /// More than a full window has. Views come before what they contain, so only small parts would be left out.
    private static let limit = 600

    private let root: NSView
    private var marks: [Mark] = []

    init(of root: NSView) {
        self.root = root
        guard !Motion.isReduced, root.window?.isVisible == true else { return }
        marks = Self.views(in: root).map {
            Mark(view: $0, frame: $0.frame, pose: Self.seenPose(of: $0), pageScale: Self.pageScale(of: $0))
        }
    }

    /// The new layout is in place.
    func glide(with spring: Spring) {
        guard !marks.isEmpty else { return }
        for mark in marks where mark.view.window != nil && !mark.view.isHidden && mark.view.frame != mark.frame {
            Self.glide(mark, with: spring)
        }
        let known = Set(marks.map { ObjectIdentifier($0.view) })
        for view in Self.views(in: root) where view is MovesAsOne && !known.contains(ObjectIdentifier(view)) {
            Motion.fadeIn(view)
        }
    }

    /// Breadth first. Materials and scrollers follow what they belong to.
    private static func views(in root: NSView) -> [NSView] {
        var views = [root]
        var index = 0
        while index < views.count, views.count < limit {
            let view = views[index]
            index += 1
            guard !(view is MovesAsOne), !(view is GlidesByItself), !(view is PDFView), !isText(view) else { continue }
            views += view.subviews.filter {
                !$0.isHidden && $0.layer != nil && !($0 is NSVisualEffectView) && !($0 is NSScroller) && !($0 is MouseAreaView)
            }
        }
        return views
    }

    private static func isText(_ view: NSView) -> Bool {
        view is NSTextField || view is NSText || (view is NSButton && view.subviews.allSatisfy { $0 is MouseAreaView })
    }

    /// Scale and offset at which the view is drawn right now.
    private static func seenPose(of view: NSView) -> SpringPose {
        guard view is MovesAsOne || view is PDFView, let layer = view.layer, Motion.isMoving(layer),
              let shown = layer.presentation()?.transform else { return .atRest }
        return SpringPose(scale: Double(shown.m11), x: Double(shown.m41), y: Double(shown.m42))
    }

    /// Pages are drawn again for another width; everything else keeps its size.
    private static func pageScale(of view: NSView) -> Double {
        guard let pages = view as? PDFView, pages.document != nil else { return 1 }
        let scale = Double(pages.autoScales ? pages.scaleFactorForSizeToFit : pages.scaleFactor)
        return scale > 0 ? scale : 1
    }

    private static func glide(_ mark: Mark, with spring: Spring) {
        let view = mark.view, old = mark.frame, new = view.frame, pose = mark.pose
        guard let layer = view.layer else { return }
        switch view {
        case let view as GlidesByItself:
            view.glide(from: old, with: spring)
        case is MovesAsOne:
            guard LayoutStep.between(old, new) != .appears else {
                Motion.stop(layer)
                Motion.fadeIn(view)
                return
            }
            let seen = NSRect(
                x: old.minX + CGFloat(pose.x), y: old.minY + CGFloat(pose.y),
                width: old.width * CGFloat(pose.scale), height: old.height * CGFloat(pose.scale)
            )
            Motion.spring(layer, from: .covering(seen, from: new, anchor: layer.anchorPoint), isSeen: true, with: spring)
        case is PDFView:
            // The pages lie in the middle and begin at the top.
            let scale = min(2, max(0.5, pose.scale * mark.pageScale / pageScale(of: view)))
            let middle = Double(old.minX - new.minX) + pose.x + pose.scale * Double(old.width) / 2
            Motion.spring(
                layer, from: SpringPose(scale: scale, x: middle - scale * Double(new.width) / 2, y: 0), isSeen: true, with: spring
            )
        case _ where isText(view):
            // Text is drawn for its new width at once; it only moves.
            let shift: CGFloat
            switch (view as? NSControl)?.alignment {
            case .center?: shift = old.midX - new.midX
            case .right?: shift = old.maxX - new.maxX
            default: shift = old.minX - new.minX
            }
            Motion.springFrame(
                layer, from: NSRect(x: new.minX + shift, y: old.minY, width: new.width, height: new.height), to: new,
                with: spring
            )
        default:
            Motion.springFrame(layer, from: old, to: new, with: spring)
        }
    }
}
