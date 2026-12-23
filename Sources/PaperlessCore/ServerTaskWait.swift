import Foundation

/// Follows server tasks that were started by uploads. An accepted upload is not a document yet:
/// the server may still turn the file down, for example as a duplicate. Whatever depends on the
/// new documents (such as deleting the original) has to wait for `succeeded`.
public struct ServerTaskWait: Equatable {
    public enum Outcome: Equatable {
        case waiting
        case succeeded
        case failed(PaperlessTask)
    }

    /// Not finished yet, in the order of the uploads.
    public private(set) var open: [String]
    public private(set) var outcome: Outcome
    private let taskIds: [String]
    private var documentIDs: [String: Int] = [:]

    /// What the server made of the uploads, in their order. Without those it does not name.
    public var newDocumentIDs: [Int] { taskIds.compactMap { documentIDs[$0] } }

    /// Seconds before a question. Changing some documents takes the server hardly any time, text
    /// recognition a lot.
    public static func pause(beforeQuestion number: Int) -> TimeInterval {
        switch number {
        case 0: return 0.7
        case 1..<5: return 1.5
        default: return 4
        }
    }

    public init(taskIds: [String]) {
        self.taskIds = taskIds
        open = taskIds
        outcome = taskIds.isEmpty ? .succeeded : .waiting
    }

    /// Takes in what the server answered. Unknown tasks keep waiting: the server may need a moment
    /// to list them. The first failure decides.
    public mutating func update(with tasks: [PaperlessTask]) {
        guard case .waiting = outcome else { return }
        for task in tasks where open.contains(task.taskId) {
            switch task.status {
            case .pending, .started:
                continue
            case .success:
                if let original = task.resultData?["duplicate_of"], !original.isNull {
                    outcome = .failed(task)
                    return
                }
                documentIDs[task.taskId] = task.resultData?["document_id"]?.intValue ?? task.relatedDocumentIds?.first
                open.removeAll { $0 == task.taskId }
            case .failure, .revoked:
                outcome = .failed(task)
                return
            }
        }
        if open.isEmpty { outcome = .succeeded }
    }
}
