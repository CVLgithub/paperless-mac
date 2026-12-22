import Foundation
import XCTest
@testable import PaperlessCore

final class SharedLoadTests: XCTestCase {
    private var open: [(String) -> Void] = []

    private func request(_ finish: @escaping (String) -> Void) { open.append(finish) }

    override func setUp() {
        super.setUp()
        open = []
    }

    func testEqualRequestsRunOnce() {
        let load = SharedLoad<String>()
        var answers: [String] = []
        load.get(request) { answers.append("Seite \($0)") }
        load.get(request) { answers.append("Zähler \($0)") }
        XCTAssertEqual(open.count, 1)
        open[0]("1")
        XCTAssertEqual(answers.sorted(), ["Seite 1", "Zähler 1"])

        load.get(request) { answers.append($0) }
        XCTAssertEqual(open.count, 2, "Eine beendete Anfrage zählt nicht mehr.")
    }

    func testNobodyGetsAnAnswerFromBeforeAChange() {
        let load = SharedLoad<String>()
        var answers: [String] = []
        load.get(request) { answers.append("früher \($0)") }
        load.invalidate()
        load.get(request) { answers.append("später \($0)") }
        XCTAssertEqual(open.count, 2, "Nach einer Änderung beginnt eine neue Anfrage.")

        open[0]("alt")
        XCTAssertEqual(answers, [])
        XCTAssertEqual(open.count, 2, "Wer schon wartete, teilt sich die neue Anfrage.")
        open[1]("neu")
        XCTAssertEqual(answers.sorted(), ["früher neu", "später neu"])
    }

    func testOldAnswerAfterTheNewOneAsksAgain() {
        let load = SharedLoad<String>()
        var answers: [String] = []
        load.get(request) { answers.append("früher \($0)") }
        load.invalidate()
        load.get(request) { answers.append("später \($0)") }
        open[1]("neu")
        XCTAssertEqual(answers, ["später neu"])
        open[0]("alt")
        XCTAssertEqual(open.count, 3)
        open[2]("noch neuer")
        XCTAssertEqual(answers, ["später neu", "früher noch neuer"])
    }

    func testFailureReachesEverybodyAndDoesNotBlock() {
        let load = SharedLoad<Result<Int, PaperlessAPIError>>()
        var finish: [(Result<Int, PaperlessAPIError>) -> Void] = []
        var failures = 0, successes = 0
        for _ in 0..<2 {
            load.get({ finish.append($0) }, completion: { if case .failure = $0 { failures += 1 } })
        }
        finish[0](.failure(.cancelled))
        XCTAssertEqual(failures, 2)
        load.get({ finish.append($0) }, completion: { if case .success = $0 { successes += 1 } })
        finish[1](.success(1))
        XCTAssertEqual(successes, 1)
    }

    func testWaitingForAnAnswerFromWithinAnAnswer() {
        let load = SharedLoad<String>()
        var inner: String?
        load.get(request) { _ in load.get(self.request) { inner = $0 } }
        open[0]("1")
        XCTAssertEqual(open.count, 2)
        open[1]("2")
        XCTAssertEqual(inner, "2")
    }
}

final class KeyedRowPlanTests: XCTestCase {
    private struct Row: Equatable {
        let id: Int
        var text = ""
    }

    private func plan(_ old: [Row], _ new: [Row]) -> KeyedRowPlan { KeyedRowPlan(from: old, to: new) { $0.id } }

    func testOnlyTheChangedRowIsBuilt() {
        let old = [Row(id: 1), Row(id: 2), Row(id: 3)]
        let result = plan(old, [Row(id: 1), Row(id: 2, text: "neu"), Row(id: 3)])
        XCTAssertEqual(result.sources, [.kept(0), .built(replacing: 1), .kept(2)])
        XCTAssertEqual(result.removed, [1])
    }

    func testRemovedAddedAndMovedRows() {
        let old = [Row(id: 1), Row(id: 2), Row(id: 3)]
        let result = plan(old, [Row(id: 3), Row(id: 4), Row(id: 1)])
        XCTAssertEqual(result.sources, [.kept(2), .built(replacing: nil), .kept(0)])
        XCTAssertEqual(result.removed, [1])
        XCTAssertEqual(plan(old, old).removed, [])
        XCTAssertEqual(plan(old, []).removed, [0, 1, 2])
    }

    func testRowsWithTheSameKeyKeepTheirOrder() {
        let old = [Row(id: 1, text: "a"), Row(id: 1, text: "b")]
        XCTAssertEqual(plan(old, old).sources, [.kept(0), .kept(1)])
        XCTAssertEqual(plan(old, [old[0]]).sources, [.kept(0)])
        XCTAssertEqual(plan(old, [old[0]]).removed, [1])
    }
}
