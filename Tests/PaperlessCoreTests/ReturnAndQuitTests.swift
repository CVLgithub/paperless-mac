import Foundation
import XCTest
@testable import PaperlessCore

final class ReturnAndQuitTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    // MARK: - Loading again after an absence (D21)

    func testLoadsOnceAfterALongerAbsence() {
        var plan = ReturnRefreshPlan()
        XCTAssertFalse(plan.returned(at: at(0), hasUnsavedInput: false), "Der Start der App ist keine Rückkehr.")
        plan.left(at: at(1))
        XCTAssertFalse(plan.returned(at: at(5.9), hasUnsavedInput: false))
        plan.left(at: at(6))
        XCTAssertTrue(plan.returned(at: at(11), hasUnsavedInput: false))
        XCTAssertFalse(plan.returned(at: at(11), hasUnsavedInput: false), "Aufwachen und Rückkehr sind eine Rückkehr.")
        XCTAssertNil(plan.finished(hasAnswer: true))
        XCTAssertFalse(plan.returned(at: at(60), hasUnsavedInput: false))
    }

    func testSleepWhileTheAppIsAwayStartsNoNewAbsence() {
        var plan = ReturnRefreshPlan()
        plan.left(at: at(0))
        plan.left(at: at(4))
        XCTAssertTrue(plan.returned(at: at(6), hasUnsavedInput: false))
    }

    func testUnsavedInputPostponesItToTheNextReturn() {
        var plan = ReturnRefreshPlan()
        plan.left(at: at(0))
        XCTAssertFalse(plan.returned(at: at(600), hasUnsavedInput: true))
        plan.left(at: at(601))
        XCTAssertTrue(plan.returned(at: at(602), hasUnsavedInput: false), "Auch nach kurzer Zeit, es steht noch aus.")
    }

    func testMissingNetworkIsTriedOnceMore() {
        var plan = ReturnRefreshPlan()
        plan.left(at: at(0))
        XCTAssertTrue(plan.returned(at: at(10), hasUnsavedInput: false))
        XCTAssertEqual(plan.finished(hasAnswer: false), ReturnRefreshPlan.retryPause)
        XCTAssertTrue(plan.retry(at: at(10.4), hasUnsavedInput: false))
        XCTAssertNil(plan.finished(hasAnswer: false), "Kein dritter Versuch.")

        XCTAssertFalse(plan.returned(at: at(11), hasUnsavedInput: false), "Der Mindestabstand gilt.")
        XCTAssertTrue(plan.returned(at: at(12), hasUnsavedInput: false), "Es steht noch aus.")
        XCTAssertEqual(plan.finished(hasAnswer: false), ReturnRefreshPlan.retryPause)
    }

    func testRetryDoesNothingOnceSomethingWasLoadedOrIsBeingEdited() {
        var plan = ReturnRefreshPlan()
        plan.left(at: at(0))
        XCTAssertTrue(plan.returned(at: at(10), hasUnsavedInput: false))
        XCTAssertNotNil(plan.finished(hasAnswer: false))
        XCTAssertFalse(plan.retry(at: at(10.4), hasUnsavedInput: true))
        XCTAssertTrue(plan.returned(at: at(12), hasUnsavedInput: false))
        XCTAssertFalse(plan.retry(at: at(12), hasUnsavedInput: false), "Es läuft schon.")
        XCTAssertNil(plan.finished(hasAnswer: true))
        XCTAssertFalse(plan.retry(at: at(12.4), hasUnsavedInput: false))
    }

    func testClockSetBackNeverBlocksForLong() {
        var plan = ReturnRefreshPlan()
        plan.left(at: at(600))
        XCTAssertFalse(plan.returned(at: at(0), hasUnsavedInput: false))
        plan.left(at: at(1))
        XCTAssertTrue(plan.returned(at: at(7), hasUnsavedInput: false))
    }

    // MARK: - Leaving while uploads are running (D23)

    func testAsksOnlyWhileUploadsAreRunning() {
        XCTAssertNil(RunningUploads.question(count: 0))
        XCTAssertEqual(RunningUploads.question(count: 1)?.title, "Ein Upload läuft noch")
        XCTAssertEqual(RunningUploads.question(count: 20)?.title, "20 Uploads laufen noch")
    }
}
