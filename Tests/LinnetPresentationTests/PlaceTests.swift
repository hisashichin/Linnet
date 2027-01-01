import ImageIO
@testable import LinnetCore
import XCTest

/// Where photos were taken: how names are compared, what goes by one name, and what an outing keeps of it. Nothing here asks Apple's map.
@MainActor final class PlaceTests: XCTestCase {
    private func found(_ name: String, _ kind: FoundPlace.Kind = .nature, _ at: (Double, Double) = (35, 139), metres: Double? = nil, region: String? = nil) -> FoundPlace {
        FoundPlace(name: name, latitude: at.0, longitude: at.1, region: region, city: nil, kind: kind, metres: metres)
    }

    func testWhatIsAroundAPlaceIsLookedForAsThePlace() {
        for (text, base) in [("青空站附近", "青空站"), ("青空駅付近", "青空駅"), ("near Reed Marsh", "Reed Marsh"), ("附近", "附近"), (" 月見湿地公園 ", "月見湿地公園")] { XCTAssertEqual(PlaceNames.base(text), base) }
    }
    func testNamesAreTheSameInAnyOfTheWritings() {
        XCTAssertTrue(PlaceNames.isClose("月见湿地公园", to: "月見湿地公園")); XCTAssertTrue(PlaceNames.isClose("星野大學 月見校園", to: "星野大学"))
        XCTAssertFalse(PlaceNames.isClose("青空町水辺公園", to: "中央公園"), "half of it is only 公園")
        XCTAssertTrue(PlaceNames.isClose("Aozora Bay Wildlife Refuge", to: "aozora bay")); XCTAssertFalse(PlaceNames.isClose("Central Park", to: "Reed Marsh"))
        XCTAssertTrue(PlaceNames.isSame("星浜緑地公園", "星滨绿地公园")); XCTAssertTrue(PlaceNames.isSame("青稲沢駅", "青稻泽站"))
        XCTAssertTrue(PlaceNames.isSame("月見干潟", "月見干泻")); XCTAssertFalse(PlaceNames.isSame("東公園", "西公園大橋"))
    }
    func testAPlaceGetsBackTheNameItHasThere() {
        XCTAssertEqual(PlaceNames.local("月見干潟", for: "月見干泻"), "月見干潟"); XCTAssertEqual(PlaceNames.local("星野森林公園", for: "星野森林公园"), "星野森林公園")
        XCTAssertNil(PlaceNames.local("星野町40", for: "月见海滨公园"), "the block it stands in"); XCTAssertNil(PlaceNames.local("星野公園", for: "月見干泻公园"), "the neighbour")
        XCTAssertNil(PlaceNames.local("Central Park", for: "中央公园"), "another writing altogether cannot be told")
        XCTAssertEqual(PlaceNames.language(of: "JP-12"), "ja"); XCTAssertEqual(PlaceNames.language(of: "TW-TPE"), "zh-Hant"); XCTAssertNil(PlaceNames.language(of: "US-NY"))
    }
    func testWhereItIsReadsFromTheLargerToTheSmaller() {
        XCTAssertEqual(PlaceNames.city("月見区, 星野市"), "星野市月見区"); XCTAssertEqual(PlaceNames.city("Far Rockaway, NY"), "Far Rockaway, NY")
        let names = ["JP-12": "京都府", "CN-11": "北京", "US-NY": "New York", "JP": "日本"]
        func area(_ region: String?, _ city: String?) -> String? { PlaceNames.area(region, city) { names[$0] ?? $0 } }
        XCTAssertEqual(area("JP-12", "星野市"), "京都府星野市"); XCTAssertEqual(area("CN-11", "北京"), "北京", "not twice"); XCTAssertEqual(area("CN-11", "北京市"), "北京市")
        XCTAssertEqual(area("US-NY", "Ithaca"), "Ithaca, New York"); XCTAssertEqual(area("US-NY", "New York"), "New York"); XCTAssertEqual(area("US-NY", "国立市"), "New York", "kept in another language"); XCTAssertEqual(area("JP-12", "Narita"), "京都府 Narita"); XCTAssertEqual(area("JP", nil), "日本"); XCTAssertNil(area(nil, nil))
    }
    func testAParkComesOnceAndShopsLast() {
        let list = PlaceNames.sorted([found("月見駅前店", .shop, (35, 139), metres: 50), found("月見公園", .nature, (35, 139), metres: 90), found("月见公园", .nature, (35.003, 139), metres: 400), found("月見駅", .open, (35, 139.01), metres: 900),
                                      found("月見公園", .nature, (35.2, 139), metres: 22_000)], for: "月見")
        XCTAssertEqual(list.map(\.name), ["月見公園", "月見公園", "月見駅", "月見駅前店"], "the same name in another town is another place"); XCTAssertEqual(list.map(\.metres), [90, 22_000, 900, 50])
        XCTAssertEqual(PlaceNames.park("月見公園 西ゲート"), "月見公園"); XCTAssertEqual(PlaceNames.park("Central Park"), "Central Park")
        XCTAssertEqual(PlacePicker.distance(4), "10 米"); XCTAssertEqual(PlacePicker.distance(294), "290 米"); XCTAssertEqual(PlacePicker.distance(1640), "1.6 公里")
    }

    private func spot(_ id: String, _ at: (Double, Double)? = nil, folder: String? = nil) -> PhotoSpot { PhotoSpot(id: id, count: 3, latitude: at?.0, longitude: at?.1, folder: folder) }
    func testAPlaceIsKnownByWhereItWasBeforeThenByItsFolder() {
        var places = SpotPlaces(); let known = [PhotoPlace(name: "川辺公園", latitude: 35, longitude: 139, region: "JP-13", place: "L1")]
        XCTAssertEqual(places.place(of: spot("a|0", (35.01, 139), folder: "葦原"), known: known, mapped: "JP-13").place, "L1", "as eBird calls it, whatever the folder says")
        XCTAssertEqual(places.place(of: spot("a|0", (36, 139), folder: "葦原"), known: known, mapped: "JP-10"), PhotoPlace(name: "葦原", region: "JP-10"))
        XCTAssertEqual(places.place(of: spot("a|0", folder: "川辺公園"), known: known, mapped: nil).region, "JP-13", "a folder named after a known place is there")
        places.region = "JP-12"
        XCTAssertEqual(places.place(of: spot("a|0"), known: [], mapped: nil), PhotoPlace(name: "", region: "JP-12")); XCTAssertEqual(places.place(of: spot("a|0", (36, 139)), known: [], mapped: "JP-10").region, "JP-10")
    }
    func testPhotosWithAPositionAreOfferedOnlyWhatIsThere() {
        let known = [PhotoPlace(name: "青空市--中央公園", latitude: 35, longitude: 139), PhotoPlace(name: "星野町--中央公園", latitude: 43, longitude: 141), PhotoPlace(name: "後山の池")]
        XCTAssertEqual(PlacePicker.been(known, at: (35.01, 139)).map(\.name), ["青空市--中央公園"]); XCTAssertEqual(PlacePicker.been(known, at: nil).count, 3)
    }
    func testOneChoiceIsForAllDaysAtThatPlace() {
        var places = SpotPlaces(); let spots = [spot("a|0", (35, 139)), spot("b|0", (35.01, 139)), spot("c|0", (36, 139)), spot("d|0", folder: "葦原"), spot("e|0", folder: "葦原"), spot("f|0")]
        let marsh = PhotoPlace(name: "月見干泻", latitude: 35, longitude: 139, region: "JP-12")
        places.choose(marsh, for: spots[0], among: spots); XCTAssertEqual(Set(places.chosen.keys), ["a|0", "b|0"])
        places.refine(marsh, to: PhotoPlace(name: "月見干潟", latitude: 35, longitude: 139, region: "JP-12", city: "星野市")); XCTAssertEqual(Set(places.chosen.values.map(\.name)), ["月見干潟"])
        places.choose(PhotoPlace(name: "川辺"), for: spots[3], among: spots); XCTAssertEqual(places.chosen["e|0"]?.name, "川辺"); XCTAssertNil(places.chosen["f|0"], "nothing says where that was")
        // Another was chosen before the map answered for the first.
        places.choose(PhotoPlace(name: "葦原"), for: spots[0], among: spots); places.refine(marsh, to: PhotoPlace(name: "月見干潟")); XCTAssertEqual(places.chosen["a|0"]?.name, "葦原")
    }

    func testAnEmptyPageAsksForTheNextThingOnly() {
        let key = OutingKey(personID: UUID(), date: "2026-10-04", place: "L1")
        XCTAssertEqual(NothingYetStep.of(held: .init(), unplaced: 0), .begin); XCTAssertEqual(NothingYetStep.of(held: .init(originals: 1396), unplaced: 1396), .place(photos: 1396))
        XCTAssertEqual(NothingYetStep.of(held: .init(originals: 1396, placed: 2, next: key, waiting: 833), unplaced: 563), .identify(photos: 833, next: key))
        XCTAssertEqual(NothingYetStep.of(held: .init(), unplaced: 0, adding: 1396), .adding(photos: 1396))
    }
    func testWithoutChecklistsNoneIsMissed() {
        let day = AddedDay(date: "2026-10-04", files: [URL(fileURLWithPath: "/a")], works: 0, start: nil, end: nil, placed: [], outings: [], away: 0, isFuture: false, spots: [spot("2026-10-04|0"), spot("2026-10-04|1", (35, 139))])
        XCTAssertEqual(AddDayCard.fates(day, .create, [:], usesEBird: false) { $0.placeName }.map(\.text), ["创建 2 次新出行"]); XCTAssertEqual(AddDayCard.fates(day, .create, [:]) { $0.placeName }.map(\.text), ["当天没有清单，创建 2 次新出行"])
    }

    /// Photos alone, from their folder to an outing with a place: named after the folder, all of one place renamed together, and taken back.
    func testOutingsOfPhotosKeepTheirPlace() async throws {
        let base = TestFolder.url.appendingPathComponent("Atlas-Place-" + UUID().uuidString), shots = base.appendingPathComponent("原片")
        let app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try XCTUnwrap(app.selectedPersonID), key = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: person), outings = app.outingsModel
        UserDefaults.standard.set(shots.path, forKey: key); defer { UserDefaults.standard.removeObject(forKey: key); try? FileManager.default.removeItem(at: base) }
        func shoot(_ path: String, _ day: String, _ at: (Double, Double)? = nil) throws {
            let url = shots.appendingPathComponent(path); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)), target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
            var facts: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: day + " 09:20:00"], kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM"]]
            if let at { facts[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: at.0, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: at.1, kCGImagePropertyGPSLongitudeRef: "E"] }
            CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), facts as CFDictionary); XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        try shoot("20261004 葦原/A.JPG", "2026:10:04"); try shoot("20261011 葦原/B.JPG", "2026:10:11"); try shoot("20261018/C.JPG", "2026:10:18", (36.5, 138.0)); try shoot("20261025/D.JPG", "2026:10:25", (36.501, 138.001))
        await outings.load(app); await outings.readUnplaced(app); XCTAssertFalse(app.usesEBird)
        let undo = UndoManager(), groups = UnplacedStatus.shared.found.groups; XCTAssertEqual(groups.count, 4)
        // One of them was said to be somewhere, as on 添加.
        await outings.makeOutings(of: groups, at: [(PhotoSpot(id: "2026-10-11|0", count: 1, latitude: nil, longitude: nil, folder: nil), PhotoPlace(name: "川辺公園", latitude: 36, longitude: 139, region: "JP-10"))], undoManager: undo)
        func name(_ date: String) -> String? { outings.outings.first { $0.date == date }?.placeName }
        func made(_ date: String) throws -> PhotoMadeOuting { try XCTUnwrap(outings.outings.first { $0.date == date }?.fromPhotos) }
        XCTAssertEqual(name("2026-10-04"), "葦原"); XCTAssertEqual(name("2026-10-11"), "川辺公園"); XCTAssertEqual(try made("2026-10-11").isPinned, true); XCTAssertEqual(try made("2026-10-18").name, "")
        XCTAssertEqual(outings.alike(try made("2026-10-18")).map(\.date), ["2026-10-25"]); XCTAssertEqual(outings.alike(try made("2026-10-04")), [])
        await outings.setPlace(PhotoPlace(name: "月見干潟", latitude: 36.52, longitude: 138.02, region: "JP-12", city: "星野市"), of: try made("2026-10-18"), undoManager: undo)
        XCTAssertEqual([name("2026-10-18"), name("2026-10-25")], ["月見干潟", "月見干潟"]); XCTAssertEqual(try made("2026-10-25").latitude ?? 0, 36.501, accuracy: 0.0001, "where they were taken stays"); XCTAssertEqual(try made("2026-10-18").city, "星野市")
        XCTAssertEqual(PhotoPlace.known(from: outings.outings).map(\.name), ["月見干潟", "川辺公園", "葦原"])
        undo.undo(); for _ in 0..<200 where try made("2026-10-25").name != "" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try made("2026-10-18").name, ""); XCTAssertEqual(try made("2026-10-25").name, "")
        // A region alone is of that outing alone.
        var place = try made("2026-10-04").chosen; place.region = "JP-08"; await outings.setPlace(place, of: try made("2026-10-04"), undoManager: undo)
        XCTAssertEqual(try made("2026-10-04").region, "JP-08"); XCTAssertEqual(name("2026-10-04"), "葦原"); XCTAssertNotEqual(try made("2026-10-18").region, "JP-08")
        outings.cancel(); try await app.workspace.close()
    }
}
