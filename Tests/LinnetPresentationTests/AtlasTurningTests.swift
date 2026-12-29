import XCTest
@testable import LinnetCore

final class AtlasTurningTests: XCTestCase {
    /// However many there are, every card is taken up, turned, looked at and put back, and it is soon over.
    func testTheCardsGoUpTurnAndComeBackTogether() {
        for count in 1...14 {
            let plan = AtlasTurningPlan(count: count)
            XCTAssertLessThan(plan.end, 3_700, "\(count)")
            for i in 0..<count {
                XCTAssertEqual(plan.pose(i, at: 0), .init(up: 0, angle: 0, returning: 0, grown: 0))
                XCTAssertEqual(plan.pose(i, at: plan.done), .init(up: 0, angle: 180, returning: 1, grown: 1))
                XCTAssertLessThan(plan.lifts(i) + AtlasTurningPlan.lift * 0.9, plan.turns(i) + plan.turn, "up before its face shows")
                XCTAssertGreaterThanOrEqual(plan.go - plan.turns(i) - plan.turn, 599, "long enough to see it")
                let words = plan.pose(i, at: plan.go - 1); XCTAssertEqual(words.up, 1); XCTAssertEqual(words.angle, 180)
            }
            // They leave within an eighth of a second of each other.
            XCTAssertLessThan(plan.lands(0) - plan.lands(count - 1), 125)
            XCTAssertEqual(plan.veil(0), 0); XCTAssertEqual(plan.veil(plan.go), 1); XCTAssertEqual(plan.veil(plan.end), 0, accuracy: 0.01)
        }
        // The oldest number, last on the page, is turned first and the newest last.
        let three = AtlasTurningPlan(count: 3); XCTAssertLessThan(three.turns(2), three.turns(0))
    }

    func testManyAreTurnedWhereTheyLieInOneWave() {
        let plan = AtlasTurningPlan(count: 200, inPlace: true)
        XCTAssertLessThan(plan.end, 1_900)
        XCTAssertEqual(plan.pose(7, at: 700).up, 0); XCTAssertEqual(plan.pose(0, at: plan.done).angle, 180); XCTAssertEqual(plan.veil(600), 0)
    }

    func testARoundNumberFollowsTheCardsAndThePageStaysCoveredForIt() {
        let plan = AtlasTurningPlan(count: 3, hasMilestone: true)
        XCTAssertGreaterThan(plan.milestone, plan.done); XCTAssertGreaterThan(plan.veil(plan.milestone + 1_000), 0.99)
        XCTAssertEqual(plan.veil(plan.end), 0, accuracy: 0.01); XCTAssertLessThan(plan.end, 8_000)
        // Far down the list: the page goes there with the card, and back.
        let far = AtlasTurningPlan(count: 1, isFar: true); XCTAssertGreaterThan(far.lands(0), far.go); XCTAssertGreaterThan(far.end, far.back)
    }

    /// The round number's own cards were turned before: it plays alone (this ended the App).
    func testARoundNumberPlaysWithoutCards() {
        let plan = AtlasTurningPlan(count: 0, hasMilestone: true); XCTAssertEqual(plan.places(in: CGSize(width: 1218, height: 811), below: 64), []); XCTAssertGreaterThan(plan.end, plan.done)
    }
    func testTheCardsStandWithinEveryPage() {
        for page in [CGSize(width: 780, height: 560), CGSize(width: 1218, height: 811), CGSize(width: 2300, height: 1300)] {
            for count in 1...14 {
                let places = AtlasTurningPlan(count: count).places(in: page), whole = CGRect(origin: .zero, size: page)
                XCTAssertEqual(places.count, count)
                for (i, place) in places.enumerated() {
                    XCTAssertTrue(whole.contains(place), "\(count) on \(page): \(place)"); XCTAssertGreaterThan(place.width, 90)
                    for other in places.dropFirst(i + 1) { XCTAssertFalse(place.intersects(other)) }
                }
                // In a low window they keep clear of the numbers at the top.
                for place in AtlasTurningPlan(count: count).places(in: page, below: 64) { XCTAssertGreaterThan(place.minY, 64); XCTAssertLessThan(place.maxY, page.height); XCTAssertGreaterThan(place.width, 80) }
            }
        }
    }
}
