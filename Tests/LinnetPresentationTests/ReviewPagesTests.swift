@testable import LinnetCore
import SwiftUI
import XCTest

/// What the pages of the year in review are laid out by.
@MainActor final class ReviewPagesTests: XCTestCase {
    override func tearDown() { InterfaceLanguage.use(.chinese) }

    /// As many pictures as the number says, none on another, whatever the number.
    func testANumberIsStrungWithExactlyAsManyPictures() {
        for n in [1, 4, 7, 11, 20, 60, 129, 531] {
            let layout = ReviewNumber.layout(n), box = CGRect(x: 64, y: 134, width: 1152, height: 440), placed = ReviewNumber.places(layout, in: box)
            XCTAssertEqual(placed.at.count, n)
            for p in placed.at { XCTAssertTrue(box.insetBy(dx: -0.5, dy: -0.5).contains(p), "\(n)") }
            var near = CGFloat.greatestFiniteMagnitude
            for i in 0..<n { for j in (i + 1)..<max(i + 1, n) { near = min(near, hypot(placed.at[i].x - placed.at[j].x, placed.at[i].y - placed.at[j].y)) } }
            if n > 1 { XCTAssertGreaterThanOrEqual(near, placed.size * 0.99, "\(n)") }
        }
    }
    /// Twelve columns and two gutters under the picture fit the smallest window and a large one, with room for the dots.
    func testTheGridFitsEveryWindow() {
        for size in [CGSize(width: 980, height: 640), CGSize(width: 1280, height: 800), CGSize(width: 1280, height: 872), CGSize(width: 1800, height: 1130), CGSize(width: 2560, height: 1330)] {
            let grid = ReviewGrid(size)
            XCTAssertEqual(grid.x(11) + grid.column, size.width - grid.margin, accuracy: 0.01)
            XCTAssertLessThanOrEqual(grid.bottom, size.height - 39.9); XCTAssertGreaterThan(grid.foot - grid.top, grid.noteLine - grid.top)
        }
    }
    /// White words can be read on every year's ground, and each year has a bird of its own.
    func testEveryYearHasItsOwnReadableColours() {
        var names = Set<String>()
        for year in 2026..<2051 {
            let palette = ReviewPalette.of(year: year); names.insert(palette.name)
            for ground in palette.grounds { XCTAssertGreaterThan(ReviewPalette.contrast(0xFFFFFF, ground), 4.5, "\(year)") }
            XCTAssertGreaterThan(ReviewPalette.contrast(palette.bright, palette.grounds[1]), 4.5, "\(year)")
            // The small feather in the atlas can be told from its cell in both appearances.
            XCTAssertGreaterThanOrEqual(ReviewPalette.contrast(palette.mark(dark: true), 0x232323), 2.6, "\(year)")
            XCTAssertGreaterThanOrEqual(ReviewPalette.contrast(palette.mark(dark: false), 0xF5F5F5), 2.0, "\(year)")
            // The charts of the statistics page, on the card of either appearance.
            XCTAssertGreaterThanOrEqual(ReviewPalette.contrast(palette.bars.light, 0xF5F5F5), 3.2, "\(year)")
            XCTAssertGreaterThanOrEqual(ReviewPalette.contrast(palette.bars.dark, 0x232323), 3.9, "\(year)")
        }
        XCTAssertEqual(names.count, 25); XCTAssertEqual(ReviewPalette.of(year: 2026).name, "赤胸朱顶雀"); XCTAssertEqual(ReviewPalette.of(year: 2051), ReviewPalette.of(year: 2026))
        // Years before the first run backwards through the list.
        XCTAssertEqual(ReviewPalette.of(year: 2025).bird, "pitta"); XCTAssertEqual(ReviewPalette.of(year: 2001), ReviewPalette.of(year: 2026)); XCTAssertEqual(ReviewPalette.of(year: 1990).bird, ReviewPalette.of(year: 2040).bird)
    }
    func testHoursDaysAndSpans() {
        XCTAssertEqual(ReviewText.hours("06:10", 65), "06:10 – 07:15"); XCTAssertEqual(ReviewText.hours("23:30", 60), "23:30 – 00:30")
        XCTAssertEqual(ReviewText.hours("06:10", nil), "06:10"); XCTAssertNil(ReviewText.hours(nil, 65))
        XCTAssertEqual(ReviewText.days("2026-05-02", "2026-05-02"), "5月2日"); XCTAssertEqual(ReviewText.days("2026-05-02", "2026-05-05"), "5月2日 – 5月5日")
        XCTAssertEqual(ReviewText.weekday("2026-06-30"), "星期二"); XCTAssertEqual(ReviewText.weekday("2024-02-29"), "星期四")
        XCTAssertEqual(ReviewText.while_(12), "12 天"); XCTAssertEqual(ReviewText.while_(95), "3 个月"); XCTAssertEqual(ReviewText.while_(730), "2 年"); XCTAssertEqual(ReviewText.while_(840), "2.3 年")
    }
    /// The large date: the figures large and what they count small; in English the month goes before the day.
    func testTheLargeDate() {
        XCTAssertEqual(ReviewText.large(month: 6, day: 30).map(\.text), ["6", "月", "30", "日"]); XCTAssertEqual(ReviewText.large(month: 6, day: 30).map(\.large), [true, false, true, false])
        InterfaceLanguage.use(.english)
        XCTAssertEqual(ReviewText.large(month: 6, day: 30).map(\.large), [false, true]); XCTAssertEqual(ReviewText.large(month: 6).count, 1)
    }
    /// Nothing is written over: a file already there gives the next one another name.
    func testAnExportedPictureNeverReplacesAnother() throws {
        let folder = TestFolder.url.appendingPathComponent("stamps-" + UUID().uuidString, isDirectory: true); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("2026-1-年度回顾.jpg"); XCTAssertEqual(ReviewStampsModel.free(url), url)
        try Data().write(to: url); XCTAssertEqual(ReviewStampsModel.free(url).lastPathComponent, "2026-1-年度回顾 2.jpg")
        try Data().write(to: ReviewStampsModel.free(url)); XCTAssertEqual(ReviewStampsModel.free(url).lastPathComponent, "2026-1-年度回顾 3.jpg")
    }
    /// The paper has its holes along all four sides and whole corners.
    func testTheStampIsPerforated() {
        for shape in [ReviewStamp.Shape.tall, .wide] {
            let size = shape.paper, paper = ReviewStamp.perforated(size)
            for p in [CGPoint(x: 1, y: 1), CGPoint(x: size.width - 1, y: 1), CGPoint(x: 1, y: size.height - 1), CGPoint(x: size.width / 2, y: size.height / 2)] { XCTAssertTrue(paper.contains(p)) }
            let missing = stride(from: 0.5, to: size.width, by: 1).filter { !paper.contains(CGPoint(x: $0, y: 1)) }.count
            XCTAssertGreaterThan(Double(missing) / size.width, 0.5); XCTAssertLessThan(Double(missing) / size.width, 0.75)
        }
    }
    /// The mark below the paper: whole, clear of the paper and of the edge in both shapes, and to be read on every year's ground.
    func testTheMarkStandsClearBelowTheStamp() {
        let word = LinnetMark.word.boundingRect, bird = LinnetMark.bird.boundingRect
        XCTAssertEqual(word.minX, 0, accuracy: 0.5); XCTAssertEqual(word.maxX, LinnetMark.wordWidth, accuracy: 1); XCTAssertEqual(word.minY, -730, accuracy: 1); XCTAssertEqual(word.maxY, 12, accuracy: 1)
        XCTAssertEqual(bird.width, 691.6, accuracy: 1); XCTAssertEqual(bird.height, 451.9, accuracy: 1)
        // The letters are open where they should be: the stem of the L is ink, the corner beside it is not.
        XCTAssertTrue(LinnetMark.word.contains(CGPoint(x: 60, y: -400))); XCTAssertFalse(LinnetMark.word.contains(CGPoint(x: 300, y: -400)))
        let size = LinnetMark.size(ReviewSheetMaker.cap)
        XCTAssertGreaterThan(ReviewStamp.around - ReviewSheetMaker.up - size.height / 2, 24); XCTAssertGreaterThan(ReviewSheetMaker.up - size.height / 2, 24)
        for shape in [ReviewStamp.Shape.tall, .wide] { XCTAssertLessThan(size.width, shape.paper.width / 4) }
        for year in 2026..<2051 { let palette = ReviewPalette.of(year: year); XCTAssertGreaterThan(ReviewPalette.contrast(palette.quill, palette.grounds[0]), 5.5, "\(year)") }
    }
    /// A feather for every week, the middle one on top, none of them wider than there is room for.
    func testTheTailHasAFeatherForEveryWeek() {
        let weeks = (0..<36).map { i in YearReview.Week(first: "2026-01-01", last: "2026-01-01", outings: 1, species: 5 + i, new: i % 3, places: []) }, tail = ReviewTail(weeks)
        XCTAssertEqual(Set(tail.feathers.map(\.index)), Set(0..<36)); XCTAssertLessThan(abs(tail.feathers.last!.angle), 3); XCTAssertEqual(tail.feathers.filter { $0.eye != nil }.count, weeks.filter { $0.new > 0 }.count)
        let box = tail.bounds; XCTAssertLessThan(box.width, 860); XCTAssertLessThan(box.height, 440)
    }
    /// A year with few new birds shows them large: under the words at the upper right, in the page and none on another, in every window.
    func testFewBirdsStandClearOfTheWords() {
        // The written number is not looked at here, and takes long to lay out: one does for all.
        let number = ReviewNumber.layout(1)
        for n in 1...19 {
            let model = ReviewSpeciesModel(content(birds: n), all: number, new: number); XCTAssertTrue(model.isFew)
            for size in [CGSize(width: 980, height: 640), CGSize(width: 1280, height: 800), CGSize(width: 1200, height: 750), CGSize(width: 1800, height: 1130), CGSize(width: 2560, height: 1330)] {
                let grid = ReviewGrid(size); model.layout(grid)
                let r = model.discNew / 2, places = model.birds.map { $0.own ?? $0.home }, words = grid.titleLine + CGFloat(grid.pick(24, 24, 32)) + grid.noteSize * 0.3
                XCTAssertGreaterThan(r, 24, "\(n) \(size)"); XCTAssertEqual(places.count, n)
                for (i, p) in places.enumerated() {
                    XCTAssertGreaterThan(p.y - r, words + 8, "\(n) \(size)"); XCTAssertLessThanOrEqual(p.y + r, grid.foot + 0.5, "\(n) \(size)")
                    XCTAssertGreaterThanOrEqual(p.x - r, grid.x(4) - 0.5); XCTAssertLessThanOrEqual(p.x + r, grid.width - grid.margin + 0.5)
                    for q in places.dropFirst(i + 1) { XCTAssertGreaterThanOrEqual(hypot(p.x - q.x, p.y - q.y), 2 * r - 0.01, "\(n) \(size)") }
                }
            }
        }
    }
    /// A place's name stands clear of what is there; where it may cross the lines, over as few of them as can be.
    func testAPlacesNameFindsRoomBesideItsDot() {
        let room = CGRect(x: 0, y: 0, width: 400, height: 400), size = CGSize(width: 80, height: 30), boxes = ReviewNamePlace.around(CGPoint(x: 200, y: 200), 8, size).map { CGRect(origin: $0.at, size: size) }
        func choose(last: Int? = nil, taken: [CGRect] = [], lines: [CGRect] = [], crosses: Bool = false) -> Int? { ReviewNamePlace.choose(boxes, last: last, room: room, taken: taken, lines: lines, crosses: crosses) }
        XCTAssertEqual(boxes.count, 8); XCTAssertEqual(choose(), 0); XCTAssertEqual(choose(last: 3), 3, "it keeps its side")
        XCTAssertEqual(choose(taken: [boxes[0]]), 1); XCTAssertNil(choose(taken: [room], crosses: true), "never over a dot or another name")
        // A line through every place: two parts of it at the first, one at the others.
        let lines = boxes.map { CGRect(x: $0.midX, y: $0.midY, width: 1, height: 1) } + [CGRect(x: boxes[0].maxX - 3, y: boxes[0].midY, width: 1, height: 1)]
        XCTAssertNil(choose(lines: lines)); let over = choose(lines: lines, crosses: true); XCTAssertNotNil(over); XCTAssertNotEqual(over, 0)
        XCTAssertEqual(ReviewNamePlace.cut("Tsukimi Wetland Park", to: 14), "Tsukimi Wetla…"); XCTAssertEqual(ReviewNamePlace.cut("Shiokaze Kaigan", to: 10), "Shiokaze…"); XCTAssertEqual(ReviewNamePlace.cut("潮風海岸", to: 8), "潮風海岸")
    }
    /// Two parks of one name say their towns on the map, and only they; where the towns are the names, two places of one town have their own.
    func testPlacesOfOneNameAreToldApart() throws {
        let now = Date(), person = Person(id: UUID(), displayName: "Hana Tori", photographerCode: "HT", isActive: true, metadata: RecordMetadata(createdAt: now, updatedAt: now, revision: 1, originDeviceID: UUID(), deletedAt: nil))
        func said(_ places: [(name: String, latitude: Double, longitude: Double)], regions: [String] = []) throws -> [String] {
            let outings = places.enumerated().map { i, place in Outing(id: OutingKey(personID: person.id, date: "2026-0\(i + 1)-05", place: "P\(i)", checklist: "S\(i)"), person: person, placeName: place.name, latitude: place.latitude, longitude: place.longitude, regionCode: regions.isEmpty ? "JP-13" : regions[i], checklists: [], species: []) }
            let review = YearReview.make(year: 2026, outings: outings, entries: [], works: [], today: "2026-12-26"), earth = ReviewEarth(places: review.places.map { ($0.latitude, $0.longitude) }, regions: [])
            let model = try XCTUnwrap(ReviewPlacesModel(review, earth: earth, palette: .of(year: 2026))); XCTAssertEqual(model.beads.count, places.count, "all apart")
            return model.beads.map { $0.name + "|" + $0.note }.sorted()
        }
        XCTAssertEqual(try said([("青空市--月見湿地公園", 35.70, 139.40), ("星野町--月見湿地公園", 35.80, 139.10), ("青空市--潮風海岸", 35.90, 139.50)]), ["月見湿地公園|星野町 · 1 天", "月見湿地公園|青空市 · 1 天", "潮風海岸|1 天"])
        XCTAssertEqual(try said([("青空市--月見湿地公園", 35.70, 139.40), ("青空市--潮風海岸", 36.70, 139.40), ("白浜村--珊瑚礁", 26.20, 127.70)]), ["月見湿地公園|青空市 · 1 天", "潮風海岸|青空市 · 1 天", "白浜村|1 天"])
        // Without a town in the name there is the region, where it differs.
        let parks = [("TEST Park", 35.70, 139.40), ("TEST Park", 36.40, 139.10)]
        XCTAssertEqual(try said(parks), ["TEST Park|1 天", "TEST Park|1 天"])
        XCTAssertEqual(try said(parks, regions: ["JP-13", "JP-10"]), ["\(OutingRegions.name(code: "JP-10")) · 1 天", "\(OutingRegions.name(code: "JP-13")) · 1 天"].map { "TEST Park|" + $0 }.sorted())
    }
    /// A window closed over the review puts it away; another window, or a panel, does not.
    func testTheReviewGoesWithItsWindow() async throws {
        let app = AppModel(), cover = ReviewCover(content()); cover.frame = CGRect(x: 0, y: 0, width: 600, height: 300)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        let anchor = ReviewLayer.Anchor(); window.contentView?.addSubview(anchor)
        app.openReview(cover, words: AnyView(EmptyView())); anchor.show(try XCTUnwrap(app.review), app); XCTAssertTrue(ReviewWindowLayer.current?.window === window)
        let other = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false); other.isReleasedWhenClosed = false
        other.close(); XCTAssertNotNil(app.review)
        window.close(); XCTAssertNotNil(app.review, "not while the window is taken down")
        try await Task.sleep(for: .milliseconds(50)); XCTAssertNil(app.review); XCTAssertNil(app.reviewWords)
        // It opens again in the next one.
        app.openReview(cover, words: AnyView(EmptyView())); XCTAssertNotNil(app.review)
    }
    /// Birds of one year, twenty-six when not said otherwise, without photos.
    private func content(outings: [Outing] = [], birds: Int = 26) -> ReviewContent {
        let life = (1...birds).map { YearReview.Entry(taxonID: UUID(), number: $0, firstDate: String(format: "2026-%02d-05", ($0 + 1) / 3 + 1)) }, app = AppModel()
        return ReviewContent(YearReview.make(year: 2026, outings: outings, entries: life, works: [], today: "2026-12-26"), person: "Hana Tori", works: [], model: app, browser: app.personalLifeDex, preference: .chinese)
    }
    /// Another milestone chosen while the figures still roll: they go on from the number they show, and the photo not reached yet is not shown.
    func testAMilestoneChosenOnTheWayGoesOnFromTheNumberShown() throws {
        let model = try XCTUnwrap(ReviewMilestonesModel(content())); XCTAssertEqual(model.items.map(\.milestone.count), [10, 25])
        model.go(0); try XCTSkipUnless(model.runner.isRunning, "no screen, or motion is reduced")
        XCTAssertFalse(model.moment.short, "the last one had been reached"); XCTAssertNil(model.moment.rolls)
        model.moment.t = 500; let shown = model.count(model.moment); XCTAssertGreaterThan(shown, 10); XCTAssertLessThan(shown, 25)
        model.go(1); XCTAssertTrue(model.moment.short); XCTAssertEqual(model.count(model.moment), shown, accuracy: 0.001)
        model.moment.t = ReviewMilestonesModel.look + ReviewMilestonesModel.dive; model.go(0); XCTAssertFalse(model.moment.short)
        model.rest(); XCTAssertEqual(model.moment.to, 0)
    }
    /// However it is closed a photo goes back into its place first, and a page turned away from has none open when one comes back.
    func testAPhotoGoesBackIntoItsPlace() async throws {
        let model = ReviewSpeciesModel(content(), all: ReviewNumber.layout(26), new: ReviewNumber.layout(26))
        model.grow(); XCTAssertFalse(model.isGrown)
        model.open(3); model.grow(); XCTAssertEqual(model.opened, 3); XCTAssertTrue(model.isGrown)
        model.close(); XCTAssertFalse(model.isGrown); XCTAssertEqual(model.opened, 3, "it is still on its way"); model.grow(); XCTAssertFalse(model.isGrown)
        try await Task.sleep(for: .seconds(ReviewFill.lasts + 0.3)); XCTAssertNil(model.opened)
        model.open(5); model.grow(); model.close(); model.putAway(); XCTAssertNil(model.opened); model.open(6); model.grow()
        try await Task.sleep(for: .seconds(ReviewFill.lasts + 0.3)); XCTAssertEqual(model.opened, 6, "the one closed before does not close the next"); XCTAssertTrue(model.isGrown)
    }
    /// The year goes by once, always forward and never with nothing to see, and stops at its last month, also when it is skipped.
    func testTheYearGoesByOnceAndStopsAtItsLastMonth() {
        let now = Date(), person = Person(id: UUID(), displayName: "Hana Tori", photographerCode: "HT", isActive: true, metadata: RecordMetadata(createdAt: now, updatedAt: now, revision: 1, originDeviceID: UUID(), deletedAt: nil))
        let outings = (1...9).map { m in Outing(id: OutingKey(personID: person.id, date: "2026-0\(m)-05", place: "park", checklist: "S\(m)"), person: person, placeName: "park", latitude: 35, longitude: 139, regionCode: "JP-13", checklists: [OutingChecklist(id: UUID(), submissionID: "S\(m)", startTime: "08:00", durationMinutes: 90, distanceKilometers: nil)], species: []) }
        let model = ReviewMonthsModel(content(outings: outings)), last = model.content.review.openingMonth; XCTAssertEqual(last, 8); XCTAssertEqual(model.current, last)
        XCTAssertTrue(model.tour(at: 0)); XCTAssertTrue(model.isPassing); XCTAssertEqual(model.current, 0); XCTAssertEqual(model.said, 0)
        var seen = [0], frame = 0.0, t = 0.0
        while model.tour(at: t), t < 9000 {
            XCTAssertGreaterThanOrEqual(model.frame, frame); frame = model.frame
            if model.current != seen.last { seen.append(model.current) }
            XCTAssertGreaterThan((0..<12).map { model.passing($0).opacity }.max()!, 0.99, "\(t)"); t += 1000 / 60
        }
        XCTAssertEqual(seen, Array(0...8)); XCTAssertGreaterThan(t, 2500); XCTAssertLessThan(t, 4500)
        XCTAssertEqual(model.said, 1, accuracy: 0.001); XCTAssertEqual(model.light(11), 1, accuracy: 0.001)
        model.rest(); XCTAssertFalse(model.isPassing); XCTAssertEqual(model.current, last)
        model.show(2); _ = model.tour(at: 0); XCTAssertFalse(model.isPassing); XCTAssertEqual(model.current, 2, "it goes by only once")
        let other = ReviewMonthsModel(model.content); _ = other.tour(at: 0); _ = other.tour(at: 1500); other.show(1); XCTAssertNotEqual(other.current, last)
        other.rest(); XCTAssertEqual(other.current, last)
    }
}
