import AppKit
import PaperlessCore
import QuartzCore

/// Global drag-in overlay shown over the main window when droppable files are dragged into PaperlessMac.
/// Mirrors `file-drop.component.html` from the Paperless redesign while staying 100% AppKit / macOS 10.15 compatible.
final class FileDropOverlayView: NSView {
    static let supportedExtensions: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "tif", "tiff", "webp", "gif",
        "txt", "md", "docx", "xlsx", "odt"
    ]

    private let backdropLayer = CALayer()
    private let dashedBorderLayer = CAShapeLayer()

    private let card = FloatingSurfaceView(kind: .sheet, shadow: .floating, cornerRadius: GlassRadius.dialog)
    private let iconBadgeView = NSView()
    private let iconImageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Dateien zum Hochladen ablegen")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "PDF, PNG, JPEG, TIFF, WebP oder Textdateien")
    private let countBadgeView = NSView()
    private let countBadgeLabel = NSTextField(labelWithString: "")

    private var isShowingHighlight: Bool = false
    private var animationGeneration: Int = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Static Drag-In Helpers

    static func extractDroppableFileURLs(from draggingInfo: NSDraggingInfo) -> [URL] {
        let pasteboard = draggingInfo.draggingPasteboard
        let readOptions: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]

        let rawURLs: [URL]
        if let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: readOptions) as? [URL],
           !objects.isEmpty {
            rawURLs = objects
        } else if let items = pasteboard.pasteboardItems {
            rawURLs = items.compactMap { item -> URL? in
                guard let urlString = item.string(forType: .fileURL) else { return nil }
                return URL(string: urlString)
            }
        } else {
            rawURLs = []
        }

        let fm = FileManager.default
        var seenPaths = Set<String>()
        var result: [URL] = []

        for url in rawURLs {
            guard url.isFileURL else { continue }
            let standardized = url.standardizedFileURL
            let path = standardized.path

            // Prevent self-drops from PaperlessMac's own drag-out cache.
            if path.contains("de.cvl.paperless-mac/DragCache") {
                continue
            }

            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                continue
            }

            let ext = standardized.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else {
                continue
            }

            if seenPaths.insert(path).inserted {
                result.append(standardized)
            }
        }

        return result
    }

    // MARK: - Public API

    func showDropHighlight(fileCount: Int) {
        animationGeneration += 1
        isShowingHighlight = true

        if fileCount > 0 {
            countBadgeLabel.stringValue = fileCount == 1
                ? "1 Datei zum Hochladen bereit"
                : "\(fileCount) Dateien zum Hochladen bereit"
            countBadgeView.isHidden = false
        } else {
            countBadgeView.isHidden = true
        }

        let wasHidden = isHidden
        if wasHidden {
            alphaValue = 0
            isHidden = false
        }
        if card.bounds.isEmpty { layoutSubtreeIfNeeded() }
        if let cardLayer = card.layer {
            let small = Motion.pose(of: card, scale: 0.94)
            Motion.spring(cardLayer, from: wasHidden ? small : .atRest, with: .appear)
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1.0
        }
    }

    func hideDropHighlight() {
        guard !isHidden || isShowingHighlight else { return }
        animationGeneration += 1
        let expectedGeneration = animationGeneration
        isShowingHighlight = false

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self = self,
                  self.animationGeneration == expectedGeneration,
                  !self.isShowingHighlight else { return }
            self.isHidden = true
        })
    }

    // MARK: - Hit Testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Never intercept mouse or drag events so clicks and drag-tracking pass cleanly to the window underneath.
        return nil
    }

    // MARK: - Layout & Appearance

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        backdropLayer.frame = bounds
        dashedBorderLayer.frame = bounds

        let insetRect = bounds.insetBy(dx: 14, dy: 14)
        if insetRect.width > 40 && insetRect.height > 40 {
            dashedBorderLayer.path = CGPath(
                roundedRect: insetRect,
                cornerWidth: 20,
                cornerHeight: 20,
                transform: nil
            )
        } else {
            dashedBorderLayer.path = nil
        }

        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    // MARK: - Setup

    private func setup() {
        wantsLayer = true
        isHidden = true
        alphaValue = 0

        layer?.addSublayer(backdropLayer)

        dashedBorderLayer.fillColor = NSColor.clear.cgColor
        dashedBorderLayer.lineWidth = 2.2
        dashedBorderLayer.lineDashPattern = [10, 7]
        dashedBorderLayer.lineCap = .round
        layer?.addSublayer(dashedBorderLayer)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 30, left: 28, bottom: 28, right: 28)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.glass.addSubview(stack)

        // Icon badge
        iconBadgeView.wantsLayer = true
        iconBadgeView.layer?.cornerRadius = 18
        iconBadgeView.translatesAutoresizingMaskIntoConstraints = false

        iconImageView.image = VectorIcons.icon(.upload, size: 42, template: true)
        iconImageView.contentTintColor = .white
        iconImageView.imageScaling = .scaleProportionallyUpOrDown
        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconBadgeView.addSubview(iconImageView)

        stack.addArrangedSubview(iconBadgeView)
        stack.setCustomSpacing(14, after: iconBadgeView)

        // Title
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = RedesignTheme.textPrimary
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(titleLabel)

        // Subtitle
        subtitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = RedesignTheme.secondaryOnGlass
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(subtitleLabel)

        // File count pill badge
        countBadgeView.wantsLayer = true
        countBadgeView.layer?.cornerRadius = 12
        countBadgeView.isHidden = true
        countBadgeView.translatesAutoresizingMaskIntoConstraints = false

        countBadgeLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        countBadgeLabel.textColor = RedesignTheme.accentOnGlass
        countBadgeLabel.alignment = .center
        countBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        countBadgeView.addSubview(countBadgeLabel)

        stack.setCustomSpacing(14, after: subtitleLabel)
        stack.addArrangedSubview(countBadgeView)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 400),

            // The texts give the card its height; the glass only follows.
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),

            iconBadgeView.widthAnchor.constraint(equalToConstant: 72),
            iconBadgeView.heightAnchor.constraint(equalToConstant: 72),

            iconImageView.centerXAnchor.constraint(equalTo: iconBadgeView.centerXAnchor),
            iconImageView.centerYAnchor.constraint(equalTo: iconBadgeView.centerYAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: 42),
            iconImageView.heightAnchor.constraint(equalToConstant: 42),

            subtitleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 336),

            countBadgeView.heightAnchor.constraint(equalToConstant: 24),
            countBadgeLabel.leadingAnchor.constraint(equalTo: countBadgeView.leadingAnchor, constant: 12),
            countBadgeLabel.trailingAnchor.constraint(equalTo: countBadgeView.trailingAnchor, constant: -12),
            countBadgeLabel.centerYAnchor.constraint(equalTo: countBadgeView.centerYAnchor)
        ])

        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        let isDark = RedesignTheme.isDark(appearance)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let dimColor = isDark
            ? NSColor(white: 0.04, alpha: 0.56)
            : NSColor(white: 0.96, alpha: 0.62)
        backdropLayer.backgroundColor = RedesignTheme.resolveCGColor(dimColor, for: appearance)

        dashedBorderLayer.strokeColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)

        iconBadgeView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.accent, for: appearance)
        countBadgeView.layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.lens, for: appearance)

        CATransaction.commit()
    }
}
