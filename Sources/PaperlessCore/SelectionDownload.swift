import Foundation

// Several documents saved at once, as one ZIP file or as files in a folder.

public enum DownloadContent: String, CaseIterable, Codable, Equatable {
    case archive
    case originals
    case both

    public var title: String {
        switch self {
        case .archive: return "Archivfassung (PDF)"
        case .originals: return "Originaldatei"
        case .both: return "Beide Fassungen"
        }
    }

    /// The files of one document in a folder. Without an archived one the original is all there is.
    public func files(of document: PaperlessDocument) -> [DownloadFile] {
        let original = DownloadFile(isOriginal: true, name: FilenameBuilder.suggestedFilename(for: document, original: true))
        let archived = DownloadFile(isOriginal: false, name: FilenameBuilder.suggestedFilename(for: document))
        switch self {
        case .archive: return [archived]
        case .originals: return [original]
        case .both:
            guard document.archivedFileName?.isEmpty == false else { return [original] }
            return [archived, DownloadFile(isOriginal: true, name: FreeFileNames.name(original.name, adding: " (Original)"))]
        }
    }
}

public struct DownloadFile: Equatable {
    public let isOriginal: Bool
    public let name: String
}

public struct DownloadProgress: Equatable {
    public let bytesReceived: Int64
    /// Unknown if the server does not say it beforehand.
    public let bytesExpected: Int64?

    public init(bytesReceived: Int64, bytesExpected: Int64?) {
        self.bytesReceived = bytesReceived
        self.bytesExpected = bytesExpected.flatMap { $0 > 0 ? $0 : nil }
    }

    public var fraction: Double? {
        bytesExpected.map { min(1, max(0, Double(bytesReceived) / Double($0))) }
    }
}

// MARK: - Names

/// Names for new files in a folder. None of them is used twice, neither by files that are there already nor by
/// each other.
public struct FreeFileNames {
    private var taken: Set<String>

    /// - Parameter taken: What is in the folder.
    public init(taken: [String] = []) {
        self.taken = Set(taken.map(Self.key))
    }

    /// Most disks of a Mac do not tell capitals apart, nor the two ways to write an umlaut.
    private static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The name itself, or the first free one of `Name 2.pdf`, `Name 3.pdf` …
    public mutating func take(_ name: String) -> String {
        var free = name, number = 2
        while !taken.insert(Self.key(free)).inserted {
            free = Self.name(name, adding: " \(number)")
            number += 1
        }
        return free
    }

    static func name(_ name: String, adding text: String) -> String {
        let file = name as NSString
        guard !file.pathExtension.isEmpty else { return name + text }
        return file.deletingPathExtension + text + "." + file.pathExtension
    }
}

// MARK: - Texts

public enum SelectionDownloadText {
    /// - Parameter day: As `2026-12-24`.
    public static func archiveName(day: String) -> String { "Dokumente \(day).zip" }

    /// The server packs everything before it sends the first byte.
    public static func packing(_ count: Int) -> String { "Der Server packt \(DocumentText.count(count)) …" }

    public static func receiving(_ progress: DownloadProgress) -> String {
        guard let expected = progress.bytesExpected else { return "\(size(progress.bytesReceived)) geladen" }
        return "\(size(progress.bytesReceived)) von \(size(expected))"
    }

    public static func saving(_ number: Int, of count: Int, name: String) -> String { "\(number) von \(count): \(name)" }

    static func size(_ bytes: Int64) -> String {
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(max(0, bytes)) / 1000, unit = 0
        while value >= 999.5, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let digits = unit == 0 || value >= 99.95 ? 0 : 1
        return String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",") + " " + units[unit]
    }
}

/// What came of it.
public struct SelectionDownloadResult: Equatable {
    /// Documents that are on the disk now, with all their files.
    public var savedCount: Int
    /// They are gone, or may not be looked at any more.
    public var leftOutCount: Int
    /// Everything else that went wrong, by the title of the document.
    public var failures: [String]
    public var isCancelled: Bool

    public init(savedCount: Int = 0, leftOutCount: Int = 0, failures: [String] = [], isCancelled: Bool = false) {
        self.savedCount = savedCount
        self.leftOutCount = leftOutCount
        self.failures = failures
        self.isCancelled = isCancelled
    }

    public var isComplete: Bool { leftOutCount == 0 && failures.isEmpty && !isCancelled }

    public var message: String {
        var saved: String?
        if isCancelled {
            saved = savedCount == 0
                ? "Abgebrochen. Es wurde nichts gesichert."
                : "Abgebrochen. Vorher \(savedCount == 1 ? "wurde" : "wurden") \(DocumentText.count(savedCount)) gesichert."
        } else {
            saved = savedCount == 0 ? "Es wurde nichts gesichert." : "\(DocumentText.count(savedCount)) gesichert."
        }
        var leftOut: String?
        if leftOutCount == 1 {
            leftOut = "1 Dokument fehlt: Es ist gelöscht, oder du darfst es nicht mehr ansehen."
        } else if leftOutCount > 1 {
            leftOut = "\(leftOutCount) Dokumente fehlen: Sie sind gelöscht, oder du darfst sie nicht mehr ansehen."
        }
        return DocumentText.joined([saved, leftOut, failureText])
    }

    private var failureText: String? {
        guard !failures.isEmpty else { return nil }
        let named = failures.prefix(3).map { "„\($0)“" }.joined(separator: ", ")
        let rest = failures.count > 3 ? " und \(failures.count - 3) weitere" : ""
        return "Nicht geladen: \(named)\(rest)."
    }
}
