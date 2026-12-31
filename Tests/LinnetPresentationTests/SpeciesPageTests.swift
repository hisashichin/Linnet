import AppKit
@testable import LinnetCore
import SwiftUI
import XCTest

/// A species' page: its grid at every size of window, the covers beside each other, the days and the picture that stands for each.
final class SpeciesPageTests: XCTestCase {
    private let sizes = [CGSize(width: 920, height: 634), CGSize(width: 1220, height: 814), CGSize(width: 1452, height: 887), CGSize(width: 1860, height: 882), CGSize(width: 1860, height: 1142), CGSize(width: 2500, height: 1342)]

    func testTheGridFillsThePageAndNothingLeavesIt() {
        for size in sizes {
            let grid = SpeciesPageGeometry(page: size)
            XCTAssertGreaterThanOrEqual(grid.sides, 3); XCTAssertGreaterThanOrEqual(grid.side, SpeciesPageGeometry.margin - 0.01)
            XCTAssertEqual(grid.side * 2 + grid.text * 2 + grid.cover + SpeciesPageGeometry.gutter * 2, size.width, accuracy: 0.5, "\(size)")
            XCTAssertGreaterThanOrEqual(grid.top, grid.roomy ? 60 : 36); XCTAssertLessThan(grid.lines.last!, size.height - 20, "\(size)")
        }
        XCTAssertEqual(SpeciesPageGeometry(page: sizes[1]).cover, 444, accuracy: 1, "the window as it opens first")
    }
    func testTheNeighboursStandOnTheColumns() {
        let grid = SpeciesPageGeometry(page: sizes[1]), left = grid.middle - grid.cover / 2
        XCTAssertEqual(grid.span(0).lowerBound, left, accuracy: 0.01)
        XCTAssertEqual(grid.span(1).lowerBound, left - grid.module, accuracy: 0.5, "the earlier one's outer edge is a column out")
        XCTAssertEqual(grid.span(-1).upperBound, grid.middle + grid.cover / 2 + grid.module, accuracy: 0.5)
        XCTAssertEqual(grid.span(2).lowerBound, left - grid.module * 1.5, accuracy: 0.5, "and half a column more for each after it")
        XCTAssertEqual(grid.leaning(0), 0); XCTAssertEqual(grid.leaning(3), 1)
    }
    func testTwoCoversMeetEdgeToEdgeWhereTheOneInFrontChanges() {
        for size in sizes {
            let grid = SpeciesPageGeometry(page: size)
            func over(_ t: CGFloat) -> CGFloat { grid.span(t).upperBound - grid.span(t - 1).lowerBound }
            XCTAssertEqual(over(0.5), 1, accuracy: 0.6, "\(size)")
            var before = CGFloat.infinity
            for step in 0...50 { let now = over(CGFloat(step) / 100); XCTAssertGreaterThan(now, -0.1, "no gap between them"); XCTAssertLessThanOrEqual(now, before + 0.01); before = now }
        }
    }
    func testAClickFindsTheCoverUnderIt() {
        let grid = SpeciesPageGeometry(page: sizes[1])
        XCTAssertEqual(grid.cover(at: grid.middle, position: 2, count: 5), 2)
        XCTAssertEqual(grid.cover(at: grid.middle - grid.cover / 2 - 30, position: 2, count: 5), 1); XCTAssertEqual(grid.cover(at: grid.middle + grid.cover / 2 + 30, position: 2, count: 5), 3)
        XCTAssertNil(grid.cover(at: grid.middle + grid.cover / 2 + 30, position: 4, count: 5), "nothing stands after the last")
    }
    func testManyStrokesStayUnderTheCover() {
        XCTAssertEqual(SpeciesPageGeometry.step(count: 4, room: 444, scale: 2), 7)
        let step = SpeciesPageGeometry.step(count: 200, room: 444, scale: 2)
        XCTAssertLessThanOrEqual(step * 199, 444); XCTAssertEqual((step * 2).rounded(), step * 2, "on whole pixels")
    }
    @MainActor func testLeafingComesToRestOnADay() {
        XCTAssertEqual(SpeciesFlow.next(1, aim: 1.0005, seconds: 0.016), 1.0005, "near enough is there")
        var position = 0.0; for _ in 0..<60 { position = SpeciesFlow.next(position, aim: 1, seconds: 1 / 60) }
        XCTAssertEqual(position, 1)
        let flow = SpeciesFlow(); flow.still = true; flow.stand(at: 2, of: 4); XCTAssertEqual(flow.near, 2)
        flow.step(5); XCTAssertEqual(flow.near, 3, "not past the last"); XCTAssertEqual(flow.position, 3, "with less motion at once"); flow.go(to: -1); XCTAssertEqual(flow.near, 0)
    }

    func testTheDaysHoldOnToTheFingersALittle() {
        for day in 0...4 { XCTAssertEqual(SpeciesFlow.felt(Double(day), last: 4), Double(day), accuracy: 0.0001) }
        XCTAssertLessThan(SpeciesFlow.felt(1.1, last: 4) - 1, 0.06, "slow to leave a day"); XCTAssertEqual(SpeciesFlow.felt(1.5, last: 4), 1.5, accuracy: 0.0001)
        var before = -3.0
        for step in stride(from: -2.0, through: 6, by: 0.05) { let at = SpeciesFlow.felt(step, last: 4); XCTAssertGreaterThan(at, before); before = at; XCTAssertEqual(SpeciesFlow.unfelt(at, last: 4), max(0, min(4, step)) == step ? step : SpeciesFlow.unfelt(at, last: 4), accuracy: 0.001) }
        XCTAssertGreaterThan(SpeciesFlow.felt(-2, last: 4), -0.17, "past the first it gives way only so far"); XCTAssertLessThan(SpeciesFlow.felt(6, last: 4), 4.17)
    }
    func testAFlickGoesOnToADay() {
        XCTAssertEqual(SpeciesFlow.landing(from: 2.3, speed: 0), 2, "left where it is, it goes to the nearer one"); XCTAssertEqual(SpeciesFlow.landing(from: 2.7, speed: 0.5), 3)
        XCTAssertEqual(SpeciesFlow.landing(from: 2.1, speed: 2), 3, "a flick is at least one"); XCTAssertEqual(SpeciesFlow.landing(from: 1.9, speed: -2), 1)
        XCTAssertEqual(SpeciesFlow.landing(from: 2.5, speed: 12.5), 4); XCTAssertGreaterThan(SpeciesFlow.landing(from: 2.5, speed: 42), 6)
    }
    func testAClickGoesToADayWithoutAFlash() {
        var now = (position: 0.0, speed: 0.0), way: [Double] = [0]
        let pull = SpeciesFlow.pull(over: 1)
        while now.position != 1, way.count < 200 { let before = now.position; now = SpeciesFlow.drawn(now.position, speed: now.speed, to: 1, pull: pull, seconds: 1 / 60); XCTAssertGreaterThan(now.position, before); XCTAssertLessThanOrEqual(now.position, 1, "not past it"); way.append(now.position) }
        XCTAssertEqual(now.position, 1); XCTAssertLessThan(way[1], 0.02, "off gently")
        XCTAssertGreaterThanOrEqual(way.filter { $0 > 0.3 && $0 < 0.7 }.count, 7, "enough of it is seen where the two change places")
        XCTAssertLessThan(Double(way.firstIndex { $0 > 0.98 } ?? 999) / 60, 0.7); XCTAssertLessThan(SpeciesFlow.pull(over: 3), pull); XCTAssertEqual(SpeciesFlow.pull(over: 300), SpeciesFlow.pull(over: 4))
        // Sent back halfway it turns round without a jolt.
        let back = SpeciesFlow.drawn(0.5, speed: 4, to: 0, pull: pull, seconds: 1 / 60); XCTAssertGreaterThan(back.position, 0.5)
    }
    @MainActor func testWhatIsMadeReadyWaitsUntilThePageHasSettled() {
        let flow = SpeciesFlow(); flow.still = true; flow.stand(at: 2, of: 9); XCTAssertEqual(flow.settled.index, 2)
        XCTAssertEqual(flow.told.days, [1, 2, 3], "those beside it have their words already")
        flow.hold(at: 3.2); XCTAssertEqual(flow.near, 3); XCTAssertEqual(flow.settled.index, 2, "not as one day gives way to the next")
        flow.hold(at: 4.1); XCTAssertEqual(flow.settled.index, 4, "a hand that stays two days on gets the rest"); XCTAssertTrue(flow.told.days.contains(4))
        flow.hold(at: 5); flow.release(); XCTAssertEqual(flow.settled.index, 5)
    }
    @MainActor func testTheDayItIsSentToIsReadyAsItSetsOff() {
        let flow = SpeciesFlow(); flow.stand(at: 2, of: 40); flow.go(to: 30)
        XCTAssertEqual(flow.goal, 30); XCTAssertTrue(flow.told.days.contains(30)); XCTAssertTrue(flow.told.days.contains(2), "what is seen now stays"); flow.stop()
    }
    func testAFinishedPhotoFindsTheOriginalItWasMadeOf() {
        func original(_ path: String, _ taken: String) -> ConfirmedOriginal { ConfirmedOriginal(originalID: UUID(), personID: person, taxonID: taxon, path: path, capturedAt: taken) }
        func work(_ name: String, _ taken: String) -> Photo { var fields = photo(taken).fields; fields.originalFilename = name; return Photo(id: UUID(), fields: fields, metadata: photo(taken).metadata) }
        let originals = [original("2026-11-18/DSC_0412.NEF", "2026-11-18 09:00:00"), original("2026-11-18/DSC_0413.NEF", "2026-11-18 09:00:01"), original("2026-11-19/DSC_0412.NEF", "2026-11-19 09:00:00")]
        let works = [work("DSC_0413-Edit.jpg", "2026-11-18 09:00:01"), work("DSC_0412.jpg", "2026-11-19 09:00:00"), work("x2DSC_0412y.jpg", "2026-11-18 09:00:00"), work("DSC_9999.jpg", "2026-11-18 09:00:00"), work("DSC_0412.jpg", "2026-11-20 09:00:00")]
        XCTAssertEqual(LifeDexBrowserModel.madeOf(works: works, originals: originals).map(\.path), ["2026-11-18/DSC_0413.NEF", "2026-11-19/DSC_0412.NEF", "2026-11-18/DSC_0412.NEF"], "by its name and day, also with something before and after it")
        // Ten thousand against ten thousand on one day: looked up, not gone through.
        let many = (0..<10_000).map { original("2026-11-18/DSC_\($0 + 10_000).NEF", "2026-11-18 09:00:00") }, made = (0..<10_000).map { work("DSC_\($0 + 10_000).jpg", "2026-11-18 09:00:00") }, from = ContinuousClock.now
        XCTAssertEqual(LifeDexBrowserModel.madeOf(works: made, originals: many).count, 10_000); XCTAssertLessThan(from.duration(to: .now), .seconds(3))
    }
    func testWhichSpeciesIsOpenIsNoPartOfWhatTheAtlasShows() {
        var state = LifeDexBrowsingState(), open = state; open.selectedID = taxon; open.path = [taxon]; open.scrollID = taxon
        XCTAssertEqual(state.shape, open.shape); state.search = "a"; XCTAssertNotEqual(state.shape, open.shape)
    }
    @MainActor func testFingersLeafAndLetGo() {
        let flow = SpeciesFlow(); flow.still = true; flow.stand(at: 2, of: 5)
        flow.touch(.began); XCTAssertFalse(flow.isAtRest)
        flow.touch(.moved(0.3, at: 10)); XCTAssertEqual(flow.near, 2); flow.touch(.moved(0.4, at: 10.2)); XCTAssertEqual(flow.near, 3)
        flow.touch(.ended(at: 10.6)); XCTAssertEqual(flow.near, 3); XCTAssertEqual(flow.position, 3); XCTAssertTrue(flow.isAtRest)
        flow.touch(.moved(2, at: 11)); XCTAssertEqual(flow.position, 3, "nothing without fingers on it")
    }
    @MainActor func testTheTrackpadIsHeardFromTheFingersComingDownToTheirLeaving() throws {
        func scroll(across: Int32, down: Int32, phase: Int64, momentum: Int64 = 0, continuous: Bool = true) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: continuous ? .pixel : .line, wheelCount: 2, wheel1: down, wheel2: across, wheel3: 0))
            if continuous { event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum) }
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        var heard: [String] = [], days = 0.0
        let catcher = LeafingScroll.Catcher()
        catcher.touch = { touch in switch touch { case .began: heard.append("down"); case .moved(let by, _): heard.append("move"); days += by; case .ended: heard.append("up") } }
        catcher.push = { _ in heard.append("push") }; catcher.notch = { heard.append("notch \($0)") }
        catcher.take(try scroll(across: 0, down: 0, phase: 1)); catcher.take(try scroll(across: -60, down: 2, phase: 2))
        // Leaning a little on the way: still across.
        catcher.take(try scroll(across: -2, down: 9, phase: 2)); catcher.take(try scroll(across: 0, down: 0, phase: 4))
        catcher.take(try scroll(across: -40, down: 0, phase: 0, momentum: 1)); catcher.take(try scroll(across: -20, down: 0, phase: 0, momentum: 2))
        XCTAssertEqual(heard, ["down", "move", "move", "up"], "what the system runs on by itself is not used"); XCTAssertEqual(days, 62 / Double(LeafingScroll.day), accuracy: 0.001)
        heard = []; catcher.take(try scroll(across: 0, down: -1, phase: 0, continuous: false)); XCTAssertEqual(heard, ["notch -1"])
    }
    func testEachPhotoBehindCanBePointedAt() {
        for size in sizes {
            let grid = SpeciesPageGeometry(page: size), ups = grid.peeps(open: true)
            XCTAssertLessThan(ups[2] + 6, grid.top, "\(size)"); for (open, hint) in zip(ups, grid.peeps(open: false)) { XCTAssertGreaterThanOrEqual(open, hint) }
            XCTAssertEqual(grid.peep(at: grid.middle, up: ups[0] / 2, count: 3), 0); XCTAssertEqual(grid.peep(at: grid.middle, up: (ups[0] + ups[1]) / 2, count: 3), 1); XCTAssertEqual(grid.peep(at: grid.middle, up: ups[2] + 3, count: 3), 2)
            XCTAssertNil(grid.peep(at: grid.middle, up: ups[0] + 10, count: 1), "only one is there"); XCTAssertNil(grid.peep(at: grid.middle - grid.cover / 2 + 2, up: 4, count: 3), "they are narrower"); XCTAssertNil(grid.peep(at: grid.middle, up: -1, count: 3))
        }
    }
    func testManyStrokesDoNotRunIntoOneBar() {
        for count in [2, 30, 60, 120, 240, 359, 480] {
            let step = SpeciesPageGeometry.step(count: count, room: 650, scale: 2), width = SpeciesPageGeometry.stroke(step: step, scale: 2)
            XCTAssertLessThan(width, step, "\(count)"); XCTAssertEqual((width * 2).rounded(), width * 2); XCTAssertLessThanOrEqual(step * CGFloat(count - 1), 650)
        }
        XCTAssertEqual(SpeciesPageGeometry.stroke(step: 7, scale: 2), 2)
        // Under the smallest cover and the largest, with more days than there is room for, they stay apart and under it.
        for room in [CGFloat(320), 444, 650] { for count in stride(from: 2, through: 3000, by: 7) {
            let (step, every) = SpeciesPageGeometry.strokes(count: count, room: room, scale: 2), apart = step * CGFloat(every), width = SpeciesPageGeometry.stroke(step: apart, scale: 2)
            XCTAssertLessThanOrEqual(step * CGFloat(count - 1), room, "\(count)"); XCTAssertLessThan(width, apart, "\(count)"); XCTAssertGreaterThanOrEqual(apart, 1); XCTAssertEqual((apart * 2).rounded(), apart * 2, accuracy: 0.001)
            XCTAssertGreaterThan(step * CGFloat(count - 1), min(room * 0.45, CGFloat(count - 1)), "\(count): not a short stump")
        } }
    }

    // MARK: Out of the cover and back

    func testThePhotoLiesOnItsCoverAsItIsCutThere() {
        let cover = CGRect(x: 400, y: 80, width: 600, height: 600)
        // A photo three by two of which the cover shows a square, a third of its width across from the left.
        let part = CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.6), whole = PhotoFlight.whole(of: part, on: cover)
        XCTAssertEqual(whole.width / whole.height, 1.5, accuracy: 0.001, "not pulled out of shape")
        XCTAssertEqual(whole.minX + part.minX * whole.width, cover.minX, accuracy: 0.01); XCTAssertEqual(whole.minY + part.minY * whole.height, cover.minY, accuracy: 0.01)
        XCTAssertEqual(part.width * whole.width, cover.width, accuracy: 0.01); XCTAssertEqual(PhotoFlight.whole(of: CGRect(x: 0, y: 0, width: 1, height: 1), on: cover), cover)
    }
    @MainActor func testOnThePageItselfThereIsNothingOnItsWay() {
        XCTAssertNil(PhotoFlight.never.way); XCTAssertFalse(PhotoFlight.never.isClosing)
        // Without a cover on screen the viewer is there at once, and closes at once.
        let page = SpeciesPageModel(), model = AppModel(); XCTAssertFalse(page.flight.closes(page: page, model: model)); XCTAssertFalse(page.flight.isClosing)
        page.flight.open(UUID(), photos: [], backTitle: "", page: page, model: model); XCTAssertTrue(model.isViewingPhoto); XCTAssertNil(page.flight.way)
    }

    // MARK: Under the pointer

    @MainActor private final class Clicked { var opened = 0, edited = 0, went = 0, changes = 0 }
    @MainActor func testTheButtonOnThePictureStaysUnderThePointer() throws {
        try PointerOnView.reaches()
        struct Row: View {
            let grid: SpeciesPageGeometry, clicked: Clicked
            @State private var over = false
            var body: some View {
                SpeciesCoverSurface(grid: grid, edit: over ? { clicked.edited += 1 } : nil) { _ in clicked.opened += 1 } point: { place in
                    let inside = place.map { $0.y >= 0 && abs($0.x - grid.middle) <= grid.cover / 2 } ?? false
                    if inside != over { over = inside; clicked.changes += 1 }
                }
            }
        }
        let grid = SpeciesPageGeometry(page: sizes[1]), clicked = Clicked(), over = SpeciesCoverSurface.over(grid), hand = PointerOnView(Row(grid: grid, clicked: clicked), size: CGSize(width: sizes[1].width, height: grid.cover + over))
        hand.move(to: CGPoint(x: grid.middle, y: over / 2)); XCTAssertEqual(clicked.changes, 0, "over the picture is not on it")
        hand.move(to: CGPoint(x: grid.middle, y: over + 200)); XCTAssertEqual(clicked.changes, 1)
        let button = CGPoint(x: grid.middle + grid.cover / 2 - 26, y: over + 26)
        // An odd number of times: a button that came and went would be away now.
        for step in 0..<9 { hand.move(to: CGPoint(x: button.x + CGFloat(step % 3), y: button.y)) }
        XCTAssertEqual(clicked.changes, 1, "on the button the pointer is still on the picture")
        hand.click(at: button); XCTAssertEqual(clicked.edited, 1); XCTAssertEqual(clicked.opened, 0)
        hand.close()
    }
    @MainActor func testALinkIsClickedOnItsArrowAndAroundItsWords() throws {
        try PointerOnView.reaches()
        let clicked = Clicked(), size = CGSize(width: 300, height: 100)
        let hand = PointerOnView(SpeciesLink("12 张成片") { clicked.went += 1 }.frame(width: size.width, height: size.height), size: size)
        let words = NSHostingController(rootView: SpeciesLink("12 张成片") { }).sizeThatFits(in: size), right = (size.width + words.width) / 2
        XCTAssertLessThan(words.height, 20, "its room is not taken from the page")
        hand.click(at: CGPoint(x: right + 10, y: 50)); XCTAssertEqual(clicked.went, 1, "the arrow")
        hand.click(at: CGPoint(x: right - 20, y: 50 - words.height / 2 - 4)); XCTAssertEqual(clicked.went, 2, "just over the words")
        hand.click(at: CGPoint(x: right + 40, y: 50)); XCTAssertEqual(clicked.went, 2)
        let only = CGRect(x: (size.width - words.width) / 2, y: 30, width: words.width, height: 40)
        hand.move(to: CGPoint(x: 5, y: 5)); XCTAssertEqual(hand.blue(in: only), 0)
        hand.move(to: CGPoint(x: right + 10, y: 50)); XCTAssertGreaterThan(hand.blue(in: only), 40, "the words turn blue with the arrow, not the arrow alone")
        hand.close()
    }

    // MARK: The days

    private let person = UUID(), taxon = UUID()
    private func visit(_ date: String, _ time: String?, _ list: String, count: SpeciesVisit.Count = .exact(1)) -> SpeciesVisit {
        SpeciesVisit(outing: OutingKey(personID: person, date: date, place: "source:L1", checklist: list), date: date, time: time, place: "青空市--月见湿地", latitude: 35.6, longitude: 139.7, region: "JP-12", count: count, slot: "litegr")
    }
    private func photo(_ taken: String, rating: Int64? = nil, featured: Bool = false) -> Photo {
        var fields = PhotoFields(originalFilename: "a.jpg", storedFilename: "a.jpg", relativePath: "a.jpg", sha256: UUID().uuidString)
        fields.captureLocal = taken; fields.rating = rating; fields.isFeatured = featured
        return Photo(id: UUID(), fields: fields, metadata: RecordMetadata(createdAt: Date(), updatedAt: Date(), revision: 1, originDeviceID: UUID(), deletedAt: nil))
    }
    @MainActor func testTheListOpensOnTheDayThePageWasOn() {
        let visits = (0..<360).map { (i: Int) -> SpeciesVisit in
            let year: Int = 2014 + i / 30, month: Int = 1 + (i % 30) / 3, date: Int = 1 + i % 3
            return visit(String(format: "%04d-%02d-%02d", year, month, date), "08:00", "S\(i)")
        }
        let days = SpeciesDay.made(visits: visits, works: [], originals: [], outings: [:])
        let years = Dictionary(grouping: days) { String($0.visit.date.prefix(4)) }.map { (year: $0.key, days: Array($0.value.reversed())) }.sorted { $0.year > $1.year }
        XCTAssertEqual(SpeciesSidePage.offset(of: days[359].id, years: years, height: 1000), 0, "the first row is in view as it is")
        // Eleven whole years of 30 rows above it, and 29 rows of its own.
        let year: CGFloat = 36 + 30 * 36 - 12, above: CGFloat = 48 + 36 + 24, middle: CGFloat = above + 11 * year + 24 + 29.5 * 36
        XCTAssertEqual(SpeciesSidePage.offset(of: days[0].id, years: years, height: 1000), middle - 500, accuracy: 0.01)
    }
    func testTheCardTakesTheBestRatedOfPhotosNobodyPutAboveEachOther() {
        let early = photo("2026-02-14T07:00:00"), later = photo("2026-11-18T07:00:00"), after = photo("2026-11-18T08:00:00")
        XCTAssertEqual(LifeDexBrowserModel.best(of: [early, after, later]) { _ in nil }?.id, later.id, "the latest day, and of that day the first")
        XCTAssertEqual(LifeDexBrowserModel.best(of: [early, after, later]) { $0.id == early.id ? 0.9 : 0.4 }?.id, early.id)
        XCTAssertEqual(LifeDexBrowserModel.best(of: [early, after, later]) { $0.id == after.id ? 0.9 : nil }?.id, after.id)
    }
    func testAPhotoBelongsToTheVisitUnderWayWhenItWasTaken() {
        let visits = [visit("2026-11-18", "08:00", "S1"), visit("2026-11-18", "14:00", "S2"), visit("2026-12-02", "10:00", "S3")]
        let morning = photo("2026-11-18T09:12:00"), noon = photo("2026-11-18T14:30:00"), alone = photo("2026-11-20T07:00:00")
        let days = SpeciesDay.made(visits: visits, works: [noon, alone, morning], originals: [], outings: ["2026-11-20": [visit("2026-11-20", "06:30", "S9", count: .unlisted)]])
        XCTAssertEqual(days.map(\.visit.date), ["2026-11-18", "2026-11-18", "2026-11-20", "2026-12-02"])
        XCTAssertEqual(days.map { $0.works.map(\.id) }, [[morning.id], [noon.id], [alone.id], []]); XCTAssertEqual(days[2].visit.count, .unlisted, "photographed, but on no list that day")
    }
    /// Opened from its wall, the viewer goes the way the wall is read: the latest first, the photo clicked at the upper left the first along the foot.
    @MainActor func testThePhotosOfTheWallAreGoneThroughAsTheyStandThere() {
        let early = photo("2026-11-18T09:00:00"), later = photo("2026-11-18T14:00:00"), last = photo("2026-12-02T10:00:00"), undated = photo("")
        let days = SpeciesDay.made(visits: [visit("2026-11-18", "08:00", "S1"), visit("2026-11-25", "08:00", "S2"), visit("2026-12-02", "08:00", "S3")], works: [early, later, last], originals: [], outings: [:])
        XCTAssertEqual(SpeciesSidePage.inOrder(days, undated: [undated]).map(\.id), [last.id, later.id, early.id, undated.id])
    }
    func testTheBestPhotoOfADay() {
        let first = photo("2026-11-18T09:00:00"), sharp = photo("2026-11-18T09:01:00"), starred = photo("2026-11-18T09:02:00", rating: 3), chosen = photo("2026-11-18T09:03:00", featured: true)
        XCTAssertEqual(SpeciesDay.best([sharp, first]) { _ in nil }?.id, first.id, "the first taken when nothing says more")
        XCTAssertEqual(SpeciesDay.best([first, sharp]) { $0.id == sharp.id ? 0.9 : 0.2 }?.id, sharp.id); XCTAssertEqual(SpeciesDay.best([first, sharp, starred]) { $0.id == sharp.id ? 0.9 : nil }?.id, starred.id)
        XCTAssertEqual(SpeciesDay.best([first, sharp, starred, chosen]) { _ in 1 }?.id, chosen.id); XCTAssertNil(SpeciesDay.best([]) { _ in nil })
    }
    func testThePageOpensOnTheDayOfThePhotoItWasOpenedBy() {
        let a = photo("2026-11-18T09:00:00"), b = photo("2026-11-19T09:00:00")
        let days = SpeciesDay.made(visits: [visit("2026-11-18", "08:00", "S1"), visit("2026-11-19", "08:00", "S2"), visit("2026-12-02", "08:00", "S3")], works: [a, b], originals: [], outings: [:])
        XCTAssertEqual(SpeciesDay.start(days, photo: a.id, card: .work(b.id, nil)), 0); XCTAssertEqual(SpeciesDay.start(days, photo: nil, card: .work(b.id, nil)), 1)
        XCTAssertEqual(SpeciesDay.start(days, photo: nil, card: nil), 2, "without a photo on the last sighting"); XCTAssertEqual(SpeciesDay.start([], photo: nil, card: nil), 0)
    }

    // MARK: Sky and faces

    func testTheSunStandsWhereItDid() throws {
        // Tokyo, midsummer noon and an early winter evening; Bangkok near the equinox.
        XCTAssertEqual(try XCTUnwrap(SunHeight.degrees(date: "2026-06-21", time: "11:45", latitude: 35.68, longitude: 139.77, region: "JP-13")), 77.7, accuracy: 0.6)
        XCTAssertLessThan(try XCTUnwrap(SunHeight.degrees(date: "2026-12-21", time: "17:30", latitude: 35.68, longitude: 139.77, region: "JP-13")), -8)
        XCTAssertEqual(try XCTUnwrap(SunHeight.degrees(date: "2026-03-20", time: "12:25", latitude: 13.75, longitude: 100.5, region: "TH-10")), 76.2, accuracy: 0.8)
        XCTAssertEqual(SunHeight.zone(longitude: 87.6, region: "CN-65"), 8, "one time for the whole country"); XCTAssertNil(SunHeight.degrees(date: "2026-13-01", time: "10:00", latitude: 0, longitude: 0))
    }
    func testAGroundIsAlwaysAsLightWhateverThePicture() {
        for tint in [Tint(20, 90, 200), Tint(240, 240, 240), Tint(60, 50, 10)] {
            XCTAssertEqual(tint.ground(dark: false).middle, 238, accuracy: 0.01); XCTAssertEqual(tint.ground(dark: true).middle, 27, accuracy: 0.01); XCTAssertLessThanOrEqual(tint.ground(dark: false).strength, 16.01)
        }
        XCTAssertLessThan(SkyLight.colors(sun: -12, dark: false)[0].middle, SkyLight.colors(sun: 40, dark: false)[0].middle)
    }
    func testWhereAPictureIsNotThereItsPlaceCanBeSeen() {
        for dark in [false, true] { XCTAssertGreaterThan(abs(Tint.plate(dark: dark).middle - Tint.plain(dark: dark).middle), 14) }
    }
    func testNamesAreSetInTheFaceOfTheirLanguageAndFit() {
        XCTAssertEqual(SpeciesFace.of("白鹭"), .chinese); XCTAssertEqual(SpeciesFace.of("コサギ"), .japanese); XCTAssertEqual(SpeciesFace.of("Little Egret"), .latin); XCTAssertEqual(SpeciesFace.of("朱鷺", language: .japanese), .japanese)
        let long = SpeciesFace.latin.title("Black-throated Blue-and-white Flycatcher of the Mountains", in: 324)
        XCTAssertEqual(long.lines.count, 1); XCTAssertGreaterThanOrEqual(long.size, 29 * 0.6 - 0.5)
        XCTAssertEqual(SpeciesFace.chinese.title("白鹭", in: 324).size, 28)
        let two = SpeciesFace.latin.title("Taiga/Red-breasted Flycatcher (Siberian/European and some more)", in: 260); XCTAssertEqual(two.lines.count, 2)
    }
    func testAPlaceIsWrittenWithoutEBirdsHyphens() {
        XCTAssertEqual(SpeciesText.place("青空市--月见湿地"), "青空市\u{3000}月见湿地"); XCTAssertEqual(SpeciesText.place("Aozora--Shiokaze Beach"), "Aozora, Shiokaze Beach")
    }
}

/// Moves and clicks in a view without the real pointer: hovering comes to a hosting view through its own tracking area.
/// Buttons answer these clicks; a tap gesture does not, so a picture's own click is tried in the app.
@MainActor private final class PointerOnView {
    private let window: NSWindow, host: NSView, height: CGFloat
    private var entered = false
    init(_ view: some View, size: CGSize) {
        // Off the screen: in its corner the real pointer went over it now and then.
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; host = NSHostingView(rootView: view); height = size.height
        window.contentView = host; window.orderBack(nil); host.layoutSubtreeIfNeeded(); wait(0.2)
    }
    func close() { window.close() }
    /// While somebody types or moves about in another app, macOS now and then lets no hovering through to a window behind, a plain view's
    /// neither: the test waits for it, and says so when it does not come.
    static func reaches() throws {
        @MainActor final class Seen { var count = 0 }
        for _ in 0..<12 {
            let seen = Seen(), hand = PointerOnView(Color.white.onHover { if $0 { seen.count += 1 } }, size: CGSize(width: 100, height: 100))
            hand.move(to: CGPoint(x: 50, y: 50)); hand.close()
            if seen.count > 0 { return }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        throw XCTSkip("macOS lets no hovering through just now, not even to a plain view.")
    }
    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
    private func event(_ type: NSEvent.EventType, _ at: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: at.x, y: height - at.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
    }
    func move(to place: CGPoint) {
        for area in host.trackingAreas {
            guard let owner = area.owner as? NSResponder else { continue }
            if !entered {
                owner.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: CGPoint(x: place.x, y: height - place.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                                context: nil, eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil)!)
            }
            owner.mouseMoved(with: event(.mouseMoved, place))
        }
        entered = true; wait(0.05)
    }
    /// How many points of a part are blue.
    func blue(in part: CGRect) -> Int {
        wait(0.3)
        guard let map = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return -1 }
        host.cacheDisplay(in: host.bounds, to: map)
        let scale = CGFloat(map.pixelsWide) / host.bounds.width; var count = 0
        for y in Int(part.minY * scale)..<Int(part.maxY * scale) { for x in Int(part.minX * scale)..<Int(part.maxX * scale) {
            if let color = map.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5, color.blueComponent - color.redComponent > 0.3 { count += 1 }
        } }
        return count
    }
    func click(at place: CGPoint) {
        window.sendEvent(event(.leftMouseDown, place)); wait(0.03); window.sendEvent(event(.leftMouseUp, place)); wait(0.1)
    }
}
