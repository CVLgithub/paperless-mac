import CoreGraphics
import Foundation

/// The lines of an icon on a square of 16 units, y pointing down, written like the path of an SVG:
///
/// - `M x y`, `L x y`, `H x`, `V y`, `C x1 y1 x2 y2 x y`, `Z` as there, always absolute
/// - `R r` rounds the corners between straight lines that follow
/// - `O x y r` is a circle, `A x y r from to` an arc, clockwise and in degrees from the right
///
/// `path(size:scale:lineWidth:)` moves upright and level lines onto the pixels of the display. Without
/// it a line of one point lies between two pixels on a display without Retina and looks grey and wide.
public struct IconOutline: Equatable {
    struct Node: Equatable {
        var point: CGPoint
        /// Set if a curve leads here.
        var controls: [CGPoint]
        var cornerRadius: CGFloat
    }

    enum Shape: Equatable {
        case line([Node], isClosed: Bool)
        case circle(center: CGPoint, radius: CGFloat)
        case arc(center: CGPoint, radius: CGFloat, from: CGFloat, to: CGFloat)
    }

    public static let unitSize: CGFloat = 16

    let shapes: [Shape]

    /// Nothing if the text is not a valid outline.
    public init?(_ text: String) {
        guard let shapes = Parser(text).shapes(), !shapes.isEmpty else { return nil }
        self.shapes = shapes
    }

    /// - Parameters:
    ///   - size: Edge of the finished icon in points; its origin is at the top left.
    ///   - scale: Pixels per point.
    ///   - lineWidth: In points. Decides whether lines belong on a pixel or between two of them.
    public func path(size: CGFloat, scale: CGFloat, lineWidth: CGFloat) -> CGPath {
        let unit = size / Self.unitSize
        let pixels = max(1, (lineWidth * scale).rounded())
        let shift: CGFloat = pixels.truncatingRemainder(dividingBy: 2) == 1 ? 0.5 : 0
        func snap(_ value: CGFloat) -> CGFloat { (floor(value * scale + 0.001) + shift) / scale }

        var x = Alignment(), y = Alignment()
        for shape in shapes {
            switch shape {
            case .line(let nodes, let isClosed):
                for (from, to) in Self.straightLines(nodes, isClosed: isClosed) {
                    let dx = abs(from.x - to.x), dy = abs(from.y - to.y)
                    if dx < 0.01, dy >= 1 { x.add(from.x * unit, to: snap(from.x * unit)) }
                    if dy < 0.01, dx >= 1 { y.add(from.y * unit, to: snap(from.y * unit)) }
                }
            case .circle(let center, let radius) where radius >= 1.5:
                // As wide as high, whatever the rounding does.
                let width = (2 * radius * unit * scale).rounded() / scale
                for (value, axis) in [(center.x, true), (center.y, false)] {
                    let start = (value - radius) * unit
                    if axis {
                        x.add(start, to: snap(start)); x.add(start + 2 * radius * unit, to: snap(start) + width)
                    } else {
                        y.add(start, to: snap(start)); y.add(start + 2 * radius * unit, to: snap(start) + width)
                    }
                }
            case .circle, .arc:
                break
            }
        }

        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: x.moved(point.x * unit), y: y.moved(point.y * unit)) }
        let path = CGMutablePath()
        for shape in shapes {
            switch shape {
            case .line(let nodes, let isClosed):
                Self.add(nodes.map {
                    Node(point: place($0.point), controls: $0.controls.map(place), cornerRadius: $0.cornerRadius * unit)
                }, isClosed: isClosed, to: path)
            case .circle(let center, let radius):
                let start = place(CGPoint(x: center.x - radius, y: center.y - radius))
                let end = place(CGPoint(x: center.x + radius, y: center.y + radius))
                path.addEllipse(in: CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y))
            case .arc(let center, let radius, let from, let to):
                let middle = place(center)
                let start = from * .pi / 180
                path.move(to: CGPoint(x: middle.x + cos(start) * radius * unit, y: middle.y + sin(start) * radius * unit))
                // The y axis points down here, so growing angles run clockwise.
                path.addArc(center: middle, radius: radius * unit, startAngle: start, endAngle: to * .pi / 180, clockwise: false)
            }
        }
        return path
    }

    private static func straightLines(_ nodes: [Node], isClosed: Bool) -> [(CGPoint, CGPoint)] {
        var lines = zip(nodes, nodes.dropFirst()).compactMap { from, to in
            to.controls.isEmpty ? (from.point, to.point) : nil
        }
        if isClosed, let first = nodes.first, let last = nodes.last { lines.append((last.point, first.point)) }
        return lines
    }

    private static func add(_ nodes: [Node], isClosed: Bool, to path: CGMutablePath) {
        guard let first = nodes.first, nodes.count > 1 else { return }
        func isCorner(_ index: Int) -> Bool {
            let next = nodes[(index + 1) % nodes.count]
            return nodes[index].cornerRadius > 0 && nodes[index].controls.isEmpty && next.controls.isEmpty
        }
        let startsRounded = isClosed && isCorner(0)
        if startsRounded, let last = nodes.last {
            path.move(to: CGPoint(x: (last.point.x + first.point.x) / 2, y: (last.point.y + first.point.y) / 2))
        } else {
            path.move(to: first.point)
        }
        for index in (startsRounded ? 0 : 1)..<nodes.count {
            let node = nodes[index]
            if node.controls.count == 2 {
                path.addCurve(to: node.point, control1: node.controls[0], control2: node.controls[1])
            } else if isCorner(index), isClosed || index < nodes.count - 1 {
                let next = nodes[(index + 1) % nodes.count].point
                path.addArc(tangent1End: node.point, tangent2End: next, radius: node.cornerRadius)
            } else {
                path.addLine(to: node.point)
            }
        }
        if isClosed { path.closeSubpath() }
    }

    /// Where values of one axis go: the given ones exactly, those between them in proportion.
    private struct Alignment {
        private var stops: [(from: CGFloat, to: CGFloat)] = []

        mutating func add(_ value: CGFloat, to target: CGFloat) {
            guard !stops.contains(where: { abs($0.from - value) < 0.01 }) else { return }
            let index = stops.firstIndex { $0.from > value } ?? stops.count
            stops.insert((value, target), at: index)
        }

        func moved(_ value: CGFloat) -> CGFloat {
            guard let first = stops.first, let last = stops.last else { return value }
            if value <= first.from { return value + first.to - first.from }
            if value >= last.from { return value + last.to - last.from }
            let index = stops.firstIndex { $0.from >= value } ?? stops.count - 1
            let lower = stops[index - 1], upper = stops[index]
            return lower.to + (value - lower.from) / (upper.from - lower.from) * (upper.to - lower.to)
        }
    }
}

private extension IconOutline {
    /// Reads the text once; an icon is parsed when it is drawn for the first time.
    struct Parser {
        private let tokens: [Substring]
        private let isReadable: Bool

        init(_ text: String) {
            var tokens: [Substring] = []
            for part in text.split(separator: " ") {
                if let first = part.first, first.isLetter {
                    tokens.append(part.prefix(1))
                    if part.count > 1 { tokens.append(part.dropFirst()) }
                } else {
                    tokens.append(part)
                }
            }
            self.tokens = tokens
            isReadable = tokens.allSatisfy { $0.first?.isLetter == true || Double($0) != nil }
        }

        func shapes() -> [Shape]? {
            guard isReadable else { return nil }
            var shapes: [Shape] = []
            var nodes: [Node] = []
            var radius: CGFloat = 0
            var index = 0

            func finishLine(isClosed: Bool) {
                if nodes.count > 1 { shapes.append(.line(nodes, isClosed: isClosed)) }
                nodes = []
            }
            while index < tokens.count {
                let command = tokens[index]
                index += 1
                var numbers: [CGFloat] = []
                while index < tokens.count, let number = Double(tokens[index]) {
                    numbers.append(CGFloat(number))
                    index += 1
                }
                func add(_ x: CGFloat, _ y: CGFloat, _ controls: [CGPoint] = []) {
                    nodes.append(Node(point: CGPoint(x: x, y: y), controls: controls, cornerRadius: radius))
                }
                switch (command, numbers.count) {
                case ("M", 2):
                    finishLine(isClosed: false)
                    add(numbers[0], numbers[1])
                case ("L", 2) where !nodes.isEmpty:
                    add(numbers[0], numbers[1])
                case ("H", 1) where !nodes.isEmpty:
                    add(numbers[0], nodes[nodes.count - 1].point.y)
                case ("V", 1) where !nodes.isEmpty:
                    add(nodes[nodes.count - 1].point.x, numbers[0])
                case ("C", 6) where !nodes.isEmpty:
                    add(numbers[4], numbers[5], [
                        CGPoint(x: numbers[0], y: numbers[1]), CGPoint(x: numbers[2], y: numbers[3])
                    ])
                case ("Z", 0) where nodes.count > 1:
                    finishLine(isClosed: true)
                case ("R", 1):
                    radius = numbers[0]
                case ("O", 3):
                    finishLine(isClosed: false)
                    shapes.append(.circle(center: CGPoint(x: numbers[0], y: numbers[1]), radius: numbers[2]))
                case ("A", 5):
                    finishLine(isClosed: false)
                    shapes.append(.arc(
                        center: CGPoint(x: numbers[0], y: numbers[1]), radius: numbers[2], from: numbers[3], to: numbers[4]
                    ))
                default:
                    return nil
                }
            }
            finishLine(isClosed: false)
            return shapes
        }
    }
}
