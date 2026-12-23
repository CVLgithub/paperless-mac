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
    /// `tags` is repeated once per ID. `custom_fields` is a single JSON value on the server, which
    /// would only see the last one of several.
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
        if let values = fields.customFieldValues {
            // As one object: field id and value.
            let object = Dictionary(values.map { (String($0.field), $0.value) }) { first, _ in first }
            if !object.isEmpty, let json = try? JSONEncoder().encode(object) {
                appendField(name: "custom_fields", value: String(decoding: json, as: UTF8.self))
            }
            return
        }
        if let customFields = fields.customFields, !customFields.isEmpty {
            appendField(name: "custom_fields", value: "[\(customFields.map(String.init).joined(separator: ","))]")
        }
    }

    public mutating func appendFile(
        fieldName: String,
        fileName: String,
        mimeType: String,
        data: Data
    ) {
        appendUTF8(filePartHeader(fieldName: fieldName, fileName: fileName, mimeType: mimeType))
        body.append(data)
        appendUTF8("\r\n")
    }

    private func filePartHeader(fieldName: String, fileName: String, mimeType: String) -> String {
        let safeFieldName = Self.sanitizeHeaderParameter(fieldName)
        let safeFileName = Self.sanitizeHeaderParameter(fileName)
        let safeMimeType = Self.sanitizeHeaderValue(mimeType.isEmpty ? "application/octet-stream" : mimeType)
        return "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"\(safeFieldName)\"; filename=\"\(safeFileName)\"\r\n"
            + "Content-Type: \(safeMimeType)\r\n\r\n"
    }

    /// Writes the whole body into a file only the user can read: the file part first, then the
    /// fields added so far. The source is copied in small pieces.
    public func write(
        to target: URL,
        fieldName: String,
        fileName: String,
        mimeType: String,
        contentsOf source: URL
    ) throws {
        guard FileManager.default.createFile(
            atPath: target.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        ), let output = OutputStream(url: target, append: false), let input = InputStream(url: source) else {
            throw CocoaError(.fileWriteUnknown)
        }
        output.open()
        input.open()
        defer {
            input.close()
            output.close()
        }

        func writeBytes(_ bytes: UnsafePointer<UInt8>, count: Int) throws {
            var done = 0
            while done < count {
                let written = output.write(bytes + done, maxLength: count - done)
                guard written > 0 else { throw output.streamError ?? CocoaError(.fileWriteUnknown) }
                done += written
            }
        }
        func writeData(_ data: Data) throws {
            let bytes = [UInt8](data)
            guard !bytes.isEmpty else { return }
            try bytes.withUnsafeBufferPointer { try writeBytes($0.baseAddress!, count: $0.count) }
        }

        try writeData(Data(filePartHeader(fieldName: fieldName, fileName: fileName, mimeType: mimeType).utf8))
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = input.read(&buffer, maxLength: buffer.count)
            if count == 0 { break }
            guard count > 0 else { throw input.streamError ?? CocoaError(.fileReadUnknown) }
            try buffer.withUnsafeBufferPointer { try writeBytes($0.baseAddress!, count: count) }
        }
        try writeData(Data("\r\n".utf8))
        try writeData(finalize())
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
