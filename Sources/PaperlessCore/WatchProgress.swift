import Foundation

// What follows from the answers of the server while a file of a watched folder is on its way, and how that is
// told. In doubt the file stays where it is.

/// What the server has made of an upload it accepted.
public enum UploadOutcome: Equatable {
    /// The server does not always name the document, for example if it has split the file.
    case done(document: Int?)
    case rejected(reason: String)
    /// Signed out, or signed in elsewhere.
    case accountLeft
    /// No result in time, or this account may not see it.
    case unknown

    public init(_ result: Result<Void, PaperlessAPIError>, document: Int?) {
        switch result {
        case .success: self = .done(document: document)
        case .failure(.http(status: 422, let reason)): self = .rejected(reason: reason)
        case .failure(.cancelled): self = .accountLeft
        case .failure: self = .unknown
        }
    }
}

/// Why nothing is uploaded for the moment.
public enum WatchPause: Equatable {
    case signedOut, notAllowed, serverAway
    /// Without a memory a file could be uploaded twice.
    case notSaved

    /// Seconds until the next try. Coming back to the app or signing in tries at once.
    public static func length(afterFailures number: Int) -> TimeInterval {
        let lengths: [TimeInterval] = [30, 60, 120, 300, 900]
        return lengths[min(max(number, 1), lengths.count) - 1]
    }
}

/// The next step for a file.
public enum WatchStep: Equatable {
    case set(WatchRecord.State)
    /// Nobody knows how it stands. A document with the same contents would tell.
    case ask(after: TimeInterval)
    /// It has not arrived and counts as new again.
    case takeBack
    case pause(WatchPause)
    /// Another account is none of its business.
    case nothing

    /// What the server says about a file when asked for it.
    public enum Answer: Equatable {
        case found(document: Int)
        /// It is working on it, or at least on a file with this name.
        case running(task: String)
        case rejected(reason: String)
        /// It knows neither a document nor a task.
        case missing
        case failed(PaperlessAPIError)
    }

    /// What to do with a file nobody has sent yet.
    public enum First: Equatable {
        case upload
        /// The server has its contents already. Since version 3 it would make a second document of them.
        case isThere(document: Int)
        /// Nothing is sent before the server has answered.
        case pause(WatchPause)
    }

    /// - Parameter result: The documents the server has found for this checksum.
    public static func beforeUpload(
        _ result: Result<[PaperlessDocument], PaperlessAPIError>, checksum: String
    ) -> First {
        switch result {
        case .success(let found):
            return document(with: checksum, in: found).map { .isThere(document: $0) } ?? .upload
        case .failure(.unauthorized), .failure(.missingSession):
            return .pause(.signedOut)
        case .failure(.http(status: let status, _)) where (400..<500).contains(status) && ![407, 408, 425, 429].contains(status):
            // It does not know the question, or this account must not ask it. The upload gets an answer of its own.
            return .upload
        case .failure:
            return .pause(.serverAway)
        }
    }

    /// - Returns: One or two steps.
    public static func afterUpload(_ result: Result<String, PaperlessAPIError>) -> [WatchStep] {
        switch result {
        case .success(let task):
            return task.isEmpty ? [.ask(after: pause(beforeQuestion: 0) ?? 0)] : [.set(.processing(task: task))]
        case .failure(.cancelled):
            return [.nothing]
        case .failure(.unauthorized), .failure(.missingSession):
            return [.takeBack, .pause(.signedOut)]
        case .failure(.http(status: 403, _)):
            return [.takeBack, .pause(.notAllowed)]
        case .failure(.http(status: let status, let reason)) where [400, 413, 415, 422].contains(status):
            // The same file would get the same answer.
            return [.set(.rejected(reason: reason))]
        case .failure:
            // It may have arrived although the answer has not.
            return [.pause(.serverAway)]
        }
    }

    public static func afterProcessing(_ outcome: UploadOutcome) -> WatchStep {
        switch outcome {
        case .done(let document): return .set(.done(document: document))
        case .rejected(let reason): return .set(.rejected(reason: reason))
        case .accountLeft: return .nothing
        case .unknown: return .ask(after: 0)
        }
    }

    /// - Parameter questions: How often the server had nothing to say about this file.
    public static func after(_ answer: Answer, for record: WatchRecord, questions: Int) -> WatchStep {
        switch answer {
        case .found(let document): return .set(.done(document: document))
        case .running(let task):
            // It may be the file of somebody else, so only the contents count once the task is through.
            return record.state == .sending ? .ask(after: 60) : .set(.processing(task: task))
        case .rejected(let reason): return .set(.rejected(reason: reason))
        case .failed(.cancelled): return .nothing
        case .failed(.unauthorized), .failed(.missingSession): return .pause(.signedOut)
        case .missing where record.state == .sending: return .takeBack
        case .missing, .failed(.http(status: 403, _)):
            // This account may not see tasks: a document would still show up. Uploading once more could make a second.
            return pause(beforeQuestion: questions).map { .ask(after: $0) } ?? .set(.unconfirmed)
        // Whatever it is, for example the login page of a hotel, it says nothing about the file.
        case .failed: return .pause(.serverAway)
        }
    }

    /// Servers that do not know the question may answer with all documents.
    public static func document(with checksum: String, in found: [PaperlessDocument]) -> Int? {
        found.first { document in
            document.checksum == checksum || document.versions?.contains { $0.checksum == checksum } == true
        }?.id
    }

    /// - Returns: Nothing once it is no use any more, after about an hour.
    static func pause(beforeQuestion number: Int) -> TimeInterval? {
        let pauses: [TimeInterval] = [10, 30, 60, 120, 300, 600, 900, 900, 900]
        return number < pauses.count ? pauses[number] : nil
    }
}

/// How it stands with the folder.
public enum WatchStatus: Equatable {
    /// Nobody is signed in.
    case noAccount
    case off
    /// - Parameter open: Files on their way.
    case watching(open: Int)
    case paused(WatchPause)
    case folderMissing
    /// It is there, but macOS or its owner does not let the app in.
    case folderClosed

    public var isProblem: Bool {
        switch self {
        case .paused, .folderMissing, .folderClosed: return true
        case .noAccount, .off, .watching: return false
        }
    }
}

public enum WatchText {
    public static func status(_ status: WatchStatus) -> String {
        switch status {
        case .noAccount: return "Verfügbar, sobald du angemeldet bist"
        case .off: return "Neue Dateien in einem Ordner landen von selbst in Paperless"
        case .watching(open: 0): return "Der Ordner wird überwacht"
        case .watching(open: 1): return "Der Ordner wird überwacht · 1 Datei ist unterwegs"
        case .watching(let open): return "Der Ordner wird überwacht · \(open) Dateien sind unterwegs"
        case .paused(.signedOut): return "Angehalten: Melde dich wieder an"
        case .paused(.notAllowed): return "Angehalten: Mit diesem Konto darfst du nichts hochladen"
        case .paused(.serverAway): return "Angehalten: Server nicht erreichbar, es geht von selbst weiter"
        case .paused(.notSaved): return "Angehalten: Auf dem Mac lässt sich nichts speichern"
        case .folderMissing: return "Ordner nicht gefunden. Fehlt ein Laufwerk?"
        case .folderClosed: return "macOS lässt Paperless nicht in den Ordner"
        }
    }

    /// What became of a file, as the second half of a sentence.
    static func result(_ record: WatchRecord) -> String {
        switch record.state {
        case .ignored: return "war schon da"
        case .sending: return "wird hochgeladen"
        case .processing: return "wird vom Server verarbeitet"
        case .done where record.move == .failed: return "ist in Paperless, ließ sich aber nicht verschieben"
        case .done: return record.wasThere ? "war schon in Paperless" : "ist in Paperless"
        case .duplicate: return "hast du schon einmal hochgeladen, bleibt im Ordner"
        case .rejected(let reason): return "bleibt im Ordner: \(reason)"
        case .unconfirmed: return "bleibt im Ordner, der Server hat nichts bestätigt"
        }
    }

    public static func last(_ record: WatchRecord, timeZone: TimeZone = .current, now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        formatter.dateFormat = calendar.isDate(record.date, inSameDayAs: now) ? "HH:mm" : "d. MMM, HH:mm"
        return "\(formatter.string(from: record.date)) · \(result(record))"
    }

    /// - Returns: Nothing if there is nothing to complain about.
    public static func problem(_ record: WatchRecord) -> String? {
        switch record.state {
        case .rejected(let reason): return reason
        case .duplicate: return "Diese Datei hast du schon einmal hochgeladen. Sie bleibt im Ordner."
        case .unconfirmed: return "Der Server hat nicht bestätigt, dass sie angekommen ist. Sie bleibt im Ordner."
        case .done where record.move == .failed:
            return "Das Dokument ist in Paperless. Die Datei ließ sich aber nicht verschieben."
        case .ignored, .sending, .processing, .done: return nil
        }
    }

    public static func existingFiles(_ count: Int) -> (title: String, message: String, all: String) {
        count == 1
            ? ("Im Ordner liegt schon eine Datei",
               "Soll Paperless sie auch hochladen, oder nur, was ab jetzt dazukommt?", "Auch hochladen")
            : ("Im Ordner liegen schon \(count) Dateien",
               "Soll Paperless sie auch hochladen, oder nur, was ab jetzt dazukommt?", "Alle hochladen")
    }
}
