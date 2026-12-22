import AppKit

/// Catalina-compatible (macOS 10.15+) crisp vector icons drawn with `NSBezierPath`.
/// Avoids macOS 11+ SF Symbols (`NSImage(systemSymbolName:)`) so the app renders cleanly on 10.15.
enum VectorIcons {
    enum Name {
        case document
        case inbox
        case files
        case bookmark
        case sidebarToggle
        case chevronRight
        case chevronLeft
        case chevronDown
        case chevronUp
        /// Small arrows up and down, marks a value that is picked from a list.
        case chevronUpDown
        case grid
        case list
        case refresh
        case search
        case arrowUp
        case arrowDown
        case inspector
        case exportFile
        case dragFile
        case plus
        case minus
        case fitPage
        case server
        case demo
        case lock
        case close
        // Full-app icons
        case home
        case calendar
        case listBullet
        case warning
        case info
        case upload
        case trash
        case tasks
        case bell
        case layers
        case tag
        case building
        case folder
        case sliders
        case check
        case checkCircle
        case minusCircle
        case rotateRight
        case merge
        case link
        case print
        case edit
        case save
        case sparkle
        case clock
        case restore
        case filter
        case eye
        case copy
        case more
        case settings
        case person
        case mail
        case openExternal
        case pages
        // PDF Editor tools (X6)
        case cursor
        case textTool
        case highlighter
        case underline
        case pen
        case rectangle
        case scissors
        case undo
        case redo
    }

    private struct CacheKey: Hashable {
        let name: Name
        let size: CGFloat
        let template: Bool
    }

    private static var cache: [CacheKey: NSImage] = [:]

    /// The same icon is always the same image object; callers must not change it.
    static func icon(_ name: Name, size: CGFloat = 15, template: Bool = true) -> NSImage {
        guard Thread.isMainThread else { return draw(name, size: size, template: template) }
        let key = CacheKey(name: name, size: size, template: template)
        if let known = cache[key] { return known }
        let image = draw(name, size: size, template: template)
        cache[key] = image
        return image
    }

    private static func draw(_ name: Name, size: CGFloat, template: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()
            let s = rect.width
            let lineWidth = max(1.3, s * 0.1)

            func strokePath(_ path: NSBezierPath) {
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }

            switch name {
            case .document:
                let p = NSBezierPath()
                let x0 = s * 0.22, x1 = s * 0.78, y0 = s * 0.12, y1 = s * 0.88
                let fold = s * 0.22
                p.move(to: NSPoint(x: x0, y: y0))
                p.line(to: NSPoint(x: x1, y: y0))
                p.line(to: NSPoint(x: x1, y: y1 - fold))
                p.line(to: NSPoint(x: x1 - fold, y: y1))
                p.line(to: NSPoint(x: x0, y: y1))
                p.close()
                strokePath(p)
                let lines = NSBezierPath()
                lines.move(to: NSPoint(x: s * 0.34, y: s * 0.52))
                lines.line(to: NSPoint(x: s * 0.66, y: s * 0.52))
                lines.move(to: NSPoint(x: s * 0.34, y: s * 0.34))
                lines.line(to: NSPoint(x: s * 0.58, y: s * 0.34))
                strokePath(lines)

            case .inbox:
                let box = NSBezierPath(roundedRect: NSRect(x: s * 0.14, y: s * 0.18, width: s * 0.72, height: s * 0.64), xRadius: s * 0.12, yRadius: s * 0.12)
                strokePath(box)
                let tray = NSBezierPath()
                tray.move(to: NSPoint(x: s * 0.14, y: s * 0.44))
                tray.line(to: NSPoint(x: s * 0.36, y: s * 0.44))
                tray.line(to: NSPoint(x: s * 0.42, y: s * 0.34))
                tray.line(to: NSPoint(x: s * 0.58, y: s * 0.34))
                tray.line(to: NSPoint(x: s * 0.64, y: s * 0.44))
                tray.line(to: NSPoint(x: s * 0.86, y: s * 0.44))
                strokePath(tray)

            case .files:
                let back = NSBezierPath(roundedRect: NSRect(x: s * 0.28, y: s * 0.22, width: s * 0.54, height: s * 0.64), xRadius: s * 0.08, yRadius: s * 0.08)
                strokePath(back)
                let front = NSBezierPath()
                front.move(to: NSPoint(x: s * 0.18, y: s * 0.72))
                front.line(to: NSPoint(x: s * 0.18, y: s * 0.16))
                front.line(to: NSPoint(x: s * 0.66, y: s * 0.16))
                strokePath(front)

            case .bookmark:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.25, y: s * 0.14))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.32))
                p.line(to: NSPoint(x: s * 0.75, y: s * 0.14))
                p.line(to: NSPoint(x: s * 0.75, y: s * 0.86))
                p.line(to: NSPoint(x: s * 0.25, y: s * 0.86))
                p.close()
                strokePath(p)

            case .sidebarToggle:
                let outer = NSBezierPath(roundedRect: NSRect(x: s * 0.12, y: s * 0.18, width: s * 0.76, height: s * 0.64), xRadius: s * 0.12, yRadius: s * 0.12)
                strokePath(outer)
                let divider = NSBezierPath()
                divider.move(to: NSPoint(x: s * 0.38, y: s * 0.18))
                divider.line(to: NSPoint(x: s * 0.38, y: s * 0.82))
                strokePath(divider)

            case .chevronRight:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.36, y: s * 0.22))
                p.line(to: NSPoint(x: s * 0.66, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.36, y: s * 0.78))
                strokePath(p)

            case .chevronLeft:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.64, y: s * 0.22))
                p.line(to: NSPoint(x: s * 0.34, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.64, y: s * 0.78))
                strokePath(p)

            case .chevronDown:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.22, y: s * 0.64))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.36))
                p.line(to: NSPoint(x: s * 0.78, y: s * 0.64))
                strokePath(p)

            case .chevronUp:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.22, y: s * 0.36))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.64))
                p.line(to: NSPoint(x: s * 0.78, y: s * 0.36))
                strokePath(p)

            case .chevronUpDown:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.62))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.86))
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.62))
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.38))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.14))
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.38))
                strokePath(p)

            case .grid:
                let w = s * 0.30
                let r = s * 0.06
                let rects = [
                    NSRect(x: s * 0.15, y: s * 0.55, width: w, height: w),
                    NSRect(x: s * 0.55, y: s * 0.55, width: w, height: w),
                    NSRect(x: s * 0.15, y: s * 0.15, width: w, height: w),
                    NSRect(x: s * 0.55, y: s * 0.15, width: w, height: w)
                ]
                for box in rects {
                    strokePath(NSBezierPath(roundedRect: box, xRadius: r, yRadius: r))
                }

            case .list, .listBullet:
                let ys: [CGFloat] = [0.74, 0.50, 0.26]
                for y in ys {
                    let dot = NSBezierPath(ovalIn: NSRect(x: s * 0.14, y: s * y - s * 0.05, width: s * 0.10, height: s * 0.10))
                    dot.fill()
                    let line = NSBezierPath()
                    line.move(to: NSPoint(x: s * 0.34, y: s * y))
                    line.line(to: NSPoint(x: s * 0.86, y: s * y))
                    strokePath(line)
                }

            case .refresh:
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: s * 0.5, y: s * 0.5), radius: s * 0.32, startAngle: 40, endAngle: 330, clockwise: false)
                strokePath(arc)
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: s * 0.74, y: s * 0.78))
                arrow.line(to: NSPoint(x: s * 0.75, y: s * 0.58))
                arrow.line(to: NSPoint(x: s * 0.56, y: s * 0.62))
                strokePath(arrow)

            case .search:
                let circle = NSBezierPath(ovalIn: NSRect(x: s * 0.16, y: s * 0.30, width: s * 0.50, height: s * 0.50))
                strokePath(circle)
                let handle = NSBezierPath()
                handle.move(to: NSPoint(x: s * 0.60, y: s * 0.36))
                handle.line(to: NSPoint(x: s * 0.84, y: s * 0.14))
                strokePath(handle)

            case .arrowUp:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.5, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.80))
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.56))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.80))
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.56))
                strokePath(p)

            case .arrowDown:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.5, y: s * 0.80))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.20))
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.44))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.44))
                strokePath(p)

            case .inspector:
                let outer = NSBezierPath(roundedRect: NSRect(x: s * 0.12, y: s * 0.18, width: s * 0.76, height: s * 0.64), xRadius: s * 0.12, yRadius: s * 0.12)
                strokePath(outer)
                let divider = NSBezierPath()
                divider.move(to: NSPoint(x: s * 0.62, y: s * 0.18))
                divider.line(to: NSPoint(x: s * 0.62, y: s * 0.82))
                strokePath(divider)

            case .exportFile:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.5, y: s * 0.84))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.34))
                p.move(to: NSPoint(x: s * 0.30, y: s * 0.52))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.34))
                p.line(to: NSPoint(x: s * 0.70, y: s * 0.52))
                p.move(to: NSPoint(x: s * 0.18, y: s * 0.30))
                p.line(to: NSPoint(x: s * 0.18, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.30))
                strokePath(p)

            case .upload:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.5, y: s * 0.34))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.84))
                p.move(to: NSPoint(x: s * 0.30, y: s * 0.66))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.84))
                p.line(to: NSPoint(x: s * 0.70, y: s * 0.66))
                p.move(to: NSPoint(x: s * 0.18, y: s * 0.32))
                p.line(to: NSPoint(x: s * 0.18, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.32))
                strokePath(p)

            case .dragFile:
                let doc = NSBezierPath(roundedRect: NSRect(x: s * 0.16, y: s * 0.14, width: s * 0.48, height: s * 0.68), xRadius: s * 0.08, yRadius: s * 0.08)
                strokePath(doc)
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: s * 0.52, y: s * 0.52))
                arrow.line(to: NSPoint(x: s * 0.86, y: s * 0.84))
                arrow.move(to: NSPoint(x: s * 0.64, y: s * 0.84))
                arrow.line(to: NSPoint(x: s * 0.86, y: s * 0.84))
                arrow.line(to: NSPoint(x: s * 0.86, y: s * 0.62))
                strokePath(arrow)

            case .plus:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.5, y: s * 0.22))
                p.line(to: NSPoint(x: s * 0.5, y: s * 0.78))
                p.move(to: NSPoint(x: s * 0.22, y: s * 0.5))
                p.line(to: NSPoint(x: s * 0.78, y: s * 0.5))
                strokePath(p)

            case .minus:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.22, y: s * 0.5))
                p.line(to: NSPoint(x: s * 0.78, y: s * 0.5))
                strokePath(p)

            case .fitPage:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.18, y: s * 0.36))
                p.line(to: NSPoint(x: s * 0.18, y: s * 0.18))
                p.line(to: NSPoint(x: s * 0.36, y: s * 0.18))
                p.move(to: NSPoint(x: s * 0.64, y: s * 0.18))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.18))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.36))
                p.move(to: NSPoint(x: s * 0.18, y: s * 0.64))
                p.line(to: NSPoint(x: s * 0.18, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.36, y: s * 0.82))
                p.move(to: NSPoint(x: s * 0.64, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.64))
                strokePath(p)

            case .server:
                let top = NSBezierPath(roundedRect: NSRect(x: s * 0.14, y: s * 0.54, width: s * 0.72, height: s * 0.28), xRadius: s * 0.08, yRadius: s * 0.08)
                let bot = NSBezierPath(roundedRect: NSRect(x: s * 0.14, y: s * 0.18, width: s * 0.72, height: s * 0.28), xRadius: s * 0.08, yRadius: s * 0.08)
                strokePath(top)
                strokePath(bot)

            case .demo, .sparkle:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.5, y: s * 0.86))
                p.line(to: NSPoint(x: s * 0.60, y: s * 0.60))
                p.line(to: NSPoint(x: s * 0.86, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.60, y: s * 0.40))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.14))
                p.line(to: NSPoint(x: s * 0.40, y: s * 0.40))
                p.line(to: NSPoint(x: s * 0.14, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.40, y: s * 0.60))
                p.close()
                strokePath(p)

            case .lock:
                let body = NSBezierPath(roundedRect: NSRect(x: s * 0.20, y: s * 0.14, width: s * 0.60, height: s * 0.44), xRadius: s * 0.09, yRadius: s * 0.09)
                strokePath(body)
                let shackle = NSBezierPath()
                shackle.move(to: NSPoint(x: s * 0.32, y: s * 0.58))
                shackle.line(to: NSPoint(x: s * 0.32, y: s * 0.72))
                shackle.appendArc(withCenter: NSPoint(x: s * 0.5, y: s * 0.72), radius: s * 0.18, startAngle: 180, endAngle: 0, clockwise: true)
                shackle.line(to: NSPoint(x: s * 0.68, y: s * 0.58))
                strokePath(shackle)

            case .close:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.24, y: s * 0.24))
                p.line(to: NSPoint(x: s * 0.76, y: s * 0.76))
                p.move(to: NSPoint(x: s * 0.76, y: s * 0.24))
                p.line(to: NSPoint(x: s * 0.24, y: s * 0.76))
                strokePath(p)

            case .home:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.14, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.84))
                p.line(to: NSPoint(x: s * 0.86, y: s * 0.50))
                p.move(to: NSPoint(x: s * 0.24, y: s * 0.56))
                p.line(to: NSPoint(x: s * 0.24, y: s * 0.18))
                p.line(to: NSPoint(x: s * 0.76, y: s * 0.18))
                p.line(to: NSPoint(x: s * 0.76, y: s * 0.56))
                strokePath(p)

            case .calendar:
                let box = NSBezierPath(roundedRect: NSRect(x: s * 0.14, y: s * 0.16, width: s * 0.72, height: s * 0.62), xRadius: s * 0.10, yRadius: s * 0.10)
                strokePath(box)
                let lines = NSBezierPath()
                lines.move(to: NSPoint(x: s * 0.14, y: s * 0.60))
                lines.line(to: NSPoint(x: s * 0.86, y: s * 0.60))
                lines.move(to: NSPoint(x: s * 0.34, y: s * 0.78))
                lines.line(to: NSPoint(x: s * 0.34, y: s * 0.88))
                lines.move(to: NSPoint(x: s * 0.66, y: s * 0.78))
                lines.line(to: NSPoint(x: s * 0.66, y: s * 0.88))
                strokePath(lines)

            case .info:
                strokePath(NSBezierPath(ovalIn: NSRect(x: s * 0.12, y: s * 0.12, width: s * 0.76, height: s * 0.76)))
                let stem = NSBezierPath()
                stem.move(to: NSPoint(x: s * 0.50, y: s * 0.50))
                stem.line(to: NSPoint(x: s * 0.50, y: s * 0.32))
                strokePath(stem)
                NSBezierPath(ovalIn: NSRect(x: s * 0.43, y: s * 0.61, width: s * 0.14, height: s * 0.14)).fill()

            case .warning:
                let tri = NSBezierPath()
                tri.move(to: NSPoint(x: s * 0.50, y: s * 0.86))
                tri.line(to: NSPoint(x: s * 0.86, y: s * 0.18))
                tri.line(to: NSPoint(x: s * 0.14, y: s * 0.18))
                tri.close()
                strokePath(tri)
                let bang = NSBezierPath()
                bang.move(to: NSPoint(x: s * 0.50, y: s * 0.62))
                bang.line(to: NSPoint(x: s * 0.50, y: s * 0.40))
                strokePath(bang)
                let dot = NSBezierPath(ovalIn: NSRect(x: s * 0.46, y: s * 0.25, width: s * 0.08, height: s * 0.08))
                dot.fill()

            case .trash:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.18, y: s * 0.74))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.74))
                p.move(to: NSPoint(x: s * 0.38, y: s * 0.74))
                p.line(to: NSPoint(x: s * 0.38, y: s * 0.84))
                p.line(to: NSPoint(x: s * 0.62, y: s * 0.84))
                p.line(to: NSPoint(x: s * 0.62, y: s * 0.74))
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.74))
                p.line(to: NSPoint(x: s * 0.30, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.70, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.74))
                p.move(to: NSPoint(x: s * 0.43, y: s * 0.58))
                p.line(to: NSPoint(x: s * 0.43, y: s * 0.30))
                p.move(to: NSPoint(x: s * 0.57, y: s * 0.58))
                p.line(to: NSPoint(x: s * 0.57, y: s * 0.30))
                strokePath(p)

            case .tasks:
                let p = NSBezierPath()
                // check 1
                p.move(to: NSPoint(x: s * 0.16, y: s * 0.70))
                p.line(to: NSPoint(x: s * 0.24, y: s * 0.62))
                p.line(to: NSPoint(x: s * 0.36, y: s * 0.78))
                p.move(to: NSPoint(x: s * 0.46, y: s * 0.70))
                p.line(to: NSPoint(x: s * 0.84, y: s * 0.70))
                // check 2
                p.move(to: NSPoint(x: s * 0.16, y: s * 0.36))
                p.line(to: NSPoint(x: s * 0.24, y: s * 0.28))
                p.line(to: NSPoint(x: s * 0.36, y: s * 0.44))
                p.move(to: NSPoint(x: s * 0.46, y: s * 0.36))
                p.line(to: NSPoint(x: s * 0.84, y: s * 0.36))
                strokePath(p)

            case .bell:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.20, y: s * 0.32))
                p.line(to: NSPoint(x: s * 0.80, y: s * 0.32))
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.32))
                p.line(to: NSPoint(x: s * 0.28, y: s * 0.62))
                p.appendArc(withCenter: NSPoint(x: s * 0.50, y: s * 0.62), radius: s * 0.22, startAngle: 180, endAngle: 0, clockwise: true)
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.32))
                strokePath(p)
                let clapper = NSBezierPath()
                clapper.appendArc(withCenter: NSPoint(x: s * 0.50, y: s * 0.24), radius: s * 0.08, startAngle: 180, endAngle: 360, clockwise: false)
                strokePath(clapper)

            case .layers:
                let top = NSBezierPath()
                top.move(to: NSPoint(x: s * 0.50, y: s * 0.84))
                top.line(to: NSPoint(x: s * 0.84, y: s * 0.66))
                top.line(to: NSPoint(x: s * 0.50, y: s * 0.48))
                top.line(to: NSPoint(x: s * 0.16, y: s * 0.66))
                top.close()
                strokePath(top)
                let mid = NSBezierPath()
                mid.move(to: NSPoint(x: s * 0.16, y: s * 0.48))
                mid.line(to: NSPoint(x: s * 0.50, y: s * 0.30))
                mid.line(to: NSPoint(x: s * 0.84, y: s * 0.48))
                mid.move(to: NSPoint(x: s * 0.16, y: s * 0.32))
                mid.line(to: NSPoint(x: s * 0.50, y: s * 0.14))
                mid.line(to: NSPoint(x: s * 0.84, y: s * 0.32))
                strokePath(mid)

            case .tag:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.18, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.52, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.84, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.18, y: s * 0.48))
                p.close()
                strokePath(p)
                let hole = NSBezierPath(ovalIn: NSRect(x: s * 0.30, y: s * 0.62, width: s * 0.10, height: s * 0.10))
                hole.fill()

            case .building:
                let box = NSBezierPath(roundedRect: NSRect(x: s * 0.22, y: s * 0.14, width: s * 0.56, height: s * 0.72), xRadius: s * 0.06, yRadius: s * 0.06)
                strokePath(box)
                for row in [0.66, 0.46] as [CGFloat] {
                    for col in [0.34, 0.56] as [CGFloat] {
                        let win = NSBezierPath(rect: NSRect(x: s * col, y: s * row, width: s * 0.10, height: s * 0.10))
                        win.fill()
                    }
                }
                let door = NSBezierPath(rect: NSRect(x: s * 0.44, y: s * 0.14, width: s * 0.12, height: s * 0.18))
                strokePath(door)

            case .folder:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.14, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.86, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.86, y: s * 0.68))
                p.line(to: NSPoint(x: s * 0.48, y: s * 0.68))
                p.line(to: NSPoint(x: s * 0.40, y: s * 0.80))
                p.line(to: NSPoint(x: s * 0.14, y: s * 0.80))
                p.close()
                strokePath(p)

            case .sliders:
                let lines = NSBezierPath()
                lines.move(to: NSPoint(x: s * 0.16, y: s * 0.72))
                lines.line(to: NSPoint(x: s * 0.84, y: s * 0.72))
                lines.move(to: NSPoint(x: s * 0.16, y: s * 0.50))
                lines.line(to: NSPoint(x: s * 0.84, y: s * 0.50))
                lines.move(to: NSPoint(x: s * 0.16, y: s * 0.28))
                lines.line(to: NSPoint(x: s * 0.84, y: s * 0.28))
                strokePath(lines)
                for (x, y) in [(0.36, 0.72), (0.64, 0.50), (0.42, 0.28)] as [(CGFloat, CGFloat)] {
                    let knob = NSBezierPath(ovalIn: NSRect(x: s * x - s * 0.08, y: s * y - s * 0.08, width: s * 0.16, height: s * 0.16))
                    knob.fill()
                }

            case .check:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.20, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.42, y: s * 0.28))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.72))
                strokePath(p)

            case .checkCircle:
                let c = NSBezierPath(ovalIn: NSRect(x: s * 0.14, y: s * 0.14, width: s * 0.72, height: s * 0.72))
                strokePath(c)
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.32, y: s * 0.50))
                p.line(to: NSPoint(x: s * 0.46, y: s * 0.36))
                p.line(to: NSPoint(x: s * 0.70, y: s * 0.64))
                strokePath(p)

            case .minusCircle:
                strokePath(NSBezierPath(ovalIn: NSRect(x: s * 0.10, y: s * 0.10, width: s * 0.80, height: s * 0.80)))
                let bar = NSBezierPath()
                bar.move(to: NSPoint(x: s * 0.33, y: s * 0.50))
                bar.line(to: NSPoint(x: s * 0.67, y: s * 0.50))
                strokePath(bar)

            case .rotateRight:
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: s * 0.50, y: s * 0.48), radius: s * 0.30, startAngle: 90, endAngle: 350, clockwise: false)
                strokePath(arc)
                let head = NSBezierPath()
                head.move(to: NSPoint(x: s * 0.50, y: s * 0.86))
                head.line(to: NSPoint(x: s * 0.66, y: s * 0.76))
                head.line(to: NSPoint(x: s * 0.50, y: s * 0.66))
                strokePath(head)

            case .merge:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.26, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.26, y: s * 0.52))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.34))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.16))
                p.move(to: NSPoint(x: s * 0.74, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.74, y: s * 0.52))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.34))
                strokePath(p)

            case .link:
                let p1 = NSBezierPath(roundedRect: NSRect(x: s * 0.14, y: s * 0.38, width: s * 0.42, height: s * 0.24), xRadius: s * 0.12, yRadius: s * 0.12)
                let p2 = NSBezierPath(roundedRect: NSRect(x: s * 0.44, y: s * 0.38, width: s * 0.42, height: s * 0.24), xRadius: s * 0.12, yRadius: s * 0.12)
                strokePath(p1)
                strokePath(p2)

            case .print:
                let body = NSBezierPath(roundedRect: NSRect(x: s * 0.16, y: s * 0.34, width: s * 0.68, height: s * 0.32), xRadius: s * 0.08, yRadius: s * 0.08)
                strokePath(body)
                let topPaper = NSBezierPath(rect: NSRect(x: s * 0.30, y: s * 0.66, width: s * 0.40, height: s * 0.18))
                let botPaper = NSBezierPath(rect: NSRect(x: s * 0.30, y: s * 0.16, width: s * 0.40, height: s * 0.26))
                strokePath(topPaper)
                strokePath(botPaper)

            case .edit:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.20, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.38, y: s * 0.24))
                p.line(to: NSPoint(x: s * 0.80, y: s * 0.66))
                p.line(to: NSPoint(x: s * 0.66, y: s * 0.80))
                p.line(to: NSPoint(x: s * 0.24, y: s * 0.38))
                p.close()
                strokePath(p)

            case .save:
                let box = NSBezierPath(roundedRect: NSRect(x: s * 0.18, y: s * 0.16, width: s * 0.64, height: s * 0.68), xRadius: s * 0.08, yRadius: s * 0.08)
                strokePath(box)
                let topSlot = NSBezierPath(rect: NSRect(x: s * 0.32, y: s * 0.60, width: s * 0.32, height: s * 0.24))
                let botLabel = NSBezierPath(rect: NSRect(x: s * 0.30, y: s * 0.16, width: s * 0.40, height: s * 0.28))
                strokePath(topSlot)
                strokePath(botLabel)

            case .clock:
                let c = NSBezierPath(ovalIn: NSRect(x: s * 0.14, y: s * 0.14, width: s * 0.72, height: s * 0.72))
                strokePath(c)
                let hands = NSBezierPath()
                hands.move(to: NSPoint(x: s * 0.50, y: s * 0.70))
                hands.line(to: NSPoint(x: s * 0.50, y: s * 0.50))
                hands.line(to: NSPoint(x: s * 0.66, y: s * 0.42))
                strokePath(hands)

            case .restore:
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: s * 0.52, y: s * 0.50), radius: s * 0.30, startAngle: 140, endAngle: 430, clockwise: false)
                strokePath(arc)
                let head = NSBezierPath()
                head.move(to: NSPoint(x: s * 0.18, y: s * 0.72))
                head.line(to: NSPoint(x: s * 0.26, y: s * 0.54))
                head.line(to: NSPoint(x: s * 0.44, y: s * 0.62))
                strokePath(head)

            case .filter:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.16, y: s * 0.78))
                p.line(to: NSPoint(x: s * 0.84, y: s * 0.78))
                p.line(to: NSPoint(x: s * 0.58, y: s * 0.48))
                p.line(to: NSPoint(x: s * 0.58, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.42, y: s * 0.28))
                p.line(to: NSPoint(x: s * 0.42, y: s * 0.48))
                p.close()
                strokePath(p)

            case .eye:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.12, y: s * 0.50))
                p.curve(to: NSPoint(x: s * 0.88, y: s * 0.50), controlPoint1: NSPoint(x: s * 0.32, y: s * 0.80), controlPoint2: NSPoint(x: s * 0.68, y: s * 0.80))
                p.curve(to: NSPoint(x: s * 0.12, y: s * 0.50), controlPoint1: NSPoint(x: s * 0.68, y: s * 0.20), controlPoint2: NSPoint(x: s * 0.32, y: s * 0.20))
                strokePath(p)
                let pupil = NSBezierPath(ovalIn: NSRect(x: s * 0.40, y: s * 0.40, width: s * 0.20, height: s * 0.20))
                strokePath(pupil)

            case .copy:
                let back = NSBezierPath(roundedRect: NSRect(x: s * 0.32, y: s * 0.30, width: s * 0.50, height: s * 0.54), xRadius: s * 0.08, yRadius: s * 0.08)
                strokePath(back)
                let front = NSBezierPath()
                front.move(to: NSPoint(x: s * 0.20, y: s * 0.68))
                front.line(to: NSPoint(x: s * 0.20, y: s * 0.18))
                front.line(to: NSPoint(x: s * 0.66, y: s * 0.18))
                strokePath(front)

            case .more:
                for x in [0.24, 0.50, 0.76] as [CGFloat] {
                    let d = NSBezierPath(ovalIn: NSRect(x: s * x - s * 0.07, y: s * 0.43, width: s * 0.14, height: s * 0.14))
                    d.fill()
                }

            case .settings:
                let center = NSPoint(x: s * 0.5, y: s * 0.5)
                func ring(_ radius: CGFloat) -> NSBezierPath {
                    return NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                }
                strokePath(ring(s * 0.28))
                strokePath(ring(s * 0.10))
                let teeth = NSBezierPath()
                for i in 0..<8 {
                    let angle = CGFloat(i) * .pi / 4
                    teeth.move(to: NSPoint(x: center.x + cos(angle) * s * 0.32, y: center.y + sin(angle) * s * 0.32))
                    teeth.line(to: NSPoint(x: center.x + cos(angle) * s * 0.42, y: center.y + sin(angle) * s * 0.42))
                }
                teeth.lineWidth = s * 0.14
                teeth.stroke()

            case .person:
                strokePath(NSBezierPath(ovalIn: NSRect(x: s * 0.34, y: s * 0.52, width: s * 0.32, height: s * 0.32)))
                let shoulders = NSBezierPath()
                shoulders.move(to: NSPoint(x: s * 0.18, y: s * 0.14))
                shoulders.curve(
                    to: NSPoint(x: s * 0.82, y: s * 0.14),
                    controlPoint1: NSPoint(x: s * 0.22, y: s * 0.48),
                    controlPoint2: NSPoint(x: s * 0.78, y: s * 0.48)
                )
                strokePath(shoulders)

            case .mail:
                strokePath(NSBezierPath(
                    roundedRect: NSRect(x: s * 0.12, y: s * 0.22, width: s * 0.76, height: s * 0.56),
                    xRadius: s * 0.08, yRadius: s * 0.08
                ))
                let flap = NSBezierPath()
                flap.move(to: NSPoint(x: s * 0.16, y: s * 0.70))
                flap.line(to: NSPoint(x: s * 0.50, y: s * 0.44))
                flap.line(to: NSPoint(x: s * 0.84, y: s * 0.70))
                strokePath(flap)

            case .openExternal:
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: s * 0.22, y: s * 0.22))
                arrow.line(to: NSPoint(x: s * 0.78, y: s * 0.78))
                arrow.move(to: NSPoint(x: s * 0.36, y: s * 0.78))
                arrow.line(to: NSPoint(x: s * 0.78, y: s * 0.78))
                arrow.line(to: NSPoint(x: s * 0.78, y: s * 0.36))
                strokePath(arrow)

            case .pages:
                let left = NSBezierPath(roundedRect: NSRect(x: s * 0.14, y: s * 0.20, width: s * 0.32, height: s * 0.60), xRadius: s * 0.06, yRadius: s * 0.06)
                let right = NSBezierPath(roundedRect: NSRect(x: s * 0.54, y: s * 0.20, width: s * 0.32, height: s * 0.60), xRadius: s * 0.06, yRadius: s * 0.06)
                strokePath(left)
                strokePath(right)

            case .cursor:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.24, y: s * 0.84))
                p.line(to: NSPoint(x: s * 0.24, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.44, y: s * 0.38))
                p.line(to: NSPoint(x: s * 0.58, y: s * 0.16))
                p.line(to: NSPoint(x: s * 0.68, y: s * 0.22))
                p.line(to: NSPoint(x: s * 0.54, y: s * 0.44))
                p.line(to: NSPoint(x: s * 0.78, y: s * 0.44))
                p.close()
                strokePath(p)

            case .textTool:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.20, y: s * 0.78))
                p.line(to: NSPoint(x: s * 0.80, y: s * 0.78))
                p.move(to: NSPoint(x: s * 0.50, y: s * 0.78))
                p.line(to: NSPoint(x: s * 0.50, y: s * 0.20))
                p.move(to: NSPoint(x: s * 0.36, y: s * 0.20))
                p.line(to: NSPoint(x: s * 0.64, y: s * 0.20))
                strokePath(p)

            case .highlighter:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.24, y: s * 0.30))
                p.line(to: NSPoint(x: s * 0.62, y: s * 0.82))
                p.line(to: NSPoint(x: s * 0.82, y: s * 0.66))
                p.line(to: NSPoint(x: s * 0.44, y: s * 0.18))
                p.close()
                strokePath(p)
                let tip = NSBezierPath()
                tip.move(to: NSPoint(x: s * 0.16, y: s * 0.16))
                tip.line(to: NSPoint(x: s * 0.44, y: s * 0.18))
                tip.move(to: NSPoint(x: s * 0.24, y: s * 0.30))
                tip.line(to: NSPoint(x: s * 0.16, y: s * 0.16))
                strokePath(tip)

            case .underline:
                let u = NSBezierPath()
                u.move(to: NSPoint(x: s * 0.26, y: s * 0.80))
                u.line(to: NSPoint(x: s * 0.26, y: s * 0.48))
                u.appendArc(withCenter: NSPoint(x: s * 0.50, y: s * 0.48), radius: s * 0.24, startAngle: 180, endAngle: 360, clockwise: false)
                u.line(to: NSPoint(x: s * 0.74, y: s * 0.80))
                strokePath(u)
                let bar = NSBezierPath()
                bar.move(to: NSPoint(x: s * 0.20, y: s * 0.16))
                bar.line(to: NSPoint(x: s * 0.80, y: s * 0.16))
                strokePath(bar)

            case .pen:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.16, y: s * 0.28))
                p.curve(
                    to: NSPoint(x: s * 0.50, y: s * 0.54),
                    controlPoint1: NSPoint(x: s * 0.26, y: s * 0.70),
                    controlPoint2: NSPoint(x: s * 0.40, y: s * 0.20)
                )
                p.curve(
                    to: NSPoint(x: s * 0.84, y: s * 0.72),
                    controlPoint1: NSPoint(x: s * 0.62, y: s * 0.84),
                    controlPoint2: NSPoint(x: s * 0.74, y: s * 0.34)
                )
                strokePath(p)

            case .rectangle:
                let box = NSBezierPath(
                    roundedRect: NSRect(x: s * 0.16, y: s * 0.24, width: s * 0.68, height: s * 0.52),
                    xRadius: s * 0.08,
                    yRadius: s * 0.08
                )
                strokePath(box)

            case .scissors:
                let r1 = NSBezierPath(ovalIn: NSRect(x: s * 0.14, y: s * 0.56, width: s * 0.24, height: s * 0.24))
                let r2 = NSBezierPath(ovalIn: NSRect(x: s * 0.14, y: s * 0.20, width: s * 0.24, height: s * 0.24))
                strokePath(r1)
                strokePath(r2)
                let blades = NSBezierPath()
                blades.move(to: NSPoint(x: s * 0.34, y: s * 0.62))
                blades.line(to: NSPoint(x: s * 0.84, y: s * 0.26))
                blades.move(to: NSPoint(x: s * 0.34, y: s * 0.38))
                blades.line(to: NSPoint(x: s * 0.84, y: s * 0.74))
                strokePath(blades)

            case .undo:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.20, y: s * 0.60))
                p.line(to: NSPoint(x: s * 0.60, y: s * 0.60))
                p.appendArc(withCenter: NSPoint(x: s * 0.60, y: s * 0.42), radius: s * 0.18, startAngle: 90, endAngle: -90, clockwise: true)
                p.line(to: NSPoint(x: s * 0.36, y: s * 0.24))
                strokePath(p)
                let head = NSBezierPath()
                head.move(to: NSPoint(x: s * 0.36, y: s * 0.76))
                head.line(to: NSPoint(x: s * 0.20, y: s * 0.60))
                head.line(to: NSPoint(x: s * 0.36, y: s * 0.44))
                strokePath(head)

            case .redo:
                let p = NSBezierPath()
                p.move(to: NSPoint(x: s * 0.80, y: s * 0.60))
                p.line(to: NSPoint(x: s * 0.40, y: s * 0.60))
                p.appendArc(withCenter: NSPoint(x: s * 0.40, y: s * 0.42), radius: s * 0.18, startAngle: 90, endAngle: 270, clockwise: false)
                p.line(to: NSPoint(x: s * 0.64, y: s * 0.24))
                strokePath(p)
                let head = NSBezierPath()
                head.move(to: NSPoint(x: s * 0.64, y: s * 0.76))
                head.line(to: NSPoint(x: s * 0.80, y: s * 0.60))
                head.line(to: NSPoint(x: s * 0.64, y: s * 0.44))
                strokePath(head)
            }
            return true
        }
        image.isTemplate = template
        return image
    }
}
