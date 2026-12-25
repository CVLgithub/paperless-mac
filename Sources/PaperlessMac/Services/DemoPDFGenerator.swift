import AppKit
import CoreGraphics
import Foundation
import PDFKit
import PaperlessCore

/// Generates realistic multi-page PDF documents on the fly for the Demo dataset
/// so thumbnails, PDFKit viewing, text selection, and drag-out work identically to real server PDFs.
final class DemoPDFGenerator {
    static let shared = DemoPDFGenerator()

    /// Only the latest documents; drawing one again takes a few milliseconds.
    private let pdfDataCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 24
        return cache
    }()

    /// Edited or newly saved PDFs in Demo mode so reopening/refreshing reflects editor changes.
    private let customLock = NSLock()
    private var customPDFDataByDocID: [Int: Data] = [:]

    func setCustomPDFData(_ data: Data, forDocumentID documentID: Int) {
        customLock.lock()
        customPDFDataByDocID[documentID] = data
        customLock.unlock()
        pdfDataCache.removeAllObjects()
    }

    func clearCustomData() {
        customLock.lock()
        customPDFDataByDocID.removeAll()
        customLock.unlock()
        pdfDataCache.removeAllObjects()
    }

    func pdfData(
        for document: PaperlessDocument,
        correspondentName: String?,
        documentTypeName: String?,
        tagNames: [String]
    ) -> Data {
        customLock.lock()
        let custom = customPDFDataByDocID[document.id]
        customLock.unlock()
        if let custom = custom { return custom }

        let key = "\(document.id)|\(document.modified ?? "")|\(document.displayTitle)" as NSString
        if let existing = pdfDataCache.object(forKey: key) { return existing as Data }

        let data = renderPDF(
            document: document,
            correspondentName: correspondentName,
            documentTypeName: documentTypeName,
            tagNames: tagNames
        )

        pdfDataCache.setObject(data as NSData, forKey: key)
        return data
    }

    /// At most five pages. Only a really long document is drawn in full, for reading in it.
    static func pageCount(of document: PaperlessDocument) -> Int {
        let count = document.pageCount ?? 2
        return max(1, count > 10 ? min(count, 48) : min(count, 5))
    }

    /// For the checks: the pages of the file that is really there. An uploaded one has all of its own.
    func filePageCount(of document: PaperlessDocument) -> Int {
        customLock.lock()
        let custom = customPDFDataByDocID[document.id]
        customLock.unlock()
        return custom.flatMap { PDFDocument(data: $0)?.pageCount } ?? Self.pageCount(of: document)
    }

    /// Chapters of a long document. The parts in them begin at the heading of their page.
    private static let chapters: [OutlineBranch] = {
        func line(_ title: String, _ page: Int, y: CGFloat = 842, isOpen: Bool = false, _ parts: [OutlineBranch] = []) -> OutlineBranch {
            OutlineBranch(
                title: title, isOpen: isOpen,
                target: .page(page - 1, point: CGPoint(x: 0, y: y), zoom: kPDFDestinationUnspecifiedValue), children: parts
            )
        }
        return [
            line("Überblick", 1),
            line("Einzelheiten", 2, isOpen: true, [line("Beispiele", 3, y: 730), line("Tabellen", 5, y: 730)]),
            line("Anlagen", 7, [line("Erste Anlage", 8, y: 730), line("Zweite Anlage", 10, y: 730)])
        ]
    }()

    private static func addingOutline(to data: Data, title: String) -> Data {
        guard let document = PDFDocument(data: data) else { return data }
        document.setOutline(chapters)
        document.documentAttributes = [PDFDocumentAttribute.titleAttribute: title]
        return document.dataRepresentation() ?? data
    }

    private func renderPDF(
        document: PaperlessDocument,
        correspondentName: String?,
        documentTypeName: String?,
        tagNames: [String]
    ) -> Data {
        let pageCount = Self.pageCount(of: document)
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        let data = NSMutableData()

        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        let accentColor = document.correspondent.map { RedesignTheme.correspondentColor(for: $0) }
            ?? NSColor(srgbRed: 0.024, green: 0.443, blue: 0.89, alpha: 1.0)
        let dateText = DateFormatting.formatMediumGermanDate(document.effectiveCreatedDateString)

        for pageIndex in 1...pageCount {
            ctx.beginPDFPage(nil)
            let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext

            // Crisp white paper sheet
            NSColor.white.setFill()
            NSBezierPath(rect: mediaBox).fill()

            // Top accent ribbon
            accentColor.setFill()
            NSBezierPath(rect: NSRect(x: 0, y: mediaBox.height - 14, width: mediaBox.width, height: 14)).fill()

            // Header bar
            let sender = correspondentName ?? "Musterorganisation GmbH"
            let senderAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 18, weight: .bold),
                .foregroundColor: accentColor
            ]
            NSString(string: sender).draw(at: NSPoint(x: 52, y: mediaBox.height - 70), withAttributes: senderAttrs)

            let metaRight = "\(documentTypeName ?? "Dokument") · \(dateText)"
            let metaAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor(white: 0.42, alpha: 1.0)
            ]
            let metaSize = NSString(string: metaRight).size(withAttributes: metaAttrs)
            NSString(string: metaRight).draw(
                at: NSPoint(x: mediaBox.width - 52 - metaSize.width, y: mediaBox.height - 65),
                withAttributes: metaAttrs
            )

            // Horizontal hairline
            NSColor(white: 0.88, alpha: 1.0).setFill()
            NSBezierPath(rect: NSRect(x: 52, y: mediaBox.height - 86, width: mediaBox.width - 104, height: 1)).fill()

            if pageIndex == 1 {
                // Address block
                let addrAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: NSColor(white: 0.32, alpha: 1.0)
                ]
                NSString(string: "Max Mustermann\nLindenstraße 14\n10115 Musterstadt").draw(
                    in: NSRect(x: 52, y: mediaBox.height - 165, width: 240, height: 64),
                    withAttributes: addrAttrs
                )

                // Metadata box on the right
                let boxRect = NSRect(x: 345, y: mediaBox.height - 175, width: 198, height: 74)
                NSColor(white: 0.96, alpha: 1.0).setFill()
                NSBezierPath(roundedRect: boxRect, xRadius: 8, yRadius: 8).fill()
                let asnText = document.archiveSerialNumber.map { "ASN #\($0)" } ?? "Demo"
                let infoText = "Datum: \(dateText)\nReferenz: \(asnText)\nSeiten: \(pageCount)"
                NSString(string: infoText).draw(
                    in: boxRect.insetBy(dx: 12, dy: 10),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                        .foregroundColor: NSColor(white: 0.25, alpha: 1.0)
                    ]
                )

                // Document Title
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 21, weight: .bold),
                    .foregroundColor: NSColor(white: 0.10, alpha: 1.0)
                ]
                NSString(string: document.displayTitle).draw(
                    in: NSRect(x: 52, y: mediaBox.height - 265, width: mediaBox.width - 104, height: 64),
                    withAttributes: titleAttrs
                )

                // Main Content
                let bodyText = (document.content ?? "") +
                    "\n\nDieses Dokument ist ein automatisch erzeugtes, frei erfundenes Beispieldokument für den Paperless-macOS-Prototypen. Es enthält keine echten personenbezogenen Daten.\n\nSie können den Text markieren, vergrößern, durch die Seiten blättern und die Datei direkt aus der App in den Finder, in Mail oder in ein Browser-Upload-Feld ziehen."

                let paragraphStyle = NSMutableParagraphStyle()
                paragraphStyle.lineSpacing = 5
                let bodyAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
                    .foregroundColor: NSColor(white: 0.18, alpha: 1.0),
                    .paragraphStyle: paragraphStyle
                ]
                NSString(string: bodyText).draw(
                    in: NSRect(x: 52, y: 270, width: mediaBox.width - 104, height: mediaBox.height - 545),
                    withAttributes: bodyAttrs
                )

                // Summary table mockup for authentic invoice/letter thumbnail silhouette
                let tableY: CGFloat = 150
                NSColor(white: 0.95, alpha: 1.0).setFill()
                NSBezierPath(roundedRect: NSRect(x: 52, y: tableY + 74, width: mediaBox.width - 104, height: 26), xRadius: 5, yRadius: 5).fill()
                let thAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                    .foregroundColor: NSColor(white: 0.30, alpha: 1.0)
                ]
                NSString(string: "Position").draw(at: NSPoint(x: 64, y: tableY + 80), withAttributes: thAttrs)
                NSString(string: "Beschreibung").draw(at: NSPoint(x: 150, y: tableY + 80), withAttributes: thAttrs)
                NSString(string: "Betrag").draw(at: NSPoint(x: 470, y: tableY + 80), withAttributes: thAttrs)

                let rowAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                    .foregroundColor: NSColor(white: 0.22, alpha: 1.0)
                ]
                for rowIdx in 0..<3 {
                    let ry = tableY + CGFloat(44 - rowIdx * 22)
                    NSString(string: "0\(rowIdx + 1)").draw(at: NSPoint(x: 64, y: ry), withAttributes: rowAttrs)
                    NSString(string: "Beispielposition \(rowIdx + 1) (\(documentTypeName ?? "Beleg"))").draw(at: NSPoint(x: 150, y: ry), withAttributes: rowAttrs)
                    NSString(string: "\((rowIdx + 1) * 42),00 €").draw(at: NSPoint(x: 470, y: ry), withAttributes: rowAttrs)
                }

                if !tagNames.isEmpty {
                    let tagLine = "Tags: " + tagNames.joined(separator: " · ")
                    NSString(string: tagLine).draw(
                        at: NSPoint(x: 52, y: 105),
                        withAttributes: [
                            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                            .foregroundColor: accentColor
                        ]
                    )
                }
            } else {
                let heading = "\(document.displayTitle) — Anlage (Seite \(pageIndex))"
                NSString(string: heading).draw(
                    in: NSRect(x: 52, y: mediaBox.height - 150, width: mediaBox.width - 104, height: 36),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                        .foregroundColor: NSColor(white: 0.14, alpha: 1.0)
                    ]
                )

                let detailText = "Fortsetzung des Beispieldokuments auf Seite \(pageIndex) von \(pageCount).\n\n" +
                    "Diese Folgeseite dient zum Testen der mehrseitigen PDFKit-Ansicht, der Seitenleiste mit Seitenvorschauen, des flüssigen Scrollens sowie der Zoom-Steuerung im schwebenden Glas-Panel."
                let paragraphStyle = NSMutableParagraphStyle()
                paragraphStyle.lineSpacing = 6
                NSString(string: detailText).draw(
                    in: NSRect(x: 52, y: 380, width: mediaBox.width - 104, height: mediaBox.height - 560),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
                        .foregroundColor: NSColor(white: 0.22, alpha: 1.0),
                        .paragraphStyle: paragraphStyle
                    ]
                )
            }

            // Footer
            NSColor(white: 0.90, alpha: 1.0).setFill()
            NSBezierPath(rect: NSRect(x: 52, y: 58, width: mediaBox.width - 104, height: 1)).fill()
            let footer = "Beispieldokument (Demo-Modus) · Seite \(pageIndex) von \(pageCount)"
            NSString(string: footer).draw(
                at: NSPoint(x: 52, y: 38),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
                    .foregroundColor: NSColor(white: 0.50, alpha: 1.0)
                ]
            )

            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }

        ctx.closePDF()
        return pageCount > 10 ? Self.addingOutline(to: data as Data, title: document.displayTitle) : data as Data
    }
}
