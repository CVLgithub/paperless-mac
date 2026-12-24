import AppKit
import PDFKit
import PaperlessCore

/// The document in the middle of the detail page: page previews, pages, floating controls (D6–D8).
final class DocumentViewerView: NSView {
    /// Contents of the downloaded file, read off the main thread.
    enum Content {
        case pdf(PDFDocument, outline: [OutlineEntry])
        case image(PDFDocument)
        case text(String)
        case unsupported

        init(contentsOf url: URL) {
            if let pdf = PDFDocument(url: url) {
                self = .pdf(pdf, outline: pdf.outlineEntries())
            } else if let image = NSImage(contentsOf: url), let page = PDFPage(image: image) {
                let document = PDFDocument()
                document.insert(page, at: 0)
                self = .image(document)
            } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                self = .text(text)
            } else {
                self = .unsupported
            }
        }
    }

    var onShowLatestVersion: (() -> Void)?
    /// The pages are on screen; also after a password was entered.
    var onPagesShown: ((_ pageCount: Int) -> Void)?

    var onTwoPagesChange: ((Bool) -> Void)?

    /// Two pages side by side, as far as there is room for them.
    var showsTwoPages = false {
        didSet { if showsTwoPages != oldValue { updateTwoPages() } }
    }

    /// How much of the right side lies below the floating inspector (D10).
    var coveredWidth: CGFloat = 0 {
        didSet { if coveredWidth != oldValue { needsLayout = true } }
    }

    /// Not for a viewer in a dialog.
    var canGoFullScreen = true {
        didSet { pill.showsFullScreen = canGoFullScreen }
    }

    /// The dialog around it is glass already; a second material on top of it costs time and shows nothing.
    var isInDialog = false {
        didSet { pill.isAlwaysSolid = isInDialog }
    }

    /// The document on screen, unless it is locked.
    var shownDocument: PDFDocument? { pdfView.document }

    private static let pageMargins = NSEdgeInsets(top: 20, left: 28, bottom: 20, right: 28)

    private let pdfView = ReadingPDFView()
    private let strip = PageStripView()
    /// The first page as the list has it, until the file is there.
    private let placeholder = PagePlaceholderView()
    private lazy var placeholderPresenter = FadingPresenter(placeholder, travel: .zero, scale: 1)
    private var placeholderPageCount = 1
    /// Says over the picture of the first page that it is only a picture.
    private let loadingHint = LoadingHintView()
    private lazy var loadingHintPresenter = FadingPresenter(loadingHint, travel: CGPoint(x: 0, y: -8))
    private var loadingHintTimer: DispatchWorkItem?
    private var isLoading = false
    private let pill = ViewerPillView()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = PillTextButton(title: "Erneut versuchen", style: .neutral, height: 28)
    // Built only for documents that need them.
    private var banner: VersionBannerView?
    private var textView: OverlayScrollView?
    private var passwordCard: PasswordCardView?
    private var lockedDocument: (document: PDFDocument, file: URL)?

    /// Shown to the left of the pages.
    private enum Side { case pages, outline }
    /// Stays for the next document.
    private var chosenSide = Side.pages
    private var hasPreviews = false
    private var outline: [OutlineEntry] = []
    private var outlineSelection = OutlineSelection()
    private var outlineList: OutlineListView?
    private var sideSwitch: PillSegmentedControl<Side>?

    /// Knows where reading goes on. Nothing for an older version and in a dialog.
    private var bookmark: ReadingBookmark?
    /// The document was opened just now, so a hint tells why it does not begin at the front.
    private var explainsStart = false
    /// The pages are in their place; before that the page in view says nothing.
    private var isReading = false
    private let resumeHint = ResumeHint()
    private lazy var endWatcher = DocumentEndWatcher(pdfView) { [weak self] in self?.pageOrScaleChanged() }

    init(cornerRadius: CGFloat = GlassRadius.stage) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.borderWidth = 1

        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.pageBreakMargins = Self.pageMargins
        pdfView.pageShadowsEnabled = true
        pdfView.autoScales = true
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
        pdfView.onSettled = { [weak self] in
            self?.arrive()
            self?.pageOrScaleChanged()
        }
        addSubview(pdfView)

        strip.isHidden = true
        strip.onSelect = { [weak self] in self?.showPage($0) }
        addSubview(strip)
        placeholder.isHidden = true
        addSubview(placeholder)

        messageLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        messageLabel.textColor = RedesignTheme.textSecondary
        messageLabel.alignment = .center
        addSubview(messageLabel)
        retryButton.isHidden = true
        addSubview(retryButton)

        pill.isHidden = true
        pill.onZoom = { [weak self] in self?.zoom(by: $0) }
        pill.onFit = { [weak self] in self?.fitPage() }
        pill.onFullScreen = { [weak self] in self?.window?.toggleFullScreen(nil) }
        pill.onTwoPages = { [weak self] in
            guard let self = self else { return }
            self.showsTwoPages.toggle()
            self.onTwoPagesChange?(self.showsTwoPages)
        }
        addSubview(pill)
        resumeHint.onRestart = { [weak self] in
            self?.showPage(0)
            self?.scrollToTop()
        }
        addSubview(resumeHint.view)
        loadingHint.isHidden = true
        addSubview(loadingHint)

        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(pageOrScaleChanged), name: name, object: pdfView)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollerPreferenceChanged),
            name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil
        )
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var isFlipped: Bool { true }

    // MARK: - Layout

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        var area = bounds
        if let banner = banner, !banner.isHidden {
            banner.frame = NSRect(x: 0, y: 0, width: bounds.width, height: VersionBannerView.height)
            area.origin.y = VersionBannerView.height
            area.size.height = max(0, bounds.height - VersionBannerView.height)
        }
        func set(_ view: NSView, _ frame: NSRect) {
            let rounded = roundedToPixels(frame)
            if view.frame != rounded { view.frame = rounded }
        }
        var pages = area
        let sideWidth = placeSide(in: area, set: set)
        pages.origin.x += sideWidth
        pages.size.width = max(0, area.width - sideWidth)
        set(pdfView, pages)
        followTwoPages()
        if isLoading, placeholderPresenter.isVisible { set(placeholder, placeholderFrame(in: area)) }
        if let textView = textView { set(textView, area.insetBy(dx: 12, dy: 12)) }

        // What the floating inspector covers is out of reach for everything that floats here.
        let free = NSRect(x: area.minX, y: area.minY, width: max(0, area.width - coveredWidth), height: area.height)
        let messageWidth = min(420, max(0, free.width - 40))
        messageLabel.preferredMaxLayoutWidth = messageWidth
        let messageHeight = messageLabel.intrinsicContentSize.height
        messageLabel.place(NSRect(
            x: free.midX - messageWidth / 2, y: free.midY - messageHeight / 2, width: messageWidth, height: messageHeight
        ))
        let retrySize = retryButton.intrinsicContentSize
        set(retryButton, NSRect(
            x: free.midX - retrySize.width / 2, y: free.midY + messageHeight / 2 + 12, width: retrySize.width, height: retrySize.height
        ))
        if let card = passwordCard {
            let size = card.fittingSize
            set(card, NSRect(x: free.midX - size.width / 2, y: free.midY - size.height / 2, width: size.width, height: size.height))
        }
        let pillWidth = pill.preferredWidth
        // The table of contents is as wide that the bar would cover its lines.
        let isBesideOutline = outlineList?.isHidden == false
        let middle = isBesideOutline ? max(pages.minX + 10 + pillWidth / 2, (pages.minX + free.maxX) / 2) : free.midX
        set(pill, NSRect(
            x: middle - pillWidth / 2, y: area.maxY - 18 - ViewerPillView.height,
            width: pillWidth, height: ViewerPillView.height
        ))
        let resume = resumeHint.view.intrinsicContentSize
        set(resumeHint.view, NSRect(
            x: middle - resume.width / 2, y: pill.frame.minY - 10 - resume.height, width: resume.width, height: resume.height
        ))
        let hintWidth = loadingHint.preferredWidth
        set(loadingHint, NSRect(
            x: free.midX - hintWidth / 2, y: area.maxY - 18 - LoadingHintView.height,
            width: hintWidth, height: LoadingHintView.height
        ))
    }

    /// Page previews or the table of contents, with a switch above them if there are both.
    /// - Returns: The width of the column.
    private func placeSide(in area: NSRect, set: (NSView, NSRect) -> Void) -> CGFloat {
        guard let sideSwitch = sideSwitch, let list = outlineList, !sideSwitch.isHidden else {
            guard !strip.isHidden else { return 0 }
            set(strip, NSRect(x: area.minX, y: area.minY, width: PageStripView.width, height: area.height))
            return PageStripView.width
        }
        let size = sideSwitch.fittingSize
        let width = list.isHidden ? max(PageStripView.width, ceil(size.width) + 16) : min(OutlineListView.width, area.width * 0.4)
        set(sideSwitch, NSRect(x: area.minX + (width - size.width) / 2, y: area.minY + 10, width: size.width, height: Self.switchHeight))
        let top = area.minY + 10 + Self.switchHeight + 4
        let below = NSRect(x: area.minX, y: top, width: width, height: max(0, area.maxY - top))
        set(list, below)
        set(strip, NSRect(x: below.midX - PageStripView.width / 2, y: below.minY, width: PageStripView.width, height: below.height))
        return width
    }

    private static let switchHeight: CGFloat = 28

    // MARK: - Contents

    /// The file is on its way.
    /// - Parameters:
    ///   - bookmark: Knows where to begin and is told which pages are read.
    ///   - explainsStart: Says so on the page if that is not the front.
    func showLoading(bookmark: ReadingBookmark? = nil, explainsStart: Bool = false) {
        showMessage("Dokument wird geladen …")
        isLoading = true
        self.bookmark = bookmark
        self.explainsStart = explainsStart
    }

    /// Shows the picture of the first page where the page itself will be. Does nothing if the file was faster.
    func showPlaceholder(_ image: NSImage, pageCount: Int) {
        // It would be the wrong page, or in the wrong place next to an empty one.
        guard isLoading, bookmark?.isStarted != true,
              !(showsTwoPages && TwoPageLayout.fits(width: bounds.width - PageStripView.width, pageCount: pageCount)) else { return }
        placeholder.show(image)
        placeholderPageCount = pageCount
        messageLabel.setIsHidden(true)
        placeholderPresenter.setVisible(true)
        needsLayout = true
        guard loadingHintTimer == nil else { return }
        // Most files are there sooner.
        let timer = DispatchWorkItem { [weak self] in
            guard let self = self, self.isLoading else { return }
            self.loadingHintPresenter.setVisible(true)
        }
        loadingHintTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: timer)
    }

    private func placeholderFrame(in area: NSRect) -> NSRect {
        var pages = area
        if placeholderPageCount > 1 {
            pages.origin.x += PageStripView.width
            pages.size.width = max(0, area.width - PageStripView.width)
        }
        return FirstPage.frame(
            picture: placeholder.pictureSize, isOnly: placeholderPageCount <= 1, in: pages,
            margins: (side: Self.pageMargins.left, top: Self.pageMargins.top)
        )
    }

    /// The page is below its picture now, which moves to exactly the same place and fades away.
    private func fadeOutPlaceholder(over page: PDFPage?) {
        if placeholderPresenter.isVisible, let page = page {
            let frame = convert(pdfView.convert(page.bounds(for: pdfView.displayBox), from: page), from: pdfView)
            if frame.width > 1, frame.height > 1, frame.intersects(bounds) { placeholder.frame = roundedToPixels(frame) }
        }
        placeholderPresenter.setVisible(false)
    }

    /// Takes the former document away; the text says what is going on. With `retry` a button comes along.
    func showMessage(_ text: String, retry: (() -> Void)? = nil) {
        lockedDocument = nil
        bookmark = nil
        stopReading()
        pdfView.document = nil
        messageLabel.setText(text)
        arrange(pages: false, message: true)
        retryButton.onClick = retry
        retryButton.setIsHidden(retry == nil)
    }

    func clear() {
        showMessage("")
        setVersionBanner(nil)
    }

    func show(_ content: Content, file: URL) {
        switch content {
        case .pdf(let document, _) where document.isLocked:
            askForPassword(document, file: file)
        case .pdf(let document, let outline):
            showPages(of: document, source: .mappedFile(file, password: nil), outline: outline)
        case .image(let document):
            showPages(of: document, source: nil, outline: [])
        case .text(let text):
            bookmark?.open()
            stopReading()
            pdfView.document = nil
            arrange(pages: false, message: false)
            showText(text)
        case .unsupported:
            bookmark?.open()
            showMessage("Vorschau für dieses Dateiformat nicht verfügbar. Datei kann exportiert oder herausgezogen werden.")
        }
    }

    /// Shows only what belongs to the current contents.
    private func arrange(pages: Bool, message: Bool) {
        isLoading = false
        loadingHintTimer?.cancel()
        loadingHintTimer = nil
        loadingHintPresenter.setVisible(false)
        if !pages { placeholderPresenter.setVisible(false) }
        pdfView.setIsHidden(!pages)
        pill.setIsHidden(!pages)
        messageLabel.setIsHidden(!message)
        retryButton.setIsHidden(true)
        textView?.setIsHidden(true)
        passwordCard?.setIsHidden(true)
        if !pages {
            hasPreviews = false
            strip.clear()
            showOutline([])
        }
        needsLayout = true
    }

    private func showPages(of document: PDFDocument, source: PDFPageWorker.Source?, outline: [OutlineEntry]) {
        lockedDocument = nil
        stopReading()
        arrange(pages: true, message: false)
        let count = document.pageCount
        if let source = source, count > 1 {
            hasPreviews = true
            strip.show(source, pageCount: count)
        } else {
            hasPreviews = false
            strip.clear()
        }
        showOutline(isInDialog ? [] : outline)
        // The page width follows from the final size of the view.
        layoutSubtreeIfNeeded()
        pdfView.document = document
        updateTwoPages()
        pdfView.autoScales = true
        useOverlayScrollers()
        scrollToTop()
        let start = bookmark?.startPage(of: count)
        if let start = start, let page = document.page(at: start - 1) { pdfView.go(to: page) }
        fadeOutPlaceholder(over: document.page(at: 0))
        bookmark?.open(page: start ?? 1, of: count)
        arrive()
        endWatcher.begin()
        isReading = true
        pageOrScaleChanged()
        if let start = start, explainsStart { resumeHint.show(page: start) }
        explainsStart = false
        onPagesShown?(count)
    }

    /// This page is in view without anybody having turned to it.
    private func arrive() {
        if let page = pdfView.pageRead { bookmark?.arrive(at: page, of: pdfView.document?.pageCount ?? 1) }
    }

    /// The document leaves. Pages PDFKit names from now on were not read.
    private func stopReading() {
        isReading = false
        resumeHint.hide()
    }

    // MARK: - Table of Contents

    private func showOutline(_ entries: [OutlineEntry]) {
        outline = entries
        outlineSelection = OutlineSelection()
        if !entries.isEmpty, outlineList == nil { buildOutline() }
        outlineList?.show(entries)
        updateSide()
    }

    private func buildOutline() {
        let list = OutlineListView()
        list.onSelect = { [weak self] in self?.openSection($0) }
        addSubview(list, positioned: .below, relativeTo: placeholder)
        outlineList = list
        let control = PillSegmentedControl<Side>(height: Self.switchHeight, accessibilityLabel: "Neben dem Dokument")
        control.onSelect = { [weak self] in self?.chooseSide($0) }
        addSubview(control, positioned: .below, relativeTo: placeholder)
        sideSwitch = control
    }

    private func chooseSide(_ side: Side) {
        guard side != chosenSide else { return }
        chosenSide = side
        updateSide()
    }

    private func updateSide() {
        let hasOutline = !outline.isEmpty
        let showsOutline = hasOutline && chosenSide == .outline
        sideSwitch?.setIsHidden(!hasOutline)
        sideSwitch?.update(segments: [
            .init(value: .pages, title: "Seiten", toolTip: "Bilder der Seiten"),
            .init(value: .outline, title: "Inhalt", toolTip: "Inhaltsverzeichnis")
        ], selected: chosenSide)
        outlineList?.setIsHidden(!showsOutline)
        strip.setIsHidden(!hasPreviews || showsOutline)
        needsLayout = true
    }

    private func openSection(_ row: Int) {
        guard outline.indices.contains(row), let page = outline[row].page, let landing = pdfView.go(to: outline[row]) else { return }
        resumeHint.hide()
        outlineSelection.click(row, page: page, landing: landing)
        pageOrScaleChanged()
    }

    // MARK: - Two Pages

    var canShowTwoPages: Bool {
        !isInDialog && TwoPageLayout.fits(width: pdfView.bounds.width, pageCount: pdfView.document?.pageCount ?? 0)
    }

    private func updateTwoPages() {
        let wasTwoUp = pdfView.isTwoUp, wasReading = isReading
        // On the way PDFKit names pages nobody turned to.
        isReading = false
        pill.twoPages = canShowTwoPages ? showsTwoPages : nil
        pdfView.setTwoUp(canShowTwoPages && showsTwoPages)
        isReading = wasReading
        if pdfView.isTwoUp != wasTwoUp { arrive() }
        needsLayout = true
        pageOrScaleChanged()
    }

    /// The window has become wider or narrower. PDFKit is in the middle of its own layout, so it changes afterwards.
    private func followTwoPages() {
        let isPossible = canShowTwoPages
        pill.twoPages = isPossible ? showsTwoPages : nil
        guard pdfView.document != nil, pdfView.isTwoUp != (isPossible && showsTwoPages) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.pdfView.document != nil else { return }
            self.updateTwoPages()
        }
    }

    private func showText(_ text: String) {
        let scroll: OverlayScrollView
        if let known = textView {
            scroll = known
        } else {
            scroll = OverlayScrollView()
            let content = NSTextView()
            content.isEditable = false
            content.font = NSFont.userFixedPitchFont(ofSize: 12.5)
            content.textColor = RedesignTheme.textPrimary
            content.backgroundColor = RedesignTheme.bgSurface
            content.textContainerInset = NSSize(width: 20, height: 20)
            // A text view made without a size would never grow with its text.
            content.isVerticallyResizable = true
            content.isHorizontallyResizable = false
            content.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            content.textContainer?.widthTracksTextView = true
            content.autoresizingMask = [.width]
            scroll.documentView = content
            scroll.hasVerticalScroller = true
            scroll.borderType = .noBorder
            textView = scroll
            addSubview(scroll, positioned: .below, relativeTo: pill)
        }
        (scroll.documentView as? NSTextView)?.string = text
        scroll.setIsHidden(false)
        needsLayout = true
    }

    // MARK: - Older Version

    /// - Parameter text: Says which version is on screen; nothing for the latest one.
    func setVersionBanner(_ text: String?) {
        guard let text = text else {
            if banner?.isHidden == false {
                banner?.isHidden = true
                needsLayout = true
            }
            return
        }
        let shown: VersionBannerView
        if let known = banner {
            shown = known
        } else {
            shown = VersionBannerView { [weak self] in self?.onShowLatestVersion?() }
            banner = shown
            addSubview(shown)
        }
        shown.show(text)
        shown.isHidden = false
        needsLayout = true
    }

    // MARK: - Password

    private func askForPassword(_ document: PDFDocument, file: URL) {
        stopReading()
        pdfView.document = nil
        lockedDocument = (document, file)
        arrange(pages: false, message: false)
        let card: PasswordCardView
        if let known = passwordCard {
            card = known
        } else {
            card = PasswordCardView { [weak self] in self?.unlock(with: $0) }
            passwordCard = card
            addSubview(card)
        }
        card.reset()
        card.isHidden = false
        needsLayout = true
        window?.makeFirstResponder(card.field)
    }

    private func unlock(with password: String) {
        guard let locked = lockedDocument else { return }
        guard locked.document.unlock(withPassword: password) else {
            passwordCard?.showError("Falsches Passwort. Bitte erneut versuchen.")
            needsLayout = true
            NSSound.beep()
            return
        }
        passwordCard?.reset()
        showPages(
            of: locked.document, source: .mappedFile(locked.file, password: password), outline: locked.document.outlineEntries()
        )
    }

    /// PDFKit scales the page after it has placed it, which would hide the margin above the first one.
    private func scrollToTop() {
        pdfView.layoutDocumentView()
        guard let pages = pdfView.documentView else { return }
        pages.scroll(NSPoint(x: pages.bounds.minX, y: pages.isFlipped ? pages.bounds.minY : pages.bounds.maxY))
    }

    /// Like everywhere else in the app: with a mouse, PDFKit would show a light strip along the edge.
    @objc private func useOverlayScrollers() {
        guard let scroll = pdfView.documentView?.enclosingScrollView else { return }
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
    }

    @objc private func scrollerPreferenceChanged() {
        // PDFKit follows the new preference first.
        DispatchQueue.main.async { [weak self] in self?.useOverlayScrollers() }
    }

    // MARK: - Pages and Scale

    @objc private func pageOrScaleChanged() {
        guard let document = pdfView.document else { return }
        let index = pdfView.currentPage.map { document.index(for: $0) } ?? 0
        strip.setCurrentPage(index)
        let formerWidth = pill.preferredWidth
        pill.show(page: index + 1, of: max(1, document.pageCount), scale: pdfView.scaleFactor)
        if pill.preferredWidth != formerWidth { needsLayout = true }
        guard isReading else { return }
        if !pdfView.isSettling, let page = pdfView.pageRead { bookmark?.read(page: page, of: document.pageCount) }
        outlineList?.setCurrentRow(outlineSelection.row(in: outline, page: index + 1))
    }

    private func showPage(_ index: Int) {
        guard let page = pdfView.document?.page(at: index) else { return }
        pdfView.go(to: page)
        // At the end of the document the page before may still count as the current one.
        strip.setCurrentPage(index)
    }

    var showsPages: Bool { pdfView.document != nil }

    func zoom(_ step: ZoomStep) {
        guard showsPages else { return }
        switch step {
        case .closer: zoom(by: 1.2)
        case .farther: zoom(by: 1 / 1.2)
        case .fit: fitPage()
        }
    }

    private func zoom(by factor: CGFloat) {
        pdfView.autoScales = false
        pdfView.scaleFactor = min(4, max(0.25, pdfView.scaleFactor * factor))
    }

    private func fitPage() {
        pdfView.autoScales = true
        pageOrScaleChanged()
    }

    /// For the check in the demo.
    var demoPill: (text: String, frame: NSRect) { (pill.shownText, pill.frame) }
    var demoStrip: (visible: [Int], drawn: [Int], current: Int) { strip.demoState }
    var demoHint: String? { resumeHint.isVisible ? resumeHint.view.text : nil }
    var demoIsTwoUp: Bool { pdfView.isTwoUp }
    /// The switch, the lines and the marked one, or nothing without a table of contents.
    var demoOutline: (lines: Int, current: Int?, isShown: Bool)? {
        guard let list = outlineList, sideSwitch?.isHidden == false else { return nil }
        return (list.entries.count, list.currentRow, !list.isHidden)
    }
    /// Nothing next to the pages, above them or below them lies on top of something else.
    var demoIsTidy: Bool {
        let side = [strip, sideSwitch, outlineList].compactMap { $0 }.filter { !$0.isHidden }
        return side.allSatisfy { $0.frame.maxX <= pdfView.frame.minX + 0.5 && bounds.contains($0.frame) }
            && zip(side, side.dropFirst()).allSatisfy { !$0.frame.intersects($1.frame) }
            && sideSwitch.map { $0.isHidden || $0.areSegmentsTidy } != false
            && (!resumeHint.isVisible || !resumeHint.view.frame.intersects(pill.frame))
    }
    func showOutlineForDemo(_ isShown: Bool) { chooseSide(isShown ? .outline : .pages) }
    func openSectionForDemo(_ row: Int) { outlineList?.onSelect?(row) }
    func pressHintForDemo() { resumeHint.view.button.performClick(nil) }
    func pressTwoPagesForDemo() { pill.onTwoPages?() }
    func showPageForDemo(_ index: Int) { showPage(index) }

    // MARK: - Colours

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgViewerCanvas, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
        // PDFView keeps the resolved colour, so it has to be set again.
        pdfView.backgroundColor = RedesignTheme.bgViewerCanvas
    }
}

// MARK: - Placeholder

/// A page of paper with a shadow, as PDFKit draws it. Clicks go to what is below.
private final class PagePlaceholderView: PresentableView, MovesAsOne {
    private let paper = CardShadowView(cornerRadius: 0)
    private let picture = AspectFillTopImageView(cornerRadius: 0)

    var pictureSize: NSSize { picture.image?.size ?? .zero }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        paper.layer?.backgroundColor = NSColor.white.cgColor
        for view in [paper, picture] as [NSView] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Erste Seite, Dokument wird geladen")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ image: NSImage) { picture.image = image }
}

// MARK: - Floating Pill

/// `−  100 %  +  |  Seite 1 von 2  |  two pages, full screen` (D8)
private final class ViewerPillView: NSView {
    static let height: CGFloat = 38
    private static let textFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    private static let zoomFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
    private static let buttonSize: CGFloat = 28
    private static let zoomWidth: CGFloat = 56
    /// As far from the ends as from top and bottom, so that the round buttons share the centre of the ends.
    private static let inset = (height - buttonSize) / 2

    var onZoom: ((CGFloat) -> Void)?
    var onFit: (() -> Void)?
    var onFullScreen: (() -> Void)?
    var onTwoPages: (() -> Void)?
    /// Whether two pages are side by side, or nothing if there is no room for them.
    var twoPages: Bool? {
        didSet {
            guard twoPages != oldValue else { return }
            twoPagesButton.setIsHidden(twoPages == nil)
            twoPagesButton.isActiveState = twoPages == true
            twoPagesButton.setAccessibilityValue(twoPages == true ? "Ein" : "Aus")
            needsLayout = true
        }
    }
    var showsFullScreen = true {
        didSet {
            fullScreenButton.isHidden = !showsFullScreen
            needsLayout = true
        }
    }

    var isAlwaysSolid = false {
        didSet { surface.glass.isAlwaysSolid = isAlwaysSolid }
    }

    private let surface = FloatingSurfaceView(kind: .bar, shadow: .floating, cornerRadius: ViewerPillView.height / 2)
    private let zoomOutButton = PillGroupItemButton(icon: .minus, iconSize: 13)
    private let zoomButton = NSButton()
    private let zoomInButton = PillGroupItemButton(icon: .plus, iconSize: 13)
    private let divider = HairlineView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let twoPagesButton = PillGroupItemButton(icon: .pages, iconSize: 14)
    private let fullScreenButton = PillGroupItemButton(icon: .fitPage, iconSize: 15)
    private var shown: (page: Int, count: Int, percent: Int)?

    init() {
        super.init(frame: .zero)
        addSubview(surface)
        for button in [zoomOutButton, zoomInButton, twoPagesButton, fullScreenButton] { button.isOnGlass = true }

        func configure(_ button: NSButton, _ name: String, _ action: Selector) {
            button.toolTip = name
            button.setAccessibilityLabel(name)
            button.target = self
            button.action = action
            surface.addSubview(button)
        }
        configure(zoomOutButton, "Verkleinern", #selector(zoomOutClicked))
        configure(zoomInButton, "Vergrößern", #selector(zoomInClicked))
        configure(twoPagesButton, "Zwei Seiten nebeneinander", #selector(twoPagesClicked))
        twoPagesButton.isHidden = true
        configure(fullScreenButton, "Vollbild", #selector(fullScreenClicked))
        zoomButton.isBordered = false
        configure(zoomButton, "An Fenster anpassen", #selector(fitClicked))
        surface.addSubview(divider)
        pageLabel.font = Self.textFont
        pageLabel.textColor = RedesignTheme.secondaryOnGlass
        pageLabel.alignment = .center
        surface.addSubview(pageLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var shownText: String { "\(zoomButton.title) | \(pageLabel.stringValue)" }

    func show(page: Int, of count: Int, scale: CGFloat) {
        let percent = Int((scale * 100).rounded())
        if let shown = shown, shown == (page, count, percent) { return }
        shown = (page, count, percent)
        zoomButton.attributedTitle = NSAttributedString(string: "\(percent) %", attributes: [
            .font: Self.zoomFont, .foregroundColor: RedesignTheme.textPrimary
        ])
        zoomButton.setAccessibilityValue("\(percent) Prozent")
        pageLabel.setText("Seite \(page) von \(count)")
        needsLayout = true
    }

    private var pageWidth: CGFloat { ValueStyle.width(of: pageLabel.stringValue, font: Self.textFont) }

    var preferredWidth: CGFloat {
        let buttons: CGFloat = 2 + (twoPages == nil ? 0 : 1) + (showsFullScreen ? 1 : 0)
        return 2 * Self.inset + buttons * Self.buttonSize + Self.zoomWidth + 10 + 1 + 12 + pageWidth + 8
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        surface.frame = bounds
        var x = Self.inset
        func put(_ view: NSView, width: CGFloat, height: CGFloat, gap: CGFloat = 0) {
            view.frame = roundedToPixels(NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height))
            x += width + gap
        }
        let size = Self.buttonSize
        put(zoomOutButton, width: size, height: size)
        put(zoomButton, width: Self.zoomWidth, height: size)
        put(zoomInButton, width: size, height: size, gap: 10)
        put(divider, width: 1, height: 16, gap: 12)
        let lineHeight = ValueStyle.lineHeight(of: Self.textFont)
        pageLabel.place(NSRect(x: x, y: (bounds.height - lineHeight) / 2, width: pageWidth, height: lineHeight))
        x += pageWidth + 8
        if twoPages != nil { put(twoPagesButton, width: size, height: size) }
        put(fullScreenButton, width: size, height: size)
    }

    @objc private func zoomOutClicked() { onZoom?(1 / 1.2) }
    @objc private func zoomInClicked() { onZoom?(1.2) }
    @objc private func fitClicked() { onFit?() }
    @objc private func twoPagesClicked() { onTwoPages?() }
    @objc private func fullScreenClicked() { onFullScreen?() }
}

/// Thin line between two parts.
final class HairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.borderSubtle, for: effectiveAppearance)
    }
}

// MARK: - Banner of an Older Version

private final class VersionBannerView: NSView {
    static let height: CGFloat = 40
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let button = PillTextButton(title: "Zur aktuellen Version", style: .neutral, height: 26)
    private let line = NSView()
    private let onShowLatest: () -> Void

    init(onShowLatest: @escaping () -> Void) {
        self.onShowLatest = onShowLatest
        super.init(frame: .zero)
        wantsLayer = true
        icon.image = VectorIcons.icon(.clock, size: 14, template: true)
        icon.contentTintColor = RedesignTheme.warning
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.textColor = RedesignTheme.textPrimary
        label.lineBreakMode = .byTruncatingTail
        button.target = self
        button.action = #selector(clicked)
        line.wantsLayer = true
        for view in [icon, label, button, line] as [NSView] { addSubview(view) }
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ text: String) {
        label.setText(text)
        label.toolTip = text
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        icon.frame = roundedToPixels(NSRect(x: 14, y: (bounds.height - 14) / 2, width: 14, height: 14))
        let size = button.intrinsicContentSize
        button.frame = roundedToPixels(NSRect(
            x: bounds.width - 12 - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height
        ))
        let height = label.intrinsicContentSize.height
        label.place(NSRect(
            x: 37, y: (bounds.height - height) / 2, width: max(0, button.frame.minX - 10 - 37), height: height
        ))
        line.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveOpaque(
            RedesignTheme.warningSoft, over: RedesignTheme.bgSurface, for: effectiveAppearance
        )
        line.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.warningBorder, for: effectiveAppearance)
    }

    @objc private func clicked() { onShowLatest() }
}

// MARK: - Loading

/// A small opaque capsule; it lies on a page and has no glass for the moment it is seen.
private final class LoadingHintView: PresentableView {
    static let height: CGFloat = 28
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private let label = NSTextField(labelWithString: "Dokument wird geladen …")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        layer?.borderWidth = 1
        label.font = Self.font
        label.textColor = RedesignTheme.textSecondary
        addSubview(label)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    var preferredWidth: CGFloat { ValueStyle.width(of: label.stringValue, font: Self.font) + 28 }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let height = ValueStyle.lineHeight(of: Self.font)
        label.place(NSRect(x: 14, y: (bounds.height - height) / 2, width: max(0, bounds.width - 28), height: height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: effectiveAppearance)
    }
}

// MARK: - Password

private final class PasswordCardView: NSView, NSTextFieldDelegate {
    let field = FocusReportingSecureField()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let onUnlock: (String) -> Void

    init(onUnlock: @escaping (String) -> Void) {
        self.onUnlock = onUnlock
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = RedesignTheme.radiusLG
        layer?.borderWidth = 1

        let icon = NSImageView()
        icon.image = VectorIcons.icon(.lock, size: 28, template: true)
        icon.contentTintColor = RedesignTheme.accentText

        let title = NSTextField(labelWithString: "Dieses PDF ist passwortgeschützt")
        title.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        title.textColor = RedesignTheme.textPrimary

        let subtitle = NSTextField(wrappingLabelWithString: "Gib das Passwort ein, um den Inhalt anzuzeigen.")
        subtitle.font = NSFont.systemFont(ofSize: 12.5)
        subtitle.textColor = RedesignTheme.textSecondary
        subtitle.alignment = .center
        subtitle.preferredMaxLayoutWidth = 260

        let fieldRow = FormFieldView(field, placeholder: "Passwort eingeben", accessibilityLabel: "Passwort des PDFs")
        field.delegate = self
        field.target = self
        field.action = #selector(unlockClicked)

        errorLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.alignment = .center
        errorLabel.preferredMaxLayoutWidth = 260
        errorLabel.isHidden = true

        let button = PillTextButton(title: "Entsperren", style: .primary)
        button.target = self
        button.action = #selector(unlockClicked)

        let stack = NSStackView(views: [icon, title, subtitle, fieldRow, errorLabel, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let bottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        // The frame follows from the size that fits, a moment later.
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.widthAnchor.constraint(equalToConstant: 320),
            bottom,
            fieldRow.widthAnchor.constraint(equalToConstant: 256)
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var fittingSize: NSSize {
        NSSize(width: 320, height: subviews.first?.fittingSize.height ?? 0)
    }

    func reset() {
        field.stringValue = ""
        errorLabel.isHidden = true
    }

    func showError(_ text: String) {
        errorLabel.stringValue = text
        errorLabel.isHidden = false
        field.selectText(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        errorLabel.setIsHidden(true)
    }

    @objc private func unlockClicked() { onUnlock(field.stringValue) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.bgSurface, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.borderMedium, for: effectiveAppearance)
    }
}
