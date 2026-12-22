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
    }

    static func icon(_ name: Name, size: CGFloat = 15, template: Bool = true) -> NSImage {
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

            case .list:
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

            case .demo:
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
            }
            return true
        }
        image.isTemplate = template
        return image
    }
}
