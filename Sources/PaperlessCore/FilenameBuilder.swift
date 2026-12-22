import Foundation

public enum FilenameBuilder {
    /// Produces a clean, macOS-safe filename for dragging or exporting a Paperless document.
    /// With `original`, the name of the uploaded original file wins over the archived PDF's name.
    public static func suggestedFilename(for document: PaperlessDocument, original: Bool = false) -> String {
        let candidate: String
        if original,
           let source = document.originalFileName?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            candidate = (source as NSString).lastPathComponent
        } else if let archived = document.archivedFileName?.trimmingCharacters(in: .whitespacesAndNewlines), !archived.isEmpty {
            candidate = (archived as NSString).lastPathComponent
        } else if let original = document.originalFileName?.trimmingCharacters(in: .whitespacesAndNewlines), !original.isEmpty {
            candidate = (original as NSString).lastPathComponent
        } else {
            let datePrefix = (document.effectiveCreatedDateString?.prefix(10)).map(String.init)
            let titlePart = document.displayTitle
            candidate = (datePrefix?.isEmpty == false) ? "\(datePrefix!)_\(titlePart)" : titlePart
        }

        var sanitized = sanitize(candidate)
        let ext = (sanitized as NSString).pathExtension
        if ext.isEmpty {
            sanitized += ".\(preferredExtension(for: document.mimeType))"
        }
        return sanitized
    }

    public static func sanitize(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\?%*:|\"<>").union(.controlCharacters)
        let scalars = name.unicodeScalars.map { forbidden.contains($0) ? "_" : Character($0) }
        var cleaned = String(scalars)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))

        while cleaned.contains("__") {
            cleaned = cleaned.replacingOccurrences(of: "__", with: "_")
        }

        if cleaned.isEmpty {
            return "Dokument"
        }
        if cleaned.count > 160 {
            let ext = (cleaned as NSString).pathExtension
            if !ext.isEmpty && ext.count <= 10 {
                let stem = (cleaned as NSString).deletingPathExtension
                cleaned = String(stem.prefix(150)) + "." + ext
            } else {
                cleaned = String(cleaned.prefix(160))
            }
        }
        return cleaned
    }

    public static func preferredExtension(for mimeType: String?) -> String {
        switch mimeType?.lowercased() {
        case "application/pdf", nil, "":
            return "pdf"
        case "image/png":
            return "png"
        case "image/jpeg", "image/jpg":
            return "jpg"
        case "image/tiff":
            return "tiff"
        case "text/plain":
            return "txt"
        default:
            return "pdf"
        }
    }

    /// Returns a Catalina-compatible Uniform Type Identifier string (without requiring macOS 11 UniformTypeIdentifiers).
    public static func utiString(for mimeType: String?) -> String {
        switch mimeType?.lowercased() {
        case "application/pdf", nil, "":
            return "com.adobe.pdf"
        case "image/png":
            return "public.png"
        case "image/jpeg", "image/jpg":
            return "public.jpeg"
        case "image/tiff":
            return "public.tiff"
        case "text/plain":
            return "public.plain-text"
        default:
            return "com.adobe.pdf"
        }
    }
}
