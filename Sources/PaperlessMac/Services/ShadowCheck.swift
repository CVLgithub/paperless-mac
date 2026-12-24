import AppKit

/// For the demo in CI: finds shadows, light edges and focus rings that a view around them cuts off. What is left of
/// them lies in the corners only, so that a round button seems to stand on a square.
///
/// macOS 10.15 cuts at every view, macOS 14 and later only where the app wants it. CI therefore tells the system
/// that the demo was built for an older one, which brings the old behaviour back.
enum ShadowCheck {
    private static var found: [String: String] = [:]

    static var isFine: Bool { found.isEmpty }

    /// - Parameter place: Where it was seen, for the report.
    static func look(at view: NSView?, place: String) {
        guard let view = view, !view.isHidden, view.alphaValue > 0 else { return }
        for area in reach(of: view) {
            if let culprit = cut(area, of: view) {
                let name = "\(type(of: view)) in \(view.superview.map { "\(type(of: $0))" } ?? "nothing") by \(culprit)"
                if found[name] == nil { found[name] = place }
            }
        }
        view.subviews.forEach { look(at: $0, place: place) }
    }

    static func report() {
        for (name, place) in found.sorted(by: { $0.key < $1.key }) { print("Shadow is cut off: \(name) (\(place))") }
        print("Shadows: \(isFine ? "ok" : "WRONG")")
    }

    /// What the view shows outside of its bounds, apart from other views.
    private static func reach(of view: NSView) -> [NSRect] {
        guard let layer = view.layer, !view.visibleBounds.isEmpty else { return [] }
        var areas: [NSRect] = []
        if layer.shadowOpacity > 0, let outline = layer.shadowPath?.boundingBox {
            let radius = 2 * layer.shadowRadius
            areas.append(outline.offsetBy(dx: layer.shadowOffset.width, dy: layer.shadowOffset.height)
                .insetBy(dx: -radius, dy: -radius))
        }
        for part in layer.sublayers ?? [] where !(part.delegate is NSView) && !part.isHidden && part.opacity > 0 {
            if let ring = part as? CAShapeLayer, ring.fillColor == nil, let path = ring.path {
                areas.append(path.boundingBox.insetBy(dx: -ring.lineWidth / 2, dy: -ring.lineWidth / 2))
            } else if part.contents != nil {
                areas.append(part.frame)
            }
        }
        return areas.filter { !view.bounds.insetBy(dx: -1, dy: -1).contains($0) }
    }

    /// The view that cuts the area. Scroll areas and round shapes are meant to.
    private static func cut(_ area: NSRect, of view: NSView) -> String? {
        if view.layer?.masksToBounds == true { return "itself" }
        var parent = view.superview
        while let outer = parent, outer !== view.window?.contentView, !(outer is NSClipView), !(outer is NSScrollView),
              let layer = outer.layer, layer.cornerRadius == 0 {
            if layer.masksToBounds, !outer.bounds.insetBy(dx: -1, dy: -1).contains(outer.convert(area, from: view)) {
                return "\(type(of: outer))"
            }
            parent = outer.superview
        }
        return nil
    }
}
