import XCTest

/// The stretch the growth curve shows: where its ends can stand, what they say, and what is kept.
final class GrowthRangeTests: XCTestCase {
    private func day(_ text: String) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return GrowthTimeline.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts.count > 2 ? parts[2] : 1))!
    }
    private var line: GrowthTimeline { GrowthTimeline(first: day("2017-01-24"), today: day("2026-12-11")) }

    func testTheLineIsTheSameAllDay() {
        let dates = [day("2024-01-05"), day("2026-12-02")], morning = day("2026-12-11").addingTimeInterval(9 * 3600)
        XCTAssertEqual(GrowthTimeline(dates: dates, now: morning), GrowthTimeline(dates: dates, now: morning.addingTimeInterval(30_000.5)))
        XCTAssertEqual(GrowthTimeline(dates: dates, now: morning).today, day("2026-12-11"))
        XCTAssertFalse(GrowthTimeline(dates: [day("2026-11-01")], now: morning).isChoosable)
    }

    func testItBeginsAfterTheYearsWithoutRecords() {
        let days = ["2017-01-24", "2023-07-23", "2023-09-16", "2024-06-22", "2025-07-13", "2026-12-02"].map(day)
        XCTAssertEqual(GrowthTimeline.suggested(for: days), GrowthRange(start: day("2023-07"), end: nil), "the latest gap of over two years; 2024–2025 was one year")
        XCTAssertEqual(GrowthTimeline.suggested(for: Array(days.dropFirst())), GrowthRange())
        XCTAssertEqual(GrowthTimeline.suggested(for: []), GrowthRange())
    }

    func testPlacesAreMonthsAndJanuaryHoldsOnWithoutHidingItsNeighbours() {
        for width in [500.0, 800, 1200, 1500] as [CGFloat] {
            let from = line.fraction(day("2023-10-15")) * width, to = line.fraction(day("2024-04-15")) * width
            var lengths: [Date: CGFloat] = [:]
            for x in stride(from: from, to: to, by: 0.25) { lengths[line.snapped(x / width, width: width), default: 0] += 0.25 }
            for month in ["2023-11", "2023-12", "2024-01", "2024-02", "2024-03"] { XCTAssertNotNil(lengths[day(month)], "\(month) at \(width)") }
            XCTAssertTrue(lengths.keys.allSatisfy { GrowthTimeline.calendar.component(.day, from: $0) == 1 })
            XCTAssertGreaterThan(lengths[day("2024-01")]!, lengths[day("2023-11")]! * 1.5, "January holds on at \(width)")
        }
        XCTAssertEqual(line.snapped(0, width: 1000), line.first)
        XCTAssertEqual(line.snapped(1.2, width: 1000), line.today)
    }

    func testTheEndsKeepAMonthApartAndBecomeOpenAtTheLinesOwnEnds() {
        let some = GrowthRange(start: day("2024-01"), end: day("2025-01"))
        XCTAssertEqual(line.moving(some, startTo: line.first), GrowthRange(start: nil, end: day("2025-01")))
        XCTAssertEqual(line.moving(some, endTo: line.today), GrowthRange(start: day("2024-01"), end: nil))
        XCTAssertEqual(line.moving(some, startTo: day("2026-01")).start, day("2024-12"))
        XCTAssertEqual(line.moving(some, endTo: day("2020-01")).end, day("2024-02"))
        XCTAssertEqual(line.endName(some), "2024年12月", "up to 1 January is through December")
        XCTAssertEqual(line.startName(some), "2024年1月")
        XCTAssertEqual(line.endName(GrowthRange()), "2026年12月")
    }

    func testSlidingKeepsTheLengthAndStopsAtEitherEnd() {
        let year = GrowthRange(start: day("2024-01"), end: day("2025-01"))
        XCTAssertEqual(line.sliding(year, startTo: day("2023-03")), GrowthRange(start: day("2023-03"), end: day("2024-03")))
        XCTAssertEqual(line.sliding(year, startTo: day("2010-01")), GrowthRange(start: nil, end: day("2018-01")))
        XCTAssertEqual(line.sliding(year, startTo: day("2030-01")), GrowthRange(start: day("2026-01"), end: nil))
        XCTAssertEqual(line.sliding(GrowthRange(start: day("2026-01"), end: nil), startTo: day("2025-01")), year.start.map { _ in GrowthRange(start: day("2025-01"), end: day("2026-01")) })
        XCTAssertEqual(line.sliding(GrowthRange(), startTo: day("2020-01")), GrowthRange(), "everything has nowhere to go")
        XCTAssertEqual(line.stepping(year, end: true, by: -1).end, day("2024-12"))
        XCTAssertEqual(line.stepping(GrowthRange(start: day("2024-01")), end: true, by: -1).end, day("2026-12"))
    }

    func testARangeIsKeptAsMonthsAndAnOpenEndStaysOpen() {
        for range in [GrowthRange(), GrowthRange(start: day("2024-01")), GrowthRange(end: day("2025-03")), GrowthRange(start: day("2024-01"), end: day("2025-03"))] {
            XCTAssertEqual(GrowthTimeline.decoded(GrowthTimeline.encoded(range)), range)
        }
        XCTAssertEqual(GrowthTimeline.encoded(GrowthRange(start: day("2024-01"))), "2024-01/-")
        for bad in [nil, "", "2024-01", "2024-13/-", "x/-", "2025-01/2024-01"] { XCTAssertNil(GrowthTimeline.decoded(bad)) }
        // Kept for records since withdrawn: brought back onto the line.
        XCTAssertEqual(line.dates(GrowthRange(start: day("2010-01"))), line.first...line.today)
    }

    func testTicksFitTheStretch() {
        func labels(_ a: String, _ b: String) -> [String] { GrowthTimeline.ticks(day(a)...day(b)).map(\.label) }
        XCTAssertEqual(labels("2017-01-24", "2026-12-11").first, "2018年"); XCTAssertEqual(labels("2017-01-24", "2026-12-11").count, 9)
        XCTAssertEqual(labels("2024-01", "2026-12-11"), ["2024年", "7月", "2025年", "7月", "2026年", "7月"])
        XCTAssertEqual(labels("2025-10", "2026-12-11"), ["10月", "2026年", "4月", "7月", "10月"])
        XCTAssertEqual(labels("2026-09", "2026-12-11"), ["9月", "9月15日", "10月", "10月15日", "11月", "11月15日", "12月"])
    }
}
