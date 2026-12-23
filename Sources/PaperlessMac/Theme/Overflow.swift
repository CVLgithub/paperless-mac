import AppKit

extension NSView {
    /// Lets shadow, light edge or ring of this view be seen outside of the views around it. On macOS 10.15 every
    /// view cuts off what reaches beyond its bounds; newer systems only do so where they are told to, so pictures
    /// from there do not show it. Scroll areas and round shapes go on cutting.
    /// - Parameter margin: How far it reaches beyond the bounds.
    func letOverflow(by margin: CGFloat) {
        if let layer = layer, layer.masksToBounds { layer.masksToBounds = false }
        let area = bounds.insetBy(dx: -margin, dy: -margin)
        var parent = superview
        // No control lies deeper in its bar or row than this.
        for _ in 0..<6 {
            guard let view = parent, view !== window?.contentView, !(view is NSClipView), !(view is NSScrollView),
                  let layer = view.layer, layer.cornerRadius == 0, !view.bounds.contains(convert(area, to: view))
            else { return }
            if layer.masksToBounds { layer.masksToBounds = false }
            parent = view.superview
        }
    }
}
