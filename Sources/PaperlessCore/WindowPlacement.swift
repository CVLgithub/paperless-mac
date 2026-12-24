import CoreGraphics

/// Where a window opens that was closed in an earlier run. All frames have their origin at the bottom left.
public enum WindowPlacement {
    /// So much of the title bar has to be in sight that the mouse can take hold of it.
    static let handle = CGSize(width: 120, height: 24)

    /// - Parameters:
    ///   - screens: The part of each screen without menu bar and Dock, the main screen first.
    /// - Returns: The remembered frame if it can still be reached, otherwise its size in the middle of
    ///   the main screen. Never larger than the screen.
    public static func frame(remembered: CGRect, screens: [CGRect], minSize: CGSize) -> CGRect? {
        guard let main = screens.first, isUsable(remembered) else { return nil }
        let titleBar = CGRect(
            x: remembered.minX, y: remembered.maxY - handle.height, width: remembered.width, height: handle.height
        )
        func visibleArea(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(titleBar)
            guard !part.isNull, part.width >= handle.width, part.height >= handle.height / 2 else { return 0 }
            let window = screen.intersection(remembered)
            return window.width * window.height
        }
        let home = screens.max { visibleArea($0) < visibleArea($1) }.flatMap { visibleArea($0) > 0 ? $0 : nil }
        let screen = home ?? main
        let size = CGSize(
            width: max(minSize.width, min(remembered.width, screen.width)),
            height: max(minSize.height, min(remembered.height, screen.height))
        )
        guard home != nil else {
            return CGRect(
                x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(),
                width: size.width, height: size.height
            )
        }
        // The upper left corner stays where it was.
        return CGRect(x: remembered.minX, y: remembered.maxY - size.height, width: size.width, height: size.height)
    }

    private static func isUsable(_ frame: CGRect) -> Bool {
        // Far beyond any screen; `CGRect.infinite` is one of these too.
        [frame.minX, frame.minY, frame.width, frame.height].allSatisfy { abs($0) < 100_000 } && frame.width >= 1 && frame.height >= 1
    }
}
