import CoreGraphics
import Foundation

/// A line of the table of contents of a PDF with everything below it. Saving puts the pages into a new
/// file, and the contents have to follow them there.
public struct OutlineBranch: Equatable {
    public enum Target: Equatable {
        /// A chapter that only holds others together.
        case nothing
        /// Page from 0, the place on it in its own points, and the zoom. The numbers stay as the file has them.
        case page(Int, point: CGPoint, zoom: CGFloat)
        case web(URL)
    }

    public let title: String?
    public let isOpen: Bool
    public let target: Target
    public let children: [OutlineBranch]

    public init(title: String?, isOpen: Bool, target: Target, children: [OutlineBranch]) {
        self.title = title
        self.isOpen = isOpen
        self.target = target
        self.children = children
    }

    /// All lines of a file, within the limits that also hold for showing them.
    /// - Parameter branch: Makes a line out of a node and what is below it.
    public static func read<Node>(
        _ nodes: [Node], limit: Int = OutlineRows.limit,
        children: (Node) -> [Node], branch: (Node, _ children: [OutlineBranch]) -> OutlineBranch
    ) -> [OutlineBranch] {
        var visited = 0
        func read(_ nodes: [Node], level: Int) -> [OutlineBranch] {
            var found: [OutlineBranch] = []
            for node in nodes {
                guard visited < limit else { break }
                visited += 1
                found.append(branch(node, level < OutlineRows.deepestLevel ? read(children(node), level: level + 1) : []))
            }
            return found
        }
        return read(nodes, level: 0)
    }

    /// The lines for a file that has other pages, in their former order. Without its page a line goes, and
    /// those below it take its place. A chapter that leads nowhere stays as long as something is below it.
    /// - Parameter places: Where each former page is now, both from 0. Pages that are gone are not in it.
    public static func placed(_ branches: [OutlineBranch], at places: [Int: Int]) -> [OutlineBranch] {
        branches.flatMap { branch -> [OutlineBranch] in
            let below = placed(branch.children, at: places)
            let target: Target
            switch branch.target {
            case .page(let page, let point, let zoom):
                guard let place = places[page] else { return below }
                target = .page(place, point: point, zoom: zoom)
            case .nothing:
                guard !below.isEmpty else { return [] }
                target = .nothing
            case .web:
                target = branch.target
            }
            return [OutlineBranch(title: branch.title, isOpen: branch.isOpen, target: target, children: below)]
        }
    }
}
