import XCTest
import LinnetCore
import SwiftUI

final class PhotoTimelineTests: XCTestCase {
    /// Records have no public memberwise initialiser, so a photo is decoded the way the store hands them over.
    private func photo(_ captured: String?) -> Photo {
        var fields = PhotoFields(originalFilename: "a.jpg", storedFilename: "a.jpg", relativePath: "a.jpg", sha256: UUID().uuidString)
        fields.captureLocal = captured
        let encodedFields = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(fields))
        let record: [String: Any] = ["id": UUID().uuidString, "fields": encodedFields,
                                     "metadata": ["createdAt": 0, "updatedAt": 0, "revision": 1, "originDeviceID": UUID().uuidString]]
        return try! JSONDecoder().decode(Photo.self, from: JSONSerialization.data(withJSONObject: record))
    }

    func testAPhotoIsSpokenByItsSpeciesAndDayNeverItsFileName() {
        XCTAssertEqual(PhotoSpokenName.text(photo("2026-11-19T15:02:56"), name: "白鹭"), "白鹭，2026年11月19日")
        XCTAssertEqual(PhotoSpokenName.text(photo("2026-11-19T15:02:56"), name: nil), "照片，2026年11月19日")
        XCTAssertEqual(PhotoSpokenName.text(photo(nil), name: "白鹭"), "白鹭，日期不明")
    }
    func testTheSystemsMenuTitlesTakeASpaceBeforeTheAppsName() {
        let app = "Linnet"
        XCTAssertEqual(AtlasMenuTitles.spaced("关于Linnet", app: app), "关于 Linnet")
        XCTAssertEqual(AtlasMenuTitles.spaced("退出 Linnet", app: app), "退出 Linnet")
        XCTAssertEqual(AtlasMenuTitles.spaced("Linnet", app: app), "Linnet")
        XCTAssertEqual(AtlasMenuTitles.spaced("隐藏其他", app: app), "隐藏其他")
    }

    /// Choosing a photo draws the wall again; its days are worked out only for other photos, outings or another order, and its places for another page.
    @MainActor func testTheWallIsWorkedOutOnceForTheSamePhotos() {
        let wall = WallContents(), photos = (1...40).map { photo(String(format: "2026-11-%02dT08:00:00", $0 % 9 + 1)) }
        let page = PhotoWallPlan.Page(width: 1200, limit: 1600, inset: 28, isIndexed: true, size: 1)
        for _ in 0..<3 { wall.take(photos, outings: [], oldestFirst: false, counts: nil) }
        XCTAssertEqual(wall.made, 1); XCTAssertEqual(wall.days.count, 9); XCTAssertEqual(wall.ids.map(\.id), wall.days.map(\.id)); XCTAssertEqual(wall.ids.map(\.photos.count).reduce(0, +), 40); XCTAssertEqual(wall.index.count, 9)
        let plans = wall.plans(page, drawer: 320); XCTAssertEqual(plans.plain, PhotoWallPlan(page, days: wall.entries, isOpen: false, drawer: 320)); XCTAssertEqual(plans.open, PhotoWallPlan(page, days: wall.entries, isOpen: true, drawer: 320))
        var other = page; other.width = 900; XCTAssertNotEqual(wall.plans(other, drawer: 320).plain, plans.plain)
        wall.take(photos, outings: [], oldestFirst: true, counts: nil); XCTAssertEqual(wall.made, 2); XCTAssertEqual(wall.days.first?.id, "2026-11-01"); XCTAssertNotEqual(wall.plans(page, drawer: 320).plain, plans.plain)
        wall.take(photos + [photo("2026-12-01T08:00:00")], outings: [], oldestFirst: true, counts: nil); XCTAssertEqual(wall.made, 3); XCTAssertEqual(wall.days.last?.id, "2026-12-01")
        wall.take(photos, outings: [], oldestFirst: true, counts: ["2026-11-01": 3, "2026-01-01": 5]); XCTAssertEqual(wall.index.map(\.id), ["2026-01-01", "2026-11-01"], "the days not read yet too")
    }
    /// The index covers every photo, read or not: a line a day, and with more days than there is room for a month, a season, a year.
    @MainActor func testTheIndexCoversEveryPhotoWithAsFineLinesAsThereIsRoomFor() throws {
        let counts = ["2026-12-02": 3, "2026-10-05": 150, "2026-10-01": 50, "2025-05-21": 40, "2025-04-02": 7, "": 9]
        let days = PhotoIndexDay.ordered(counts, outings: [], oldestFirst: false)
        XCTAssertEqual(days.map(\.id), ["2026-12-02", "2026-10-05", "2026-10-01", "2025-05-21", "2025-04-02"], "a photo without a date has no line")
        XCTAssertEqual(days.map(\.before), [0, 3, 153, 203, 243])
        XCTAssertEqual(PhotoIndexDay.ordered(counts, outings: [], oldestFirst: true).first?.id, "2025-04-02")
        func lines(_ room: Int) -> [PhotoIndexEntry] { PhotoIndexEntry.fitting(days, room: room) }
        XCTAssertEqual(lines(5).map(\.step), Array(repeating: .day, count: 5)); XCTAssertEqual(lines(4).map(\.id), ["2026-12", "2026-10", "2025-05", "2025-04"])
        XCTAssertEqual(lines(3).map(\.id), ["2026/3", "2025/1"]); XCTAssertEqual(lines(1).map(\.id), ["2026", "2025"], "years at the least, however many")
        let october = lines(4)[1]
        XCTAssertEqual(october.target, "month-2026-10"); XCTAssertEqual(october.reach, 203, "all before it and a page of its own")
        XCTAssertTrue(october.holds(["2026-10-01"])); XCTAssertFalse(october.holds(["2026-12-02"])); XCTAssertEqual(lines(5)[2].target, "day-2026-10-01")
        let texts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LinnetApp/Resources/Translations.json")
        try InterfaceLanguage.load(Data(contentsOf: texts)); InterfaceLanguage.use(.chinese); defer { InterfaceLanguage.use(.chinese) }
        XCTAssertEqual(lines(3).map(\.title), ["2026年10–12月", "2025年4–6月"]); XCTAssertEqual(october.title, "2026年10月"); XCTAssertEqual(october.detail, "200 张")
        InterfaceLanguage.use(.english); XCTAssertEqual(lines(3).map(\.title), ["Oct–Dec 2026", "Apr–Jun 2025"])
    }

    /// The wall's order pill: oldest first turns months and days round; works without a date still come last.
    @MainActor func testOldestFirstTurnsMonthsAndDaysRoundWithUndatedStillLast() {
        let photos = [photo(nil), photo("2026-10-02T08:00:00"), photo("2026-11-18T10:00:00"), photo("2026-11-19T09:00:00")]
        let months = PhotoTimeline.months(photos, outings: [], oldestFirst: true)
        XCTAssertEqual(months.map(\.id), ["2026-10", "2026-11", ""])
        XCTAssertEqual(months[1].days.map(\.id), ["2026-11-18", "2026-11-19"])
    }

    @MainActor func testWorksGroupByMonthThenDayNewestFirstWithUndatedLast() {
        let photos = [photo("2026-11-19T16:00:00"), photo("2026-11-19T09:00:00"), photo("2026-11-18T10:00:00"), photo("2026-10-02T08:00:00"), photo(nil)]
        let months = PhotoTimeline.months(photos, outings: [])
        XCTAssertEqual(months.map(\.id), ["2026-11", "2026-10", ""])
        XCTAssertEqual(months[0].days.map(\.id), ["2026-11-19", "2026-11-18"])
        XCTAssertEqual(months[0].days[0].photos.map(\.id), [photos[0].id, photos[1].id], "a day keeps the store's newest-first order")
        XCTAssertEqual(months[0].count, 3)
        XCTAssertEqual(PhotoTimeline.monthTitle("2026-11"), "2026年11月")
        XCTAssertEqual(PhotoTimeline.dayTitle("2026-11-19"), "11月19日 · 周四")
        XCTAssertEqual(PhotoTimeline.fullDayTitle("2026-03-08"), "2026年3月8日 · 周日", "周日 stays whole")
        XCTAssertEqual(PhotoWorkInspector.longDate("2026-11-19T16:01:22"), "2026年11月19日 · 周四 · 16:01")
        XCTAssertEqual(PhotoTimeline.monthTitle(""), "日期不明")
    }

    /// Each day is its own grid: down from a day's last row lands straight below in the next day (not a row's length
    /// further through one long list), a shorter row gives its last square, and left and right walk across days.
    func testArrowsGoToTheSquareStraightAboveOrBelowAcrossDays() {
        let a = (0..<17).map { _ in UUID() }, b = (0..<26).map { _ in UUID() }, c = (0..<2).map { _ in UUID() }
        let days = [a, b, c]
        func go(_ id: UUID, _ key: KeyEquivalent) -> UUID { PhotoTimeline.neighbor(of: id, in: days, columns: 7, key: key) }
        XCTAssertEqual(go(a[14], .downArrow), b[0])          // third row's first square → next day's first
        XCTAssertEqual(go(a[8], .downArrow), a[15])          // into the short last row, same column
        XCTAssertEqual(go(a[12], .downArrow), a[16])         // the short row ends before this column: its last square
        XCTAssertEqual(go(b[4], .upArrow), a[16])            // up into a short row: its last square
        XCTAssertEqual(go(b[1], .upArrow), a[15])
        XCTAssertEqual(go(b[22], .downArrow), c[1])          // next day holds two
        XCTAssertEqual(go(c[0], .upArrow), b[21])            // the previous day's last row, same column
        XCTAssertEqual(go(a[16], .rightArrow), b[0])
        XCTAssertEqual(go(b[0], .leftArrow), a[16])
        XCTAssertEqual(go(a[3], .upArrow), a[3])             // the wall's ends keep the photo
        XCTAssertEqual(go(c[1], .downArrow), c[1])
        XCTAssertEqual(go(c[1], .rightArrow), c[1])
    }
    /// The side lists' ↑ ↓: the row above or below the open one, staying at the ends; with none open, the first.
    func testSideListArrowsStepRowByRowAndStopAtTheEnds() {
        let rows = ["a", "b", "c"]
        XCTAssertEqual(AtlasListKeys.step(rows, from: "b", by: 1), "c")
        XCTAssertEqual(AtlasListKeys.step(rows, from: "b", by: -1), "a")
        XCTAssertEqual(AtlasListKeys.step(rows, from: "c", by: 1), "c")
        XCTAssertEqual(AtlasListKeys.step(rows, from: "a", by: -1), "a")
        XCTAssertEqual(AtlasListKeys.step(rows, from: nil, by: 1), "a")
        XCTAssertEqual(AtlasListKeys.step(rows, from: "z", by: -1), "a")
        XCTAssertNil(AtlasListKeys.step([String](), from: nil, by: 1))
    }
    func testSizesHoldEightSixAndFourPerRowAndOnlyANarrowWindowHoldsFewer() {
        XCTAssertEqual((0...2).map { PhotoTimeline.columns(size: $0, width: 960) }, [8, 6, 4])
        XCTAssertEqual((0...2).map { PhotoTimeline.columns(size: $0, width: 843) }, [8, 6, 4], "beside the inspector in a usual window")
        XCTAssertEqual((0...2).map { PhotoTimeline.columns(size: $0, width: 540) }, [7, 5, 3], "narrow: fewer, still in order")
        XCTAssertEqual(PhotoTimeline.columns(size: 2, width: 300), 3, "never under three")
    }

    @MainActor func testSearchReadsDatesAsPeopleTypeThem() {
        XCTAssertEqual(PhotoSearch.dayPatterns("2026-11-19"), ["2026-11-19%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("2026/11/9"), ["2026-11-09%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("2026年11月19日"), ["2026-11-19%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("2026年11月"), ["2026-11-%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("2026-11"), ["2026-11-%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("2026年"), ["2026-%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("2026"), ["2026-%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("11月19日"), ["____-11-19%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("11/19"), ["____-11-19%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("3月"), ["____-03-%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("13月"), [], "not a month")
        XCTAssertEqual(PhotoSearch.dayPatterns("DSC_2964"), [], "a file number is text, not a date")
        XCTAssertEqual(PhotoSearch.dayPatterns("鸥"), [])
        XCTAssertEqual(PhotoSearch.split("上野  鸥"), ["上野", "鸥"])
        XCTAssertEqual(PhotoSearch.split("2026 年 11 月 鸥"), ["2026年11月", "鸥"], "spaces around 年 月 日 do not split a date")
    }
    /// The English interface writes "Nov 30, 2026", and says that "Nov 2026" can be searched.
    @MainActor func testSearchReadsDatesInEnglish() {
        XCTAssertEqual(PhotoSearch.split("Nov 30, 2026 gull"), ["Nov 30, 2026", "gull"]); XCTAssertEqual(PhotoSearch.split("heron nov 2026"), ["heron", "nov 2026"])
        XCTAssertEqual(PhotoSearch.split("Sept. 3 Ueno"), ["Sept. 3", "Ueno"]); XCTAssertEqual(PhotoSearch.split("Nov 45"), ["Nov", "45"]); XCTAssertEqual(PhotoSearch.split("Marsh 2026"), ["Marsh", "2026"])
        for text in ["Nov 30, 2026", "nov 30 2026", "November 30, 2026", "Nov. 30, 2026"] { XCTAssertEqual(PhotoSearch.dayPatterns(text), ["2026-11-30%"], text) }
        XCTAssertEqual(PhotoSearch.dayPatterns("Nov 2026"), ["2026-11-%"]); XCTAssertEqual(PhotoSearch.dayPatterns("May 2026"), ["2026-05-%"])
        XCTAssertEqual(PhotoSearch.dayPatterns("Nov 3"), ["____-11-03%"]); XCTAssertEqual(PhotoSearch.dayPatterns("Nov 30,"), ["____-11-30%"], "on the way to its year")
        XCTAssertEqual(PhotoSearch.dayPatterns("November"), ["____-11-%"]); XCTAssertEqual(PhotoSearch.dayPatterns("Marsh"), [])
        XCTAssertEqual(PhotoSearch.dayPatterns("jun"), [], "军舰鸟 in pinyin, not June"); InterfaceLanguage.use(.english); defer { InterfaceLanguage.use(.chinese) }
        XCTAssertEqual(PhotoSearch.dayPatterns("Nov"), ["____-11-%"])
        XCTAssertTrue(OutingsModel.dateMatches("2026-11-30", "Nov 30, 2026")); XCTAssertTrue(OutingsModel.dateMatches("2026-11-30", "Nov 2026")); XCTAssertFalse(OutingsModel.dateMatches("2026-12-30", "Nov 2026"))
    }

    /// Pressed with the space bar or by VoiceOver, a photo is chosen: the event at hand is a key's, which has no click count to ask for.
    func testOnlyAMousesSecondClickIsADoubleClick() throws {
        func click(_ count: Int) throws -> NSEvent { try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 0)) }
        XCTAssertFalse(NSEvent.isDoubleClick(try click(1))); XCTAssertTrue(NSEvent.isDoubleClick(try click(2)))
        XCTAssertFalse(NSEvent.isDoubleClick(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))))
    }

    @MainActor func testViewerStripShowsTheDayAndArrowsCrossDays() {
        let photos = [photo("2026-11-19T16:00:00"), photo("2026-11-19T09:00:00"), photo("2026-11-18T10:00:00")]
        let app = AppModel()
        app.openPhotoBrowser(photos[1].id, photos: photos, backTitle: "黑颈䴙䴘")
        XCTAssertTrue(app.isViewingPhoto)
        XCTAssertEqual(app.viewerDay, "2026-11-19")
        XCTAssertEqual(app.viewerDayPhotos.map(\.id), [photos[0].id, photos[1].id], "the strip is the shown photo's day")
        XCTAssertTrue(app.showsInspector, "the viewer's inspector is open unless closed by hand")
        app.moveViewer(1)
        XCTAssertEqual(app.photoBrowserID, photos[2].id, "the arrows go on into the next day")
        XCTAssertEqual(app.viewerDayPhotos.map(\.id), [photos[2].id])
        XCTAssertFalse(app.viewerCanMove(1))
        app.closePhotoViewer()
        XCTAssertFalse(app.isViewingPhoto)
        XCTAssertNil(app.photoBrowserContext)
    }

    /// 显示 › 全屏看照片: with a photo open large, there and back; grey otherwise, and while something is open over it.
    @MainActor func testTheMenuShowsTheOpenPhotoOverTheWholeScreen() {
        let photos = [photo("2026-11-19T16:00:00")], app = AppModel()
        XCTAssertFalse(app.canTogglePhotoFullScreen); app.togglePhotoFullScreen(); XCTAssertFalse(app.isPhotoImmersive, "no photo is open large")
        app.openPhotoBrowser(photos[0].id, photos: photos)
        app.isMaintenancePresented = true; XCTAssertFalse(app.canTogglePhotoFullScreen, "a window is open over it"); app.isMaintenancePresented = false
        XCTAssertTrue(app.canTogglePhotoFullScreen); app.togglePhotoFullScreen(); XCTAssertTrue(app.isPhotoImmersive)
        app.togglePhotoFullScreen(); XCTAssertFalse(app.isPhotoImmersive); XCTAssertTrue(app.isViewingPhoto, "back to the viewer")
    }

    @MainActor func testLeavingAPageKeepsItsViewerForComingBack() {
        let photos = [photo("2026-11-19T16:00:00"), photo("2026-11-19T09:00:00")]
        let app = AppModel()
        app.selection = .species
        app.openPhotoBrowser(photos[1].id, photos: photos, backTitle: "黑颈䴙䴘")
        app.navigate(to: .outings)
        XCTAssertFalse(app.isViewingPhoto, "another page shows without the viewer")
        app.navigate(to: .species)
        XCTAssertEqual(app.photoBrowserID, photos[1].id, "coming back shows the same photo")
        XCTAssertEqual(app.photoBrowserContext?.backTitle, "黑颈䴙䴘")
        app.navigate(to: .species)
        XCTAssertFalse(app.isViewingPhoto, "the page's own icon closes the viewer")
    }

    /// A's viewer, put aside on the photos page, came back after switching to B: B's name in the toolbar over A's
    /// photo, film strip and actions. A viewer open or put aside belongs to the member it was opened for.
    @MainActor func testSwitchingMemberDropsTheViewersOfThePreviousOne() {
        let photos = [photo("2026-11-19T16:00:00"), photo("2026-11-19T09:00:00")]
        let app = AppModel(), a = UUID(), b = UUID()
        app.selectedPersonID = a
        app.selection = .photos
        app.openPhotoBrowser(photos[0].id, photos: photos)
        app.navigate(to: .dashboard)
        app.selectedPersonID = b
        app.navigate(to: .photos)
        XCTAssertFalse(app.isViewingPhoto, "the previous member's viewer does not come back")
        XCTAssertNil(app.photoBrowserContext)
        // Open when the member changes: closed at once.
        app.openPhotoBrowser(photos[1].id, photos: photos)
        app.isPhotoImmersive = true
        app.selectedPersonID = a
        XCTAssertFalse(app.isViewingPhoto)
        XCTAssertFalse(app.isPhotoImmersive)
        // The same member chosen again changes nothing.
        app.openPhotoBrowser(photos[1].id, photos: photos)
        app.selectedPersonID = a
        XCTAssertEqual(app.photoBrowserID, photos[1].id)
    }

    /// The home cover, the inspector and the wall sent a photo to the first outing listed that day (the latest),
    /// so 08:20 at the morning's place went to the afternoon's. Every page now asks the same question.
    @MainActor func testAFinishedPhotoBelongsToTheOutingOfItsTimeAndADoubtOffersBoth() async throws {
        let root = TestFolder.url.appendingPathComponent("Atlas-PhotoOuting-" + UUID().uuidString)
        let app = AppModel(); await app.activateWithFamily(root)
        let store = try await app.workspace.library(), person = try XCTUnwrap(app.snapshot?.people.first)
        let account = try await store.createSourceAccount(SourceAccountFields(personID: person.id, source: .ebird, username: "TEST FIXTURE"))
        let headers = ["Submission ID", "Common Name", "Scientific Name", "Count", "Location ID", "Location", "Latitude", "Longitude", "Date", "Time", "Protocol", "Duration (Min)"]
        let rows = [["S_TEST_A", "[TEST FIXTURE]", "Alcedo atthis", "1", "L_TEST_A", "[TEST] Morning", "35.64", "139.76", "2026-11-19", "08:00 AM", "Traveling", "60"],
                    ["S_TEST_B", "[TEST FIXTURE]", "Ardea cinerea", "1", "L_TEST_B", "[TEST] Afternoon", "35.645", "139.77", "2026-11-19", "04:00 PM", "Traveling", "60"]]
        let csv = ([headers] + rows).map { $0.joined(separator: ",") }.joined(separator: "\n")
        let plan = try await store.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person.id], policy: .keepExisting)
        _ = try await store.importObservations(plan)
        let outings = try await store.outings(personID: person.id)
        let morning = try XCTUnwrap(outings.first { $0.placeName.contains("Morning") }), afternoon = try XCTUnwrap(outings.first { $0.placeName.contains("Afternoon") })
        XCTAssertEqual(outings.first?.id, afternoon.id, "the list is newest first: the first of the day is the afternoon")
        func work(_ captured: String, by owner: UUID? = nil, at place: (Double, Double)? = nil) -> Photo {
            var fields = PhotoFields(originalFilename: "a.jpg", storedFilename: "a.jpg", relativePath: "a.jpg", sha256: UUID().uuidString)
            fields.captureLocal = captured; fields.photographerPersonID = owner ?? person.id
            if let place { fields.exifJSON = "{\"{GPS}\":{\"Latitude\":\(place.0),\"LatitudeRef\":\"N\",\"Longitude\":\(place.1),\"LongitudeRef\":\"E\"}}" }
            let encodedFields = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(fields))
            let record: [String: Any] = ["id": UUID().uuidString, "fields": encodedFields,
                                         "metadata": ["createdAt": 0, "updatedAt": 0, "revision": 1, "originDeviceID": UUID().uuidString]]
            return try! JSONDecoder().decode(Photo.self, from: JSONSerialization.data(withJSONObject: record))
        }
        let early = work("2026-11-19T08:20:00")
        XCTAssertEqual(OutingsModel.outing(of: early, in: outings, links: [:]), .one(morning))
        XCTAssertEqual(OutingsModel.outing(of: work("2026-11-19T16:10:00"), in: outings, links: [:]), .one(afternoon))
        XCTAssertEqual(OutingsModel.outing(of: work("2026-11-19T12:00:00"), in: outings, links: [:]), .several([morning, afternoon]),
                       "between the two and no position: both, earliest first, for the person to choose")
        XCTAssertEqual(OutingsModel.outing(of: early, in: outings, links: [early.id: [afternoon.id]]), .one(afternoon), "a link made by hand decides")
        XCTAssertEqual(OutingsModel.outing(of: work("2026-11-20T08:20:00"), in: outings, links: [:]), .none)
        XCTAssertEqual(OutingsModel.outing(of: work("2026-11-19T12:00:00", at: (43, 141)), in: outings, links: [:]), .none, "taken far from both, at another time")
        XCTAssertEqual(OutingsModel.outing(of: work("2026-11-19T08:20:00", by: UUID()), in: outings, links: [:]), .none, "another photographer's outings are not this photo's")
        try await app.workspace.close()
    }

    /// The subject cache grew without end, kept libraries long gone, and the test build shared the everyday app's file.
    func testTheSubjectCacheKeepsLiveLibrariesTheMostRecentlyUsedAndItsOwnFile() {
        typealias Cache = PhotoSubjectCache
        XCTAssertEqual(Cache.library(of: "/Users/me/Atlas/A1B2/1A2B"), "/Users/me/Atlas")
        let box = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let entries: [String: Cache.Entry] = [
            "/live/A1B2/P1": .init(rect: box, used: 1), "/live/A1B2/P2": .init(rect: nil, used: 5), "/live/A1B2/P3": .init(rect: box, used: 3),
            "/live/A1B2/P4": .init(rect: box, used: 4), "/gone/AAAA/P5": .init(rect: box, used: 9)]
        var asked: [String] = []
        let kept = Cache.kept(entries, limit: 3) { root in asked.append(root); return root == "/live" }
        XCTAssertEqual(Set(kept.keys), ["/live/A1B2/P2", "/live/A1B2/P4", "/live/A1B2/P3"], "the gone library goes, then the least recently used")
        XCTAssertEqual(asked.sorted(), ["/gone", "/live"], "each library folder is looked up once")
        let old = Data(#"{"/live/A1B2/P1":{"rect":[0.1,0.2,0.3,0.4]},"/live/A1B2/P2":{}}"#.utf8)
        XCTAssertEqual(Cache.decode(old), ["/live/A1B2/P1": .init(rect: box, used: 0), "/live/A1B2/P2": .init(rect: nil, used: 0)],
                       "a file from before the limit still reads, its entries the oldest")
        XCTAssertEqual(Cache.decode(Cache.encode(kept) ?? Data()), kept)
        XCTAssertNotEqual(Cache.url(bundle: "org.natureatlasstudio.review"), Cache.url(bundle: "org.natureatlasstudio.mac"))
        XCTAssertTrue(Cache.url(bundle: "org.natureatlasstudio.review").path.hasSuffix("org.natureatlasstudio.review/PhotoSubjects.json"))
    }

    /// 设置 mentions eBird's latest taxonomy only when it is newer than the newest table kept, compared as numbers.
    @MainActor func testANewerEBirdTaxonomyIsMentionedOnlyWhenNewer() {
        XCTAssertEqual(EBirdReleaseWatch.newer(latest: "2027", installed: "2026"), "2027")
        XCTAssertNil(EBirdReleaseWatch.newer(latest: "2026", installed: "2026"))
        XCTAssertNil(EBirdReleaseWatch.newer(latest: "2025", installed: "2026"))
        XCTAssertEqual(EBirdReleaseWatch.newer(latest: "2026.1", installed: "2026"), "2026.1")
        XCTAssertNil(EBirdReleaseWatch.newer(latest: nil, installed: "2026"))
    }
}
