import AppKit
import PaperlessCore

/// The right control for each kind of own field, for one document and for many.
enum CustomFieldControls {
    /// - Parameters:
    ///   - field: Nothing if the server does not know it any more; then it is edited as text.
    ///   - onChange: Gets the value as it is typed, whether it makes sense already or not.
    static func make(
        for field: CustomField?, name: String, value: AnyCodableValue, onChange: @escaping (AnyCodableValue) -> Void
    ) -> NSView & ValueControl {
        let dataType = field?.dataType ?? .string
        switch dataType {
        case .boolean:
            let check = CheckValueView(accessibilityLabel: name)
            check.show(value.boolValue == true)
            check.onChange = { onChange(.bool($0)) }
            return check

        case .select:
            // Options have texts as ids, the list works with their positions.
            let options = field?.extraData?.selectOptions ?? []
            let current = value.stringValue ?? value.intValue.map { String($0) }
            let choice = ChoiceButton(style: .inline, placeholder: "Keine Auswahl", accessibilityLabel: name)
            choice.show(
                options.enumerated().map { ChoiceEntry(id: $0.offset, title: $0.element.label) },
                selectedID: options.firstIndex { $0.id == current || $0.label == current }
            )
            choice.onSelect = { index in
                onChange(index.flatMap { options.indices.contains($0) ? .string(options[$0].id) : nil } ?? .null)
            }
            return choice

        case .date:
            let date = DateValueView(isOptional: true, accessibilityLabel: name)
            date.show(iso: value.isNull ? "" : value.displayString)
            date.onChange = { onChange($0.isEmpty ? .null : .string($0)) }
            return date

        default:
            let input = TextValueView(placeholder: CustomFieldInput.placeholder(for: field), accessibilityLabel: name)
            input.show(CustomFieldInput.text(of: value, dataType))
            input.onChange = { onChange(CustomFieldInput.value(of: $0, dataType)) }
            return input
        }
    }
}
