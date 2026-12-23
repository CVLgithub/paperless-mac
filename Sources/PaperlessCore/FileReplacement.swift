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
}
