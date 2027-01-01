import XCTest
@testable import LinnetCore

final class PhotoPlaceTests: XCTestCase {
    func testAFolderNamesAPlaceOnlyBesideADate() {
        for (folder, name) in [("20261004 月見湿地公園", "月見湿地公園"), ("2026-10-04_Reed Marsh", "Reed Marsh"), ("2026年10月4日 星野町の池", "星野町の池"), ("2026.10.4 东湖", "东湖"), ("261004 葦原", "葦原"),
                               ("葦原 20261004", "葦原"), ("Reed Marsh 2026-10-04", "Reed Marsh"), ("20261004月見湿地公園", "月見湿地公園"), ("20261004（月見湿地公園）", "月見湿地公園")] {
            XCTAssertEqual(PhotoPlace.name(ofFolder: folder), name, folder)
            // The file system hands names back with their marks apart.
            XCTAssertEqual(PhotoPlace.name(ofFolder: folder.decomposedStringWithCanonicalMapping), name, folder)
        }
        for folder in ["20261004", "2026-10-04", "月見湿地公園", "Export", "100NIKON", "DCIM", "20261004 RAW", "20261004 成片", "20261004 Z8", "2026-10-04 (2)", "20261304 葦原", "12345678 葦原", "2026-10-04 D850", ""] {
            XCTAssertNil(PhotoPlace.name(ofFolder: folder), folder)
        }
    }
    func testTheNameMostPhotosLieUnder() {
        XCTAssertEqual(PhotoPlace.name(ofFolders: ["20261004 葦原", "20261004 葦原", "100NIKON"]), "葦原")
        XCTAssertNil(PhotoPlace.name(ofFolders: ["20261004 葦原", "20261004 川辺", "100NIKON", "100NIKON"]))
        XCTAssertNil(PhotoPlace.name(ofFolders: []))
    }
    func testSpotsAreTheSameWithinFiveKilometresOrUnderOneName() {
        func spot(_ position: (Double, Double)?, _ folder: String? = nil) -> PhotoSpot { PhotoSpot(id: UUID().uuidString, count: 1, latitude: position?.0, longitude: position?.1, folder: folder) }
        XCTAssertTrue(spot((35, 139)).isSame(as: spot((35.02, 139.01))))
        XCTAssertFalse(spot((35, 139)).isSame(as: spot((35.2, 139))))
        XCTAssertTrue(spot(nil, "葦原").isSame(as: spot(nil, "葦原")))
        XCTAssertFalse(spot(nil).isSame(as: spot(nil)))
        XCTAssertFalse(spot((35, 139), "葦原").isSame(as: spot(nil, "葦原")))
    }
    func testAChosenPlaceKeepsThePhotosPosition() {
        let person = UUID(), park = PhotoPlace(name: "葦原", latitude: 35.01, longitude: 139.01, region: "JP-12", city: "星野市")
        func made(_ position: (Double, Double)?) -> PhotoMadeOuting { PhotoMadeOuting(personID: person, date: "2026-10-04", start: "07:00", end: "08:00", name: "", latitude: position?.0, longitude: position?.1, place: nil, region: position == nil ? nil : "JP-12") }
        let own = made((35, 139)).at(park)
        XCTAssertEqual([own.latitude, own.longitude], [35, 139]); XCTAssertEqual(own.city, "星野市"); XCTAssertNil(own.isPinned)
        // Without a position of their own they get the place's, and another place chosen later takes its turn.
        let pinned = made(nil).at(park)
        XCTAssertEqual([pinned.latitude, pinned.longitude], [35.01, 139.01]); XCTAssertEqual(pinned.region, "JP-12"); XCTAssertEqual(pinned.isPinned, true)
        let moved = pinned.at(PhotoPlace(name: "川辺", latitude: 36, longitude: 140, region: "JP-08"))
        XCTAssertEqual([moved.latitude, moved.longitude], [36, 140]); XCTAssertEqual(moved.region, "JP-08"); XCTAssertNil(moved.city); XCTAssertEqual(moved.isPinned, true)
        let written = pinned.at(PhotoPlace(name: "後山の池", region: "JP-12"))
        XCTAssertNil(written.latitude); XCTAssertNil(written.isPinned)
        // A known place brings its own.
        let known = made((35, 139)).at(PhotoPlace(name: "川辺公園", latitude: 35.03, longitude: 139, region: "JP-12", place: "L1"))
        XCTAssertEqual(known.latitude, 35.03); XCTAssertEqual(known.place, "L1"); XCTAssertNil(known.isPinned)
    }
    func testAnOlderOutingWithoutACityIsRead() throws {
        let json = #"{"date":"2026-10-04","end":"08:00","id":"\#(UUID().uuidString)","name":"","personID":"\#(UUID().uuidString)","start":"07:00"}"#
        let made = try JSONDecoder().decode(PhotoMadeOuting.self, from: Data(json.utf8))
        XCTAssertNil(made.city); XCTAssertNil(made.region); XCTAssertNil(made.isPinned)
    }
    /// A camera just switched on gives the last place it knew for the first photos.
    func testALeapNobodyCanTravelIsAPositionFromBefore() {
        typealias Shot = (at: (Double, Double)?, seconds: Int)
        func split(_ shots: [Shot]) -> [(Int, Double?)] { PhotoSpot.split(shots, position: { $0.at }, seconds: { $0.seconds }).map { ($0.shots.count, $0.center?.0) } }
        let home = (35.0, 139.0), marsh = (35.1, 139.0), pond = (35.101, 139.0)
        let day = split([(home, 0), (home, 5), (home, 40), (marsh, 77), (marsh, 900), (pond, 1800), (marsh, 2000)])
        XCTAssertEqual(day.map(\.0), [7], "eleven kilometres in half a minute"); XCTAssertEqual(day[0].1, 35.1)
        // In the afternoon, after a way one can travel: the morning stays where it was, the first two of the afternoon do not.
        let two = split([(home, 0), (home, 3600), (home, 14_400), (home, 14_420), (marsh, 14_450), (marsh, 16_000)])
        XCTAssertEqual(two.map(\.0), [2, 4]); XCTAssertEqual(two.map(\.1), [35.0, 35.1])
        XCTAssertEqual(split([(home, 0), (home, 19), ((35.03, 139.0), 136), (marsh, 3000)]).map(\.0), [3, 1], "three kilometres in two minutes")
        // By train in two hours, by plane in an hour and a half: one was at both.
        let city = (36.8, 139.0), island = (42.5, 139.0)
        XCTAssertEqual(split([(home, 0), (home, 60), (city, 7200), (city, 7300)]).map(\.0), [2, 2]); XCTAssertEqual(split([(home, 0), (island, 5400)]).map(\.0), [1, 1])
        // Off that train, the first photos still say home; the morning's stay there.
        XCTAssertEqual(split([(home, 0), (home, 600), (home, 4200), (home, 4210), (city, 4260), (city, 5000)]).map(\.0), [2, 4])
        // By car in twenty minutes they are two places, and a step aside is none.
        XCTAssertEqual(split([(home, 0), (marsh, 1200)]).map(\.0), [1, 1]); XCTAssertEqual(split([(home, 0), ((35.01, 139.0), 5), (nil, 9)]).map(\.0), [3])
    }
}
