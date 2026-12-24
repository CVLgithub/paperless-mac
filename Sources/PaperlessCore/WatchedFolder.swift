import Foundation

// Files that show up in a folder go to the server by themselves. Which of them count, when they are written
// completely and how they are put aside is decided here. What has become of each of them: `WatchMemory`.

/// One file as it was seen. The same name with other contents is another file.
public struct WatchedFile: Codable, Equatable {
    public let name: String
    public let size: Int
    /// Milliseconds since 1970. The full precision does not survive every drive.
    public let modified: Int
    /// What the drive calls it. Stays the same when the file gets another name.
    public let number: UInt64

    public init(name: String, size: Int, modified: Int, number: UInt64) {
        self.name = name
        self.size = size
        self.modified = modified
        self.number = number
    }

    /// - Returns: Nothing for folders, links and everything else that is not a file.
    public init?(at url: URL) {
        // Does not follow links.
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path),
              facts[.type] as? FileAttributeType == .typeRegular,
              let size = facts[.size] as? NSNumber, let date = facts[.modificationDate] as? Date else { return nil }
        self.init(
            name: url.lastPathComponent, size: size.intValue,
            modified: Int((date.timeIntervalSince1970 * 1000).rounded(.down)),
            number: (facts[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        )
    }

    /// Nothing was written to it since. It may have another name now.
    public func isSame(as other: WatchedFile) -> Bool {
        size == other.size && modified == other.modified && (name == other.name || (number == other.number && number != 0))
    }

    /// A PDF ends with a mark. Without it the rest may still be on its way.
    /// - Parameter end: The last bytes of the file.
    public func seemsComplete(end: Data) -> Bool {
        guard (name as NSString).pathExtension.lowercased() == "pdf" else { return true }
        return end.range(of: Data("%%EOF".utf8)) != nil
    }

    /// Enough for the mark and what some programs write behind it.
    public static let endLength = 4096
}

/// What is in the folder at one moment.
public struct FolderListing: Equatable {
    /// What can be uploaded.
    public private(set) var files: [WatchedFile] = []
    /// They are in iCloud only. Nobody has asked for loading them.
    public private(set) var awayNames: Set<String> = []
    private var otherNames: Set<String> = []

    /// PDFs, pictures and text. The others need the user, who may just be writing them.
    public static let extensions = ["pdf", "png", "jpg", "jpeg", "tif", "tiff", "webp", "gif", "txt", "md"]
    /// Browsers write next to the file it is going to be, or put this behind its name.
    static let partialExtensions = ["part", "crdownload", "download", "partial", "opdownload"]

    public enum Place {
        case here
        /// Shown in the folder, but its contents are not on this Mac.
        case away
        /// Hidden, or it only points to another file.
        case notMeant
    }

    /// - Parameters:
    ///   - file: What the disk says about a name, or nothing if this is not a file.
    ///   - place: Only asked about files.
    public init(names: [String], file: (String) -> WatchedFile?, place: (String) -> Place = { _ in .here }) {
        let lowercased = Set(names.map { $0.lowercased() })
        for name in names.sorted() {
            otherNames.insert(name)
            if name.hasPrefix(".") {
                // `.Brief.pdf.icloud` stands for `Brief.pdf`.
                if name.hasSuffix(".icloud") { awayNames.insert(String(name.dropFirst().dropLast(".icloud".count))) }
                continue
            }
            guard Self.extensions.contains((name as NSString).pathExtension.lowercased()),
                  !Self.partialExtensions.contains(where: { lowercased.contains("\(name.lowercased()).\($0)") }),
                  let file = file(name), file.size > 0 else { continue }
            switch place(name) {
            case .here: files.append(file)
            case .away: awayNames.insert(name)
            case .notMeant: break
            }
        }
    }

    /// Throws if the folder cannot be read. Slow on a network drive.
    public init(of folder: URL, place: (URL) -> Place) throws {
        self.init(
            names: try FileManager.default.contentsOfDirectory(atPath: folder.path),
            file: { WatchedFile(at: folder.appendingPathComponent($0)) },
            place: { place(folder.appendingPathComponent($0)) }
        )
    }

    /// Also what cannot be uploaded, or not yet.
    public func contains(name: String) -> Bool {
        otherNames.contains(name) || awayNames.contains(name)
    }
}

/// Knows since when files have not changed any more. A download or a scan is not finished when its file shows up.
public struct SettlingFiles {
    private struct Entry {
        let file: WatchedFile
        let firstSeen: TimeInterval
        let unchangedSince: TimeInterval
        var quietTime = SettlingFiles.quietTime
    }

    static let quietTime: TimeInterval = 5
    /// For files that do not look complete.
    static let longQuietTime: TimeInterval = 60
    private var entries: [String: Entry] = [:]

    public init() {}

    /// - Parameters:
    ///   - files: All new files. What is missing here is forgotten.
    ///   - now: Seconds of a clock nobody sets.
    /// - Returns: What is written completely, and in how many seconds to look again because of the others. Writing
    ///   to a file is not reported by the folder.
    public mutating func update(with files: [WatchedFile], now: TimeInterval) -> (ready: [WatchedFile], pause: TimeInterval?) {
        let old = entries
        entries = [:]
        var ready: [WatchedFile] = [], pause: TimeInterval?
        for file in files {
            var entry = Entry(file: file, firstSeen: old[file.name]?.firstSeen ?? now, unchangedSince: now)
            if let known = old[file.name], known.file == file { entry = known }
            entries[file.name] = entry
            let missing = entry.quietTime - (now - entry.unchangedSince)
            // Timers may be a little early.
            if missing <= 0.05 {
                ready.append(file)
            } else {
                // Something that is written to all day is not worth a look every five seconds.
                let restless = min(60, (entry.unchangedSince - entry.firstSeen) / 10)
                pause = min(pause ?? .infinity, max(missing, restless))
            }
        }
        return (ready, pause)
    }

    /// It has not changed, but its end seems to be missing.
    public mutating func holdBack(_ file: WatchedFile) {
        guard entries[file.name]?.file == file else { return }
        entries[file.name]?.quietTime = Self.longQuietTime
    }

    /// Whether it was held back already. Then it is as complete as it will ever be.
    public func wasHeldBack(_ file: WatchedFile) -> Bool {
        entries[file.name]?.file == file && entries[file.name]?.quietTime == Self.longQuietTime
    }
}

/// Puts files aside. Nothing is deleted and nothing is overwritten.
public enum FolderMove {
    public static let folderName = "Hochgeladen"

    public enum Outcome: Equatable {
        case moved
        /// Somebody else has taken it away.
        case gone
        /// It is not the file that was uploaded any more, so it has to stay.
        case changed
        case failed
    }

    /// - Parameter file: As it was when it was uploaded.
    public static func move(_ file: WatchedFile, in folder: URL) -> Outcome {
        let manager = FileManager.default
        let source = folder.appendingPathComponent(file.name)
        let target = folder.appendingPathComponent(folderName, isDirectory: true)
        guard let now = WatchedFile(at: source) else {
            // Without the folder nobody knows: the drive may come back.
            guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return .failed }
            return names.contains(file.name) ? .changed : .gone
        }
        guard now.isSame(as: file) else { return .changed }
        try? manager.createDirectory(at: target, withIntermediateDirectories: false)
        // A link could lead anywhere, also to another drive, where moving means to copy and to delete.
        let type = (try? manager.attributesOfItem(atPath: target.path))?[.type] as? FileAttributeType
        guard type == .typeDirectory else { return .failed }
        for _ in 0..<3 {
            let name = ImportName.free(file.name) {
                (try? manager.attributesOfItem(atPath: target.appendingPathComponent($0).path)) != nil
            }
            // Fails if there is such a file by now.
            if (try? manager.moveItem(at: source, to: target.appendingPathComponent(name))) != nil { return .moved }
        }
        return .failed
    }
}
