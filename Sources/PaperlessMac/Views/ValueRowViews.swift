import AppKit
import PaperlessCore

// B3: rows with a grey label on the left and a bold value on the right that is edited in place.
// All of them place their parts by hand; the inspector holds a dozen of them.

/// What a `ValueRowView` can show on its right side.
protocol ValueControl: NSView {
    /// Width that shows the whole value, at most `maximum`. The frame gets `ValueStyle.outset` more on both sides.
    func preferredWidth(maximum: CGFloat) -> CGFloat
    /// Called when the preferred width may have changed.
    var onWidthChange: (() -> Void)? { get set }
}

enum ValueStyle {
    static let rowHeight: CGFloat = 26
    static let rowSpacing: CGFloat = 8
    /// The grey ground reaches this far beyond the text. It belongs to the frame of the view: macOS 10.15 cuts
    /// off whatever a view draws outside of itself. Layout aligns the text, not the ground.
    static let outset: CGFloat = 8
    static let groundInsets = NSEdgeInsets(top: 0, left: outset, bottom: 0, right: outset)
    static let labelFont = NSFont.systemFont(ofSize: 12.5)
    static let valueFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)

    private static let sizingLabel = NSTextField(labelWithString: "")
    private static var widths: [NSFont: [String: CGFloat]] = [:]

    /// Main thread only. Measuring text is slow and the values repeat.
    static func width(of text: String, font: NSFont) -> CGFloat {
        if let known = widths[font]?[text] { return known }
        sizingLabel.font = font
        sizingLabel.stringValue = text
        let width = ceil(sizingLabel.intrinsicContentSize.width)
        if (widths[font]?.count ?? 0) > 500 { widths[font] = nil }
        widths[font, default: [:]][text] = width
        return width
    }

    static func lineHeight(of font: NSFont) -> CGFloat {
        if let known = lineHeights[font] { return known }
        sizingLabel.font = font
        sizingLabel.stringValue = "Ag"
        let height = ceil(sizingLabel.intrinsicContentSize.height)
        lineHeights[font] = height
        return height
    }

    private static var lineHeights: [NSFont: CGFloat] = [:]
}

/// Grey ground while the mouse is over a value, white one with a blue frame while it is edited.
/// The frame lies inside, so nothing around the field can cut it off.
final class ValueBackdropView: NSView {
    static let focusWidth: CGFloat = 2
    /// Pills are grey all the time.
    private let isAlwaysFilled: Bool

    var isHovered = false { didSet { if isHovered != oldValue { applyColors() } } }
    var isFocused = false { didSet { if isFocused != oldValue { applyColors() } } }
    /// Keyboard focus on a button: only the frame, as there is nothing to type into.
    var isWhiteWhenFocused = true

    init(cornerRadius: CGFloat = 8, isAlwaysFilled: Bool = false) {
        self.isAlwaysFilled = isAlwaysFilled
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let appearance = effectiveAppearance
        func color(_ color: NSColor) -> CGColor { RedesignTheme.resolveCGColor(color, for: appearance) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isFocused && isWhiteWhenFocused {
            layer?.backgroundColor = color(RedesignTheme.bgSurface)
        } else if isHovered {
            layer?.backgroundColor = color(RedesignTheme.bgPillHover)
        } else {
            layer?.backgroundColor = isAlwaysFilled ? color(RedesignTheme.bgPill) : NSColor.clear.cgColor
        }
        layer?.borderWidth = isFocused ? Self.focusWidth : (isAlwaysFilled ? 1 : 0)
        layer?.borderColor = color(isFocused ? RedesignTheme.accent : RedesignTheme.borderSubtle)
        CATransaction.commit()
    }
}

/// Puts the focus back where it was before a popover. Without it, AppKit hands the focus to the first
/// field of the window, which selects the whole title of the document for whatever is typed next.
final class FocusKeeper {
    private weak var window: NSWindow?
    private weak var former: NSResponder?

    init(_ window: NSWindow?) {
        self.window = window
        former = Self.owner(of: window?.firstResponder)
    }

    func restore() {
        apply()
        // The window may become the key window only after the popover is gone.
        DispatchQueue.main.async { self.apply() }
    }

    private func apply() {
        guard let window = window, let current = Self.owner(of: window.firstResponder), current !== former else { return }
        // Somebody who closes the popover with a click into a field wants to go on there.
        if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp, event.window === window,
           let view = current as? NSView, view.convert(view.bounds, to: nil).contains(event.locationInWindow) { return }
        let isStillThere = (former as? NSView)?.window === window
        window.makeFirstResponder(isStillThere ? former : nil)
    }

    /// Fields share one editor, so the field itself is what counts.
    private static func owner(of responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor { return editor.delegate as? NSResponder }
        return responder
    }
}

/// Follows the mouse for a view, which calls `update()` in its `updateTrackingAreas()`.
final class HoverTracker: NSObject {
    private weak var view: NSView?
    private var area: NSTrackingArea?
    private let onChange: (Bool) -> Void

    init(_ view: NSView, onChange: @escaping (Bool) -> Void) {
        self.view = view
        self.onChange = onChange
        super.init()
        update()
    }

    func update() { area = view?.followMouse(insteadOf: area, owner: self) }

    @objc(mouseEntered:) private func mouseEntered(_ event: NSEvent) { onChange(true) }
    @objc(mouseExited:) private func mouseExited(_ event: NSEvent) { onChange(false) }
}

// MARK: - Text

/// A value that is typed. In a row it looks like plain text until the mouse or the keyboard gets
/// there, in a form it is a pill.
class TextValueView: NSView, ValueControl, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    /// The user is done with the field, by ↩, ⇥ or a click elsewhere.
    var onEndEditing: (() -> Void)?
    var onWidthChange: (() -> Void)?

    enum Style { case inline, pill }

    let field = FocusReportingTextField()
    fileprivate let backdrop: ValueBackdropView
    private let style: Style
    private var hover: HoverTracker?
    private var textBeforeEditing = ""
    private(set) var isEditing = false
    fileprivate static let pillPadding: CGFloat = 12
    fileprivate var edgePadding: CGFloat { style == .pill ? Self.pillPadding : ValueStyle.outset }

    /// Room on the right for an icon.
    var accessoryWidth: CGFloat { 0 }

    init(placeholder: String, accessibilityLabel: String, style: Style = .inline) {
        self.style = style
        backdrop = style == .pill
            ? ValueBackdropView(cornerRadius: ChoiceButton.pillHeight / 2, isAlwaysFilled: true)
            : ValueBackdropView()
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(backdrop)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = ValueStyle.valueFont
        field.textColor = RedesignTheme.textPrimary
        field.alignment = style == .pill ? .left : .right
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: ValueStyle.labelFont,
            .foregroundColor: RedesignTheme.secondaryOnGlass,
            .paragraphStyle: style == .pill ? NSParagraphStyle.default : Self.rightAligned
        ])
        field.delegate = self
        field.setAccessibilityLabel(accessibilityLabel)
        field.onFocusChange = { [weak self] _ in self?.editingStarted() }
        addSubview(field)
        hover = HoverTracker(self) { [weak self] in self?.backdrop.isHovered = $0 }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }

    private static let rightAligned: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        return style
    }()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }

    var text: String { field.stringValue }

    func focus() { window?.makeFirstResponder(field) }

    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            field.isEnabled = isEnabled
            alphaValue = isEnabled ? 1 : 0.45
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: style == .pill ? ChoiceButton.pillHeight : ValueStyle.rowHeight)
    }

    /// Shows a value from outside. The same text again changes nothing, so typing goes on undisturbed.
    func show(_ text: String) {
        guard field.stringValue != text else { return }
        field.stringValue = text
        widthMayHaveChanged()
    }

    func preferredWidth(maximum: CGFloat) -> CGFloat {
        if isEditing || field.stringValue.isEmpty { return maximum }
        return min(maximum, max(44, ValueStyle.width(of: field.stringValue, font: ValueStyle.valueFont) + 6) + accessoryWidth)
    }

    fileprivate func widthMayHaveChanged() {
        needsLayout = true
        if !isEditing { onWidthChange?() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let height = ValueStyle.lineHeight(of: field.font ?? ValueStyle.valueFont)
        field.place(NSRect(
            x: edgePadding, y: (bounds.height - height) / 2,
            width: max(0, bounds.width - 2 * edgePadding - accessoryWidth), height: height
        ))
    }

    private func editingStarted() {
        guard !isEditing else { return }
        isEditing = true
        textBeforeEditing = field.stringValue
        backdrop.isFocused = true
        onWidthChange?()
    }

    /// For subclasses that translate the text.
    fileprivate func textChanged() {
        onChange?(field.stringValue)
    }

    fileprivate func editingEnded() {}

    func controlTextDidChange(_ obj: Notification) {
        textChanged()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard isEditing else { return }
        isEditing = false
        backdrop.isFocused = false
        editingEnded()
        onWidthChange?()
        onEndEditing?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // In a dialog both keys mean the dialog, not the field.
        if style == .pill, let panel = window as? DialogPanel {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                // Typing goes on if there is nothing to confirm yet.
                if panel.canConfirm() { panel.makeFirstResponder(nil) }
                panel.confirm()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                panel.cancelOperation(nil)
                return true
            }
        }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(nil)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if field.stringValue != textBeforeEditing {
                field.stringValue = textBeforeEditing
                textChanged()
            }
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }
}

// MARK: - Field in a Form

/// A field that says when the keyboard gets there.
protocol FocusReporting: AnyObject {
    var onFocusChange: ((Bool) -> Void)? { get set }
}

extension FocusReportingTextField: FocusReporting {}

final class FocusReportingSecureField: NSSecureTextField, FocusReporting {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let isFirst = super.becomeFirstResponder()
        if isFirst { onFocusChange?(true) }
        return isFirst
    }
}

/// The pill of `TextValueView` around a field that keeps its own target and delegate, such as one for a password.
final class FormFieldView: NSView {
    private let field: NSTextField
    private let backdrop = ValueBackdropView(cornerRadius: ChoiceButton.pillHeight / 2, isAlwaysFilled: true)
    private var hover: HoverTracker?
    private static let padding: CGFloat = 12

    init(_ field: NSTextField & FocusReporting, placeholder: String, accessibilityLabel: String) {
        self.field = field
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(backdrop)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = ValueStyle.valueFont
        field.textColor = RedesignTheme.textPrimary
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: ValueStyle.labelFont, .foregroundColor: RedesignTheme.secondaryOnGlass
        ])
        field.setAccessibilityLabel(accessibilityLabel)
        addSubview(field)
        // Nothing may stretch the pill, however high the window is.
        heightAnchor.constraint(equalToConstant: ChoiceButton.pillHeight).isActive = true
        field.onFocusChange = { [weak self] _ in self?.updateFocus() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(editingEnded), name: NSControl.textDidEndEditingNotification, object: field
        )
        hover = HoverTracker(self) { [weak self] in self?.backdrop.isHovered = $0 }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: ChoiceButton.pillHeight) }

    override func mouseDown(with event: NSEvent) {
        if field.isEnabled { window?.makeFirstResponder(field) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let height = ValueStyle.lineHeight(of: field.font ?? ValueStyle.valueFont)
        field.place(NSRect(
            x: Self.padding, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * Self.padding), height: height
        ))
    }

    /// Return ends the editing too, but often it goes on right after that.
    @objc private func editingEnded() { updateFocus() }

    private func updateFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let editor = self.window?.firstResponder as? NSTextView
            self.backdrop.isFocused = editor?.isFieldEditor == true && editor?.delegate === self.field
        }
    }
}

// MARK: - Date

/// `22.12.2026` with a calendar. Talks to the outside in `2026-12-22`.
final class DateValueView: TextValueView, NSPopoverDelegate {
    private let calendarButton = NSButton()
    private var popover: NSPopover?
    private var focus: FocusKeeper?
    private let isOptional: Bool

    override var accessoryWidth: CGFloat { 20 }

    /// - Parameter isOptional: Whether the date may be removed.
    init(isOptional: Bool, accessibilityLabel: String, style: Style = .inline) {
        self.isOptional = isOptional
        super.init(
            placeholder: isOptional && style == .inline ? "Kein Datum" : "TT.MM.JJJJ",
            accessibilityLabel: accessibilityLabel, style: style
        )
        calendarButton.isBordered = false
        calendarButton.image = VectorIcons.icon(.calendar, size: 13, template: true)
        calendarButton.imagePosition = .imageOnly
        calendarButton.contentTintColor = RedesignTheme.secondaryOnGlass
        calendarButton.toolTip = "Kalender öffnen"
        calendarButton.setAccessibilityLabel("Kalender für \(accessibilityLabel) öffnen")
        calendarButton.target = self
        calendarButton.action = #selector(calendarClicked)
        addSubview(calendarButton)
        field.toolTip = "Zum Beispiel 22.12.2026"
    }

    required init?(coder: NSCoder) { fatalError() }

    private var currentYear: Int { Calendar.current.component(.year, from: Date()) }

    /// What is typed as a date for the server, or as it is while it is not a date yet.
    var isoValue: String {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return GermanDateInput.isoDate(from: typed, currentYear: currentYear) ?? typed
    }

    func show(iso: String) {
        // "1.2.26" while typing is the same date as "01.02.2026".
        if isEditing && isoValue == iso { return }
        show(GermanDateInput.displayText(for: iso))
        markValidity()
    }

    override fileprivate func textChanged() {
        onChange?(isoValue)
        field.textColor = RedesignTheme.textPrimary
    }

    override fileprivate func editingEnded() {
        show(GermanDateInput.displayText(for: isoValue))
        markValidity()
    }

    private func markValidity() {
        let isRight = text.isEmpty ? isOptional : GermanDateInput.isValid(iso: isoValue)
        let color = isRight ? RedesignTheme.textPrimary : RedesignTheme.dangerOnGlass
        if field.textColor !== color { field.textColor = color }
    }

    override func layout() {
        super.layout()
        calendarButton.frame = roundedToPixels(NSRect(x: bounds.width - 16 - min(edgePadding, 11), y: (bounds.height - 18) / 2, width: 18, height: 18))
    }

    @objc private func calendarClicked() {
        if let shown = popover, shown.isShown {
            shown.performClose(nil)
            return
        }
        let content = CalendarPopoverController(
            iso: isoValue, isOptional: isOptional,
            onPick: { [weak self] iso, isFinal in
                guard let self = self else { return }
                self.show(GermanDateInput.displayText(for: iso))
                self.markValidity()
                self.onChange?(iso)
                if isFinal { self.popover?.performClose(nil) }
            }
        )
        let popover = GlassPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        popover.delegate = self
        self.popover = popover
        focus = FocusKeeper(window)
        popover.show(relativeTo: calendarButton.bounds, of: calendarButton, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        focus?.restore()
        focus = nil
    }
}

private final class CalendarPopoverController: NSViewController {
    private let picker = NSDatePicker()
    private let iso: String
    private let isOptional: Bool
    private let onPick: (_ iso: String, _ isFinal: Bool) -> Void

    init(iso: String, isOptional: Bool, onPick: @escaping (_ iso: String, _ isFinal: Bool) -> Void) {
        self.iso = iso
        self.isOptional = isOptional
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBordered = false
        picker.drawsBackground = false
        picker.locale = Locale(identifier: "de_DE")
        picker.dateValue = DateFormatting.parsePaperlessDate(iso) ?? Date()
        picker.target = self
        picker.action = #selector(datePicked)

        let today = PillTextButton(title: "Heute", style: .neutral, height: 26)
        today.target = self
        today.action = #selector(todayClicked)
        let buttons = NSStackView(views: [today])
        buttons.spacing = 6
        if isOptional {
            let remove = PillTextButton(title: "Entfernen", style: .neutral, height: 26)
            remove.target = self
            remove.action = #selector(removeClicked)
            buttons.addArrangedSubview(remove)
        }

        let stack = NSStackView(views: [picker, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view = stack
    }

    @objc private func datePicked() { onPick(DateFormatting.formatISODateOnly(picker.dateValue), false) }
    @objc private func todayClicked() { onPick(DateFormatting.formatISODateOnly(Date()), true) }
    @objc private func removeClicked() { onPick("", true) }
}

// MARK: - Fixed Value, Yes and No

final class StaticValueView: NSView, ValueControl {
    var onWidthChange: (() -> Void)?
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        label.font = ValueStyle.valueFont
        label.textColor = RedesignTheme.textPrimary
        label.alignment = .right
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String) {
        guard label.stringValue != text else { return }
        label.stringValue = text
        onWidthChange?()
    }

    func preferredWidth(maximum: CGFloat) -> CGFloat {
        min(maximum, ValueStyle.width(of: label.stringValue, font: ValueStyle.valueFont))
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let height = ValueStyle.lineHeight(of: ValueStyle.valueFont)
        label.place(NSRect(
            x: ValueStyle.outset, y: (bounds.height - height) / 2,
            width: max(0, bounds.width - 2 * ValueStyle.outset), height: height
        ))
    }
}

/// Round check mark for yes and no.
final class CheckValueView: NSView, ValueControl {
    var onWidthChange: (() -> Void)?
    var onChange: ((Bool) -> Void)?
    private let checkbox = CircularCheckboxButton()
    private let name: String

    init(accessibilityLabel: String) {
        name = accessibilityLabel
        super.init(frame: .zero)
        checkbox.target = self
        checkbox.action = #selector(clicked)
        addSubview(checkbox)
        updateDescription()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ isOn: Bool) {
        checkbox.isChecked = isOn
        updateDescription()
    }

    @objc private func clicked() {
        checkbox.isChecked.toggle()
        updateDescription()
        onChange?(checkbox.isChecked)
    }

    private func updateDescription() {
        checkbox.setAccessibilityLabel(name)
        checkbox.toolTip = checkbox.isChecked ? "Ja" : "Nein"
    }

    func preferredWidth(maximum: CGFloat) -> CGFloat { CircularCheckboxButton.circleDiameter }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let size = CircularCheckboxButton.circleDiameter
        checkbox.frame = NSRect(x: newSize.width - ValueStyle.outset - size, y: (newSize.height - size) / 2, width: size, height: size)
    }
}

// MARK: - Row

/// Label on the left, value on the right.
final class ValueRowView: NSView {
    let control: NSView & ValueControl
    private let label: NSTextField
    /// Small button in front of the value.
    private let button: NSButton?
    private let removeButton: NSButton?

    init(label title: String, control: NSView & ValueControl, button: NSButton? = nil, removeButton: NSButton? = nil) {
        self.control = control
        self.button = button
        self.removeButton = removeButton
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        label.font = ValueStyle.labelFont
        label.textColor = RedesignTheme.secondaryOnGlass
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = title
        addSubview(label)
        addSubview(control)
        if let button = button { addSubview(button) }
        if let removeButton = removeButton { addSubview(removeButton) }
        control.onWidthChange = { [weak self] in self?.needsLayout = true }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let outset = ValueStyle.outset
        var right = bounds.width - outset
        if let removeButton = removeButton {
            removeButton.frame = roundedToPixels(NSRect(x: right - 16, y: (bounds.height - 18) / 2, width: 18, height: 18))
            right -= 26
        }
        let labelWidth = ValueStyle.width(of: label.stringValue, font: ValueStyle.labelFont)
        let buttonWidth = button.map { ceil($0.intrinsicContentSize.width) + outset + 6 } ?? 0
        let gap = 10 + outset
        // A long name gives way first, but not beyond half of the row.
        let maximum = max((right - outset) * 0.5, right - outset - labelWidth - gap) - buttonWidth
        let width = control.preferredWidth(maximum: maximum)
        control.frame = roundedToPixels(NSRect(x: right - width - outset, y: 0, width: width + 2 * outset, height: bounds.height))
        var labelLimit = right - outset - width - gap
        if let button = button {
            let size = button.intrinsicContentSize
            button.frame = roundedToPixels(NSRect(
                x: right - width - buttonWidth, y: (bounds.height - size.height) / 2, width: size.width, height: size.height
            ))
            labelLimit -= buttonWidth
        }
        let height = ValueStyle.lineHeight(of: ValueStyle.labelFont)
        label.place(NSRect(x: outset, y: (bounds.height - height) / 2, width: min(labelWidth, max(0, labelLimit)), height: height))
    }
}

/// Rows below each other. Its height follows from their number.
final class ValueRowsView: NSView {
    private(set) var rows: [ValueRowView] = []

    override var isFlipped: Bool { true }
    override var alignmentRectInsets: NSEdgeInsets { ValueStyle.groundInsets }

    func show(_ newRows: [ValueRowView]) {
        rows.forEach { $0.removeFromSuperview() }
        rows = newRows
        rows.forEach(addSubview)
        invalidateIntrinsicContentSize()
        placeRows()
    }

    override var intrinsicContentSize: NSSize {
        let count = CGFloat(rows.count)
        let height = count * ValueStyle.rowHeight + max(0, count - 1) * ValueStyle.rowSpacing
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNew = newSize.width != frame.width
        super.setFrameSize(newSize)
        if isNew { placeRows() }
    }

    private func placeRows() {
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(
                x: 0, y: CGFloat(index) * (ValueStyle.rowHeight + ValueStyle.rowSpacing),
                width: bounds.width, height: ValueStyle.rowHeight
            )
        }
    }
}

// MARK: - Title

/// The title as bold text over several lines that is edited in place (D3).
final class TitleEditorView: NSView, NSTextFieldDelegate {
    static let font = NSFont.systemFont(ofSize: 15.5, weight: .bold)
    var onChange: ((String) -> Void)?

    let field = FocusReportingTextField()
    private let backdrop = ValueBackdropView(cornerRadius: 8)
    /// For the check of the demo.
    var ground: NSView { backdrop }
    private var hover: HoverTracker?
    private let sizingCell = NSTextFieldCell(textCell: "")
    private var measured: (text: String, width: CGFloat, height: CGFloat)?
    private var textBeforeEditing = ""
    private var isEditing = false

    /// - Parameter width: The height depends on it, so it is fixed from the start.
    init(width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width + 2 * ValueStyle.outset, height: 30))
        wantsLayer = true
        addSubview(backdrop)
        for cell in [field.cell as? NSTextFieldCell, sizingCell].compactMap({ $0 }) {
            cell.wraps = true
            cell.isScrollable = false
            cell.lineBreakMode = .byWordWrapping
            cell.isBordered = false
            cell.font = Self.font
        }
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.font
        field.textColor = RedesignTheme.textPrimary
        field.maximumNumberOfLines = 0
        field.placeholderAttributedString = NSAttributedString(string: "Ohne Titel", attributes: [
            .font: Self.font, .foregroundColor: RedesignTheme.secondaryOnGlass
        ])
        field.delegate = self
        field.setAccessibilityLabel("Dokumenttitel")
        field.toolTip = "Titel bearbeiten"
        field.onFocusChange = { [weak self] _ in
            guard let self = self, !self.isEditing else { return }
            self.isEditing = true
            self.textBeforeEditing = self.field.stringValue
            self.backdrop.isFocused = true
        }
        addSubview(field)
        hover = HoverTracker(self) { [weak self] in self?.backdrop.isHovered = $0 }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover?.update()
    }

    override var isFlipped: Bool { true }
    override var alignmentRectInsets: NSEdgeInsets { ValueStyle.groundInsets }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }

    func show(_ title: String) {
        guard field.stringValue != title else { return }
        field.stringValue = title
        heightMayHaveChanged()
    }

    /// The cell keeps 2 pt on both sides of its text.
    private var textFrameWidth: CGFloat { max(0, bounds.width - 2 * ValueStyle.outset) + 4 }

    private var textHeight: CGFloat {
        let text = field.stringValue.isEmpty ? "Ag" : field.stringValue
        if let known = measured, known.text == text, known.width == bounds.width { return known.height }
        sizingCell.stringValue = text
        let size = sizingCell.cellSize(forBounds: NSRect(x: 0, y: 0, width: textFrameWidth, height: 10_000))
        let height = ceil(size.height)
        measured = (text, bounds.width, height)
        return height
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: textHeight + 10)
    }

    private func heightMayHaveChanged() {
        guard intrinsicContentSize.height != bounds.height else { return }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let textFrame = roundedToPixels(NSRect(x: ValueStyle.outset - 2, y: 5, width: textFrameWidth, height: textHeight))
        if field.frame != textFrame { field.frame = textFrame }
    }

    func controlTextDidChange(_ obj: Notification) {
        // Pasted line breaks cannot be part of a title.
        if field.stringValue.contains(where: { $0.isNewline }) {
            field.stringValue = field.stringValue.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        }
        heightMayHaveChanged()
        onChange?(field.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        isEditing = false
        backdrop.isFocused = false
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(nil)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if field.stringValue != textBeforeEditing {
                field.stringValue = textBeforeEditing
                heightMayHaveChanged()
                onChange?(textBeforeEditing)
            }
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }
}
