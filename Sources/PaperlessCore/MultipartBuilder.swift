import Foundation

/// Builds RFC 2046 `multipart/form-data` request bodies without external dependencies.
/// Compatible with macOS Catalina 10.15 and Swift 5.9.
public struct MultipartFormDataBuilder {
    public let boundary: String
    private var body: Data

    public init(boundary: String = "Boundary-\(UUID().uuidString)") {
        self.boundary = boundary
        self.body = Data()
    }

    public var contentTypeHeader: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    public mutating func appendField(name: String, value: String) {
        let safeName = Self.sanitizeHeaderParameter(name)
        appendUTF8("--\(boundary)\r\n")
        appendUTF8("Content-Disposition: form-data; name=\"\(safeName)\"\r\n\r\n")
        appendUTF8("\(value)\r\n")
    }

    /// Appends Paperless-ngx `POST /api/documents/post_document/` fields.
    /// Matches `appendPostDocumentFields` in `mobile/src/api/paperless.ts`
    /// (`tags` and `custom_fields` are repeated once per ID).
    public mutating func appendPostDocumentFields(_ fields: PostDocumentFields) {
        if let title = fields.title, !title.isEmpty {
            appendField(name: "title", value: title)
        }
        if let created = fields.created, !created.isEmpty {
            appendField(name: "created", value: created)
        }
        if let correspondent = fields.correspondent {
            appendField(name: "correspondent", value: String(correspondent))
        }
        if let documentType = fields.documentType {
            appendField(name: "document_type", value: String(documentType))
        }
        if let storagePath = fields.storagePath {
            appendField(name: "storage_path", value: String(storagePath))
        }
        if let asn = fields.archiveSerialNumber {
            appendField(name: "archive_serial_number", value: String(asn))
        }
        for tag in fields.tags ?? [] {
            appendField(name: "tags", value: String(tag))
        }
        for customField in fields.customFields ?? [] {
            appendField(name: "custom_fields", value: String(customField))
        }
    }

    public mutating func appendFile(
        fieldName: String,
        fileName: String,
        mimeType: String,
        data: Data
    ) {
        let safeFieldName = Self.sanitizeHeaderParameter(fieldName)
        let safeFileName = Self.sanitizeHeaderParameter(fileName)
        let safeMimeType = Self.sanitizeHeaderValue(mimeType.isEmpty ? "application/octet-stream" : mimeType)

        appendUTF8("--\(boundary)\r\n")
        appendUTF8("Content-Disposition: form-data; name=\"\(safeFieldName)\"; filename=\"\(safeFileName)\"\r\n")
        appendUTF8("Content-Type: \(safeMimeType)\r\n\r\n")
        body.append(data)
        appendUTF8("\r\n")
    }

    public func finalize() -> Data {
        var finalData = body
        finalData.append(Data("--\(boundary)--\r\n".utf8))
        return finalData
    }

    public static func mimeTypeForFileExtension(_ ext: String) -> String {
        PaperlessCore.mimeTypeForFileExtension(ext)
    }

    private mutating func appendUTF8(_ string: String) {
        body.append(Data(string.utf8))
    }

    private static func sanitizeHeaderParameter(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"", with: "_")
    }

    private static func sanitizeHeaderValue(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }
}

/// Maps common document file extensions to MIME types without requiring macOS 11+ `UniformTypeIdentifiers`.
public func mimeTypeForFileExtension(_ ext: String) -> String {
    let normalized = ext
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        .lowercased()

    switch normalized {
    case "pdf":
        return "application/pdf"
    case "png":
        return "image/png"
    case "jpg", "jpeg":
        return "image/jpeg"
    case "tif", "tiff":
        return "image/tiff"
    case "txt", "text", "md":
        return "text/plain"
    case "webp":
        return "image/webp"
    case "gif":
        return "image/gif"
    case "bmp":
        return "image/bmp"
    case "heic":
        return "image/heic"
    case "csv":
        return "text/csv"
    default:
        return "application/octet-stream"
    }
}
