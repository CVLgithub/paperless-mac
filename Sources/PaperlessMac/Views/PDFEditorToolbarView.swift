import AppKit
import PaperlessCore

extension PDFEditorTool {
    var icon: VectorIcons.Name {
        switch self {
        case .select: return .cursor
        case .freeText: return .textTool
        case .highlight: return .highlighter
        case .underline: return .underline
        case .ink: return .pen
        case .square: return .rectangle
        }
    }

    /// Together with ⌃⌘, mostly the same as in Preview.
    var key: String {
        switch self {
        case .select: return "a"
        case .freeText: return "t"
        case .highlight: return "h"
        case .underline: return "u"
        case .ink: return "p"
        case .square: return "r"
        }
    }

    var toolTip: String {
        let explanation: String
        switch self {
        case .select: explanation = "Auswählen und lesen"
        case .freeText: explanation = "Text schreiben"
        case .highlight: explanation = "Text markieren"
        case .underline: explanation = "Text unterstreichen"
        case .ink: explanation = "Freihand zeichnen"
        case .square: explanation = "Rechteck zeichnen"
        }
        return "\(explanation) (⌃⌘\(key.uppercased()))"
    }
}

/// The bar at the top of the PDF editor: undoing, the tools, then only what the tool in use or the
/// selected annotation needs. Saving stays at the right, whatever else is shown.
final class PDFEditorToolbarView: NSView {
    struct Status: Equatable {
        /// Short enough for the smallest window.
        var text: String
        /// The whole story, for the tooltip and VoiceOver.
        var detail: String
        var isBusy = false
    }

    struct State: Equatable {
        var tool = PDFEditorTool.select
        /// Nothing where color or size do not matter.
        var color: PDFAnnotationColor?
        var textSize: Double?
        var hasSelection = false
        var canUndo = false
        var canRedo = false
        var canEdit = true
        var canSave = false
        var canSaveAsNew = true
        var partCount = 1
        /// The PDF is not on the server, so there is no document that could get a new version.
        var isOnlyHere = false
        var status: Status?
    }

    var onTool: ((PDFEditorTool) -> Void)?
    var onColor: ((PDFAnnotationColor) -> Void)?
    var onTextSize: ((Double) -> Void)?
    var onDelete: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onSave: (() -> Void)?
    var onSaveWithName: (() -> Void)?
    var onSaveAsNew: (() -> Void)?
    var onSaveAsFile: (() -> Void)?

    private static let itemHeight: CGFloat = 32

    private(set) var state = State()
    private let leading = NSStackView()
    private let trailing = NSStackView()
    private let undoButton = PillGroupItemButton(icon: .undo, iconSize: 13)
    private let redoButton = PillGroupItemButton(icon: .redo, iconSize: 13)
    private let toolsPill = SurfacePillGroupView(height: itemHeight)
    private let toolButtons = PDFEditorTool.allCases.map { PillGroupItemButton(icon: $0.icon, iconSize: 13.5) }
    private let swatches = PDFAnnotationColor.allCases.map { PDFEditorColorSwatchButton(color: $0) }
    private let colorStack = NSStackView()
    /// How the next or the selected annotation looks: color and size together.
    private let lookPill = SurfacePillGroupView(height: itemHeight)
    private let sizeButton = ChoiceButton(
        style: .inline, placeholder: "–", allowsEmpty: false, accessibilityLabel: "Textgröße"
    )
    private let deleteButton = PillIconButton(icon: .trash, title: nil, style: .surface, height: itemHeight, iconSize: 13)
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let saveButton = PillTextButton(title: "Sichern", style: .neutral, height: itemHeight)
    private let moreButton = PillIconButton(icon: .chevronDown, title: nil, style: .neutral, height: itemHeight, iconSize: 10)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("PDF bearbeiten")
        buildLeading()
        buildTrailing()
        NSLayoutConstraint.activate([
            leading.leadingAnchor.constraint(equalTo: leadingAnchor),
            leading.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailing.leadingAnchor.constraint(greaterThanOrEqualTo: leading.trailingAnchor, constant: 12),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        apply(state)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Building

    private func buildLeading() {
        addStack(leading, spacing: 8)

        let undoPill = SurfacePillGroupView(height: Self.itemHeight)
        undoPill.setAccessibilityLabel("Widerrufen und Wiederholen")
        set(undoButton, toolTip: "Widerrufen (⌘Z)", label: "Widerrufen", action: #selector(undoClicked))
        set(redoButton, toolTip: "Wiederholen (⇧⌘Z)", label: "Wiederholen", action: #selector(redoClicked))
        undoPill.addItem(undoButton)
        undoPill.addItem(redoButton)
        leading.addArrangedSubview(undoPill)
        leading.setCustomSpacing(12, after: undoPill)

        toolsPill.setAccessibilityLabel("Werkzeuge")
        for (index, tool) in PDFEditorTool.allCases.enumerated() {
            let button = toolButtons[index]
            set(button, toolTip: tool.toolTip, label: tool.germanTitle, action: #selector(toolClicked(_:)))
            button.tag = index
            toolsPill.addItem(button)
        }
        leading.addArrangedSubview(toolsPill)
        leading.setCustomSpacing(12, after: toolsPill)

        colorStack.orientation = .horizontal
        colorStack.alignment = .centerY
        colorStack.spacing = 4
        colorStack.edgeInsets = NSEdgeInsets(top: 0, left: 5, bottom: 0, right: 5)
        lookPill.setAccessibilityLabel("Farbe und Textgröße")
        for swatch in swatches {
            swatch.target = self
            swatch.action = #selector(colorClicked(_:))
            colorStack.addArrangedSubview(swatch)
        }
        lookPill.addItem(colorStack)

        sizeButton.onSelect = { [weak self] id in
            if let id = id { self?.onTextSize?(PDFTextNote.size(forChoice: id)) }
        }
        // The other controls must not move from one size to the next.
        sizeButton.widthAnchor.constraint(equalToConstant: 80).isActive = true
        lookPill.addItem(sizeButton)
        leading.addArrangedSubview(lookPill)

        set(deleteButton, toolTip: "Ausgewählte Anmerkung löschen (⌫)", label: "Ausgewählte Anmerkung löschen",
            action: #selector(deleteClicked))
        leading.addArrangedSubview(deleteButton)
    }

    private func buildTrailing() {
        addStack(trailing, spacing: 6)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        trailing.addArrangedSubview(spinner)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = RedesignTheme.textSecondary
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trailing.addArrangedSubview(statusLabel)
        trailing.setCustomSpacing(10, after: statusLabel)

        saveButton.target = self
        saveButton.action = #selector(saveClicked)
        saveButton.widthAnchor.constraint(equalToConstant: 86).isActive = true
        trailing.addArrangedSubview(saveButton)
        // One button in two parts: only the outer ends are round.
        trailing.setCustomSpacing(1, after: saveButton)
        saveButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        moreButton.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]

        set(moreButton, toolTip: "Weitere Arten zu sichern", label: "Weitere Arten zu sichern", action: #selector(moreClicked))
        moreButton.setAccessibilityRole(.menuButton)
        trailing.addArrangedSubview(moreButton)
    }

    private func addStack(_ stack: NSStackView, spacing: CGFloat) {
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
    }

    private func set(_ button: NSButton, toolTip: String, label: String, action: Selector) {
        button.toolTip = toolTip
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = action
    }

    // MARK: - Contents

    /// Can be called after every little change.
    func show(_ new: State) {
        guard new != state else { return }
        apply(new)
    }

    private func apply(_ new: State) {
        state = new
        undoButton.isEnabled = new.canUndo
        redoButton.isEnabled = new.canRedo
        for (index, tool) in PDFEditorTool.allCases.enumerated() {
            let button = toolButtons[index], isActive = tool == new.tool
            button.isEnabled = new.canEdit
            button.setAccessibilityValue(isActive ? "ausgewählt" : "")
            if isActive { toolsPill.selectedItem = button }
        }
        toolsPill.isEnabled = new.canEdit

        lookPill.setIsHidden(new.color == nil && new.textSize == nil)
        colorStack.setIsHidden(new.color == nil)
        for swatch in swatches {
            swatch.isEnabled = new.canEdit
            if let color = new.color { swatch.isSelectedSwatch = swatch.annotationColor == color }
        }
        sizeButton.setIsHidden(new.textSize == nil)
        sizeButton.isEnabled = new.canEdit
        if let size = new.textSize {
            sizeButton.show(PDFTextNote.choices(including: size), selectedID: PDFTextNote.choice(for: size))
            sizeButton.toolTip = "Textgröße (größer ⌃⌘+, kleiner ⌃⌘−)"
        }
        deleteButton.setIsHidden(!new.hasSelection)
        deleteButton.isEnabled = new.canEdit

        spinner.setIsHidden(new.status?.isBusy != true)
        if new.status?.isBusy == true { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        statusLabel.setIsHidden(new.status == nil)
        statusLabel.setText(new.status?.text ?? "")
        statusLabel.toolTip = new.status?.detail
        statusLabel.setAccessibilityLabel(new.status?.detail)

        // With splits there is no new version, only new documents.
        let hasSplits = new.partCount > 1
        let saving = new.isOnlyHere ? "Als Dokument sichern" : "Als neue Version sichern"
        saveButton.setTitle(hasSplits ? "Teilen …" : "Sichern")
        saveButton.toolTip = hasSplits
            ? "In \(new.partCount) neue Dokumente teilen (⌘S)"
            : "\(saving)\(new.isOnlyHere ? "" : ", das Original bleibt erhalten") (⌘S)"
        saveButton.setAccessibilityLabel(hasSplits ? "In \(new.partCount) Dokumente teilen" : saving)
        saveButton.isEnabled = new.canSave
        saveButton.style = new.canSave ? .primary : .neutral
        moreButton.style = saveButton.style
        moreButton.isEnabled = new.canSave || new.canSaveAsNew
    }

    private func makeSaveMenu() -> NSMenu {
        let hasSplits = state.partCount > 1
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, isEnabled: Bool) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = isEnabled
            menu.addItem(item)
        }
        let split = "In \(state.partCount) Dokumente teilen …"
        guard !state.isOnlyHere else {
            add(hasSplits ? split : "Als Dokument sichern …", #selector(saveClicked), isEnabled: state.canSave)
            add("Als Datei sichern …", #selector(saveAsFileClicked), isEnabled: state.canSave)
            return menu
        }
        add("Als neue Version sichern", #selector(saveClicked), isEnabled: state.canSave && !hasSplits)
        add("Neue Version mit Namen sichern …", #selector(saveWithNameClicked), isEnabled: state.canSave && !hasSplits)
        menu.addItem(.separator())
        add(hasSplits ? split : "Als neues Dokument sichern …", #selector(saveAsNewClicked), isEnabled: state.canSaveAsNew)
        return menu
    }

    // MARK: - Clicks

    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func toolClicked(_ sender: NSButton) { onTool?(PDFEditorTool.allCases[sender.tag]) }
    @objc private func colorClicked(_ sender: PDFEditorColorSwatchButton) { onColor?(sender.annotationColor) }
    @objc private func deleteClicked() { onDelete?() }
    @objc private func saveClicked() { onSave?() }
    @objc private func saveWithNameClicked() { onSaveWithName?() }
    @objc private func saveAsNewClicked() { onSaveAsNew?() }
    @objc private func saveAsFileClicked() { onSaveAsFile?() }

    @objc private func moreClicked() {
        makeSaveMenu().popUp(
            positioning: nil, at: NSPoint(x: 0, y: moreButton.isFlipped ? moreButton.bounds.height + 4 : -4), in: moreButton
        )
    }

    // MARK: - Runtime checks

    /// Whether everything shown has its full size and its own place.
    var demoFits: Bool {
        layoutSubtreeIfNeeded()
        let isComplete = statusLabel.isHidden || statusLabel.frame.width >= floor(statusLabel.intrinsicContentSize.width)
        return isComplete && leading.frame.maxX <= trailing.frame.minX
            && [leading, trailing].allSatisfy { bounds.contains($0.frame) && !$0.frame.isEmpty }
    }
}
