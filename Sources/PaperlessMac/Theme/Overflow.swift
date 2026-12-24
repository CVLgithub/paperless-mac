import AppKit

extension NSView {
    /// Lets shadow, light edge or ring of this view be seen outside of the views around it. On macOS 10.15 every
    /// view cuts off what reaches beyond its bounds; newer systems only do so where they are told to. All that is left
    /// of a shadow then lies in the corners, and a round button seems to stand on a square. Scroll areas and round
    /// shapes go on cutting.
    ///
    /// It belongs into `layout()`, where the view has its place in the window. Whether there is room for the shadow
    /// right now does not matter: the views around may move or shrink later without another layout of this one.
    func letOverflow() {
        stopCutting()
        var parent = superview
        // No control lies deeper in its bar or row than this.
        for _ in 0..<6 {
            guard let view = parent, view !== window?.contentView, !(view is NSClipView), !(view is NSScrollView) else { return }
            // Views without a layer of their own only get one after the first layout. By then nobody asks again.
            if view.layer == nil { view.wantsLayer = true }
            guard let layer = view.layer, layer.cornerRadius == 0 else { return }
            view.stopCutting()
            parent = view.superview
        }
    }

    /// AppKit takes the value of the layer from the view, but older systems do not always follow a change of it.
    private func stopCutting() {
        if clipsToBounds { clipsToBounds = false }
        if let layer = layer, layer.masksToBounds { layer.masksToBounds = false }
    }
}
