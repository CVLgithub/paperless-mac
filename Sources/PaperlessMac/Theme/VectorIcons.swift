import AppKit
import PaperlessCore

/// Catalina-compatible (macOS 10.15+) vector icons, drawn as thin lines on a square of 16 units (G6).
/// Avoids macOS 11+ SF Symbols (`NSImage(systemSymbolName:)`) so the app renders cleanly on 10.15.
enum VectorIcons {
    enum Name: CaseIterable {
        case document
        case inbox
        case files
        case bookmark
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
        case phone
        case pin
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
        // Figures on the dashboard
        case characters
        case barcode
        // Sidebar: all of the same weight, as large as the eye sees them, with a filled form for the open page
        case navHome
        case navInbox
        case navDocuments
        case navCalendar
        case navEvents
        case navProblems
        case navFavorite
        case navTasks
        case navTrash
        case navMasterData
        case navDocumentType
        case navSettings
        case navToggle
    }

    private struct CacheKey: Hashable {
        let name: Name
        let size: CGFloat
        let template: Bool
        let stroke: CGFloat
        let isActive: Bool
    }

    private static var cache: [CacheKey: NSImage] = [:]

    /// The same icon is always the same image object; callers must not change it.
    /// - Parameters:
    ///   - stroke: Width of the lines, if it is not the usual one.
    ///   - isActive: The filled form, if the icon has one.
    static func icon(
        _ name: Name, size: CGFloat = 16, template: Bool = true, stroke: CGFloat? = nil, isActive: Bool = false
    ) -> NSImage {
        let key = CacheKey(
            name: name, size: size, template: template, stroke: stroke ?? lineWidth(for: size), isActive: isActive
        )
        guard Thread.isMainThread else { return draw(key) }
        if let known = cache[key] { return known }
        let image = draw(key)
        cache[key] = image
        return image
    }

    /// 1.1 pt at 16 pt and below; large icons keep the proportions of the small ones.
    static func lineWidth(for size: CGFloat) -> CGFloat { max(1.1, size * 1.1 / 16) }

    private struct Paths {
        var body: CGPath?
        var lines: CGPath?
        var dots: CGPath?
        var cuts: CGPath?
        var holes: CGPath?
    }

    private static func draw(_ key: CacheKey) -> NSImage {
        let size = key.size, lineWidth = key.stroke
        let drawing = (key.isActive ? activeDrawing(of: key.name) : nil) ?? self.drawing(of: key.name)
        let body = drawing.body.flatMap { IconOutline($0) }
        let lines = drawing.lines.flatMap { IconOutline($0) }
        let dots = drawing.dots.flatMap { IconOutline($0) }
        let cuts = drawing.cuts.flatMap { IconOutline($0) }
        let holes = drawing.holes.flatMap { IconOutline($0) }
        func paths(scale: CGFloat) -> Paths {
            func path(_ outline: IconOutline?) -> CGPath? { outline?.path(size: size, scale: scale, lineWidth: lineWidth) }
            return Paths(body: path(body), lines: path(lines), dots: path(dots), cuts: path(cuts), holes: path(holes))
        }
        // Icons are drawn again for every row that scrolls into view, so the displays' paths are ready.
        var ready: [CGFloat: Paths] = [:]
        for scale in Set(NSScreen.screens.map { $0.backingScaleFactor }) { ready[scale] = paths(scale: scale) }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { [ready] _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let device = context.userSpaceToDeviceSpaceTransform
            let scale = max(1, hypot(device.a, device.b))
            let shapes = ready[scale] ?? paths(scale: scale)
            // The outlines start at the top left.
            context.translateBy(x: 0, y: size)
            context.scaleBy(x: 1, y: -1)
            context.setStrokeColor(NSColor.labelColor.cgColor)
            context.setFillColor(NSColor.labelColor.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // What is cut out must not reach what lies below the icon.
            let hasCuts = shapes.cuts != nil || shapes.holes != nil
            if hasCuts { context.beginTransparencyLayer(auxiliaryInfo: nil) }
            if let body = shapes.body {
                context.addPath(body)
                context.drawPath(using: .fillStroke)
            }
            if let lines = shapes.lines {
                context.addPath(lines)
                context.strokePath()
            }
            if let dots = shapes.dots {
                context.addPath(dots)
                context.fillPath()
            }
            if hasCuts {
                context.setBlendMode(.clear)
                if let cuts = shapes.cuts {
                    context.addPath(cuts)
                    context.strokePath()
                }
                if let holes = shapes.holes {
                    context.addPath(holes)
                    context.fillPath()
                }
                context.endTransparencyLayer()
            }
            return true
        }
        image.isTemplate = key.template
        return image
    }

    /// For the check of the demo: outlines that cannot be read would leave a button empty.
    static var unreadableNames: [Name] {
        Name.allCases.filter { name in
            [drawing(of: name), activeDrawing(of: name)].compactMap { $0 }.contains { drawing in
                let texts = [drawing.body, drawing.lines, drawing.dots, drawing.cuts, drawing.holes].compactMap { $0 }
                return texts.isEmpty || texts.contains { IconOutline($0) == nil }
            }
        }
    }

    /// Outlines as described in `IconOutline`. `lines` are stroked, `dots` filled and the `body` both, so that
    /// it is as large as the outline alone. `cuts` are lines and `holes` dots taken out of all this again.
    private struct Drawing {
        var body: String?
        var lines: String?
        var dots: String?
        var cuts: String?
        var holes: String?
    }

    /// Forms for the page that is open.
    private static func activeDrawing(of name: Name) -> Drawing? {
        switch name {
        case .navHome:
            return Drawing(body: "R1.5 M2.5 6.75 L8 2 L13.5 6.75 V13.75 H2.5 Z", cuts: "R0.75 M6.25 14.75 V10 H9.75 V14.75")
        case .navInbox:
            return Drawing(
                body: "R2 M2.25 2.5 H13.75 V13.5 H2.25 Z", cuts: "R1 M1 9 H5.25 L6.5 11 H9.5 L10.75 9 H15"
            )
        case .navDocuments:
            return Drawing(
                body: "R1.5 M2.25 4.75 H10.25 V14 H2.25 Z", lines: "R1.75 M5.25 2 H13.25 V11.25",
                cuts: "M4.75 8 H7.75 M4.75 10.75 H7.75"
            )
        case .navCalendar:
            return Drawing(
                body: "R2 M2.25 3.25 H13.75 V13.75 H2.25 Z", lines: "M5.25 1.75 V3.25 M10.75 1.75 V3.25",
                cuts: "M1 6.75 H15", holes: "O10.5 10.25 1.15"
            )
        case .navEvents:
            return Drawing(body: "O8 8 6", cuts: "M8 4.5 V8 L10.5 9.5")
        case .navProblems:
            return Drawing(body: "R1.75 M8 1.75 L14.5 13.5 H1.5 Z", cuts: "M8 6 V9", holes: "O8 11.25 0.85")
        case .navFavorite:
            return Drawing(body: "R1.75 M3.75 2.25 H12.25 R0.5 V13.75 L8 10.75 L3.75 13.75 R1.75 Z")
        case .navTasks:
            return Drawing(body: "R2.5 M2.25 2.25 H13.75 V13.75 H2.25 Z", cuts: "R0 M5.25 8.25 L7.25 10.25 L10.75 5.75")
        case .navTrash:
            return Drawing(
                body: "M3.5 4.25 R1.75 L4.25 14 H11.75 R0 L12.5 4.25 Z",
                lines: "M2.25 4.25 H13.75 R1 M5.75 4.25 V2 H10.25 V4.25", cuts: "M6.75 7.25 V11 M9.25 7.25 V11"
            )
        case .navMasterData:
            return Drawing(body: "R1.5 M2.25 2.25 H7.5 L13.9 8.65 L8.65 13.9 L2.25 7.5 Z", holes: "O5.4 5.4 1.1")
        case .navDocumentType:
            return Drawing(
                body: "R1.5 M3.25 2 R0.75 H9.25 L12.75 5.5 R1.5 V14 H3.25 Z", cuts: "M5.75 8 H10.25 M5.75 11 H8.75"
            )
        case .navSettings:
            return Drawing(body: "O10.25 5 2 O5.75 11 2", lines: "M1.75 5 H8.25 M12.25 5 H14.25 M1.75 11 H3.75 M7.75 11 H14.25")
        case .navToggle:
            return Drawing(body: "R2.25 M1.75 2.75 R0 H6 V13.25 R2.25 H1.75 Z", lines: "R2.25 M1.75 2.75 H14.25 V13.25 H1.75 Z")
        default:
            return nil
        }
    }

    private static func drawing(of name: Name) -> Drawing {
        switch name {
        case .document:
            return Drawing(
                lines: "R1 M9.5 1.5 H3.5 V14.5 H12.5 V4.5 Z M9.5 1.5 V4.5 H12.5 M5.5 7.5 H10.5 M5.5 9.5 H10.5 M5.5 11.5 "
                + "H8.5")
        case .inbox:
            return Drawing(
                lines: "R1 M1.5 8.5 L4 3.5 H12 L14.5 8.5 V12.5 H1.5 Z M1.5 8.5 H5.5 C5.5 10 6.5 10.75 8 10.75 C9.5 10.75 "
                + "10.5 10 10.5 8.5 H14.5")
        case .files:
            return Drawing(lines: "R1.5 M2.5 3.5 H10.5 V14.5 H2.5 Z M4.75 1.5 H13.5 V12.25")
        case .bookmark:
            return Drawing(lines: "R1.5 M3.5 1.5 H12.5 R0 V14.5 L8 11.5 L3.5 14.5 R1.5 Z")
        case .chevronRight:
            return Drawing(lines: "M5.5 3 L10.5 8 L5.5 13")
        case .chevronLeft:
            return Drawing(lines: "M10.5 3 L5.5 8 L10.5 13")
        case .chevronDown:
            return Drawing(lines: "M3 5.5 L8 10.5 L13 5.5")
        case .chevronUp:
            return Drawing(lines: "M3 10.5 L8 5.5 L13 10.5")
        case .chevronUpDown:
            return Drawing(lines: "M4 6 L8 2 L12 6 M4 10 L8 14 L12 10")
        case .grid:
            return Drawing(
                lines: "R1 M1.5 1.5 H6.5 V6.5 H1.5 Z M9.5 1.5 H14.5 V6.5 H9.5 Z M1.5 9.5 H6.5 V14.5 H1.5 Z M9.5 9.5 "
                + "H14.5 V14.5 H9.5 Z")
        case .list, .listBullet:
            return Drawing(lines: "M5.5 4 H14.5 M5.5 8 H14.5 M5.5 12 H14.5", dots: "O2.5 4 0.9 O2.5 8 0.9 O2.5 12 0.9")
        case .refresh:
            return Drawing(lines: "A8 8.5 5 -25 270", dots: "M8 0.9 L11 3.5 L8 6.1 Z")
        case .search:
            return Drawing(lines: "O6.5 6.5 5 M10.1 10.1 L14.5 14.5")
        case .arrowUp:
            return Drawing(lines: "M8 13.5 V2.5 M3.75 6.75 L8 2.5 L12.25 6.75")
        case .arrowDown:
            return Drawing(lines: "M8 2.5 V13.5 M3.75 9.25 L8 13.5 L12.25 9.25")
        case .inspector:
            return Drawing(lines: "R2 M1.5 2.5 H14.5 V13.5 H1.5 Z M10.5 2.5 V13.5")
        case .exportFile:
            return Drawing(lines: "M8 1.75 V10.5 M4.75 7.25 L8 10.5 L11.25 7.25 R1.5 M1.5 10.5 V13.5 H14.5 V10.5")
        case .dragFile:
            return Drawing(lines: "R1.5 M6.5 3.5 H1.5 V14.5 H12.5 V9.5 R0 M7.5 8.5 L14.5 1.5 M9.5 1.5 H14.5 V6.5")
        case .plus:
            return Drawing(lines: "M8 3 V13 M3 8 H13")
        case .minus:
            return Drawing(lines: "M3 8 H13")
        case .fitPage:
            return Drawing(lines: "R1 M1.5 5.5 V1.5 H5.5 M10.5 1.5 H14.5 V5.5 M14.5 10.5 V14.5 H10.5 M5.5 14.5 H1.5 V10.5")
        case .server:
            return Drawing(
                lines: "R1.5 M1.5 2.5 H14.5 V6.5 H1.5 Z M1.5 9.5 H14.5 V13.5 H1.5 Z",
                dots: "O4 4.5 0.7 O4 11.5 0.7"
            )
        case .demo, .sparkle:
            return Drawing(
                lines: "M8 1.5 C8.6 5.2 10.8 7.4 14.5 8 C10.8 8.6 8.6 10.8 8 14.5 C7.4 10.8 5.2 8.6 1.5 8 C5.2 7.4 7.4 "
                + "5.2 8 1.5 Z")
        case .lock:
            return Drawing(
                lines: "R1.5 M3.5 7.5 H12.5 V14.5 H3.5 Z M5.5 7.5 V4.5 C5.5 2.75 6.5 1.5 8 1.5 C9.5 1.5 10.5 2.75 10.5 "
                + "4.5 V7.5")
        case .close:
            return Drawing(lines: "M3.5 3.5 L12.5 12.5 M12.5 3.5 L3.5 12.5")
        case .home:
            return Drawing(lines: "M1.5 8 L8 1.5 L14.5 8 R1 M3.5 6.25 V13.5 H12.5 V6.25")
        case .calendar:
            return Drawing(
                lines: "R1.5 M1.5 2.5 H14.5 V14.5 H1.5 Z M1.5 5.5 H14.5 M4.5 1 V3.5 M11.5 1 V3.5",
                dots: "O4.5 8.5 0.8 O8 8.5 0.8 O11.5 8.5 0.8 O4.5 11.5 0.8 O8 11.5 0.8"
            )
        case .warning:
            return Drawing(lines: "R1 M8 1.5 L14.75 13.5 H1.25 Z M8 6 V9.25", dots: "O8 11.25 0.8")
        case .info:
            return Drawing(lines: "O8 8 6.5 M8 7.5 V11.25", dots: "O8 5 0.8")
        case .upload:
            return Drawing(lines: "M8 10.5 V1.75 M4.75 5 L8 1.75 L11.25 5 R1.5 M1.5 10.5 V13.5 H14.5 V10.5")
        case .trash:
            return Drawing(
                lines: "R1 M1.75 3.5 H14.25 M5.5 3.5 V1.5 H10.5 V3.5 R1.5 M3.5 3.5 V14.5 H12.5 V3.5 M6.5 6.5 V11.5 M9.5 "
                + "6.5 V11.5")
        case .tasks:
            return Drawing(lines: "M1.5 4.25 L3 5.75 L5.75 2.5 M8.5 4.5 H14.5 M1.5 11.25 L3 12.75 L5.75 9.5 M8.5 11.5 H14.5")
        case .bell:
            return Drawing(
                lines: "M8 1 V2.5 M2.5 12.5 H13.5 M3.5 12.5 C4.2 11 4.5 9.5 4.5 6.5 C4.5 4 6 2.5 8 2.5 C10 2.5 11.5 4 "
                + "11.5 6.5 C11.5 9.5 11.8 11 12.5 12.5 M6.5 14.25 C6.8 14.85 7.3 15.1 8 15.1 C8.7 15.1 9.2 14.85 "
                + "9.5 14.25")
        case .layers:
            return Drawing(
                lines: "M8 1.75 L14.5 5 L8 8.25 L1.5 5 Z M1.5 8.25 L8 11.5 L14.5 8.25 M1.5 11.25 L8 14.5 L14.5 11.25"
            )
        case .tag:
            return Drawing(lines: "R1.5 M1.5 1.5 H7.75 L14.6 8.35 L8.35 14.6 L1.5 7.75 Z O5 5 1")
        case .folder:
            return Drawing(lines: "R1.5 M1.5 2.5 R0.75 H6.25 L8 4.5 R1.5 H14.5 V13.5 H1.5 Z")
        case .sliders:
            return Drawing(
                lines: "M1 3 H9.5 O11.5 3 2 M13.5 3 H15 M1 8 H2.5 O4.5 8 2 M6.5 8 H15 M1 13 H9.5 O11.5 13 2 M13.5 13 H15"
            )
        case .check:
            return Drawing(lines: "M2.75 8.5 L6.25 12 L13.25 4.25")
        case .checkCircle:
            return Drawing(lines: "O8 8 6.5 M5 8.25 L7.25 10.5 L11 5.75")
        case .minusCircle:
            return Drawing(lines: "O8 8 6.5 M5 8 H11")
        case .rotateRight:
            return Drawing(
                lines: "R1 M1.5 7.5 H8.5 V14.5 H1.5 Z M5.5 3.5 H9.5 C11.5 3.5 12.5 4.75 12.5 6.5 V9.5 M10 7.5 L12.5 10 "
                + "L15 7.5")
        case .merge:
            return Drawing(
                lines: "M4.5 1.75 V4.5 C4.5 7.5 8 7 8 10 V14 M11.5 1.75 V4.5 C11.5 7.5 8 7 8 10 M5.25 11.25 L8 14 L10.75 "
                + "11.25")
        case .link:
            return Drawing(lines: "R2.5 M6 4.5 H1.5 V11.5 H6 M10 4.5 H14.5 V11.5 H10 M5 8 H11")
        case .print:
            return Drawing(
                lines: "R1.5 M4.5 11.5 H1.5 V5.5 H14.5 V11.5 H11.5 R0.5 M4.5 5.5 V1.5 H11.5 V5.5 M4.5 9.5 H11.5 V14.5 "
                + "H4.5 Z")
        case .edit:
            return Drawing(lines: "R0.75 M1.9 14.1 L2.9 10.3 L11.3 1.9 L14.1 4.7 L5.7 13.1 Z M9.4 3.8 L12.2 6.6")
        case .save:
            return Drawing(
                lines: "R1.5 M1.5 1.5 H11.5 L14.5 4.5 V14.5 H1.5 Z R0.5 M4.5 1.5 V5.5 H10.5 V1.5 M4.5 14.5 V9.5 H11.5 "
                + "V14.5")
        case .clock:
            return Drawing(lines: "O8 8 6.5 M8 4.25 V8 L10.75 9.75")
        case .restore:
            return Drawing(lines: "A8 8.5 5 -90 205 M8 5.75 V8.5 L10 9.75", dots: "M8 0.9 L5 3.5 L8 6.1 Z")
        case .filter:
            return Drawing(lines: "R0.5 M1.5 2.5 H14.5 V4 L9.5 9.5 V13 L6.5 14.5 V9.5 L1.5 4 Z")
        case .eye:
            return Drawing(
                lines: "M1 8 C2.9 4.7 5.3 3 8 3 C10.7 3 13.1 4.7 15 8 C13.1 11.3 10.7 13 8 13 C5.3 13 2.9 11.3 1 8 Z O8 "
                + "8 2.25")
        case .copy:
            return Drawing(lines: "R1.5 M5.5 1.5 H14.5 V10.5 H5.5 Z M3.25 5.5 H1.5 V14.5 H10.5 V12.75")
        case .more:
            return Drawing(dots: "O3 8 1.2 O8 8 1.2 O13 8 1.2")
        case .settings:
            return Drawing(
                lines: "R0.5 M6.79 3.15 L6.97 1.48 L9.03 1.48 L9.21 3.15 L10.58 3.71 L11.88 2.66 L13.34 4.12 L12.29 5.42 "
                + "L12.85 6.79 L14.52 6.97 L14.52 9.03 L12.85 9.21 L12.29 10.58 L13.34 11.88 L11.88 13.34 L10.58 "
                + "12.29 L9.21 12.85 L9.03 14.52 L6.97 14.52 L6.79 12.85 L5.42 12.29 L4.12 13.34 L2.66 11.88 L3.71 "
                + "10.58 L3.15 9.21 L1.48 9.03 L1.48 6.97 L3.15 6.79 L3.71 5.42 L2.66 4.12 L4.12 2.66 L5.42 3.71 Z "
                + "O8 8 2.25")
        case .person:
            return Drawing(lines: "O8 4.5 3 M2.5 14.5 C2.5 11.25 4.75 9.75 8 9.75 C11.25 9.75 13.5 11.25 13.5 14.5 Z")
        case .mail:
            return Drawing(lines: "R1.5 M1.5 3.5 H14.5 V12.5 H1.5 Z M2 4.5 L8 8.75 L14 4.5")
        case .openExternal:
            return Drawing(lines: "M3.5 12.5 L12.5 3.5 M5.5 3.5 H12.5 V10.5")
        case .pages:
            return Drawing(lines: "R1 M1.5 2.5 H6.5 V13.5 H1.5 Z M9.5 2.5 H14.5 V13.5 H9.5 Z")
        case .cursor:
            return Drawing(lines: "R0.5 M3.5 1.5 V12.75 L6.4 10.1 L8.4 14.5 L10.5 13.55 L8.55 9.25 H12.5 Z")
        case .textTool:
            return Drawing(lines: "M2.5 4.5 V2.5 H13.5 V4.5 M8 2.5 V13.5 M6 13.5 H10")
        case .highlighter:
            return Drawing(
                lines: "R0.75 M5.5 7.75 L10.5 1.75 L14.25 4.85 L9.25 10.85 Z M5.5 7.75 L4.6 10.6 L6.5 12.2 L9.25 10.85 "
                + "M4.6 10.6 L2.5 12.5 H6 M1.5 14.5 H14.5")
        case .underline:
            return Drawing(lines: "M4.5 1.75 V7 C4.5 9.5 6 11 8 11 C10 11 11.5 9.5 11.5 7 V1.75 M2.5 13.5 H13.5")
        case .pen:
            return Drawing(lines: "M1.5 11.5 C3.5 4.5 6.5 3 7 6.75 C7.5 10.5 8 12.5 10 10 C11.5 8 12.5 5 14.5 4.5")
        case .rectangle:
            return Drawing(lines: "R1 M1.5 3.5 H14.5 V12.5 H1.5 Z")
        case .scissors:
            return Drawing(lines: "O4 4 2 O4 12 2 M5.6 5.2 L14 12 M5.6 10.8 L14 4")
        case .undo:
            return Drawing(lines: "M5.5 2.5 L2 6 L5.5 9.5 M2 6 H10 C12.4 6 14 7.6 14 9.75 C14 11.9 12.4 13.5 10 13.5 H5.5")
        case .redo:
            return Drawing(lines: "M10.5 2.5 L14 6 L10.5 9.5 M14 6 H6 C3.6 6 2 7.6 2 9.75 C2 11.9 3.6 13.5 6 13.5 H10.5")
        case .navHome:
            return Drawing(lines: "R1.5 M2.5 6.75 L8 2 L13.5 6.75 V13.75 H2.5 Z R0.75 M6.25 13.75 V9.75 H9.75 V13.75")
        case .navInbox:
            return Drawing(lines: "R2 M2.25 2.5 H13.75 V13.5 H2.25 Z R1 M2.25 9 H5.25 L6.5 11 H9.5 L10.75 9 H13.75")
        case .navDocuments:
            return Drawing(
                lines: "R1.5 M2.25 4.75 H10.25 V14 H2.25 Z R1.75 M5.25 2 H13.25 V11.25 M4.75 8 H7.75 M4.75 10.75 H7.75"
            )
        case .navCalendar:
            return Drawing(
                lines: "R2 M2.25 3.25 H13.75 V13.75 H2.25 Z M2.25 6.75 H13.75 M5.25 1.75 V4.25 M10.75 1.75 V4.25",
                dots: "O10.5 10.25 1.15"
            )
        case .navEvents:
            return Drawing(lines: "O8 8 6 M8 4.5 V8 L10.5 9.5")
        case .navProblems:
            return Drawing(lines: "R1.75 M8 1.75 L14.5 13.5 H1.5 Z M8 6 V9", dots: "O8 11.25 0.85")
        case .navFavorite:
            return Drawing(lines: "R1.75 M3.75 2.25 H12.25 R0.5 V13.75 L8 10.75 L3.75 13.75 R1.75 Z")
        case .navTasks:
            return Drawing(lines: "R2.5 M2.25 2.25 H13.75 V13.75 H2.25 Z R0 M5.25 8.25 L7.25 10.25 L10.75 5.75")
        case .navTrash:
            return Drawing(
                lines: "M2.25 4.25 H13.75 R1 M5.75 4.25 V2 H10.25 V4.25 R1.75 M3.5 4.25 L4.25 14 H11.75 L12.5 4.25 "
                + "M6.75 7.25 V11 M9.25 7.25 V11")
        case .navMasterData:
            return Drawing(lines: "R1.5 M2.25 2.25 H7.5 L13.9 8.65 L8.65 13.9 L2.25 7.5 Z", dots: "O5.4 5.4 1.1")
        case .navDocumentType:
            return Drawing(
                lines: "R1.5 M3.25 2 R0.75 H9.25 L12.75 5.5 R1.5 V14 H3.25 Z M5.75 8 H10.25 M5.75 11 H8.75"
            )
        case .navSettings:
            return Drawing(
                lines: "O10.25 5 2 O5.75 11 2 M1.75 5 H8.25 M12.25 5 H14.25 M1.75 11 H3.75 M7.75 11 H14.25"
            )
        case .navToggle:
            return Drawing(lines: "R2.25 M1.75 2.75 H14.25 V13.25 H1.75 Z M6 2.75 V13.25")
        case .characters:
            return Drawing(lines: "M1.5 2.5 H7.5 M10.5 2.5 H14.5 M1.5 6 H4.5 M7.5 6 H14.5 M1.5 9.5 H10.5 M1.5 13 H7.5")
        case .phone:
            return Drawing(lines: "R2 M4.5 1.5 H11.5 V14.5 H4.5 Z M7 12.25 H9")
        case .pin:
            return Drawing(lines: "M5 2.5 H11 M6 2.5 L5.25 7.5 L3.25 9.5 H12.75 L10.75 7.5 L10 2.5 M8 9.5 V14.5")
        case .barcode:
            return Drawing(
                lines: "M1.5 4.5 V1.5 H4.5 M11.5 1.5 H14.5 V4.5 M14.5 11.5 V14.5 H11.5 M4.5 14.5 H1.5 V11.5 M4.5 4.5 "
                + "V11.5 M6.5 4.5 V11.5 M9.5 4.5 V11.5 M11.5 4.5 V11.5")
        }
    }
}
