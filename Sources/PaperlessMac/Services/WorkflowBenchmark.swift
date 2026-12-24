import AppKit
import PDFKit
import PaperlessCore

/// Headless measurement of what `BenchmarkRunner` leaves out (`--benchmark-editor <result.json>`):
/// the PDF editor with an invented file of 300 pages and the study page "Probleme" with 100 cards
/// against an invented server on this computer. The result has the same form, so
/// `scripts/benchmark_report.py` compares two versions.
final class WorkflowBenchmark: NSObject {
    private struct Sample { let wall: Double; let cpu: Double }

    private static let pageCount = 300
    private static let problemCount = 100
    private let outputURL: URL
    private var metrics: [String: [String: Double]] = [:]
    private var values: [String: Double] = [:]
    private var checks: [String: Bool] = [:]
    private var windows: [NSWindow] = []
    private var mainControllers: [MainWindowController] = []

    init(outputURL: URL) {
        self.outputURL = outputURL
        super.init()
    }

    /// From a timer, not from a GCD block: only then nested run loops also drain the main queue.
    func start() {
        perform(#selector(run), with: nil, afterDelay: 0)
    }

    @objc private func run() {
        measureDocuments()
        measureStudyPages()
        exit(write() ? 0 : 1)
    }

    private func makeState() -> AppState {
        AppState(
            preferences: AppPreferences(defaults: UserDefaults(suiteName: "de.cvl.paperless-mac.benchmark") ?? .standard),
            tokenStore: NoTokenStore()
        )
    }

    // MARK: - PDF editor

    private func measureDocuments() {
        let state = makeState()
        let main = MainWindowController(state: state)
        mainControllers.append(main)
        main.window?.setContentSize(NSSize(width: 1320, height: 840))
        main.window?.orderFrontRegardless()
        windows = [main.window].compactMap { $0 }
        state.displayMode = .grid
        state.activateDemoMode()
        pump(seconds: 2)
        measureHover(in: main.window)

        let document = PaperlessDocument(
            id: 990_001, title: "Erfundenes Skript mit \(Self.pageCount) Seiten", checksum: "editor-\(UUID().uuidString)",
            pageCount: Self.pageCount
        )
        DemoPDFGenerator.shared.setCustomPDFData(Self.makePDF(pages: Self.pageCount), forDocumentID: document.id)
        pump(seconds: 0.5)

        weak var released: PreviewWindowController?
        // Without pools of its own the measurement itself would hold on to the window and its pages.
        autoreleasepool {
            let editor = PreviewWindowManager.shared.open(document: document, state: state)
            released = editor
            waitUntil(timeout: 20) { editor.isEditButtonEnabled }
            checks["document_opened"] = editor.editorPageCount == Self.pageCount
            guard let window = editor.window else { return }
            windows.append(window)
            pump(seconds: 1.5)
            values["memory_reading_mb"] = Self.memoryFootprintMB()
            autoreleasepool { measureSearch(editor, in: window) }
            autoreleasepool { measureEditing(editor, in: window) }
            values["memory_after_editing_mb"] = Self.memoryFootprintMB()
            window.close()
            windows.removeAll { $0 === window }
        }

        // Nothing may hold on to a closed window.
        pump(seconds: 1.5)
        checks["window_released"] = released == nil
        values["memory_after_close_mb"] = Self.memoryFootprintMB()
        main.window?.orderOut(nil)
        windows = []
    }

    /// The part of scrolling that looks for the mouse, without moving anything.
    private func measureHover(in window: NSWindow?) {
        guard let grid = descendants(of: window?.contentView, as: NSCollectionView.self)
            .first(where: { !$0.isHiddenOrHasHiddenAncestor && $0.numberOfSections > 0 }),
            let clip = grid.enclosingScrollView?.contentView else { return }
        measure("scroll_notification_grid", iterations: 60) { _ in
            NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    private func measureSearch(_ editor: PreviewWindowController, in window: NSWindow) {
        // Typed quickly; only the whole word stands on a page exactly once.
        let word = "Musterwort"
        let cpu = Self.processCPU()
        var stall = 0.0
        for length in 1...word.count {
            let start = Self.now()
            editor.setDemoSearchQuery(String(word.prefix(length)))
            stall = max(stall, Self.now() - start, pump(seconds: 0.06))
        }
        let answer = waitUntil(timeout: 90) { editor.currentSearchMatchCount == Self.pageCount }
        values["search_typing_result_ms"] = answer.elapsed
        values["search_typing_longest_block_ms"] = max(stall, answer.stall)
        values["search_typing_process_cpu_ms"] = Self.processCPU() - cpu
        checks["search_result"] = editor.currentSearchMatchCount == Self.pageCount

        editor.setDemoSearchQuery("Zeile")
        let many = waitUntil(timeout: 90) { editor.currentSearchMatchCount >= Self.pageCount * Self.linesPerPage }
        values["search_many_result_ms"] = many.elapsed
        values["search_many_longest_block_ms"] = many.stall
        checks["search_many_result"] = editor.currentSearchMatchCount == Self.pageCount * Self.linesPerPage
        pump(seconds: 1)
        measureScrolling("scroll_pdf_many_matches", in: window)
        editor.setDemoSearchQuery("")
        pump(seconds: 0.5)
        measureScrolling("scroll_pdf", in: window)
    }

    private func measureScrolling(_ name: String, in window: NSWindow) {
        guard let scroll = descendants(of: window.contentView, as: PDFView.self).first?.documentView?.enclosingScrollView,
              let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let step = clip.bounds.height / 3
        var y = document.isFlipped ? 0 : max(0, document.frame.height - clip.bounds.height)
        let cpu = Self.processCPU()
        measure(name, iterations: 60) { _ in
            y += document.isFlipped ? step : -step
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        values["\(name)_process_cpu_ms"] = (Self.processCPU() - cpu) / 60
    }

    private func measureEditing(_ editor: PreviewWindowController, in window: NSWindow) {
        measure("editor_start", iterations: 1) { _ in editor.enterEditModeForDemo() }
        pump(seconds: 2)
        values["memory_editing_mb"] = Self.memoryFootprintMB()

        let page = Self.pageCount / 2
        editor.showPageForDemo(page)
        pump(seconds: 1)
        measure("editor_add_annotation", iterations: 20) { index in
            editor.addAnnotationForDemo(PDFAnnotationRecord(
                pageID: page, bounds: PDFRect(x: 80 + Double(index) * 12, y: 700, width: 40, height: 30), color: .red,
                kind: .square(lineWidth: 2)
            ))
        }
        measure("editor_undo_annotation", iterations: 20) { _ in editor.undoForDemo() }
        checks["annotations_undone"] = editor.editorAnnotationCount == 0

        editor.selectPagesForDemo([page])
        measure("editor_rotate_page", iterations: 6) { _ in editor.performDemoPageAction(.rotateRight) }
        for _ in 0..<6 { editor.undoForDemo() }
        editor.selectPagesForDemo([page])
        measure("editor_move_page", iterations: 10) { _ in editor.performDemoPageAction(.moveDown) }
        measure("editor_undo_move", iterations: 10) { _ in editor.undoForDemo() }
        let orders = editor.demoPageOrders
        checks["pages_back_in_order"] = orders.model == Array(0..<Self.pageCount) && orders.viewer == orders.model

        editor.showPageForDemo(page)
        pump(seconds: 1)
        editor.setDemoEditorTool(.ink, color: .blue)
        for count in [500, 2000] {
            let stroke = sample { editor.dragForDemo(along: Self.stroke(points: count), onPage: page) }
            values["editor_ink_\(count)_points_ms"] = stroke.wall
        }
        checks["strokes_drawn"] = editor.editorAnnotationCount == 2

        editor.setDemoEditorTool(.highlight, color: .yellow)
        let marks = (0..<60).map { NSPoint(x: 60 + CGFloat($0) * 6, y: 780 - CGFloat($0) * 3) }
        values["editor_marker_event_ms"] = sample { editor.dragForDemo(along: marks, onPage: page) }.wall / 60
        checks["marker_drawn"] = editor.editorAnnotationCount == 3

        var isSaved: Bool?
        editor.saveVersionForDemo { isSaved = $0 }
        let save = waitUntil(timeout: 90) { isSaved != nil }
        values["editor_save_ms"] = save.elapsed
        values["editor_save_longest_block_ms"] = save.stall
        checks["saved"] = isSaved == true
        // The list of pages was filled anew just now; once more, so that old cells end after new ones began.
        let pages = descendants(of: window.contentView, as: NSCollectionView.self).first
        pages?.reloadData()
        pages?.layoutSubtreeIfNeeded()
        pump(seconds: 3)
        let cells = pages?.visibleItems() ?? []
        checks["previews_filled_after_reload"] = !cells.isEmpty && cells.allSatisfy { cell in
            descendants(of: cell.view, as: NSImageView.self).contains { $0.image != nil }
        }
        values["memory_after_save_mb"] = Self.memoryFootprintMB()

        let done = descendants(of: window.contentView, as: NSButton.self)
            .first { $0.accessibilityLabel() == "Bearbeiten beenden" }
        if let done = done { sendAction(of: done) }
        pump(seconds: 1.5)
        checks["editor_left"] = !editor.isInEditMode
    }

    // MARK: - Study pages

    private func measureStudyPages() {
        guard let server = StudyServerStub(problemCount: Self.problemCount), let address = server.start() else {
            checks["study_server"] = false
            return
        }
        checks["study_server"] = true
        let state = makeState()
        let main = MainWindowController(state: state)
        mainControllers.append(main)
        guard let window = main.window else { return }
        window.setContentSize(NSSize(width: 1320, height: 840))
        window.orderFrontRegardless()
        windows = [window]
        state.activateLiveSession(PaperlessSession(serverURL: address, token: "erfunden", username: "muster"))
        waitUntilQuiet(server)

        func cards() -> [StudiumProblemCardView] {
            descendants(of: window.contentView, as: StudiumProblemCardView.self).filter { !$0.isHiddenOrHasHiddenAncestor }
        }
        func button(_ title: String, in card: StudiumProblemCardView) -> NSButton? {
            descendants(of: card, as: NSButton.self).first { $0.title == title }
        }
        func count(_ log: [String], _ requests: String...) -> Double {
            Double(log.filter { requests.isEmpty ? $0.hasPrefix("GET") : requests.contains($0) }.count)
        }

        // Opening the page
        _ = server.takeLog()
        let cpu = Self.milliseconds(CLOCK_THREAD_CPUTIME_ID)
        state.selectDestination(.studiumProblems)
        let opened = waitUntil(timeout: 20, step: 0.02) { cards().count >= Self.problemCount }
        values["problems_open_ms"] = opened.elapsed
        values["problems_open_longest_block_ms"] = opened.stall
        waitUntilQuiet(server)
        values["problems_open_cpu_ms"] = Self.milliseconds(CLOCK_THREAD_CPUTIME_ID) - cpu
        values["problems_open_requests"] = count(server.takeLog())

        // One click on a card in the middle, with the focus on another one
        let scroll = cards().first?.enclosingScrollView
        var costs: [Sample] = [], blocks: [Double] = [], requests: [[String]] = []
        var keepsFocus = true, keepsPlace = true
        for round in 0..<5 {
            guard let clip = scroll?.contentView, cards().count > 60 else { break }
            clip.scroll(to: NSPoint(x: 0, y: 2_000))
            scroll?.reflectScrolledClipView(clip)
            settle()
            let shown = cards().filter { !$0.visibleBounds.isEmpty }.sorted { $0.frame.minY < $1.frame.minY }
            guard shown.count > 2, let target = button("Ohne Termin lassen", in: shown[shown.count - 1]),
                  let focused = button("Dokument öffnen", in: shown[0]) else { break }
            window.makeFirstResponder(focused)
            let place = clip.bounds.minY, before = cards().count
            _ = server.takeLog()
            let cpu = Self.milliseconds(CLOCK_THREAD_CPUTIME_ID)
            sendAction(of: target)
            let answer = waitUntil(timeout: 20, step: 0.02) { cards().count == before - 1 }
            let quiet = waitUntilQuiet(server)
            costs.append(Sample(wall: answer.elapsed, cpu: Self.milliseconds(CLOCK_THREAD_CPUTIME_ID) - cpu))
            blocks.append(max(answer.stall, quiet))
            requests.append(server.takeLog())
            keepsFocus = keepsFocus && window.firstResponder === focused && focused.window != nil
            keepsPlace = keepsPlace && abs(clip.bounds.minY - place) < 1
            checks["problems_click_works_\(round + 1)"] = cards().count == server.problemCount
        }
        record("problems_click", costs)
        values["problems_click_longest_block_ms"] = Self.percentile(blocks, 0.5)
        values["problems_click_requests"] = Self.percentile(requests.map { count($0) }, 0.5)
        values["problems_click_requests_for_problems"] = Self.percentile(requests.map { count($0, "GET problems/") }, 0.5)
        checks["problems_keep_focus"] = keepsFocus
        checks["problems_keep_place"] = keepsPlace
        print("Requests of one click on a card: \(requests.last ?? [])")

        checkOldAnswers(server, state: state, window: window, cards: cards, button: button)

        // The other pages: requests of one action each
        for (destination, name) in [
            (SidebarDestination.studiumEvents, "events"), (.studiumCalendar, "calendar"), (.studiumSettings, "settings")
        ] {
            _ = server.takeLog()
            state.selectDestination(destination)
            waitUntilQuiet(server)
            values["\(name)_open_requests"] = count(server.takeLog())
            if name == "settings" {
                let sync = descendants(of: window.contentView, as: NSButton.self).first { $0.title == "Jetzt synchronisieren" }
                if let sync = sync { sendAction(of: sync) }
            } else {
                state.patchStudiumEvent(id: 201, patch: StudiumEventPatch(cancelled: true)) { _ in }
            }
            waitUntilQuiet(server)
            let log = server.takeLog()
            values["\(name)_action_requests"] = count(log)
            print("Requests of one action on \(name): \(log)")
        }
        window.orderOut(nil)
    }

    /// A slow answer from before a change must never be shown after it, and a page whose data could
    /// not be loaded has to stay usable.
    private func checkOldAnswers(
        _ server: StudyServerStub, state: AppState, window: NSWindow,
        cards: () -> [StudiumProblemCardView], button: (String, StudiumProblemCardView) -> NSButton?
    ) {
        let refresh = descendants(of: window.contentView, as: NSButton.self)
            .first { $0.toolTip == "Aktualisieren" && !$0.isHiddenOrHasHiddenAncestor }
        guard let reload = refresh, let first = cards().first, let target = button("Ohne Termin lassen", first) else {
            checks["problems_show_no_old_answer"] = false
            return
        }
        let before = cards().count
        server.setProblems(delay: 0.5, broken: false)
        sendAction(of: reload)
        pump(seconds: 0.1)
        sendAction(of: target)
        server.setProblems(delay: 0.5, broken: false)
        var wasNew = false, wasOldAgain = false
        let end = Date().addingTimeInterval(4)
        while Date() < end {
            pump(seconds: 0.02)
            let shown = cards().count
            if shown == before - 1 { wasNew = true }
            if wasNew, shown != before - 1 { wasOldAgain = true }
        }
        checks["problems_show_no_old_answer"] = wasNew && !wasOldAgain && state.studiumProblemCount == server.problemCount

        server.setProblems(delay: 0, broken: true)
        if let card = cards().first, let next = button("Ohne Termin lassen", card) { sendAction(of: next) }
        pump(seconds: 1)
        waitUntilQuiet(server)
        let shown = cards()
        checks["problems_usable_after_failure"] = !shown.isEmpty
            && shown.allSatisfy { button("Ohne Termin lassen", $0)?.isEnabled == true }
        server.setProblems(delay: 0, broken: false)
        sendAction(of: reload)
        pump(seconds: 0.2)
        waitUntilQuiet(server)
        checks["problems_recover"] = cards().count == server.problemCount
    }

    /// `performClick` would wait a moment to show the pressed button.
    private func sendAction(of button: NSButton) {
        _ = button.sendAction(button.action, to: button.target)
    }

    // MARK: - Measuring

    private func settle() {
        for _ in 0..<4 {
            autoreleasepool {
                while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {}
                for window in windows {
                    window.layoutIfNeeded()
                    window.displayIfNeeded()
                }
                CATransaction.flush()
            }
        }
    }

    /// Returns the longest time the main thread was busy without a break.
    @discardableResult
    private func pump(seconds: TimeInterval) -> Double {
        let end = Self.now() + seconds * 1000
        var longest = 0.0
        while Self.now() < end {
            let start = Self.now()
            autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 0.002, true) }
            longest = max(longest, Self.now() - start)
        }
        return longest
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, step: TimeInterval = 0.004, _ isDone: () -> Bool) -> (elapsed: Double, stall: Double) {
        let start = Self.now()
        var stall = 0.0
        while !isDone(), Self.now() - start < timeout * 1000 { stall = max(stall, pump(seconds: step)) }
        return (Self.now() - start, stall)
    }

    @discardableResult
    private func waitUntilQuiet(_ server: StudyServerStub) -> Double {
        var stall = pump(seconds: 0.3)
        while server.secondsSinceLastRequest < 0.6 { stall = max(stall, pump(seconds: 0.02)) }
        settle()
        return stall
    }

    private func sample(_ action: () -> Void) -> Sample {
        let wall = Self.now(), cpu = Self.milliseconds(CLOCK_THREAD_CPUTIME_ID)
        autoreleasepool { action() }
        settle()
        return Sample(wall: Self.now() - wall, cpu: Self.milliseconds(CLOCK_THREAD_CPUTIME_ID) - cpu)
    }

    private func measure(_ name: String, iterations: Int, _ action: (Int) -> Void) {
        settle()
        record(name, (0..<iterations).map { index in sample { action(index) } })
        settle()
    }

    private func record(_ name: String, _ samples: [Sample]) {
        metrics[name] = [
            "wall_p50": Self.percentile(samples.map { $0.wall }, 0.5),
            "wall_p95": Self.percentile(samples.map { $0.wall }, 0.95),
            "cpu_p50": Self.percentile(samples.map { $0.cpu }, 0.5),
            "n": Double(samples.count)
        ]
    }

    private func descendants<T: NSView>(of root: NSView?, as type: T.Type) -> [T] {
        guard let root = root else { return [] }
        return ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { descendants(of: $0, as: type) }
    }

    private func write() -> Bool {
        let result: [String: Any] = [
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "metrics": metrics, "values": values, "checks": checks
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        return (try? data.write(to: outputURL, options: .atomic)) != nil
    }

    private static func milliseconds(_ clock: clockid_t) -> Double { Double(clock_gettime_nsec_np(clock)) / 1_000_000 }
    private static func now() -> Double { milliseconds(CLOCK_UPTIME_RAW) }

    /// All threads together.
    private static func processCPU() -> Double { milliseconds(CLOCK_PROCESS_CPUTIME_ID) }

    private static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    private static func memoryFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    // MARK: - Invented data

    private static let linesPerPage = 40

    /// A long loop in the upper part of a page; neighbouring points are more than 1.3 pt apart.
    private static func stroke(points count: Int) -> [NSPoint] {
        (0..<count).map { index in
            let angle = Double(index) * 0.02
            return NSPoint(x: 290 + 190 * cos(angle), y: 680 + 90 * sin(angle * 1.13))
        }
    }

    /// Every page has text, every fifth one also a picture that cannot be compressed.
    private static func makePDF(pages: Int) -> Data {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.black]
        for page in 1...pages {
            autoreleasepool {
                context.beginPDFPage(nil)
                if page % 5 == 0, let image = noise(width: 600, height: 700, seed: UInt64(page)) {
                    context.draw(image, in: CGRect(x: 380, y: 60, width: 170, height: 200))
                }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                ("Musterwort Musterworm Musterwolke Musterwachs" as NSString)
                    .draw(at: NSPoint(x: 50, y: 800), withAttributes: attributes)
                for line in 1...linesPerPage {
                    ("Zeile \(line) auf Blatt \(page): frei erfundener Text für den Leistungstest" as NSString)
                        .draw(at: NSPoint(x: 50, y: 790 - CGFloat(line) * 14), withAttributes: attributes)
                }
                NSGraphicsContext.restoreGraphicsState()
                context.endPDFPage()
            }
        }
        context.closePDF()
        return data as Data
    }

    private static func noise(width: Int, height: Int, seed: UInt64) -> CGImage? {
        var number = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        var bytes = [UInt8](repeating: 0, count: width * height)
        for index in bytes.indices {
            number ^= number << 13
            number ^= number >> 7
            number ^= number << 17
            bytes[index] = UInt8(truncatingIfNeeded: number)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

/// The measurement must not touch the login of the user.
private final class NoTokenStore: TokenStoreProtocol {
    func saveToken(_ token: String, forServer serverURL: String) throws {}
    func loadToken(forServer serverURL: String) -> String? { nil }
    func deleteToken(forServer serverURL: String) {}
}
