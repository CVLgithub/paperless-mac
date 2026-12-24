import XCTest
@testable import PaperlessCore

final class CalendarGestureTests: XCTestCase {
    private var swipe = PageSwipe()
    private var time = 0.0

    override func setUp() {
        super.setUp()
        swipe = PageSwipe()
        time = 100
    }

    private func step(_ phase: PageSwipe.Phase, _ x: Double = 0, _ y: Double = 0, after: Double = 0.016) -> PageSwipe.Step {
        time += after
        return swipe.step(phase, x: x, y: y, at: time, width: 900)
    }

    /// Moves by the same way again and again and lets go.
    private func finish(_ x: Double, _ y: Double = 0, times: Int, pause: Double = 0.01) -> PageSwipe.Step {
        _ = step(.began)
        for _ in 0..<times { _ = step(.moved, x, y) }
        return step(.ended, after: pause)
    }

    // MARK: - Turning pages

    func testFingersToTheLeftShowTheNextPage() {
        XCTAssertEqual(finish(-20, times: 12), .turn(1))
        XCTAssertEqual(finish(20, times: 12), .turn(-1))
    }

    func testPageFollowsTheFingers() {
        XCTAssertEqual(step(.resting), .wait)
        XCTAssertEqual(step(.began, -3), .wait, "Ein paar Punkte sagen noch nichts.")
        XCTAssertEqual(step(.moved, -4, 1), .drag(-7))
        XCTAssertEqual(step(.moved, -10, 30), .drag(-17), "Die Richtung steht bis zum Ende fest.")
        XCTAssertEqual(step(.moved, 20), .drag(3))
    }

    func testScrollingNeverTurnsThePage() {
        XCTAssertEqual(step(.began, 1, -3), .wait)
        XCTAssertEqual(step(.moved, 1, -9), .scroll)
        XCTAssertEqual(step(.moved, -300, 0), .scroll)
        XCTAssertEqual(step(.ended), .scroll)
        XCTAssertEqual(step(.coasting, 0, -20), .scroll)
        // Diagonal is scrolling, too.
        XCTAssertEqual(finish(-10, 9, times: 40), .scroll)
    }

    func testAShortWayGoesBack() {
        XCTAssertEqual(finish(-4, times: 20, pause: 0.3), .settle)
        XCTAssertEqual(finish(-6, times: 3), .settle, "Zu kurz, auch wenn es schnell war.")
    }

    func testAFlickNeedsLessWay() {
        XCTAssertEqual(finish(-15, times: 5), .turn(1), "75 Punkte in 0,09 Sekunden.")
        XCTAssertEqual(finish(-15, times: 5, pause: 0.5), .settle, "Die Finger lagen vor dem Loslassen still.")
    }

    func testMovingBackIsAChangeOfMind() {
        _ = step(.began)
        for _ in 0..<15 { _ = step(.moved, -20) }
        for _ in 0..<8 { _ = step(.moved, 25) }
        XCTAssertEqual(step(.ended), .settle)
    }

    func testCancelledGestureGoesBack() {
        _ = step(.began)
        for _ in 0..<15 { _ = step(.moved, -20) }
        XCTAssertEqual(step(.cancelled), .settle)
    }

    func testOneGestureTurnsOnePage() {
        XCTAssertEqual(finish(-30, times: 20), .turn(1))
        XCTAssertEqual(step(.coasting, -40), .ignore)
        XCTAssertEqual(step(.coasting, -20), .ignore)
        XCTAssertEqual(finish(-30, times: 20), .turn(1))
        // The next gesture may scroll again.
        XCTAssertEqual(finish(0, -30, times: 20), .scroll)
        XCTAssertEqual(step(.coasting, 0, -20), .scroll)
    }

    func testFingersThatOnlyRestAreHandedOn() {
        XCTAssertEqual(step(.resting), .wait)
        XCTAssertEqual(step(.cancelled), .scroll, "Die Scrollansicht erfährt auch vom Ende.")
    }

    func testMouseWheelScrolls() {
        XCTAssertEqual(step(.wheel, -50), .scroll)
        XCTAssertEqual(step(.wheel, 0, -10), .scroll)
    }

    func testNarrowPageTurnsEarlier() {
        func turn(width: Double) -> PageSwipe.Step {
            var swipe = PageSwipe()
            _ = swipe.step(.began, x: 0, y: 0, at: 0, width: width)
            _ = swipe.step(.moved, x: -100, y: 0, at: 1, width: width)
            return swipe.step(.ended, x: 0, y: 0, at: 2, width: width)
        }
        XCTAssertEqual(turn(width: 450), .turn(1))
        XCTAssertEqual(turn(width: 1600), .settle)
    }

    func testPageGoesOnWithTheSpeedOfTheFingers() {
        XCTAssertEqual(finish(-16, times: 20, pause: 0.016), .turn(1))
        XCTAssertEqual(swipe.speed, -16 / 0.016, accuracy: 200)
        XCTAssertEqual(finish(20, times: 12, pause: 0.5), .turn(-1))
        XCTAssertEqual(swipe.speed, 0, accuracy: 0.001, "Die Finger lagen vor dem Loslassen still.")
        _ = step(.began)
        XCTAssertEqual(swipe.speed, 0)
    }

    // MARK: - Week and month

    func testFingersApartOpenTheWeek() {
        var pinch = PinchSwitch()
        XCTAssertEqual(pinch.step(.began, by: 0, in: .month), .follow(scale: 1))
        guard case .follow(let scale) = pinch.step(.moved, by: 0.1, in: .month) else { return XCTFail("folgt nicht") }
        XCTAssertEqual(scale, 1.025, accuracy: 0.0001)
        XCTAssertEqual(pinch.step(.moved, by: 0.15, in: .month), .change(.week))
        // Only once, although the fingers go on or back.
        XCTAssertEqual(pinch.step(.moved, by: 0.5, in: .week), .ignore)
        XCTAssertEqual(pinch.step(.moved, by: -0.9, in: .week), .ignore)
        XCTAssertEqual(pinch.step(.ended, by: 0, in: .week), .ignore)
    }

    func testFingersTogetherShowTheMonth() {
        var pinch = PinchSwitch()
        _ = pinch.step(.began, by: 0, in: .week)
        XCTAssertEqual(pinch.step(.moved, by: -0.25, in: .week), .change(.month))
        _ = pinch.step(.ended, by: 0, in: .month)
        XCTAssertEqual(pinch.step(.moved, by: 1, in: .month), .ignore, "Ohne Anfang ist es keine neue Geste.")
        XCTAssertEqual(pinch.step(.began, by: 0.3, in: .month), .change(.week))
    }

    func testNothingLiesBeyondWeekAndMonth() {
        var pinch = PinchSwitch()
        XCTAssertEqual(pinch.step(.began, by: 2, in: .week), .follow(scale: 1))
        XCTAssertEqual(pinch.step(.ended, by: 0, in: .week), .settle)
        XCTAssertEqual(pinch.step(.began, by: -0.7, in: .month), .follow(scale: 1))
        XCTAssertEqual(pinch.step(.cancelled, by: 0, in: .month), .settle)
    }
}
