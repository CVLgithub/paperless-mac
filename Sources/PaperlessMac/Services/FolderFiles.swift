import AppKit
import CryptoKit
import PaperlessCore

/// Reads a watched folder and its files. Everything here may take long on a network drive.
enum FolderFiles {
    enum Found {
        case listing(FolderListing, volume: String?, isLocal: Bool)
        case missing
        /// It is there, but it cannot be read.
        case closed
    }

    /// - Parameter volume: The drive it is expected on, if that is known.
    static func look(at path: String, volume: String?) -> Found {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard isFolder(path) else { return .missing }
        let drive = try? folder.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeIsLocalKey, .volumeURLKey])
        let isLocal = drive?.volumeIsLocal != false
        // For a network drive the place where it is mounted has to do.
        let found = (isLocal ? drive?.volumeUUIDString : nil) ?? drive?.volume?.path
        // Another drive with the same name, or an empty folder that was left when the drive went away.
        if let volume = volume, found != volume { return .missing }
        guard let listing = try? FolderListing(of: folder, place: place) else { return isFolder(path) ? .closed : .missing }
        return .listing(listing, volume: found, isLocal: isLocal)
    }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func place(of file: URL) -> FolderListing.Place {
        let keys: Set<URLResourceKey> = [
            .isHiddenKey, .isAliasFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
        ]
        guard let facts = try? file.resourceValues(forKeys: keys), facts.isHidden != true, facts.isAliasFile != true else {
            return .notMeant
        }
        if facts.isUbiquitousItem == true, facts.ubiquitousItemDownloadingStatus != .current { return .away }
        return .here
    }

    enum Contents {
        /// SHA-256, like the server counts it.
        case checksum(String)
        /// Its end seems to be missing.
        case incomplete
        /// Somebody has written to it or taken it away in the meantime.
        case changed
        case unreadable
    }

    /// Whether nobody has written to it or taken it away in the meantime.
    static func isUnchanged(_ file: WatchedFile, in folder: String) -> Bool {
        WatchedFile(at: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(file.name)) == file
    }

    static func read(_ file: WatchedFile, in folder: String, acceptsIncomplete: Bool) -> Contents {
        let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(file.name)
        guard WatchedFile(at: url) == file else { return .changed }
        // `FileHandle` ends the app if a network drive goes away.
        guard let input = InputStream(url: url) else { return .unreadable }
        input.open()
        defer { input.close() }
        var hash = SHA256(), end = Data(), buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = input.read(&buffer, maxLength: buffer.count)
            if count == 0 { break }
            guard count > 0 else { return WatchedFile(at: url) == file ? .unreadable : .changed }
            let part = Data(buffer[0..<count])
            hash.update(data: part)
            end = (end + part.suffix(WatchedFile.endLength)).suffix(WatchedFile.endLength)
        }
        guard WatchedFile(at: url) == file else { return .changed }
        guard acceptsIncomplete || file.seemsComplete(end: Data(end)) else { return .incomplete }
        return .checksum(hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
}

/// Tells when something in a folder changes. As long as it is missing, the nearest folder above it is observed.
/// Used on one queue only.
final class FolderEvents {
    private let queue: DispatchQueue
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var observedPath: String?

    /// - Parameters:
    ///   - queue: Everything happens there, `onChange` as well.
    init(queue: DispatchQueue, onChange: @escaping () -> Void) {
        self.queue = queue
        self.onChange = onChange
    }

    deinit { source?.cancel() }

    /// May be called again and again, for example because the folder is back.
    func observe(_ path: String) {
        var target = path
        while !FileManager.default.fileExists(atPath: target), target != "/", !target.isEmpty {
            target = (target as NSString).deletingLastPathComponent
        }
        guard target != observedPath else { return }
        stop()
        // Only for events, so it does not keep a drive from being ejected.
        let descriptor = open(target, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let new = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: queue
        )
        new.setEventHandler { [weak self, weak new] in
            guard let self = self, let new = new else { return }
            // What is observed is not the folder of this path any more.
            if !new.data.isDisjoint(with: [.delete, .rename, .revoke]) { self.stop() }
            self.onChange()
        }
        new.setCancelHandler { close(descriptor) }
        observedPath = target
        source = new
        new.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
        observedPath = nil
    }
}
