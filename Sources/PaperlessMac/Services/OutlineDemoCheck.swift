import PDFKit
import PaperlessCore

/// Saving in the PDF editor puts the pages into a new file. The table of contents and the title have to
/// come along. Only for the check in the demo; it changes nothing.
enum OutlineDemoCheck {
    /// Turns a page, deletes the one of a chapter, puts the first one at the end and writes that as one file
    /// and as two parts.
    /// - Parameter completion: Gets what is wrong.
    static func run(_ document: PaperlessDocument, state: AppState, completion: @escaping ([String]) -> Void) {
        let data = DemoPDFGenerator.shared.pdfData(
            for: document, correspondentName: state.correspondentName(for: document.correspondent),
            documentTypeName: state.documentTypeName(for: document.documentType),
            tagNames: state.tagNames(for: document.tags ?? [])
        )
        let pageCount = DemoPDFGenerator.pageCount(of: document)
        var order = PageArrangement(rotations: Array(repeating: 0, count: pageCount))
        order.rotate([4], by: 90)
        _ = order.delete([6])
        order.move(indices: [0], toDestination: order.pages.count)
        var parts = order
        parts.toggleSplit(after: 4)

        var failures: [String] = []
        func check(_ name: String, _ found: [[String]], _ expected: [[String]]) {
            if found != expected { failures.append("\(name) \(found)") }
        }
        let worker = PDFPageWorker(source: .data(data), pageCount: pageCount)
        worker.makeData(for: PDFEditorSnapshot(arrangement: order)) { files in
            let saved = files?.first.flatMap { PDFDocument(data: $0) }
            check("contents follow their pages", [lines(saved?.outlineBranches() ?? [])], [[
                "0 Überblick 10 842", "0 Einzelheiten 1 842 +", "1 Beispiele 2 730", "1 Tabellen 4 730",
                "0 Erste Anlage 6 730", "0 Zweite Anlage 8 730"
            ]])
            let title = saved?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
            check("title of the file", [[title ?? "–"]], [[document.displayTitle]])
            worker.makeData(for: PDFEditorSnapshot(arrangement: parts)) { files in
                check("contents of the parts", (files ?? []).map { lines(PDFDocument(data: $0)?.outlineBranches() ?? []) }, [
                    ["0 Einzelheiten 1 842 +", "1 Beispiele 2 730", "1 Tabellen 4 730"],
                    ["0 Überblick 5 842", "0 Erste Anlage 1 730", "0 Zweite Anlage 3 730"]
                ])
                // It gives up what is not written yet when nobody holds it.
                withExtendedLifetime(worker) { completion(failures) }
            }
        }
    }

    /// Level, title, page and height of every line, with a plus behind those that are open.
    private static func lines(_ branches: [OutlineBranch], level: Int = 0) -> [String] {
        branches.flatMap { branch -> [String] in
            var place = "–"
            if case .page(let page, let point, _) = branch.target {
                place = "\(page + 1) \(abs(point.y) < 10_000 ? String(Int(point.y.rounded())) : "top")"
            }
            let open = branch.isOpen && !branch.children.isEmpty ? " +" : ""
            return ["\(level) \(branch.title ?? "–") \(place)\(open)"] + lines(branch.children, level: level + 1)
        }
    }
}
