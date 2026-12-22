import AppKit
import PaperlessCore

/// B7: asks before something happens, in place of `NSAlert`. Return does the main action, Escape
/// always leaves everything as it is.
final class ConfirmDialog: DialogController {
    struct Question {
        var title: String
        var message = ""
        var confirmTitle = "OK"
        /// Red instead of blue.
        var isDestructive = false
        /// Nothing if there is only one way on.
        var cancelTitle: String? = "Abbrechen"
        var sideTitle: String?
        var icon: VectorIcons.Name?
    }

    enum Answer {
        case confirm
        /// The button at the left.
        case side
        case cancel
    }

    private var answer = Answer.cancel
    private let contents: ConfirmContents?
    private var isBlocking = false

    init(_ question: Question, contents: ConfirmContents? = nil) {
        self.contents = contents
        super.init(
            title: question.title, message: question.message, confirmTitle: question.confirmTitle,
            confirmStyle: question.isDestructive ? .destructive : .primary, width: 420,
            icon: question.icon ?? (question.isDestructive ? .trash : nil)
        )
        if let title = question.cancelTitle {
            dialog.cancelButton.setTitle(title)
        } else {
            dialog.cancelButton.isHidden = true
        }
        if let title = question.sideTitle {
            let button = dialog.addSideButton(title: title, style: .dangerSoft)
            button.target = self
            button.action = #selector(sideClicked)
        }
        contents?.rows.forEach { dialog.add($0) }
        window?.initialFirstResponder = contents?.firstField
    }

    required init?(coder: NSCoder) { fatalError() }

    override func confirm() { close(with: .confirm) }
    override func cancel() { close(with: .cancel) }
    @objc private func sideClicked() { close(with: .side) }

    private func close(with new: Answer) {
        answer = new
        if isBlocking { NSApp.stopModal() } else { closeDialog() }
    }

    /// Asks in a sheet and goes on in `completion`.
    @discardableResult
    static func ask(
        _ question: Question, contents: ConfirmContents? = nil, in host: NSWindow?, completion: @escaping (Answer) -> Void
    ) -> ConfirmDialog {
        let dialog = ConfirmDialog(question, contents: contents)
        dialog.present(from: host) { [weak dialog] in completion(dialog?.answer ?? .cancel) }
        return dialog
    }

    /// Asks before something is deleted.
    static func askToDelete(
        _ title: String, message: String, confirmTitle: String = "Löschen", in host: NSWindow?, onConfirm: @escaping () -> Void
    ) {
        let question = Question(title: title, message: message, confirmTitle: confirmTitle, isDestructive: true)
        ask(question, in: host) { if $0 == .confirm { onConfirm() } }
    }

    /// Only tells something.
    static func tell(_ title: String, message: String, icon: VectorIcons.Name? = .info, in host: NSWindow?) {
        ask(Question(title: title, message: message, cancelTitle: nil, icon: icon), in: host) { _ in }
    }

    /// Waits for the answer. Only for closing a window or the app, which has to know it at once.
    static func askAndWait(_ question: Question, in host: NSWindow?) -> Answer {
        let dialog = ConfirmDialog(question)
        guard let window = dialog.window else { return .cancel }
        dialog.isBlocking = true
        dialog.fitHeight()
        // A window can hold only one sheet at a time.
        let parent = host?.isVisible == true && host?.attachedSheet == nil ? host : nil
        if let parent = parent { parent.beginSheet(window, completionHandler: nil) } else { window.center() }
        NSApp.runModal(for: window)
        parent?.endSheet(window)
        window.orderOut(nil)
        return dialog.answer
    }
}

/// Fields and choices of a question.
struct ConfirmContents {
    var rows: [NSView]
    var firstField: NSView?
}
