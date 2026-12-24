import Foundation

// Every file of a watched folder goes to the server once, also if the app is ended at the worst moment. That
// needs a memory, which belongs to one account: with another one nothing is known and nothing is uploaded.

public struct WatchSettings: Codable, Equatable {
    public enum Afterwards: String, Codable, CaseIterable {
        case move, keep
    }

    public var isOn = false
    public var folder: String?
    /// The drive of the folder. Another one may show up under the same name, or an empty folder in its place.
    public var volume: String?
    public var tags: [Int] = []
    public var afterwards = Afterwards.move

    public init() {}
}

/// What became of one file.
public struct WatchRecord: Codable, Equatable {
    public enum State: Codable, Equatable {
        /// It was there before, and the user wants only new files.
        case ignored
        /// On its way. After a crash or without an answer nobody knows whether it has arrived.
        case sending
        /// The server has it, but there is no document yet.
        case processing(task: String)
        case done(document: Int?)
        /// The same contents were uploaded before, from another file.
        case duplicate
        /// The server does not want it, and would not want it the next time.
        case rejected(reason: String)
        /// The server never said what became of it.
        case unconfirmed
    }

    /// Putting it aside is still to be done.
    public enum Move: String, Codable {
        case pending, failed
    }

    public let id: Int
    public let folder: String
    public fileprivate(set) var file: WatchedFile
    /// SHA-256 like on the server. Files that are ignored are not read.
    public let checksum: String?
    public fileprivate(set) var state: State
    public fileprivate(set) var move: Move?
    /// Its contents were in Paperless before, so the file itself was never sent.
    public fileprivate(set) var wasThere = false
    /// The file has left the folder or has other contents now. The record stays, because both may come back.
    public fileprivate(set) var isGone = false
    public fileprivate(set) var date: Date

    /// Something is still to be found out.
    public var isOpen: Bool {
        switch state {
        case .sending, .processing: return true
        case .ignored, .done, .duplicate, .rejected, .unconfirmed: return false
        }
    }
}

/// The settings of one account and everything known about its files.
public struct WatchMemory: Codable, Equatable {
    static let currentVersion = 1

    public private(set) var version = WatchMemory.currentVersion
    public private(set) var settings = WatchSettings()
    public private(set) var records: [WatchRecord] = []
    private var lastID = 0

    public init() {}

    // MARK: - Settings

    /// What would be uploaded if everything in the folder counted.
    public func waitingFiles(in listing: FolderListing, folder: String) -> [WatchedFile] {
        files(among: listing.files, folder: folder, includingIgnored: true)
    }

    /// Only while watching is off. With it on the user has to be asked about what is in the new folder.
    public mutating func choose(folder: String, volume: String?) {
        guard !settings.isOn else { return }
        settings.folder = folder
        settings.volume = volume
    }

    /// - Parameters:
    ///   - listing: What the user was asked about. What has come since then is new in any case.
    public mutating func switchOn(
        folder: String, volume: String?, listing: FolderListing, uploadsExisting: Bool, now: Date
    ) {
        settings.isOn = true
        settings.folder = folder
        settings.volume = volume
        if uploadsExisting {
            records.removeAll { $0.folder == folder && $0.state == .ignored }
            return
        }
        for file in newFiles(in: listing, folder: folder) {
            add(file, folder: folder, checksum: nil, state: .ignored, now: now)
        }
        // They would look new as soon as they are loaded.
        for name in listing.awayNames.sorted() where !records.contains(where: { $0.isHere(name, in: folder) }) {
            add(WatchedFile(name: name, size: 0, modified: 0, number: 0), folder: folder, checksum: nil, state: .ignored, now: now)
        }
    }

    /// What is on its way to the server is finished anyway.
    public mutating func switchOff() { settings.isOn = false }

    public mutating func setTags(_ tags: [Int]) { settings.tags = tags }

    /// Holds from now on. Files that are waiting to be put aside then stay as well.
    public mutating func setAfterwards(_ afterwards: WatchSettings.Afterwards) {
        settings.afterwards = afterwards
        guard afterwards == .keep else { return }
        for index in records.indices { records[index].move = nil }
    }

    // MARK: - Folder

    /// Files with nothing known about them.
    public func newFiles(in listing: FolderListing, folder: String) -> [WatchedFile] {
        files(among: listing.files, folder: folder, includingIgnored: false)
    }

    public func isNew(_ file: WatchedFile, folder: String) -> Bool {
        !files(among: [file], folder: folder, includingIgnored: false).isEmpty
    }

    private func files(among files: [WatchedFile], folder: String, includingIgnored: Bool) -> [WatchedFile] {
        var byName: [String: WatchRecord] = [:], byNumber: [UInt64: WatchRecord] = [:]
        for record in records where record.folder == folder && !record.isGone {
            byName[record.file.name] = record
            byNumber[record.file.number] = record
        }
        return files.filter { file in
            if let record = byName[file.name] {
                // Somebody may go on writing a text that was there before. That does not make it new.
                if record.state == .ignored { return includingIgnored }
                if record.file.isSame(as: file) { return false }
            }
            if let record = byNumber[file.number], record.file.isSame(as: file) {
                return record.state == .ignored && includingIgnored
            }
            return true
        }
    }

    /// Follows files that were renamed or taken away, and knows them when they are back.
    /// - Parameter maximum: How many files are remembered that are not in the folder any more.
    /// - Returns: Whether anything has changed.
    @discardableResult
    public mutating func update(with listing: FolderListing, folder: String, maximum: Int = 3000) -> Bool {
        let before = records
        let byNumber = Dictionary(listing.files.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        for index in records.indices where records[index].folder == folder && !records[index].isGone {
            let old = records[index].file
            guard !listing.contains(name: old.name) else { continue }
            if let file = byNumber[old.number], file.isSame(as: old) {
                records[index].file = file
            } else {
                records[index].isGone = true
            }
        }
        // A network drive may look empty for a moment. Its old files must not look new after that.
        let byName = Dictionary(listing.files.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var here = Set(records.filter { $0.folder == folder && !$0.isGone }.map { $0.file.name })
        for index in records.indices.reversed() where records[index].folder == folder && records[index].isGone {
            let old = records[index].file
            guard !here.contains(old.name), byName[old.name]?.isSame(as: old) == true || listing.awayNames.contains(old.name) else {
                continue
            }
            records[index].isGone = false
            here.insert(old.name)
        }
        removeOldRecords(maximum: maximum)
        return records != before
    }

    private mutating func removeOldRecords(maximum: Int) {
        let old = records.filter {
            guard !$0.isOpen, $0.move == nil else { return false }
            return $0.folder != settings.folder || ($0.isGone && $0.state != .ignored)
        }
        guard old.count > maximum else { return }
        let removed = Set(old.prefix(old.count - maximum).map { $0.id })
        records.removeAll { removed.contains($0.id) }
    }

    // MARK: - Upload

    public enum Beginning: Equatable {
        /// To be saved before anything is sent.
        case upload(WatchRecord)
        /// Nothing is sent, because its contents are known.
        /// - Parameter isNews: Not if only its date has changed or the server has the contents already.
        case known(WatchRecord, isNews: Bool)
    }

    /// Whether nothing is known about these contents, so that the server has to be asked for them first.
    public func isUnknown(_ file: WatchedFile, folder: String, checksum: String) -> Bool {
        var trial = self
        if case .upload = trial.begin(file, folder: folder, checksum: checksum, now: Date()) { return true }
        return false
    }

    /// The file is written completely, its contents are read, and the server was asked for them.
    /// - Parameter document: Has the same contents, for example because somebody has uploaded them by hand.
    public mutating func begin(
        _ file: WatchedFile, folder: String, checksum: String, document: Int? = nil, now: Date
    ) -> Beginning {
        // `ignored`: the user has said so while it was read.
        if let index = records.lastIndex(where: {
            $0.isHere(file.name, in: folder) && ($0.checksum == checksum || $0.state == .ignored)
        }) {
            records[index].file = file
            return .known(records[index], isNews: false)
        }
        for index in records.indices where records[index].isHere(file.name, in: folder) { records[index].isGone = true }
        guard let twin = records.last(where: { $0.checksum == checksum }) else {
            let record = add(file, folder: folder, checksum: checksum, state: .sending, now: now)
            guard let document = document else { return .upload(record) }
            records[records.count - 1].wasThere = true
            return .known(set(.done(document: document), for: record.id, now: now) ?? record, isNews: false)
        }
        let state: WatchRecord.State
        switch twin.state {
        case .rejected, .unconfirmed: state = twin.state
        case .ignored, .sending, .processing, .done, .duplicate: state = .duplicate
        }
        return .known(add(file, folder: folder, checksum: checksum, state: state, now: now), isNews: true)
    }

    @discardableResult
    private mutating func add(
        _ file: WatchedFile, folder: String, checksum: String?, state: WatchRecord.State, now: Date
    ) -> WatchRecord {
        lastID += 1
        let record = WatchRecord(id: lastID, folder: folder, file: file, checksum: checksum, state: state, date: now)
        records.append(record)
        return record
    }

    public func record(_ id: Int) -> WatchRecord? { records.first { $0.id == id } }

    /// - Returns: The record as it is now, or nothing if there is none any more.
    @discardableResult
    public mutating func set(_ state: WatchRecord.State, for id: Int, now: Date) -> WatchRecord? {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        records[index].state = state
        records[index].date = now
        // Only now, because the server may turn down what it has accepted.
        if case .done = state, settings.afterwards == .move, !records[index].isGone { records[index].move = .pending }
        return records[index]
    }

    /// It has not arrived. If the file is still there, it is new again.
    public mutating func forget(_ id: Int) {
        guard let record = record(id) else { return }
        // The others were left out because of this one.
        records.removeAll { $0.id == id || ($0.state == .duplicate && $0.checksum == record.checksum) }
    }

    public mutating func moved(_ id: Int, _ outcome: FolderMove.Outcome) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].move != nil else { return }
        records[index].move = outcome == .failed ? .failed : nil
        if outcome == .moved || outcome == .gone { records[index].isGone = true }
    }

    /// Still unclear, for example because the app was ended in the middle of it.
    public var openRecords: [WatchRecord] { records.filter { $0.isOpen } }
    public var recordsToMove: [WatchRecord] { records.filter { $0.move != nil } }
    public var lastRecord: WatchRecord? {
        records.filter { $0.state != .ignored }.max { ($0.date, $0.id) < ($1.date, $1.id) }
    }
}

extension WatchRecord {
    fileprivate init(id: Int, folder: String, file: WatchedFile, checksum: String?, state: State, date: Date) {
        self.id = id
        self.folder = folder
        self.file = file
        self.checksum = checksum
        self.state = state
        self.date = date
    }

    fileprivate func isHere(_ name: String, in folder: String) -> Bool {
        !isGone && file.name == name && self.folder == folder
    }
}

// MARK: - On Disk

/// One file per account, which stays when the user signs out. Used on one queue only.
public final class WatchMemoryStore {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    private func fileURL(_ account: String) -> URL { directory.appendingPathComponent("\(account).json") }

    /// - Returns: Nothing also if the file is damaged. Then watching is off, and whoever switches it on is asked
    ///   about everything in the folder.
    public func load(account: String) -> WatchMemory? {
        guard let data = try? Data(contentsOf: fileURL(account)),
              let memory = try? JSONDecoder().decode(WatchMemory.self, from: data),
              memory.version == WatchMemory.currentVersion else { return nil }
        return memory
    }

    public func save(_ memory: WatchMemory, account: String) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Written next to the target with its final rights, so it is never readable by others.
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        let data = try JSONEncoder().encode(memory)
        guard files.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporary.path, fileURL(account).path) == 0 else {
            try? files.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
