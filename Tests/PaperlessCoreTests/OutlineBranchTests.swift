import CoreGraphics
import Foundation
import XCTest
@testable import PaperlessCore

final class OutlineBranchTests: XCTestCase {
    private let far = CGFloat.greatestFiniteMagnitude

    private func line(
        _ title: String, _ page: Int?, y: CGFloat = 700, isOpen: Bool = false, _ children: [OutlineBranch] = []
    ) -> OutlineBranch {
        OutlineBranch(
            title: title, isOpen: isOpen, target: page.map { .page($0, point: CGPoint(x: 0, y: y), zoom: 0) } ?? .nothing,
            children: children
        )
    }

    /// Where the pages are after the editor has put them in this order.
    private func places(_ order: [Int]) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
    }

    func testNothingChangesWithTheSamePages() {
        let outline = [
            line("Grundlagen", 0, y: 512.5, isOpen: true, [line("Begriffe", 1), line("Beispiele", 1, y: 80)]),
            line("Anhang", 2)
        ]
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([0, 1, 2])), outline)
    }

    func testLinesFollowTheirPages() {
        let outline = [line("Eins", 0), line("Zwei", 1, y: 300, isOpen: true, [line("Zwei A", 2)])]
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([2, 1, 0])), [
            line("Eins", 2), line("Zwei", 1, y: 300, isOpen: true, [line("Zwei A", 0)])
        ])
    }

    func testPagesPutBeforeMoveAllLines() {
        let outline = [line("Eins", 0, [line("Eins A", 1)])]
        XCTAssertEqual(OutlineBranch.placed(outline, at: [0: 10, 1: 11]), [line("Eins", 10, [line("Eins A", 11)])])
    }

    func testLinesBelowADeletedPageTakeItsPlace() {
        let outline = [
            line("Eins", 0),
            line("Zwei", 1, [line("Zwei A", 2, [line("Zwei A 1", 3)]), line("Zwei B", 1), line("Zwei C", 4)]),
            line("Drei", 5)
        ]
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([0, 2, 3, 4, 5])), [
            line("Eins", 0), line("Zwei A", 1, [line("Zwei A 1", 2)]), line("Zwei C", 3), line("Drei", 4)
        ])
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([3])), [line("Zwei A 1", 0)])
        XCTAssertEqual(OutlineBranch.placed(outline, at: [:]), [])
    }

    func testChapterWithoutAPageStaysWithItsSections() {
        let outline = [line("Teil I", nil, isOpen: true, [line("Eins", 0), line("Zwei", 1)]), line("Teil II", nil, [line("Drei", 2)])]
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([1])), [line("Teil I", nil, isOpen: true, [line("Zwei", 0)])])
        XCTAssertEqual(OutlineBranch.placed([line("Teil I", nil, [line("Abschnitt", nil)])], at: places([0, 1])), [])
    }

    func testEveryPartKeepsTheLinesOfItsPages() {
        let outline = [line("Teil", nil, [line("Eins", 0, [line("Eins A", 2)]), line("Zwei", 3)])]
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([0, 1])), [line("Teil", nil, [line("Eins", 0)])])
        XCTAssertEqual(OutlineBranch.placed(outline, at: places([2, 3])), [line("Teil", nil, [line("Eins A", 0), line("Zwei", 1)])])
    }

    func testWebAddressesAndUnusualNumbersStay() throws {
        let web = OutlineBranch(
            title: "Quelle", isOpen: false, target: .web(try XCTUnwrap(URL(string: "https://a.example/skript"))), children: []
        )
        let open = OutlineBranch(title: nil, isOpen: true, target: .page(1, point: CGPoint(x: far, y: far), zoom: far), children: [web])
        XCTAssertEqual(OutlineBranch.placed([open], at: [1: 0]), [
            OutlineBranch(title: nil, isOpen: true, target: .page(0, point: CGPoint(x: far, y: far), zoom: far), children: [web])
        ])
        XCTAssertEqual(OutlineBranch.placed([open], at: [:]), [web])
    }

    // MARK: - Broken files

    private final class Node {
        var children: [Node] = []
    }

    private func count(_ branches: [OutlineBranch]) -> Int { branches.reduce(0) { $0 + 1 + count($1.children) } }
    private func depth(_ branches: [OutlineBranch]) -> Int { branches.map { 1 + depth($0.children) }.max() ?? 0 }

    private func read(_ nodes: [Node]) -> [OutlineBranch] {
        OutlineBranch.read(nodes, children: { $0.children }, branch: { self.line("Kapitel", 0, $1) })
    }

    func testContentsThatLeadBackToThemselvesEnd() {
        let loop = Node()
        loop.children = [loop]
        XCTAssertEqual(depth(read([loop])), OutlineRows.deepestLevel + 1)
        loop.children = [loop, loop]
        XCTAssertEqual(count(read([loop])), OutlineRows.limit)
        XCTAssertEqual(count(read((0..<(OutlineRows.limit + 50)).map { _ in Node() })), OutlineRows.limit)
        loop.children = []
    }
}
