import Foundation
import PaperlessCore

/// Documents put together to one PDF that is only here. Nothing gets to the server unless it is saved.
struct MergedPDF {
    /// What it is called, whose details it gets and what happens to the originals, should it be saved.
    var merge: DocumentMerge
    let data: Data
    /// How far the files of the documents were then.
    let mark: FileChangeLog.Mark
}

/// The server can merge too, but takes no name and does not say which document came out of it. So the
/// file is made here and uploaded like any other; the answer to an upload leads to the new document.
extension AppState {
    /// - Parameters:
    ///   - file: The documents of `merge`, put together.
    ///   - mark: How far their files were then. An original with a newer one stays.
    ///   - completion: Called as soon as the server has accepted the upload. The rest goes on without the
    ///     dialog; the originals only go once the server has made a document out of the file.
    func uploadMerge(
        _ merge: DocumentMerge, file: URL, mark: FileChangeLog.Mark, pageCount: Int, cancellation: UploadCancellation,
        onProgress: @escaping (Double) -> Void, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        func upload(_ merge: DocumentMerge) {
            uploadCompleted(
                merge, file: file, mark: mark, pageCount: pageCount, cancellation: cancellation, onProgress: onProgress, completion: completion
            )
        }
        guard let detailsID = merge.detailsID else { return upload(merge) }
        // The list leaves out own fields. They would be lost without a word, and for good with the originals.
        fetchFullDocument(id: detailsID) { result in
            guard !cancellation.isCancelled else { return completion(.failure(.cancelled)) }
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let document):
                var completed = merge
                completed.complete(with: document)
                upload(completed)
            }
        }
    }

    private func uploadCompleted(
        _ merge: DocumentMerge, file: URL, mark: FileChangeLog.Mark, pageCount: Int, cancellation: UploadCancellation,
        onProgress: @escaping (Double) -> Void, completion: @escaping (Result<Void, PaperlessAPIError>) -> Void
    ) {
        // The demo has no server that keeps the file.
        let demoData = isDemoMode ? try? Data(contentsOf: file) : nil
        upload(
            demoData.map { UploadSource.data($0) } ?? .file(file),
            fileName: merge.fileName,
            mimeType: "application/pdf",
            fields: merge.fields,
            pageCount: pageCount,
            cancellation: cancellation,
            onProgress: onProgress
        ) { [weak self] result in
            completion(result.map { _ in () })
            guard let self = self, case .success(let taskID) = result else { return }
            self.endSelection()
            self.refreshDocuments()
            var merge = merge
            // The server was faster than the wish to stop.
            if cancellation.isCancelled { merge.deletesOriginals = false }
            self.finishMerge(merge, mark: mark, taskIDs: [taskID])
        }
    }

    /// Follows accepted uploads until the server has made documents out of them, then sees to the originals.
    /// - Parameter taskIDs: One for each part, if the new document was divided.
    func finishMerge(_ merge: DocumentMerge, mark: FileChangeLog.Mark, taskIDs: [String]) {
        let name = "„\(merge.title)“", count = taskIDs.count
        let isRunning = count > 1 ? "\(count) Teile von \(name) werden verarbeitet." : "\(name) wird verarbeitet."
        let isThere = count > 1 ? "Die \(count) Teile von \(name) sind da" : "\(name) ist da"
        let isDone = count > 1 ? "\(name) in \(count) Dokumente geteilt" : "Zu \(name) zusammengeführt"
        let originals = merge.deletesOriginals ? merge.documents.map { $0.id } : []
        let epoch = sessionEpoch.current
        func finish(_ message: String, isError: Bool = false) {
            guard sessionEpoch.isCurrent(epoch) else { return }
            pendingOriginalDeletions -= originals.count
            showToast(message, isError: isError)
        }
        pendingOriginalDeletions += originals.count
        showToast(isRunning + (originals.isEmpty ? "" : " Danach kommen die Originale in den Papierkorb."))

        waitForServerTasks(taskIDs) { result in
            if case .failure(let error) = result {
                let kept = originals.isEmpty ? "" : " Die Originale bleiben erhalten."
                return finish("Zusammenführen zu \(name) nicht bestätigt: \(error.userMessage)\(kept)", isError: true)
            }
            guard !originals.isEmpty else { return finish("\(isDone).") }
            if let changed = merge.documents.first(where: { self.hasNewerFile($0.id, since: mark) }) {
                return finish(
                    "\(isThere). Die Originale bleiben erhalten, weil es von „\(changed.displayTitle)“ inzwischen eine neuere Version gibt.",
                    isError: true
                )
            }
            func deleteOriginals() {
                self.deleteOriginals(originals[...], since: mark) { error in
                    guard let error = error else {
                        return finish("\(isDone), Originale in den Papierkorb verschoben.")
                    }
                    finish("\(isThere), aber nicht alle Originale sind im Papierkorb: \(error.userMessage)", isError: true)
                }
            }
            guard let (number, originalID) = merge.archiveNumber, let first = taskIDs.first else { return deleteOriginals() }
            self.handOverArchiveNumber(number, from: originalID, toResultOf: first) { problem in
                guard let problem = problem else { return deleteOriginals() }
                finish(
                    "\(isThere). Die Originale bleiben erhalten, weil sich die Archivnummer nicht übertragen ließ: \(problem)",
                    isError: true
                )
            }
        }
    }

    /// One after the other. Unlike the bulk action, the server answers only when the document is gone.
    private func deleteOriginals(
        _ ids: ArraySlice<Int>, since mark: FileChangeLog.Mark, completion: @escaping (PaperlessAPIError?) -> Void
    ) {
        guard let next = ids.first else { return completion(nil) }
        guard !hasNewerFile(next, since: mark) else { return completion(Self.hasNewerVersion) }
        deleteDocument(id: next, isUndoable: false) { result in
            if case .failure(let error) = result { return completion(error) }
            self.deleteOriginals(ids.dropFirst(), since: mark, completion: completion)
        }
    }

    /// The server allows a number only once, even in the trash. So the original gives it up first, and
    /// gets it back if the new document cannot have it.
    /// - Parameter completion: Gets what went wrong, for the user.
    func handOverArchiveNumber(
        _ number: Int, from originalID: Int, toResultOf taskID: String, completion: @escaping (String?) -> Void
    ) {
        // The same numbers belong to other documents in another account.
        let epoch = sessionEpoch.current
        /// Also after an answer that never came: the server may have done it all the same.
        func giveBack(after error: PaperlessAPIError) {
            guard sessionEpoch.isCurrent(epoch) else { return completion(error.userMessage) }
            setArchiveNumber(number, of: originalID) { failure in
                completion(failure == nil
                    ? error.userMessage
                    : "\(error.userMessage) Bitte prüfe, ob Dokument #\(originalID) seine Archivnummer \(number) noch hat.")
            }
        }
        findNewDocument(of: taskID) { result in
            switch result {
            case .failure(let error):
                completion(error.userMessage)
            case .success(let newID):
                guard self.sessionEpoch.isCurrent(epoch) else { return completion(PaperlessAPIError.cancelled.userMessage) }
                self.setArchiveNumber(nil, of: originalID) { error in
                    if let error = error {
                        return error.isTemporary ? giveBack(after: error) : completion(error.userMessage)
                    }
                    self.setArchiveNumber(number, of: newID) { error in
                        if let error = error { giveBack(after: error) } else { completion(nil) }
                    }
                }
            }
        }
    }

    private func setArchiveNumber(_ number: Int?, of documentID: Int, completion: @escaping (PaperlessAPIError?) -> Void) {
        let patch = DocumentPatch(archiveSerialNumber: number.map { .value($0) } ?? .null)
        patchDocument(id: documentID, patch: patch, isUndoable: false) { result in
            if case .failure(let error) = result { completion(error) } else { completion(nil) }
        }
    }

    /// What the server has made out of an upload it is through with.
    func findNewDocument(of taskID: String, completion: @escaping (Result<Int, PaperlessAPIError>) -> Void) {
        func answer(_ tasks: [PaperlessTask]) {
            var wait = ServerTaskWait(taskIds: [taskID])
            wait.update(with: tasks)
            completion(wait.newDocumentIDs.first.map { .success($0) }
                ?? .failure(.http(status: 404, message: "Der Server nennt das neue Dokument nicht.")))
        }
        guard !isDemoMode else { return answer(demoStore.tasks) }
        apiClient.fetchTasks(pageSize: 100, taskId: taskID) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let list): answer(list.results)
                case .failure(let error): completion(.failure(error))
                }
            }
        }
    }
}
