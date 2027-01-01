@testable import LinnetCore
import XCTest

/// Photos about to be added, by the day they were taken and the outing they go to.
final class AddedDayTests: XCTestCase {
    private let person = Person(id: UUID(uuidString: "10000000-0000-4000-8000-000000000001")!, displayName: "TEST", photographerCode: "T", isActive: true,
                                metadata: RecordMetadata(createdAt: .distantPast, updatedAt: .distantPast, revision: 1, originDeviceID: UUID(), deletedAt: nil))
    private func outing(_ place: String, _ date: String, _ start: String, _ lat: Double, _ lon: Double) -> Outing {
        Outing(id: OutingKey(personID: person.id, date: date, place: place, checklist: "S" + place), person: person, placeName: place, latitude: lat, longitude: lon, regionCode: nil,
               checklists: [OutingChecklist(id: UUID(), submissionID: "S" + place, startTime: start, durationMinutes: 60, distanceKilometers: nil)], species: [])
    }
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/card/" + name) }
    private func plan(_ shots: [(name: String, time: String?, place: (Double, Double)?)], corrected: [String: String] = [:]) -> OriginalsCopyPlan {
        var plan = OriginalsCopyPlan()
        for shot in shots {
            plan.items.append(.init(source: url(shot.name), folder: String((corrected[shot.name] ?? shot.time ?? "2026-12-30").prefix(10)), name: shot.name, size: 1, undated: shot.time == nil, corrected: corrected[shot.name]))
            plan.facts[url(shot.name)] = ShotFacts(time: shot.time, latitude: shot.place?.0, longitude: shot.place?.1)
        }
        return plan
    }

    func testEachDaySaysWhichOutingsItsPhotosGoTo() {
        let park = outing("park", "2026-12-20", "08:00", 35, 139), pier = outing("pier", "2026-12-20", "14:00", 35.5, 139.5), marsh = outing("marsh", "2026-12-11", "11:40", 35, 139)
        let days = AddedDay.sort(originals: plan([("A.NEF", "2026-12-11T14:33:00", nil), ("A.JPG", "2026-12-11T14:33:00", nil), ("B.NEF", "2026-12-11T11:46:00", nil), ("C.NEF", "2026-11-27T10:23:00", nil),
                                                  ("D.NEF", "2026-12-20T08:10:00", nil), ("E.NEF", "2026-12-20T08:20:00", nil), ("F.NEF", "2026-12-20T14:10:00", nil), ("G.NEF", "2026-12-20T20:30:00", nil),
                                                  ("H.NEF", nil, nil), ("I.NEF", "2031-01-01T09:00:00", nil)]),
                                 pairs: [url("A.JPG")], works: [], outings: [pier, park, marsh], today: "2026-12-30")
        XCTAssertEqual(days.map(\.id), ["2031-01-01", "2026-12-20", "2026-12-11", "2026-11-27", ""], "the latest first, those without a time last")
        XCTAssertEqual(days[2].files.map(\.lastPathComponent), ["B.NEF", "A.NEF"], "in the order taken, and a RAW stands for its JPEG")
        XCTAssertEqual(days[2].start, "11:46"); XCTAssertEqual(days[2].end, "14:33"); XCTAssertEqual(days[2].placed, [.init(outing: marsh.id, count: 2)]); XCTAssertEqual(days[2].left, 0)
        XCTAssertEqual(days[1].placed, [.init(outing: park.id, count: 2), .init(outing: pier.id, count: 1)]); XCTAssertEqual(days[1].left, 1, "hours after either checklist")
        XCTAssertFalse(days[1].makesOuting); XCTAssertEqual(days[1].preset, .later)
        XCTAssertTrue(days[3].makesOuting); XCTAssertEqual(days[3].preset, .create, "a day without a checklist is an outing of its own")
        XCTAssertTrue(days[0].isFuture); XCTAssertEqual(days[0].preset, .later, "a clock that is wrong makes no outing"); XCTAssertEqual(days[4].preset, .later)
    }

    func testPhotosTakenFarAwayMayMakeAnOutingButOnlyWhenSaid() {
        let park = outing("park", "2026-12-20", "08:00", 35, 139)
        let days = AddedDay.sort(originals: plan([("A.HEIC", "2026-12-20T15:00:00", (43, 141)), ("B.HEIC", "2026-12-20T08:10:00", (35.001, 139))]), pairs: [], works: [], outings: [park], today: "2026-12-30")
        XCTAssertEqual(days[0].away, 1); XCTAssertEqual(days[0].left, 1); XCTAssertTrue(days[0].makesOuting); XCTAssertEqual(days[0].preset, .later)
    }

    /// A clock is put right for all a camera took: only where all of it is ahead of today is that asked for first.
    func testAClockIsPutRightOnlyWhereAllOfTheCamerasPhotosAreAhead() {
        var plan = OriginalsCopyPlan()
        for (name, time, model) in [("A.NEF", "2031-01-01T09:00:00", "Z 9"), ("B.NEF", "2026-12-20T09:00:00", "Z 9"), ("C.NEF", "2032-01-01T09:00:00", "R5"), ("D.NEF", "2032-01-02T09:00:00", "R5"), ("E.NEF", "2033-01-01T09:00:00", "R5"), ("F.NEF", "2033-01-01T10:00:00", "Z 9")] {
            plan.items.append(.init(source: url(name), folder: String(time.prefix(10)), name: name, size: 1)); plan.facts[url(name)] = ShotFacts(time: time, model: model)
        }
        let days = AddedDay.sort(originals: plan, pairs: [], works: [], outings: [], today: "2026-12-30")
        XCTAssertEqual(days.map(\.id), ["2033-01-01", "2032-01-02", "2032-01-01", "2031-01-01", "2026-12-20"]); XCTAssertEqual(days.map(\.isFuture), [true, true, true, true, false])
        XCTAssertEqual(days.map(\.clockIsOff), [false, true, true, false, false], "two of one camera's are right, and would be moved with the others")
    }

    /// A clock put right puts the photo on its right day; a JPEG whose RAW is there already comes as itself.
    func testCorrectedClocksAndLoneJPEGs() {
        let days = AddedDay.sort(originals: plan([("A.NEF", "2031-01-01T09:00:00", nil), ("Z.JPG", "2026-12-19T09:00:00", nil)], corrected: ["A.NEF": "2026-12-20T09:00:00"]),
                                 pairs: [url("Z.JPG")], works: [], outings: [], today: "2026-12-30")
        XCTAssertEqual(days.map(\.id), ["2026-12-20", "2026-12-19"]); XCTAssertEqual(days.map(\.count), [1, 1]); XCTAssertEqual(days[0].start, "09:00")
    }

    func testACompleteChecklistIsKnownByItsField() {
        XCTAssertTrue(OutingChecklist.isComplete(payload: #"{"All Obs Reported":"1"}"#)); XCTAssertFalse(OutingChecklist.isComplete(payload: #"{"All Obs Reported":"0"}"#)); XCTAssertFalse(OutingChecklist.isComplete(payload: "{}"))
    }

    /// Photos without a time go with those numbered around them, when these are all of one outing.
    func testPhotosWithoutATimeAreOfTheOutingTheirNumbersStandIn() {
        let person = UUID(), noon = OutingKey(personID: person, date: "2026-10-18", place: "park", checklist: "S1"), later = OutingKey(personID: person, date: "2026-10-20", place: "pier", checklist: "S2")
        func shot(_ path: String) -> OriginalPhoto { OriginalPhoto(path: path, fileSize: 1, modified: 1, capturedAt: nil) }
        func ask(_ photos: [String], _ placed: [(String, OutingKey)]) -> OutingKey? { UnplacedPhotos.neighbour(of: photos.map(shot), among: placed.map { (shot($0.0), $0.1) }) }
        let known = [("a/DSC_0100.NEF", noon), ("a/DSC_0110.NEF", noon), ("b/DSC_0200.NEF", later)]
        XCTAssertEqual(ask(["a/DSC_0103.NEF", "a/DSC_0104.NEF"], known), noon, "between two of them"); XCTAssertEqual(ask(["a/DSC_0115.NEF"], known), noon, "just after the last")
        XCTAssertNil(ask(["a/DSC_0130.NEF"], known), "after the last by too much"); XCTAssertNil(ask(["a/DSC_0103.NEF", "b/DSC_0201.NEF"], known), "of two outings"); XCTAssertNil(ask(["a/IMG_0103.NEF"], known), "another camera's")
        XCTAssertEqual(ask(["new/DSC_0105.NEF"], known), noon, "from a folder with none of them"); XCTAssertEqual(ask(["b/DSC_0104.NEF"], known), noon, "none near in its own folder"); XCTAssertNil(ask(["new/DSC_0105.NEF"], known + [("c/DSC_0106.NEF", later)]), "the counter came round again"); XCTAssertNil(ask(["a/写真.jpg"], known)); XCTAssertNil(ask([], known))
    }

    func testADayAtTwoPlacesHasTwoToName() {
        let days = AddedDay.sort(originals: plan([("A.HEIC", "2026-12-20T08:00:00", (35, 139)), ("B.NEF", "2026-12-20T08:10:00", nil), ("C.HEIC", "2026-12-20T15:00:00", (35.3, 139)), ("D.HEIC", "2026-12-20T15:10:00", (35.301, 139.001))]),
                                 pairs: [], works: [], outings: [], today: "2026-12-30")
        XCTAssertEqual(days.map { $0.spots.map(\.count) }, [[2, 2]])
        XCTAssertEqual(days[0].spots.compactMap(\.latitude), [35, 35.301], "the middle of where they were taken")
        XCTAssertEqual(Set(days[0].spots.map(\.id)).count, 2)
    }
}
