@testable import LinnetCore
import XCTest

final class YearReviewTests: XCTestCase {
    private let person: Person = {
        let now = Date()
        return Person(id: UUID(), displayName: "Hana Tori", photographerCode: "HT", isActive: true, metadata: RecordMetadata(createdAt: now, updatedAt: now, revision: 1, originDeviceID: UUID(), deletedAt: nil))
    }()
    private let birds = (1...30).map { _ in UUID() }
    /// The first birds of the list, numbered as they come.
    private func entries(_ dates: [String]) -> [YearReview.Entry] { dates.enumerated().map { .init(taxonID: birds[$0.offset], number: $0.offset + 1, firstDate: $0.element) } }
    private func outing(_ date: String, _ place: String = "park", start: String = "08:00", minutes: Double? = 90, birds list: [Int], lat: Double? = 35, lon: Double? = 139) -> Outing {
        Outing(id: OutingKey(personID: person.id, date: date, place: place, checklist: "S" + date + place + start), person: person, placeName: place, latitude: lat, longitude: lon, regionCode: "JP-13",
               checklists: [OutingChecklist(id: UUID(), submissionID: "S" + date + place + start, startTime: start, durationMinutes: minutes, distanceKilometers: nil)],
               species: list.map { OutingSpecies(id: "\($0)", taxonID: birds[$0], taxon: nil, originalName: "\($0)", scientificName: "\($0)", ebirdCode: nil, count: 1, hasUncounted: false) })
    }

    func testAFeatherIsAWeekWithAnOutingAndTwoMakeNoTail() {
        // Sunday 4 January and Monday 5 January 2026 are in different weeks; Saturday and Sunday in one.
        let two = YearReview.make(year: 2026, outings: [outing("2026-01-04", birds: [0]), outing("2026-01-05", birds: [0, 1])], entries: entries(["2026-01-04", "2026-01-05"]), works: [], today: "2026-12-26")
        XCTAssertEqual(two.weeks.map(\.first), ["2026-01-04", "2026-01-05"]); XCTAssertFalse(two.isWorthShowing)
        let one = YearReview.make(year: 2026, outings: [outing("2026-01-10", birds: [0]), outing("2026-01-11", "lake", birds: [0, 1])], entries: entries(["2026-01-10", "2026-01-11"]), works: [], today: "2026-12-26")
        XCTAssertEqual(one.weeks.count, 1); XCTAssertEqual(one.weeks[0].outings, 2); XCTAssertEqual(one.weeks[0].species, 2); XCTAssertEqual(one.weeks[0].new, 2); XCTAssertEqual(one.weeks[0].places, ["park", "lake"])
        let more = YearReview.make(year: 2026, outings: (1...9).map { outing("2026-0\($0)-15", birds: [0]) }, entries: entries(["2026-01-15"]), works: [], today: "2026-12-26")
        XCTAssertEqual(more.weeks.count, 9); XCTAssertTrue(more.isWorthShowing)
    }

    func testTheReviewIsThereFromDecemberToTheEndOfJanuary() {
        XCTAssertNil(YearReview.season("2027-11-30")); XCTAssertEqual(YearReview.season("2027-12-01"), 2027); XCTAssertEqual(YearReview.season("2027-12-31"), 2027)
        XCTAssertEqual(YearReview.season("2028-01-01"), 2027); XCTAssertEqual(YearReview.season("2028-01-31"), 2027); XCTAssertNil(YearReview.season("2028-02-01"))
        XCTAssertNil(YearReview.season(""))
        // On the statistics page every year that is over, and the one that is ending.
        XCTAssertTrue(YearReview.canLookBack(on: 2026, today: "2027-06-01")); XCTAssertFalse(YearReview.canLookBack(on: 2027, today: "2027-11-30")); XCTAssertTrue(YearReview.canLookBack(on: 2027, today: "2027-12-01")); XCTAssertTrue(YearReview.canLookBack(on: 2027, today: "2028-01-01"))
    }

    func testTheYearBeforeIsCountedToTheSameDayWhileThisOneRuns() {
        let list = [outing("2025-03-01", birds: [0]), outing("2025-12-30", birds: [1]), outing("2026-03-01", birds: [0, 2])], life = entries(["2025-03-01", "2025-12-30", "2026-03-01"])
        let running = YearReview.make(year: 2026, outings: list, entries: life, works: [], today: "2026-12-26")
        XCTAssertEqual(running.before?.outings, 1); XCTAssertEqual(running.before?.species, 1); XCTAssertEqual(running.through, "2026-12-26")
        let over = YearReview.make(year: 2026, outings: list, entries: life, works: [], today: "2027-01-03")
        XCTAssertEqual(over.before?.outings, 2); XCTAssertNil(over.through)
        XCTAssertNil(YearReview.make(year: 2025, outings: list, entries: life, works: [], today: "2026-12-26").before, "the first year has none to compare with")
        XCTAssertEqual(over.totals.species, 2); XCTAssertEqual(over.totals.new, 1); XCTAssertEqual(over.lifeCount, 3)
    }

    func testHoursAreLeftOutWhenMostChecklistsDoNotSayHowLong() {
        let life = entries(["2026-01-01"])
        XCTAssertEqual(YearReview.make(year: 2026, outings: [outing("2026-01-01", minutes: 90, birds: [0]), outing("2026-02-01", minutes: 60, birds: [0]), outing("2026-03-01", minutes: nil, birds: [0])], entries: life, works: [], today: "2026-12-26").totals.hours, 3)
        XCTAssertNil(YearReview.make(year: 2026, outings: [outing("2026-01-01", minutes: 90, birds: [0]), outing("2026-02-01", minutes: nil, birds: [0]), outing("2026-03-01", minutes: nil, birds: [0])], entries: life, works: [], today: "2026-12-26").totals.hours)
    }

    func testTheDayIsTheOneWithMostNewSpeciesOrElseWithMostSpecies() {
        let life = entries(["2026-02-01", "2026-02-01", "2026-02-01", "2026-05-02", "2026-05-02", "2026-05-02"])
        // Three new on both days: more seen on the second.
        let review = YearReview.make(year: 2026, outings: [outing("2026-02-01", birds: [0, 1, 2]), outing("2026-05-02", "lake", start: "13:00", birds: [4, 5]), outing("2026-05-02", start: "07:10", birds: [0, 3])], entries: life, works: [], today: "2026-12-26")
        XCTAssertEqual(review.day?.date, "2026-05-02"); XCTAssertEqual(review.day?.isMostSeen, false); XCTAssertEqual(review.day?.seen, 4); XCTAssertEqual(review.day?.new, 3)
        XCTAssertEqual(review.day?.trips.map(\.start), ["07:10", "13:00"]); XCTAssertEqual(review.day?.birds.map(\.number), [4, 5, 6]); XCTAssertEqual(review.day?.birds.map(\.outing), [0, 1, 1])
        XCTAssertEqual(review.day?.isFirst, false)
        let quiet = YearReview.make(year: 2027, outings: [outing("2027-02-01", birds: [0, 1, 2, 3]), outing("2027-05-02", birds: [0, 6])], entries: life + [.init(taxonID: birds[6], number: 7, firstDate: "2027-05-02")], works: [], today: "2027-12-26")
        XCTAssertEqual(quiet.day?.date, "2027-02-01", "one new species does not make the day"); XCTAssertEqual(quiet.day?.isMostSeen, true); XCTAssertEqual(quiet.day?.birds.count, 4)
        XCTAssertTrue(YearReview.make(year: 2026, outings: [outing("2026-02-01", birds: [0, 1, 2])], entries: life, works: [], today: "2026-12-26").day?.isFirst == true)
    }

    func testEachMonthShowsItsBestPhotoAndTheYearStopsAtTheLast() {
        let life = entries(["2026-01-01", "2026-01-01"])
        let gull = birds[0], duck = birds[1]
        let plain = ReviewWork(id: UUID(), day: "2026-03-02", rating: 5, aspect: 1.5, taxonIDs: [gull]), other = ReviewWork(id: UUID(), day: "2026-03-01", rating: 5, aspect: 1.5, taxonIDs: [duck])
        let april = ReviewWork(id: UUID(), day: "2026-04-01", rating: 5, aspect: 1.5, taxonIDs: [gull]), may = ReviewWork(id: UUID(), day: "2026-05-01", rating: 2, isFeatured: true, aspect: 0.7, taxonIDs: [])
        let review = YearReview.make(year: 2026, outings: [outing("2026-01-01", birds: [0, 1]), outing("2026-11-03", birds: [0])], entries: life, works: [plain, other, april, may], today: "2026-12-26")
        XCTAssertEqual(review.months[3].best, april.id); XCTAssertEqual(review.months[2].best, other.id, "as good a photo of a bird no other month shows")
        XCTAssertEqual(review.months[4].best, may.id); XCTAssertEqual(review.openingMonth, 4, "the last with a photo, not November")
        XCTAssertEqual(review.totals.works, 4); XCTAssertNil(review.months[0].best); XCTAssertFalse(review.months[0].isEmpty); XCTAssertTrue(review.months[1].isEmpty)
        XCTAssertEqual(YearReview.make(year: 2026, outings: [outing("2026-01-01", birds: [0, 1])], entries: life, works: [], today: "2026-12-26").openingMonth, 0, "with no photo, the last month with anything")
    }

    func testMilestonesOfTheYearSayHowLongTheyTook() {
        let life = entries((0..<9).map { _ in "2025-06-01" } + ["2025-06-11"] + (0..<14).map { _ in "2026-01-31" } + ["2026-02-01"])
        let review = YearReview.make(year: 2026, outings: [outing("2026-02-01", birds: [24])], entries: life, works: [], today: "2026-12-26")
        XCTAssertEqual(review.milestones.map(\.count), [25]); XCTAssertEqual(review.milestones[0].previous, 10); XCTAssertEqual(review.milestones[0].days, 235); XCTAssertEqual(review.milestones[0].place, "park")
        XCTAssertEqual(YearReview.make(year: 2025, outings: [], entries: life, works: [], today: "2026-12-26").milestones.first?.days, nil)
    }

    func testARecordDatedAheadOfTodayIsNotPartOfTheYear() {
        let review = YearReview.make(year: 2026, outings: [outing("2026-02-01", birds: [0]), outing("2026-12-31", birds: [1])], entries: entries(["2026-02-01", "2026-12-31"]), works: [ReviewWork(id: UUID(), day: "2026-12-30")], today: "2026-12-26")
        XCTAssertEqual(review.totals.outings, 1); XCTAssertEqual(review.totals.species, 1); XCTAssertEqual(review.totals.works, 0)
    }
}
