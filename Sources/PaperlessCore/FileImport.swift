import Foundation

// Files reach the app in many ways: the Finder, the Dock, the Services menu, the clipboard, an iPhone.
// What happens to them is decided here; reading them and showing the upload dialog is up to the app.

/// What can be uploaded.
public enum UploadFileType {
    public static let extensions = [
        "pdf", "png", "jpg", "jpeg", "tif", "tiff", "webp", "gif",
        "txt", "md", "docx", "xlsx", "odt"
    ]

    public static func isSupported(fileExtension: String) -> Bool {
        extensions.contains(fileExtension.lowercased())
    }
}

// MARK: - Files

/// A file on its way to the upload dialog.
public struct ImportFile: Equatable {
    public enum Origin: Equatable {
        /// Picked by the user. It stays where it is, whatever happens.
        case disk
        /// Written from the clipboard. The numbers tell which contents these were.
        case clipboard(change: Int, item: Int)
        /// Scanned or photographed with an iPhone or iPad.
        case device
    }

    public let url: URL
    public let origin: Origin
    /// Whoever drops it loses it: it is in no other place.
    public private(set) var isOnlyCopy: Bool

    public init(url: URL, origin: Origin = .disk) {
        self.url = url
        self.origin = origin
        isOnlyCopy = origin == .device
    }

    /// The app made it and has to delete it.
    public var isTemporary: Bool { origin != .disk }

    /// After some time the clipboard has other contents, so its file may be the last one.
    public var afterFailedUpload: ImportFile {
        var file = self
        file.isOnlyCopy = isTemporary
        return file
    }

    public func isSame(as other: ImportFile) -> Bool {
        if case .clipboard = origin, origin == other.origin { return true }
        return url.standardizedFileURL.path == other.url.standardizedFileURL.path
    }

    /// Adds files to a list and leaves out those that are in it already.
    /// - Returns: What was left out. Temporary files among them have to be deleted, unless their path is in the list.
    @discardableResult
    public static func add(_ new: [ImportFile], to list: inout [ImportFile]) -> [ImportFile] {
        var duplicates: [ImportFile] = []
        for file in new {
            if list.contains(where: { $0.isSame(as: file) }) { duplicates.append(file) } else { list.append(file) }
        }
        return duplicates.filter { copy in !list.contains { $0.url == copy.url } }
    }
}

/// A file that cannot be uploaded.
public struct RejectedFile: Equatable {
    public enum Reason: Int, CaseIterable {
        case folder, type, empty, missing, unreadable
        /// It was dragged out of the app and comes back.
        case known
    }

    public let name: String
    public let reason: Reason

    public init(name: String, reason: Reason) {
        self.name = name
        self.reason = reason
    }
}

/// What the disk says about a file.
public struct FileFacts: Equatable {
    public var isDirectory: Bool
    /// A folder that the Finder shows as one file.
    public var isPackage: Bool
    public var isReadable: Bool
    public var size: Int?

    public init(isDirectory: Bool = false, isPackage: Bool = false, isReadable: Bool = true, size: Int? = nil) {
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isReadable = isReadable
        self.size = size
    }

    /// Where files wait that are dragged out of the app.
    public static let dragFolder = "de.cvl.paperless-mac/DragCache"

    /// - Parameter facts: Nothing if there is no such file.
    /// - Returns: Nothing if it can be uploaded.
    public static func problem(with file: URL, facts: FileFacts?) -> RejectedFile.Reason? {
        guard let facts = facts else { return .missing }
        if facts.isDirectory { return facts.isPackage ? .type : .folder }
        if file.path.contains(dragFolder) { return .known }
        if !UploadFileType.isSupported(fileExtension: file.pathExtension) { return .type }
        if !facts.isReadable { return .unreadable }
        return facts.size == 0 ? .empty : nil
    }
}

// MARK: - Waiting

/// Files that arrived together with what has to be said about them.
public struct ImportDelivery: Equatable {
    public var files: [ImportFile]
    public var rejected: [RejectedFile]
    /// Comes before the text about rejected files.
    public var note: String?

    public init(files: [ImportFile] = [], rejected: [RejectedFile] = [], note: String? = nil) {
        self.files = files
        self.rejected = rejected
        self.note = note
    }

    public var isEmpty: Bool { files.isEmpty && rejected.isEmpty && note == nil }

    public var message: String? {
        let texts = [note, ImportText.rejected(rejected)].compactMap { $0 }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }
}

/// Keeps files until the upload dialog can take them. Nothing leaves it without being handed out.
public struct ImportInbox {
    /// What the app is busy with.
    public enum Place {
        /// There is no window yet.
        case starting
        /// Someone signs in, or there is no account.
        case signedOut
        /// Another dialog wants an answer first.
        case busy
        /// The upload dialog is open.
        case uploadDialog
        /// It can be opened.
        case free
        /// This account may not add documents.
        case notAllowed
    }

    public enum Step: Equatable {
        case nothing
        /// Said in passing, because something else is on the screen.
        case hint(String, isError: Bool)
        /// None of the files can be uploaded.
        case tell(String)
        /// They cannot be uploaded with this account. Temporary ones have to be deleted.
        case refuse(String, [ImportFile])
        case openDialog(ImportDelivery)
        /// In a dialog of their own: what was typed for them is not meant for other files.
        case reopenDialog(ReturnedFiles, message: String)
        case addToDialog(ImportDelivery)
    }

    private var waiting = ImportDelivery()
    private var returned: [ReturnedFiles] = []
    private var hasNews = false

    public init() {}

    public var isEmpty: Bool { waiting.isEmpty && returned.isEmpty }
    public var waitingCount: Int { allFiles.count }
    /// What would be lost if the app ended now.
    public var onlyCopies: [ImportFile] { allFiles.filter { $0.isOnlyCopy } }
    private var allFiles: [ImportFile] { waiting.files + returned.flatMap { $0.files } }

    /// - Returns: Files that were waiting already, see `ImportFile.add`.
    public mutating func receive(_ delivery: ImportDelivery) -> [ImportFile] {
        guard !delivery.isEmpty else { return [] }
        hasNews = true
        waiting.rejected += delivery.rejected.filter { !waiting.rejected.contains($0) }
        waiting.note = delivery.note ?? waiting.note
        return ImportFile.add(delivery.files, to: &waiting.files)
    }

    public mutating func takeBack(_ files: ReturnedFiles) {
        hasNews = true
        for index in returned.indices where returned[index].join(files) { return }
        returned.append(files)
    }

    /// To be asked again whenever the place may have changed.
    public mutating func next(in place: Place) -> Step {
        guard !isEmpty else { return .nothing }
        switch place {
        case .starting:
            return .nothing
        case .signedOut, .busy:
            guard hasNews else { return .nothing }
            hasNews = false
            if waitingCount == 0 { return .hint(handOut().message ?? "", isError: true) }
            return .hint(ImportText.waiting(count: waitingCount, isSignedOut: place == .signedOut), isError: false)
        case .uploadDialog:
            guard waiting.isEmpty else { return .addToDialog(handOut()) }
            guard hasNews else { return .nothing }
            hasNews = false
            return .hint(ImportText.waiting(count: waitingCount, isSignedOut: false), isError: false)
        case .free:
            if waiting.isEmpty {
                let first = returned.removeFirst()
                return .reopenDialog(first, message: first.message)
            }
            return waiting.files.isEmpty ? .tell(handOut().message ?? "") : .openDialog(handOut())
        case .notAllowed:
            if waiting.isEmpty {
                let first = returned.removeFirst()
                return .reopenDialog(first, message: ImportText.notAllowed + "\n" + first.message)
            }
            if waiting.files.isEmpty { return .tell(handOut().message ?? "") }
            guard waiting.files.contains(where: { $0.isOnlyCopy }) else {
                return .refuse(ImportText.notAllowed, handOut().files)
            }
            // From the dialog they can be saved as a file.
            waiting.note = ImportText.notAllowed + " " + ImportText.saveInstead(count: waiting.files.count)
            return .openDialog(handOut())
        }
    }

    private mutating func handOut() -> ImportDelivery {
        let delivery = waiting
        waiting = ImportDelivery()
        return delivery
    }
}

// MARK: - Contents Without a File

/// Which of the contents of the clipboard or of a device becomes a file, and how it is written.
public struct ImportContent: Equatable {
    public enum Format: Equatable {
        case asItIs(fileExtension: String)
        /// Without loss; screenshots stay sharp and get small.
        case png
        /// For photos.
        case jpeg
    }

    /// Which of the things on the clipboard.
    public let item: Int
    /// Uniform type identifier of the data to read.
    public let type: String
    public let kind: ImportName.Kind
    public let format: Format

    /// Best first. The server can read them as they are.
    private static let known = [
        ("com.adobe.pdf", "pdf"), ("public.png", "png"), ("public.jpeg", "jpg"),
        ("com.compuserve.gif", "gif"), ("org.webmproject.webp", "webp")
    ]
    private static let tiff = "public.tiff"

    /// - Parameters:
    ///   - items: The types every single thing comes in.
    ///   - readableImages: Further types the system can turn into an image.
    public static func contents(
        in items: [[String]], isFromDevice: Bool, readableImages: Set<String>
    ) -> [ImportContent] {
        items.enumerated().compactMap { index, types in
            best(of: types, item: index, isFromDevice: isFromDevice, readableImages: readableImages)
        }
    }

    private static func best(
        of types: [String], item: Int, isFromDevice: Bool, readableImages: Set<String>
    ) -> ImportContent? {
        // A device sends scans as PDF, photos as JPEG and sketches as PNG.
        func kind(_ type: String) -> ImportName.Kind {
            switch type {
            case "com.adobe.pdf": return isFromDevice ? .scan : .pdf
            case "public.png": return isFromDevice ? .sketch : .image
            default: return isFromDevice ? .photo : .image
            }
        }
        if let (type, ending) = known.first(where: { types.contains($0.0) }) {
            return ImportContent(item: item, type: type, kind: kind(type), format: .asItIs(fileExtension: ending))
        }
        if types.contains(tiff) {
            return ImportContent(item: item, type: tiff, kind: kind(tiff), format: isFromDevice ? .jpeg : .png)
        }
        return types.first { readableImages.contains($0) }.map {
            ImportContent(item: item, type: $0, kind: kind($0), format: .jpeg)
        }
    }
}

/// Names for contents that have none.
public enum ImportName {
    public enum Kind: String {
        case image = "Bild"
        case pdf = "PDF"
        case scan = "Scan"
        case photo = "Foto"
        case sketch = "Skizze"
    }

    /// Like the names macOS gives to screenshots: `Bild 2024-03-07 um 09.05.30.png`.
    public static func fileName(
        _ kind: Kind, fileExtension: String, date: Date, timeZone: TimeZone = .current, taken: Set<String> = []
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd' um 'HH.mm.ss"
        return free("\(kind.rawValue) \(formatter.string(from: date)).\(fileExtension)") { taken.contains($0) }
    }

    /// `Scan.pdf`, `Scan (2).pdf`, `Scan (3).pdf`, …
    public static func free(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let text = name as NSString
        let ending = text.pathExtension.isEmpty ? "" : "." + text.pathExtension
        var number = 2
        while isTaken("\(text.deletingPathExtension) (\(number))\(ending)") { number += 1 }
        return "\(text.deletingPathExtension) (\(number))\(ending)"
    }
}

/// Every temporary file has a folder of its own, so that it can have the name it is uploaded with.
public enum ImportFolder {
    public static let prefix = "paperless-import-"

    public static func new(in temporary: URL) -> URL {
        temporary.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
    }

    /// The folder to delete together with this file, or nothing if the app has not made it.
    public static func folder(of file: URL, in temporary: URL) -> URL? {
        let folder = file.standardizedFileURL.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix(prefix),
              folder.deletingLastPathComponent().path == temporary.standardizedFileURL.path else { return nil }
        return folder
    }
}

// MARK: - Texts

public enum ImportText {
    public static let notAllowed = "Mit diesem Konto darfst du keine Dokumente hochladen."

    static func saveInstead(count: Int) -> String {
        "Über „Abbrechen“ kannst du \(count == 1 ? "die Datei" : "die Dateien") auf dem Mac sichern."
    }

    /// `„a.pdf“, „b.pdf“ und 3 weitere`
    private static func list(_ names: [String]) -> String {
        let quoted = names.map { "„\($0)“" }
        switch quoted.count {
        case 0, 1: return quoted.first ?? ""
        case 2, 3: return quoted.dropLast().joined(separator: ", ") + " und " + quoted[quoted.count - 1]
        default: return "\(quoted[0]), \(quoted[1]) und \(quoted.count - 2) weitere"
        }
    }

    static func rejected(_ files: [RejectedFile]) -> String? {
        let sentences: [String] = RejectedFile.Reason.allCases.compactMap { reason in
            let names = files.filter { $0.reason == reason }.map { $0.name }
            guard !names.isEmpty else { return nil }
            let who = list(names), isOne = names.count == 1
            switch reason {
            case .folder:
                return isOne
                    ? "\(who) ist ein Ordner. Öffne ihn und nimm die Dateien darin."
                    : "\(who) sind Ordner. Öffne sie und nimm die Dateien darin."
            case .type:
                return "\(who) kann Paperless nicht lesen. "
                    + "Möglich sind PDF, PNG, JPEG, TIFF, WebP, GIF, Text, Word, Excel und OpenDocument."
            case .empty: return "\(who) \(isOne ? "ist" : "sind") leer."
            case .missing: return "\(who) gibt es nicht mehr."
            case .unreadable: return "\(who) \(isOne ? "lässt" : "lassen") sich nicht öffnen."
            case .known: return "\(who) \(isOne ? "ist" : "sind") schon in Paperless."
            }
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: "\n")
    }

    static func waiting(count: Int, isSignedOut: Bool) -> String {
        let who = count == 1 ? "1 Datei wartet" : "\(count) Dateien warten"
        return isSignedOut
            ? "\(who). Melde dich an, dann kannst du sie hochladen."
            : "\(who), bis du hier fertig bist."
    }

    /// It could not be read or written.
    public static func notTaken(isFromDevice: Bool) -> String {
        isFromDevice
            ? "Nicht alles vom iPhone oder iPad ist angekommen. Nimm es bitte noch einmal auf."
            : "Nicht alles aus der Zwischenablage ließ sich übernehmen. Kopiere es bitte noch einmal."
    }

    /// Said in the dialog when files come back that would be lost otherwise.
    static func returned(_ problem: UploadProblem, count: Int) -> String {
        func sentence(_ reason: String) -> String { reason.hasSuffix(".") ? reason : reason + "." }
        let isOne = count == 1, files = isOne ? "die Datei" : "die Dateien", them = isOne ? "sie" : "die Dateien"
        let onlyHere = (isOne ? "Diese Datei gibt es" : "Diese Dateien gibt es") + " nur hier. "
        let maybeThere = isOne ? "Vielleicht ist das Dokument" : "Vielleicht sind die Dokumente"
        switch problem {
        case .failed(let reason):
            return "Das Hochladen hat nicht geklappt: \(sentence(reason))\n\(onlyHere)Versuche es noch einmal. "
                + saveInstead(count: count)
        case .rejected(let reason):
            return "Der Server konnte \(files) nicht verarbeiten: \(sentence(reason))\n\(onlyHere)" + saveInstead(count: count)
        case .unconfirmed:
            return "Der Server hat \(files) angenommen, aber nicht bestätigt, dass alles geklappt hat. \(maybeThere) schon da.\n"
                + "Sichere \(them) über „Abbrechen“ auf dem Mac und sieh nach, bevor du noch einmal hochlädst."
        case .accountLeft:
            return "Du hast das Konto verlassen, bevor alles bestätigt war. \(maybeThere) dort schon da.\n"
                + "Lade \(files) nur hoch, wenn \(isOne ? "sie" : "alle") in das jetzige Konto \(isOne ? "soll" : "sollen"). "
                + saveInstead(count: count)
        }
    }

    public static func discardQuestion(_ names: [String]) -> (title: String, message: String) {
        names.count == 1
            ? ("\(list(names)) verwerfen?", "Auf dem Mac ist die Datei sonst nirgends gespeichert.")
            : ("\(names.count) Dateien verwerfen?", "Auf dem Mac sind sie sonst nirgends gespeichert.")
    }

    /// - Returns: Nothing if the app can quit without losing a file.
    public static func quitQuestion(unsent: [String], processing: [String]) -> (title: String, message: String)? {
        let names = unsent + processing
        guard !names.isEmpty else { return nil }
        var sentences: [String] = []
        if !unsent.isEmpty {
            sentences.append(
                "\(list(unsent)) \(unsent.count == 1 ? "ist" : "sind") noch nicht sicher auf dem Server und sonst nirgends gespeichert."
            )
        }
        if !processing.isEmpty {
            sentences.append(processing.count == 1
                ? "\(list(processing)) wird auf dem Server noch verarbeitet. Lehnt er die Datei ab, gibt es sie nirgends mehr."
                : "\(list(processing)) werden auf dem Server noch verarbeitet. Was er ablehnt, gibt es dann nirgends mehr.")
        }
        return (
            names.count == 1 ? "\(list(names)) geht vielleicht verloren" : "\(names.count) Dateien gehen vielleicht verloren",
            sentences.joined(separator: "\n")
        )
    }
}
