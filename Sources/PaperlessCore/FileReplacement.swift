import Foundation

public enum FileReplacement {
    /// Copies a file to where another one may be. That one stays until the copy is complete, so a full
    /// disk or a lost network drive never costs both.
    public static func copy(_ source: URL, to destination: URL) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: destination.path) else {
            try manager.copyItem(at: source, to: destination)
            return
        }
        // In the same folder, so the last step is a rename and never a second copy.
        let folder = destination.deletingLastPathComponent(), name = ".\(UUID().uuidString)"
        let complete = folder.appendingPathComponent(name + ".tmp")
        defer { try? manager.removeItem(at: complete) }
        try manager.copyItem(at: source, to: complete)
        if rename(complete.path, destination.path) == 0 { return }

        // Some network drives do not rename over a file.
        let old = folder.appendingPathComponent(name + ".old")
        try manager.moveItem(at: destination, to: old)
        do {
            try manager.moveItem(at: complete, to: destination)
        } catch {
            try? manager.moveItem(at: old, to: destination)
            throw error
        }
        try? manager.removeItem(at: old)
    }

    /// Copies or moves a file into a folder under its own name, or the next free one. Never touches what is there:
    /// the last step fails if something has got that name in the meantime, and then it takes another one.
    /// - Parameter file: Deleted if `isTemporary`, whatever happens.
    /// - Returns: Where it is now.
    @discardableResult
    public static func add(
        _ file: URL, named name: String, to folder: URL, names: inout FreeFileNames, isTemporary: Bool = false
    ) throws -> URL {
        let manager = FileManager.default
        let complete = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer {
            try? manager.removeItem(at: complete)
            if isTemporary { try? manager.removeItem(at: file) }
        }
        if isTemporary { try manager.moveItem(at: file, to: complete) } else { try manager.copyItem(at: file, to: complete) }
        var attempts = 0
        while true {
            let destination = folder.appendingPathComponent(names.take(name))
            do {
                try manager.moveItem(at: complete, to: destination)
                return destination
            } catch {
                attempts += 1
                guard attempts < 100, manager.fileExists(atPath: destination.path) else { throw error }
            }
        }
    }
}
