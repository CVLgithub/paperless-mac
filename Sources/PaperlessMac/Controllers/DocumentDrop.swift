import AppKit
import PaperlessCore

/// Documents that are dragged from the grid or the list onto a tag, a correspondent, a type or the trash in the
/// sidebar. Everywhere else in the window they can only be let go: they are on the server already.
final class DocumentDrop {
    private let state: AppState
    private let sidebar: SidebarViewController
    private let host: () -> NSWindow?

    init(state: AppState, sidebar: SidebarViewController, host: @escaping () -> NSWindow?) {
        self.state = state
        self.sidebar = sidebar
        self.host = host
    }

    /// Everything that begins in a list of the app, whatever the pasteboard says.
    func isMeant(by info: NSDraggingInfo) -> Bool {
        state.documentActions.dragged != nil && info.draggingSource != nil
    }

    func move(_ info: NSDraggingInfo) -> NSDragOperation {
        guard host()?.attachedSheet == nil, let targets = state.documentActions.dragged,
              let drop = sidebar.dragMoves(to: info.draggingLocation) else { return [] }
        // The number shows at the mouse, because only one card is dragged.
        info.numberOfValidItemsForDrop = targets.count
        let wanted: [NSDragOperation] = [drop == .trash ? .move : .generic, .generic, .copy, .move, .link]
        return wanted.first { info.draggingSourceOperationMask.contains($0) } ?? []
    }

    func leave() { sidebar.dragEnds() }

    func perform(_ info: NSDraggingInfo) -> Bool {
        guard host()?.attachedSheet == nil, let targets = state.documentActions.dragged else { return false }
        let drop = sidebar.dragMoves(to: info.draggingLocation)
        leave()
        guard let action = drop else { return false }
        perform(action, with: targets)
        return true
    }

    func perform(_ drop: SidebarDrop, with targets: DocumentTargets) {
        let account = state.sessionEpoch.current
        // A question can only come up when the drag is over.
        DispatchQueue.main.async { [state, host] in
            guard state.sessionEpoch.isCurrent(account) else { return }
            switch drop {
            case .assign(let assignment): state.documentActions.assign(assignment, to: targets)
            case .trash: state.documentActions.moveToTrash(targets, in: host())
            }
        }
    }
}
