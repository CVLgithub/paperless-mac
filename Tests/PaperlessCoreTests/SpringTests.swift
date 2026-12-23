import XCTest
@testable import PaperlessCore

final class SpringTests: XCTestCase {
    private let springs = [Spring.marker, .appear, .shell]

    func testSpringStartsAtRestAndArrives() {
        for spring in springs {
            XCTAssertEqual(spring.progress(at: 0), 0)
            XCTAssertEqual(spring.speed(at: 0), 0)
            XCTAssertEqual(spring.progress(at: spring.settlingTime()), 1, accuracy: 0.001)
            XCTAssertLessThan(spring.settlingTime(), 0.6)
        }
        XCTAssertEqual(Spring.marker.stiffness, 503.5, accuracy: 0.5)
        XCTAssertEqual(Spring.marker.friction, 38.6, accuracy: 0.1)
    }

    func testSpringOnlyPassesItsGoalALittle() {
        for spring in springs {
            let highest = stride(from: 0.0, to: 1.0, by: 0.002).map { spring.progress(at: $0) }.max() ?? 0
            XCTAssertGreaterThanOrEqual(highest, 0.999)
            XCTAssertLessThan(highest, 1.02)
        }
    }

    func testSpeedIsTheSlopeOfTheWay() {
        for spring in springs {
            for start in [0.0, 4, -6] {
                for time in stride(from: 0.02, to: 0.5, by: 0.04) {
                    let step = 1e-5
                    let slope = (spring.progress(at: time + step, speed: start) - spring.progress(at: time - step, speed: start)) / (2 * step)
                    XCTAssertEqual(spring.speed(at: time, speed: start), slope, accuracy: 0.001)
                }
            }
        }
    }

    func testCriticalDampingStaysFinite() {
        let spring = Spring(response: 0.3, damping: 1)
        XCTAssertEqual(spring.progress(at: 0.6), 1, accuracy: 0.001)
        XCTAssertTrue(spring.settlingTime().isFinite)
    }

    func testTurningBackStartsAtTheVisiblePlaceWithTheSameSpeed() {
        let first = SpringRun(from: [0, 100], to: [200, 100], start: 10, spring: .shell)
        let now = 10.09
        let visible = first.value(at: now)
        let back = SpringRun.next(after: first, visible: visible, to: [0, 100], at: now, spring: .shell)
        XCTAssertEqual(back.value(at: now), visible)
        XCTAssertEqual(back.velocity(at: now)[0], first.velocity(at: now)[0], accuracy: 0.001)
        // It first runs on a little, then comes back.
        XCTAssertLessThan(back.speed, 0)
        XCTAssertGreaterThan(back.value(at: now + 0.02)[0], visible[0])
        XCTAssertEqual(back.value(at: now + back.duration)[0], 0, accuracy: 0.3)
    }

    func testNewGoalKeepsOnlyTheSpeedTowardsIt() {
        let first = SpringRun(from: [0, 0], to: [100, 0], start: 0, spring: .marker)
        let visible = first.value(at: 0.05)
        let sideways = SpringRun.next(after: first, visible: visible, to: [visible[0], 80], at: 0.05, spring: .marker)
        XCTAssertEqual(sideways.speed, 0, accuracy: 0.0001)
        let onwards = SpringRun.next(after: first, visible: visible, to: [200, 0], at: 0.05, spring: .marker)
        XCTAssertGreaterThan(onwards.speed, 0)
    }

    func testRestAndJumpsGiveNoWildSpeed() {
        let done = SpringRun(from: [0], to: [100], start: 0, spring: .marker)
        XCTAssertEqual(SpringRun.next(after: done, visible: [100], to: [0], at: 5, spring: .marker).speed, 0)
        let near = SpringRun.next(after: done, visible: done.value(at: 0.05), to: [done.value(at: 0.05)[0] + 0.01], at: 0.05, spring: .marker)
        XCTAssertEqual(near.speed, SpringRun.topSpeed)
        XCTAssertEqual(SpringRun.next(after: done, visible: [5], to: [5], at: 0.05, spring: .marker).speed, 0)
        XCTAssertEqual(SpringRun.next(after: done, visible: [5, 5], to: [6, 6], at: 0.05, spring: .marker).speed, 0)
    }

    func testScalingKeepsTheCentreInPlace() {
        let size = CGSize(width: 200, height: 40)
        for anchor in [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 0)] {
            let pose = SpringPose.centered(scale: 0.9, size: size, anchor: anchor)
            let center = Double(size.width) * (0.5 - Double(anchor.x))
            XCTAssertEqual(center * pose.scale + pose.x, center, accuracy: 0.0001)
        }
        XCTAssertEqual(SpringPose.centered(scale: 1, x: 3, y: 4, size: size, anchor: .zero), SpringPose(x: 3, y: 4))
    }

    func testDocumentStartsExactlyOnItsCard() {
        let card = CGRect(x: 300, y: 120, width: 190, height: 250), page = CGRect(x: 270, y: 60, width: 800, height: 600)
        let pose = SpringPose.covering(card, from: page, anchor: .zero)
        XCTAssertEqual(Double(page.minX) + pose.x, 300, accuracy: 0.0001)
        XCTAssertEqual(Double(page.width) * pose.scale, 190, accuracy: 0.0001)
        XCTAssertEqual(Double(page.midY) + pose.y - Double(page.height) / 2 * (1 - pose.scale), Double(card.midY), accuracy: 0.0001)
        XCTAssertEqual(SpringPose.covering(.zero, from: page, anchor: .zero), .atRest)
    }

    func testPressingNeverMovesMoreThanFourPoints() {
        XCTAssertEqual(SpringPose.pressedScale(width: 28), 0.96)
        XCTAssertEqual(SpringPose.pressedScale(width: 100), 0.96)
        XCTAssertEqual(SpringPose.pressedScale(width: 400), 0.99)
        XCTAssertEqual(SpringPose.pressedScale(width: 0), 1)
    }

    func testPresenceCanBeTurnedAroundAtAnyTime() {
        var presence = Presence(isShown: false)
        XCTAssertFalse(presence.setShown(false, animated: true))
        XCTAssertTrue(presence.setShown(true, animated: true))
        XCTAssertEqual(presence.stage, .appearing)
        XCTAssertTrue(presence.takesClicks)
        let appearing = presence.turn
        XCTAssertTrue(presence.setShown(false, animated: true))
        XCTAssertFalse(presence.takesClicks)
        // The end of the first movement says nothing any more.
        XCTAssertFalse(presence.finish(turn: appearing))
        XCTAssertEqual(presence.stage, .disappearing)
        let leaving = presence.turn
        XCTAssertTrue(presence.setShown(true, animated: true))
        XCTAssertFalse(presence.finish(turn: leaving))
        XCTAssertFalse(presence.finish(turn: presence.turn))
        XCTAssertEqual(presence.stage, .shown)
        XCTAssertTrue(presence.setShown(false, animated: true))
        XCTAssertTrue(presence.finish(turn: presence.turn))
        XCTAssertEqual(presence.stage, .hidden)
        XCTAssertFalse(presence.finish(turn: presence.turn))
    }

    func testPresenceWithoutMovement() {
        var presence = Presence(isShown: true)
        XCTAssertTrue(presence.setShown(false, animated: false))
        XCTAssertEqual(presence.stage, .hidden)
        XCTAssertTrue(presence.setShown(true, animated: false))
        XCTAssertEqual(presence.stage, .shown)
    }
}
