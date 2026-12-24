import AppKit
import PaperlessCore

/// The watched folder and the notifications about uploads. Both go on without a window, so the app delegate
/// keeps them.
final class AutomaticUploads {
    let folder: FolderWatchService
    let notifier: UploadNotifier

    /// - Parameter isQuiet: For runs that make pictures.
    init(state: AppState, controller: MainWindowController, isQuiet: Bool) {
        let follower = UploadFollower(state: state)
        let folder = FolderWatchService(state: state, follower: follower)
        self.folder = folder
        notifier = UploadNotifier(
            state: state, follower: follower, isQuiet: isQuiet,
            isOther: { [weak folder] in folder?.ownUploads.contains($0) == true },
            account: { [weak folder] in folder?.accountKey },
            open: { [weak controller] document in
                if let document = document { controller?.openDocument(id: document) } else { controller?.bringToFront() }
            }
        )
        folder.onNews = { [weak notifier] in notifier?.add($0) }
        controller.automaticUploads = self
    }
}
