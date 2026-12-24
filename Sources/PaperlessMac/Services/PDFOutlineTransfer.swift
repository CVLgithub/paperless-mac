import PDFKit
import PaperlessCore

/// A new file made of copied pages has none of what belongs to the document itself.
extension PDFDocument {
    /// The table of contents with all it knows, to go along with the pages.
    func outlineBranches() -> [OutlineBranch] {
        guard !isLocked, let root = outlineRoot else { return [] }
        return OutlineBranch.read(root.children, children: { $0.children }, branch: { node, below in
            OutlineBranch(title: node.label, isOpen: node.isOpen, target: self.target(of: node), children: below)
        })
    }

    /// The pages have to be in their place already.
    func setOutline(_ branches: [OutlineBranch]) {
        guard !branches.isEmpty else { return }
        let root = PDFOutline()
        add(branches, to: root)
        outlineRoot = root
    }

    /// Title, author and the like. Which program wrote the file and when is left to the new one.
    func takeDetails(of source: PDFDocument) {
        guard var details = source.documentAttributes else { return }
        details[PDFDocumentAttribute.producerAttribute] = nil
        details[PDFDocumentAttribute.modificationDateAttribute] = nil
        if !details.isEmpty { documentAttributes = details }
    }

    private func target(of node: PDFOutline) -> OutlineBranch.Target {
        if let target = node.destination ?? (node.action as? PDFActionGoTo)?.destination, let page = target.page {
            let index = self.index(for: page)
            if index != NSNotFound { return .page(index, point: target.point, zoom: target.zoom) }
        }
        return (node.action as? PDFActionURL)?.url.map { .web($0) } ?? .nothing
    }

    private func add(_ branches: [OutlineBranch], to parent: PDFOutline) {
        for branch in branches {
            let node = PDFOutline()
            node.label = branch.title
            switch branch.target {
            case .page(let index, let point, let zoom):
                if let page = page(at: index) {
                    let target = PDFDestination(page: page, at: point)
                    target.zoom = zoom
                    node.destination = target
                }
            case .web(let url): node.action = PDFActionURL(url: url)
            case .nothing: break
            }
            add(branch.children, to: node)
            node.isOpen = branch.isOpen
            parent.insertChild(node, at: parent.numberOfChildren)
        }
    }
}
