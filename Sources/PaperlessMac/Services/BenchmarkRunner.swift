import AppKit
import PaperlessCore

/// Headless UI benchmark (`--benchmark <result.json>`). Works on fictional data only and drives the
/// app exclusively through `AppState`, `MainWindowController` and the public view tree, so the same
/// file measures any version of the UI. Times are wall clock for "action until the window is laid
/// out, drawn and the run loop is quiet"; `cpu` is the CPU time spent on the main thread.
final class BenchmarkRunner: NSObject {
    private struct Sample { let wall: Double; let cpu: Double }

    private static let documentCount = 400
    private let outputURL: URL
    private let processLaunch = BenchmarkRunner.processStartTime()
    private var state: AppState!
    private var controller: MainWindowController!
    private var metrics: [String: [String: Double]] = [:]
    private var checks: [String: Bool] = [:]
    private var values: [String: Double] = [:]

    init(outputURL: URL) {
        self.outputURL = outputURL
        super.init()
    }

    /// Started from a timer, not from a GCD block: only then nested run loops also drain the main queue.
    func start() {
        perform(#selector(run), with: nil, afterDelay: 0)
    }

    @objc private func run() {
        let dataset = Self.makeDataset(count: Self.documentCount)

        // 1. Launch: create window, load data, first complete frame
        let launch = sample {
            state = AppState()
            controller = MainWindowController(state: state)
            controller.window?.setContentSize(NSSize(width: 1320, height: 840))
            controller.window?.orderFrontRegardless()
            state.displayMode = .grid
            state.activateDemoMode(dataset: dataset)
        }
        metrics["launch_first_frame"] = ["wall_p50": launch.wall, "cpu_p50": launch.cpu, "n": 1]
        values["process_start_to_first_frame_ms"] = (Date().timeIntervalSince1970 - processLaunch) * 1000
        values["views_after_launch"] = Double(viewCount(controller.window?.contentView))
        let window = controller.window!
        waitForBackgroundWork(seconds: 4)

        // 2. State change without any visible difference
        measure("noop_notify_grid", iterations: 40) { self.postStateChange() }

        // 3. Selection in the grid
        state.setSelectionMode(true)
        settle()
        let ids = state.documents.prefix(30).map { $0.id }
        measure("toggle_selection_grid", iterations: 30) { self.state.toggleDocumentSelection(ids[$0 % ids.count]) }
        state.setSelectionMode(false)
        settle()

        // 4. Scrolling the grid: one screen step per frame
        measureScrolling("scroll_grid_frame", steps: 120)

        // 5. Live resize
        measure("resize_grid", iterations: 20) { i in
            window.setContentSize(NSSize(width: i % 2 == 0 ? 1240 : 1320, height: 840))
        }
        window.setContentSize(NSSize(width: 1320, height: 840))
        settle()

        // 6. List
        measure("switch_grid_list", iterations: 20) { self.state.displayMode = $0 % 2 == 0 ? .list : .grid }
        state.displayMode = .list
        settle()
        measure("noop_notify_list", iterations: 40) { self.postStateChange() }
        state.setSelectionMode(true)
        settle()
        measure("toggle_selection_list", iterations: 30) { self.state.toggleDocumentSelection(ids[$0 % ids.count]) }
        state.setSelectionMode(false)
        settle()
        measureScrolling("scroll_list_frame", steps: 120)

        // 7. Navigation & search
        state.displayMode = .grid
        settle()
        measure("switch_dashboard_documents", iterations: 20) {
            self.state.selectDestination($0 % 2 == 0 ? .dashboard : .allDocuments)
        }
        measure("switch_studium_calendar", iterations: 10) {
            self.state.selectDestination($0 % 2 == 0 ? .studiumCalendar : .allDocuments)
        }
        state.selectDestination(.allDocuments)
        settle()
        let terms = ["Beleg 1", "Beleg 12", "Beleg 1", ""]
        measure("search_result_update", iterations: 20) {
            self.state.setSearchText(terms[$0 % terms.count], immediate: true)
        }
        state.setSearchText("", immediate: true)
        settle()
        measure("toggle_sidebar", iterations: 20) { _ in self.state.isSidebarCollapsed.toggle() }

        // 8. Detail
        let documents = Array(state.documents.prefix(10))
        measure("open_document", iterations: 10) { self.state.openDocumentDetail(documents[$0]) }
        waitForBackgroundWork(seconds: 1.5)
        measure("noop_notify_detail", iterations: 40) { self.postStateChange() }
        measure("resize_detail", iterations: 20) { i in
            window.setContentSize(NSSize(width: i % 2 == 0 ? 1240 : 1320, height: 840))
        }
        checkFocusSurvivesStateChange(in: window)
        state.closeDocumentDetail()
        settle()

        // 9. Behaviour that must not depend on background updates
        checkGridSelectionSurvivesStateChange()

        values["views_at_end"] = Double(viewCount(window.contentView))
        values["memory_footprint_mb"] = Self.memoryFootprintMB()
        exit(write() ? 0 : 1)
    }

    // MARK: - Measuring

    private func postStateChange() {
        NotificationCenter.default.post(name: .paperlessStateDidChange, object: state)
    }

    private func settle() {
        for _ in 0..<4 {
            autoreleasepool {
                while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {}
                controller?.window?.layoutIfNeeded()
                controller?.window?.displayIfNeeded()
                CATransaction.flush()
            }
        }
    }

    private func waitForBackgroundWork(seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            _ = CFRunLoopRunInMode(.defaultMode, 0.05, false)
        }
        settle()
    }

    private func sample(_ action: () -> Void) -> Sample {
        let wall = Self.milliseconds(CLOCK_UPTIME_RAW)
        let cpu = Self.milliseconds(CLOCK_THREAD_CPUTIME_ID)
        autoreleasepool { action() }
        settle()
        return Sample(
            wall: Self.milliseconds(CLOCK_UPTIME_RAW) - wall,
            cpu: Self.milliseconds(CLOCK_THREAD_CPUTIME_ID) - cpu
        )
    }

    private func measure(_ name: String, iterations: Int, _ action: () -> Void) {
        measure(name, iterations: iterations) { _ in action() }
    }

    private func measure(_ name: String, iterations: Int, _ action: (Int) -> Void) {
        settle()
        record(name, (0..<iterations).map { i in sample { action(i) } })
        settle()
    }

    private func measureScrolling(_ name: String, steps: Int) {
        guard let scrollView = largestVisibleScrollView(), let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        let step = clip.bounds.height / 3
        var y: CGFloat = 0
        var direction: CGFloat = 1
        measureFrames(name, steps) {
            y += step * direction
            if y >= maxY || y <= 0 {
                y = min(max(0, y), maxY)
                direction = -direction
            }
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
        }
        clip.scroll(to: .zero)
        scrollView.reflectScrolledClipView(clip)
        settle()
    }

    private func measureFrames(_ name: String, _ steps: Int, _ action: () -> Void) {
        settle()
        var samples: [Sample] = []
        for _ in 0..<steps { samples.append(sample(action)) }
        record(name, samples)
        let dropped = samples.filter { $0.wall > 1000.0 / 60.0 }.count
        metrics[name]?["over_16_7ms_percent"] = Double(dropped) / Double(max(1, samples.count)) * 100
    }

    private func record(_ name: String, _ samples: [Sample]) {
        metrics[name] = [
            "wall_p50": Self.percentile(samples.map { $0.wall }, 0.5),
            "wall_p95": Self.percentile(samples.map { $0.wall }, 0.95),
            "wall_max": samples.map { $0.wall }.max() ?? 0,
            "cpu_p50": Self.percentile(samples.map { $0.cpu }, 0.5),
            "n": Double(samples.count)
        ]
    }

    // MARK: - Behaviour checks

    private func checkFocusSurvivesStateChange(in window: NSWindow) {
        let fields = descendants(of: window.contentView, as: NSTextField.self).filter {
            $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !($0 is NSSearchField)
        }
        guard let field = fields.first, window.makeFirstResponder(field) else {
            checks["inspector_focus_survives_update"] = false
            return
        }
        postStateChange()
        settle()
        let editor = window.firstResponder as? NSTextView
        checks["inspector_focus_survives_update"] = (editor?.delegate as? NSTextField) === field
        window.makeFirstResponder(nil)
    }

    private func checkGridSelectionSurvivesStateChange() {
        let grids = descendants(of: controller.window?.contentView, as: NSCollectionView.self).filter {
            !$0.isHiddenOrHasHiddenAncestor && $0.numberOfSections > 0
        }
        guard let grid = grids.first, grid.numberOfItems(inSection: 0) > 0 else {
            checks["grid_keyboard_selection_survives_update"] = false
            return
        }
        let target: Set<IndexPath> = [IndexPath(item: 0, section: 0)]
        grid.selectionIndexPaths = target
        postStateChange()
        settle()
        checks["grid_keyboard_selection_survives_update"] = grid.selectionIndexPaths == target
    }

    // MARK: - View tree

    private func descendants<T: NSView>(of root: NSView?, as type: T.Type) -> [T] {
        guard let root = root else { return [] }
        var result: [T] = []
        if let match = root as? T { result.append(match) }
        for sub in root.subviews { result.append(contentsOf: descendants(of: sub, as: type)) }
        return result
    }

    private func viewCount(_ root: NSView?) -> Int {
        return descendants(of: root, as: NSView.self).count
    }

    private func largestVisibleScrollView() -> NSScrollView? {
        return descendants(of: controller.window?.contentView, as: NSScrollView.self)
            .filter { !$0.isHiddenOrHasHiddenAncestor && ($0.documentView is NSCollectionView || $0.documentView is NSTableView) }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    // MARK: - Output

    private func write() -> Bool {
        let result: [String: Any] = [
            "documents": Self.documentCount,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "metrics": metrics,
            "values": values,
            "checks": checks
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        return (try? data.write(to: outputURL, options: .atomic)) != nil
    }

    // MARK: - System values

    private static func milliseconds(_ clock: clockid_t) -> Double {
        return Double(clock_gettime_nsec_np(clock)) / 1_000_000
    }

    private static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    private static func processStartTime() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let start = info.kp_proc.p_starttime
        return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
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

    // MARK: - Fictional data

    private static func makeDataset(count: Int) -> DemoDataset {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZZZZZ"
        let colors = ["#2f80ed", "#27ae60", "#eb5757", "#f2994a", "#9b51e0"]
        let tags = (1...80).map {
            Tag(id: $0, name: "Schlagwort \($0)", color: colors[$0 % colors.count], isInboxTag: $0 == 1, documentCount: count / $0)
        }
        let correspondents = (1...120).map { Correspondent(id: $0, name: "Musterfirma \($0)", documentCount: count / $0) }
        let types = (1...25).map { DocumentType(id: $0, name: "Dokumenttyp \($0)", documentCount: count / $0) }
        let views = (1...10).map { SavedView(id: $0, name: "Ansicht \($0)", showOnDashboard: $0 <= 4) }
        let text = String(repeating: "Dies ist ein frei erfundener Beispieltext für den Leistungstest. ", count: 60)
        let documents: [PaperlessDocument] = (1...count).map { i in
            let date = formatter.string(from: Date(timeIntervalSinceNow: -Double(i) * 86_400 * 0.7))
            return PaperlessDocument(
                id: i,
                correspondent: 1 + i % 120,
                documentType: 1 + i % 25,
                title: "Beleg \(i) mit einem etwas längeren Titel",
                content: text,
                tags: [2 + i % 70, 3 + i % 50, 4 + i % 30],
                checksum: "bench\(i)",
                created: date,
                modified: date,
                added: date,
                archiveSerialNumber: i,
                pageCount: 1 + i % 9
            )
        }
        return DemoDataset(
            tags: tags,
            correspondents: correspondents,
            documentTypes: types,
            savedViews: views,
            documents: documents,
            inboxTagID: 1
        )
    }
}
