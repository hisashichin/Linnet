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
        XCTAssertFalse(GrowthTimeline(dates: [day("2026-01-02")], now: morning).isChoosable, "less than a year is read whole")
        XCTAssertTrue(GrowthTimeline(dates: [day("2025-11-01")], now: morning).isChoosable)
    }

    func testAMilestoneStandsOnTheCurveAndADayHasOneDot() {
        let first = day("2026-04-18"), later = day("2026-05-02"), last = day("2026-09-20")
        let marks = [(10, first), (25, first), (50, later), (75, last)].map { GrowthCurve.Mark(count: $0.0, date: $0.1, name: "\($0.0)") }
        let dots = GrowthCurve.dots(marks, on: [(first, 31), (later, 58), (last, 75)])
        XCTAssertEqual(dots.map(\.mark.count), [25, 50, 75], "the first outing passed two: its last stands for both")
        XCTAssertEqual(dots.map(\.at), [31, 58, 75], "as high as the curve that day, not as the milestone")
    }

    func testTheNumbersBesideTheCurveMakeRoomForTheNextMilestone() {
        XCTAssertEqual(GrowthTimeline.heights(to: 4), [0, 1, 2, 3, 4])
        XCTAssertEqual(GrowthTimeline.heights(to: 82.5), [0, 20, 40, 60, 80])
        XCTAssertEqual(GrowthTimeline.heights(to: 82.5, goal: 75, plot: 200), [0, 20, 40, 60], "80 would touch 75")
        XCTAssertEqual(GrowthTimeline.heights(to: 440, goal: 400, plot: 260), [0, 100, 200, 300], "and 400 itself is said by its line")
        for top in stride(from: 4.0, through: 12_000, by: 7) { XCTAssertTrue((2...6).contains(GrowthTimeline.heights(to: top).count), "\(top)") }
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

    func testWhatIsNewInAStretchIsWhatIsNewInItsMonths() {
        let days = ["2024-06-22", "2024-12-31", "2025-01-01", "2025-01-01", "2026-12-11"].map(day)
        let through2024 = line.counts(days, in: GrowthRange(start: day("2024-01"), end: day("2025-01")))
        XCTAssertEqual(through2024.new, 2, "through December: New Year's Day is January's"); XCTAssertEqual(through2024.total, 2)
        XCTAssertEqual(line.counts(days, in: GrowthRange(start: day("2025-01"), end: nil)).new, 3)
        XCTAssertEqual(line.counts(days, in: GrowthRange()).total, 5, "today counts")
    }

    func testOneStrokeAMonthUntilTheyWouldTouch() {
        XCTAssertEqual(line.months(width: 1000).count, 119, "February 2017 to December 2026")
        XCTAssertEqual(line.months(width: 1000).first, day("2017-02"))
        let long = GrowthTimeline(first: day("1984-05-06"), today: day("2026-12-11"))
        for width in [600.0, 1000, 1500] as [CGFloat] {
            let months = long.months(width: width), gap = (long.fraction(months[1]) - long.fraction(months[0])) * width
            XCTAssertGreaterThan(gap, 4.7, "\(width)")
            XCTAssertTrue(months.contains(day("2001-01")), "a January always has its stroke")
        }
    }

    func testTheHandIsFollowedBetweenTheMonths() {
        let year = GrowthRange(start: day("2024-01"), end: day("2025-01")), shown = line.dates(year), place = day("2023-08-17")
        XCTAssertEqual(line.following(year, .start, by: 0, to: line.fraction(place)).lowerBound.timeIntervalSince(place), 0, accuracy: 5)
        XCTAssertEqual(line.following(year, .start, by: 0, to: 0.99), day("2024-12")...day("2025-01"), "a month stays")
        XCTAssertEqual(line.following(year, .end, by: 0, to: 2), day("2024-01")...line.today)
        let moved = line.following(year, .both, by: 0.05, to: 0)
        XCTAssertEqual(moved.upperBound.timeIntervalSince(moved.lowerBound), shown.upperBound.timeIntervalSince(shown.lowerBound), accuracy: 1)
        XCTAssertEqual(line.following(year, .both, by: 3, to: 0).upperBound, line.today)
        XCTAssertEqual(line.following(year, .both, by: -3, to: 0).lowerBound, line.first)
    }

    private func aim(_ a: String, _ b: String, top: Double = 100, today: Bool = true, heights: [Int] = [0, 25, 50, 75]) -> GrowthAim {
        GrowthAim(key: "", shown: day(a)...day(b), top: top, reachesToday: today, heights: heights)
    }

    /// A hand moving evenly for most of a second: the curve moves with every frame, about as far each time, and is never
    /// ahead of the hand nor far behind it.
    func testTheCurveMovesEvenlyWithTheHandAndArrives() {
        let from = day("2023-01"), end = day("2026-12-11"), month = 2_629_800.0
        var frame = GrowthFrame(at: aim("2023-01", "2026-12-11")), steps: [Double] = []
        func at(_ start: Date) -> GrowthAim { GrowthAim(key: "", shown: start...end, top: 100, reachesToday: true, heights: [0, 25, 50, 75]) }
        for index in 1...48 {
            let hand = from.addingTimeInterval(-30 * month * Double(index) / 48), before = frame.shown.lowerBound
            XCTAssertTrue(frame.move(to: at(hand), over: 1 / 60))
            XCTAssertGreaterThan(frame.shown.lowerBound, hand, "never ahead")
            XCTAssertLessThan(frame.shown.lowerBound.timeIntervalSince(hand), 2.5 * month, "nor far behind")
            steps.append(before.timeIntervalSince(frame.shown.lowerBound) / month)
        }
        XCTAssertTrue(steps.allSatisfy { $0 > 0 }, "no frame stands still")
        XCTAssertLessThan(steps.dropFirst(12).max()! - steps.dropFirst(12).min()!, 0.05, "the same way with every frame")
        let rest = at(day("2020-07"))
        var frames = 0
        while frame.move(to: rest, over: 1 / 60) { frames += 1; XCTAssertLessThan(frames, 60) }
        XCTAssertEqual(frame, GrowthFrame(at: rest), "exactly there")
    }

    func testAFasterScreenShowsTheSameWay() {
        var slow = GrowthFrame(at: aim("2023-01", "2026-12-11")), fast = slow
        let goal = aim("2020-01", "2024-06", top: 30, today: false, heights: [0, 10, 20])
        for _ in 0..<6 { _ = slow.move(to: goal, over: 1 / 60); _ = fast.move(to: goal, over: 1 / 120); _ = fast.move(to: goal, over: 1 / 120) }
        XCTAssertEqual(slow.shown.lowerBound.timeIntervalSince(fast.shown.lowerBound), 0, accuracy: 5)
        XCTAssertEqual(slow.top, fast.top, accuracy: 0.001); XCTAssertEqual(slow.goal, fast.goal, accuracy: 0.001)
    }

    func testDatesAndNumbersComeAndGoByDegrees() {
        var frame = GrowthFrame(at: aim("2024-01", "2026-12-11"))
        XCTAssertEqual(Set(frame.dates.values), [1])
        let goal = aim("2026-01", "2026-12-11", top: 40, heights: [0, 10, 20, 30])
        var seen: [Double] = []
        for _ in 0..<60 where frame.move(to: goal, over: 1 / 60) { seen.append(frame.heights[10] ?? 0) }
        XCTAssertEqual(seen, seen.sorted()); XCTAssertGreaterThan(seen.count, 6); XCTAssertLessThan(seen[0], 0.25)
        XCTAssertEqual(frame.dates.keys.sorted(), GrowthTimeline.ticks(goal.shown).map(\.date)); XCTAssertNil(frame.heights[75])
    }

    func testADayIsReadAsTheFormatterReadsIt() {
        let formatter = DateFormatter(); formatter.calendar = Calendar(identifier: .gregorian); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        for text in ["2014-01-31", "2016-02-29", "2024-12-31", "2025-01-01", "2026-12-24"] { XCTAssertEqual(GrowthTimeline.day(text), formatter.date(from: text), text) }
        XCTAssertEqual(GrowthTimeline.day("2026-12-24T07:30:00"), formatter.date(from: "2026-12-24"))
        for bad in ["", "2026", "2026-12", "2026-13-01", "2025-02-29", "2026-00-10", "x-y-z"] { XCTAssertNil(GrowthTimeline.day(bad), bad) }
    }

    func testThePlotKeepsItsWidthWhileTheNumbersBesideItChange() {
        let whole = GrowthFrame(at: aim("2014-01", "2026-12-11", top: 660)), part = GrowthFrame(at: aim("2014-01", "2014-09", top: 40, today: false))
        let a = GrowthScale(size: CGSize(width: 1200, height: 240), count: 600, frame: whole), b = GrowthScale(size: CGSize(width: 1200, height: 240), count: 600, frame: part)
        XCTAssertEqual(a.plot, b.plot)
        XCTAssertEqual(a.x(day("2014-01")), GrowthScale.edge); XCTAssertEqual(a.x(day("2026-12-11")), a.plot.width - GrowthScale.edge)
        XCTAssertEqual(a.y(0), a.plot.height); XCTAssertEqual(a.y(660), 0)
        XCTAssertEqual(a.date(atX: a.x(day("2020-06"))).timeIntervalSince(day("2020-06")), 0, accuracy: 5)
    }

    func testTheMilestonesNameKeepsClearOfTheLineAndTheCurve() {
        let size = CGSize(width: 100, height: 16)
        XCTAssertEqual(GrowthNamePlace.place(dot: CGPoint(x: 400, y: 100), size: size, width: 900, line: 20) { _ in nil }, CGPoint(x: 346, y: 85), "above, to the left")
        XCTAssertEqual(GrowthNamePlace.place(dot: CGPoint(x: 30, y: 100), size: size, width: 900, line: nil) { _ in nil }.x, 88, "no room to the left")
        let level = GrowthNamePlace.place(dot: CGPoint(x: 400, y: 40), size: size, width: 900, line: 25) { _ in 380 }
        XCTAssertEqual(level, CGPoint(x: 324, y: 40), "beside the line: level with the dot, clear of the curve")
        XCTAssertEqual(GrowthNamePlace.place(dot: CGPoint(x: 400, y: 40), size: size, width: 900, line: 25) { _ in 200 }.y, 55, "too far: under the curve")
    }

    func testStrokesRiseAndSinkAndRest() {
        let a = day("2025-01"), b = day("2025-02"), c = day("2025-03")
        var strokes = StrokeFrame(at: .init(heights: [a: 20, b: 13]))
        XCTAssertTrue(strokes.move(to: .init(heights: [b: 20, c: 13]), over: 1 / 60))
        XCTAssertNil(strokes.heights[a], "gone with its place"); XCTAssertGreaterThan(strokes.heights[c]!, 6); XCTAssertLessThan(strokes.heights[c]!, 13)
        var frames = 0
        while strokes.move(to: .init(heights: [b: 20, c: 13]), over: 1 / 60) { frames += 1; XCTAssertLessThan(frames, 30) }
        XCTAssertEqual(strokes.heights, [b: 20, c: 13])
        _ = strokes.move(to: .init(heights: [a: 20, b: 13], held: a), over: 1 / 120)
        XCTAssertEqual(strokes.heights[a], 20, "the end in the hand is tall at once"); XCTAssertGreaterThan(strokes.heights[b]!, 18)
        _ = strokes.move(to: .init(heights: [a: 6, b: 6, c: 20], held: c), over: 1 / 120)
        XCTAssertLessThanOrEqual(strokes.heights[a]!, 13, "left behind, it sinks from its neighbours' height")
    }

    /// From the smallest window up (its page is 632 high) the statistics are one screen, and where they were before nothing is another height.
    func testTheStatisticsAreOneScreenInEveryWindow() {
        for allYears in [true, false] { for page in stride(from: CGFloat(620), through: 1500, by: 1) {
            let fit = StatisticsLayout.fit(page: page, allYears: allYears), rest = page - StatisticsLayout.fixed(allYears: allYears)
            XCTAssertLessThanOrEqual(fit.chart + CGFloat(fit.rows) * StatisticsLayout.row, rest + 0.01, "\(page)"); XCTAssertGreaterThanOrEqual(fit.rows, 4); XCTAssertGreaterThanOrEqual(fit.chart, StatisticsLayout.lowest)
            // As it was: the chart's share, then the rows, then what is left to the chart.
            let chart = allYears ? min(400, max(230, (rest * 0.46).rounded(.down))) : min(360, max(200, (rest * 0.4).rounded(.down))), rows = max(4, Int((rest - chart) / 34))
            if chart + CGFloat(rows) * 34 <= rest { XCTAssertEqual(fit.rows, rows, "\(page)"); XCTAssertEqual(fit.chart, chart + (rest - chart - CGFloat(rows) * 34).rounded(.down), "\(page)") }
        } }
    }
}
