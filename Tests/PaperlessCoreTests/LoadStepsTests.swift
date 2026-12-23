import Foundation
import XCTest
@testable import PaperlessCore

/// What is on screen comes first. Nothing may stay out because of it.
final class LoadStepsTests: XCTestCase {
    private var begun: [String] = []
    private var answers: [String: () -> Void] = [:]
    /// What waits for its time to come.
    private var delayed: [() -> Void] = []

    private func load(_ name: String) -> LoadSteps.Load {
        { answered in
            self.begun.append(name)
            self.answers[name] = answered
        }
    }

    private func steps(_ steps: [[LoadSteps.Load]]) -> LoadSteps {
        LoadSteps(steps, patience: 3) { delay, work in
            XCTAssertEqual(delay, 3)
            self.delayed.append(work)
        }
    }

    func testNextStepWaitsForEveryAnswer() {
        let loading = steps([[load("Liste"), load("Dokument")], [load("Tags"), load("Zahlen")], [load("Versionen")]])
        XCTAssertTrue(loading.isHoldingBack)
        loading.start()
        XCTAssertEqual(begun, ["Liste", "Dokument"])
        answers["Liste"]?()
        XCTAssertEqual(begun, ["Liste", "Dokument"])
        answers["Dokument"]?()
        XCTAssertEqual(begun, ["Liste", "Dokument", "Tags", "Zahlen"])
        XCTAssertTrue(loading.isHoldingBack)
        answers["Zahlen"]?()
        answers["Tags"]?()
        XCTAssertEqual(begun.last, "Versionen")
        XCTAssertFalse(loading.isHoldingBack)
    }

    func testAnAnswerCountsOnce() {
        let loading = steps([[load("Liste"), load("Dokument")], [load("Tags")]])
        loading.start()
        answers["Liste"]?()
        answers["Liste"]?()
        XCTAssertEqual(begun, ["Liste", "Dokument"])
        answers["Dokument"]?()
        answers["Dokument"]?()
        XCTAssertEqual(begun, ["Liste", "Dokument", "Tags"])
    }

    func testPatienceEndsWithoutAnAnswer() {
        let loading = steps([[load("Liste")], [load("Tags")], [load("Versionen")]])
        loading.start()
        delayed.removeFirst()()
        XCTAssertEqual(begun, ["Liste", "Tags"])
        // The late answer of the first step does not count for the second.
        answers["Liste"]?()
        XCTAssertEqual(begun, ["Liste", "Tags"])
        delayed.removeFirst()()
        XCTAssertEqual(begun, ["Liste", "Tags", "Versionen"])
        XCTAssertTrue(delayed.isEmpty, "Nach dem letzten Schritt wartet nichts mehr.")
    }

    func testNothingBeginsTwiceWhenTheTimeComesLater() {
        let loading = steps([[load("Liste")], [load("Tags")]])
        loading.start()
        answers["Liste"]?()
        delayed.forEach { $0() }
        loading.start()
        XCTAssertEqual(begun, ["Liste", "Tags"])
    }

    func testAnswersAtOnceAndEmptySteps() {
        let atOnce: LoadSteps.Load = { answered in
            self.begun.append("Cache")
            answered()
        }
        let loading = steps([[], [atOnce], [], [load("Tags")]])
        loading.start()
        XCTAssertEqual(begun, ["Cache", "Tags"])
        XCTAssertFalse(loading.isHoldingBack)
        steps([]).start()
    }

    func testDroppedLoadingBeginsNothingMore() {
        var loading: LoadSteps? = steps([[load("PDF")], [load("Vorschläge")]])
        loading?.start()
        loading = nil
        answers["PDF"]?()
        delayed.forEach { $0() }
        XCTAssertEqual(begun, ["PDF"])
    }
}
