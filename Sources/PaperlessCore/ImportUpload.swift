import Foundation

// A scan exists nowhere else until the server has made a document of it: accepted is not processed yet.
// What becomes of the files the app has made is decided here.

/// Why a file comes back after its upload.
public enum UploadProblem: Equatable {
    /// The server has not taken it.
    case failed(reason: String)
    /// The server has taken it, but could not make a document of it.
    case rejected(reason: String)
    /// The server has taken it, but there was no result in time.
    case unconfirmed
    /// Signed out or signed in elsewhere in the meantime. The upload may have got through.
    case accountLeft
}

/// The next step for a file after its upload.
public enum UploadFate: Equatable {
    /// Nobody needs it any more. What the app has made is deleted.
    case done
    /// It is kept until the server is through with this task.
    case waitForServer(task: String)
    case giveBack(UploadProblem)

    /// - Parameter result: The answer to the upload, with the number of the task.
    public static func afterUpload(of file: ImportFile, _ result: Result<String, PaperlessAPIError>) -> UploadFate {
        // The user still has it.
        guard file.isTemporary else { return .done }
        switch result {
        case .success(let task):
            guard file.isOnlyCopy else { return .done }
            // Without a number nobody can ask for the result.
            return task.isEmpty ? .giveBack(.unconfirmed) : .waitForServer(task: task)
        case .failure(.cancelled):
            return .giveBack(.accountLeft)
        case .failure(let error):
            return .giveBack(.failed(reason: error.userMessage))
        }
    }

    /// - Parameter result: What came of the task.
    public static func afterProcessing(_ result: Result<Void, PaperlessAPIError>) -> UploadFate {
        switch result {
        case .success:
            return .done
        case .failure(.http(status: 403, _)):
            // This account may not look at tasks, so there is nothing more to learn.
            return .done
        case .failure(.http(status: 422, let reason)):
            return .giveBack(.rejected(reason: reason))
        case .failure(.cancelled):
            return .giveBack(.accountLeft)
        case .failure:
            return .giveBack(.unconfirmed)
        }
    }
}

/// Files that came back, together with what was typed for them.
public struct ReturnedFiles: Equatable {
    public fileprivate(set) var files: [ImportFile]
    public let problem: UploadProblem
    public let fields: PostDocumentFields
    /// Where they were to go. In another account the numbers of tags and all the others mean something else.
    public let account: SessionEpoch.Ticket

    public init(file: ImportFile, problem: UploadProblem, fields: PostDocumentFields, account: SessionEpoch.Ticket) {
        files = [file.afterFailedUpload]
        self.problem = problem
        self.fields = fields
        self.account = account
    }

    public var message: String { ImportText.returned(problem, count: files.count) }

    /// Files of one upload come back in one dialog, if there is the same to say about them.
    mutating func join(_ others: ReturnedFiles) -> Bool {
        guard problem == others.problem, fields == others.fields, account == others.account else { return false }
        files += others.files
        return true
    }
}
