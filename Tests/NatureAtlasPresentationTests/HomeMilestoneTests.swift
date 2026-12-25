import XCTest

final class HomeMilestoneTests: XCTestCase {
    func testMilestonesAreTenTwentyFiveFiftySeventyFiveHundredThenEveryFifty() {
        XCTAssertEqual((0..<9).map(LifeMilestones.value(at:)), [10, 25, 50, 75, 100, 150, 200, 250, 300])
        XCTAssertEqual(LifeMilestones.reached(9), [])
        XCTAssertEqual(LifeMilestones.reached(78), [10, 25, 50, 75])
        XCTAssertEqual(LifeMilestones.reached(100), [10, 25, 50, 75, 100])
        XCTAssertEqual(LifeMilestones.next(after: 0), 10)
        XCTAssertEqual(LifeMilestones.next(after: 78), 100)
        XCTAssertEqual(LifeMilestones.next(after: 100), 150)
        XCTAssertEqual(LifeMilestones.next(after: 299), 300)
    }

    func testTheCoverSaysANumberOnce() {
        XCTAssertEqual(HomeNumbers.numbers(seen: 60, new: 60, outings: 20).map(\.0), [60, 20], "in the first year every species is new")
        XCTAssertEqual(HomeNumbers.numbers(seen: 531, new: 129, outings: 73).map(\.0), [531, 129, 73])
        XCTAssertEqual(HomeNumbers.numbers(seen: 12, new: 0, outings: 1).map(\.0), [12, 0, 1], "a year begun with birds known already")
    }

    func testTheCoverShowsFiveADayAndComesRoundTheWholePool() {
        let pool = Array(0..<12)
        XCTAssertEqual(HomeCarousel.stack([0], entering: 2), [0, 2], "the one before stays whole under the new one"); XCTAssertEqual(HomeCarousel.stack([0, 2], entering: 0), [2, 0])
        XCTAssertEqual(HomeCarousel.daily(Array(0..<3), day: 7), [0, 1, 2], "a small pool is shown whole")
        XCTAssertEqual(HomeCarousel.daily(pool, day: 0), [0, 1, 2, 3, 4])
        XCTAssertEqual(HomeCarousel.daily(pool, day: 1), [5, 6, 7, 8, 9])
        XCTAssertEqual(HomeCarousel.daily(pool, day: 2), [10, 11, 0, 1, 2])
        XCTAssertEqual(HomeCarousel.daily(pool, day: 1), HomeCarousel.daily(pool, day: 1), "the same five all day")
        let seen = Set((0..<3).flatMap { HomeCarousel.daily(pool, day: $0) })
        XCTAssertEqual(seen, Set(pool), "three days show every photo of twelve")
    }

    /// The year came from the atlas alone, so before any species had its number the home page read 0 outings and
    /// 0 finished photos over a cover of that year's photos.
    func testTheYearIsTheLatestWithAnOutingAPhotoOrASpecies() {
        XCTAssertEqual(HomeYear.latest(outingDates: ["2026-11-19", "2025-05-01"], photoYears: [], speciesYears: []), "2026", "no species yet")
        XCTAssertEqual(HomeYear.latest(outingDates: [], photoYears: ["2024"], speciesYears: []), "2024")
        XCTAssertEqual(HomeYear.latest(outingDates: ["2025-12-30"], photoYears: ["2025"], speciesYears: ["2024", "2025"]), "2025",
                       "early in a new year it is still last year until something happens")
        XCTAssertNil(HomeYear.latest(outingDates: [], photoYears: [], speciesYears: []))
        XCTAssertEqual(HomeYear.latest(outingDates: ["2026-11-19"], photoYears: ["2031", "2026"], speciesYears: [], thisYear: 2026), "2026", "a camera's clock set wrong")
        XCTAssertNil(HomeYear.latest(outingDates: [], photoYears: ["2031"], speciesYears: [], thisYear: 2026))
    }

    /// With no originals folder nothing had been read, and the card said the outing was all done.
    func testTheNextStepIsDoneOnlyOnceTheOriginalsWereReadAndEverythingLookedAt() {
        func state(source: Bool = true, reading: Bool = false, photos: Int = 0, open: Int = 0, looked: Int = 0, bursts: Int = 0, outing: Bool = true) -> HomeNextStep {
            HomeNextStep.of(hasOuting: outing, hasOriginalsSource: source, reading: reading, photos: photos, open: open, looked: looked, bursts: bursts)
        }
        XCTAssertEqual(state(outing: false), .noOuting)
        XCTAssertEqual(state(source: false), .noOriginalsFolder, "not done: nothing could be read")
        XCTAssertTrue(state(source: false).pending)
        XCTAssertEqual(state(reading: true), .reading)
        XCTAssertEqual(state(), .noOriginals)
        XCTAssertFalse(state().pending)
        XCTAssertEqual(state(photos: 12, open: 3, bursts: 4), .identify(photos: 3))
        XCTAssertEqual(state(photos: 12, looked: 1, bursts: 4), .pick(bursts: 3))
        XCTAssertEqual(state(photos: 12, looked: 4, bursts: 4), .done)
        // Finished photos are enough: nothing is said of originals that are not there.
        func works(_ count: Int, unnamed: Int, source: Bool = true, photos: Int = 0) -> HomeNextStep { HomeNextStep.of(hasOuting: true, hasOriginalsSource: source, reading: false, photos: photos, open: 0, looked: 0, bursts: 0, works: count, unnamed: unnamed) }
        XCTAssertEqual(works(9, unnamed: 1), .identifyWorks(photos: 1)); XCTAssertTrue(works(9, unnamed: 1).pending); XCTAssertEqual(works(9, unnamed: 0, source: false), .done); XCTAssertEqual(works(2, unnamed: 1, photos: 5), .identifyWorks(photos: 1))
    }
}
