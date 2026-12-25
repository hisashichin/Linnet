import XCTest
@testable import NatureAtlasCore

/// When an outing's photos and its checklist are told apart by a clock, and when they are only taken at other times.
final class ClockMismatchTests: XCTestCase {
    private let person = UUID()
    private func outing(_ start: String? = "11:46:00", _ minutes: Double? = 171, date: String = "2026-12-11") -> Outing {
        let list = OutingChecklist(id: UUID(), submissionID: "S1", startTime: start, durationMinutes: minutes, distanceKilometers: nil, isComplete: true)
        return Outing(id: OutingKey(personID: person, date: date, place: "L1", checklist: "S1"), person: Person(id: person, displayName: "TEST", photographerCode: "T", isActive: true, metadata: RecordMetadata(createdAt: .distantPast, updatedAt: .distantPast, revision: 1, originDeviceID: UUID(), deletedAt: nil)), placeName: "TEST", latitude: nil, longitude: nil, regionCode: nil, checklists: [list], species: [])
    }
    private func time(_ text: String) -> Int { CaptureClock.seconds("2026-12-11T" + text + ":00")! }
    /// `count` photos evenly from one time to another.
    private func shots(_ from: String, _ to: String, _ count: Int = 60, camera: String = "NIKON Z 9") -> [OriginalPhoto] {
        let a = time(from), b = time(to)
        return (0..<count).map { index in OriginalPhoto(path: "\(camera)/DSC_\(1000 + index).NEF", fileSize: 1, modified: 0, capturedAt: CaptureClock.text(count == 1 ? a : a + (b - a) * index / (count - 1)), camera: camera) }
    }
    private func hours(_ outing: Outing, _ photos: [OriginalPhoto]) -> Double? { ClockMismatch.find(in: outing, originals: photos).map { Double($0.shift) / 3600 } }

    func testACameraOffByHoursIsTold() throws {
        let found = try XCTUnwrap(ClockMismatch.find(in: outing(), originals: shots("10:46", "13:33")))
        XCTAssertEqual(found.shift, 3600); XCTAssertEqual([found.start, found.end, found.checklist], ["11:46", "14:37", "S1"]); XCTAssertNil(found.suspect); XCTAssertNil(found.phone)
        XCTAssertEqual(found.cameras.map(\.count), [60]); XCTAssertEqual(found.cameras[0].firstTime, "2026-12-11T10:46:00"); XCTAssertEqual(found.cameras[0].first.name, "DSC_1000")
        XCTAssertEqual(hours(outing(), shots("13:50", "16:35")), -2)
        XCTAssertEqual(hours(outing("07:00:00", 120), shots("19:05", "20:55")), -12, "a list entered in the morning for the evening")
        XCTAssertEqual(hours(outing("07:00:00", 120), shots("10:32", "12:27")), -3.5, "a zone half an hour off")
        // One shot at home that morning changes nothing.
        XCTAssertEqual(hours(outing(), shots("10:46", "13:33", 80) + shots("06:10", "06:10", 1)), 1)
    }

    func testPhotosOnlyTakenAtOtherTimesAreNotTold() {
        for (name, start, minutes, photos) in [
            ("inside", "11:46:00", 171, shots("11:50", "14:30")), ("a few minutes before", "14:16:00", 150, shots("14:11", "16:40")),
            ("begun late and gone on after", "09:00:00", 120, shots("08:20", "12:10")), ("an hour before, all along the list", "09:00:00", 120, shots("08:00", "10:58") ),
            ("one corner of a long list", "06:00:00", 360, shots("05:10", "07:00")), ("an afternoon elsewhere", "06:00:00", 300, shots("14:00", "15:30")),
            ("half an hour early", "07:00:00", 180, shots("06:30", "09:20")), ("two or three, both would do", "06:00:00", 360, shots("08:40", "13:10")),
            ("three photos", "11:46:00", 171, shots("10:46", "13:33", 3)), ("some before it was begun", "11:46:00", 171, shots("11:00", "11:10", 3) + shots("11:50", "13:40", 57)),
        ] as [(String, String, Double, [OriginalPhoto])] { XCTAssertNil(ClockMismatch.find(in: outing(start, minutes), originals: photos), name) }
        // Noted in passing, without a start, without photos, made from the photos themselves.
        XCTAssertNil(hours(outing("11:46:00", nil), shots("10:46", "13:33"))); XCTAssertNil(hours(outing(nil, 171), shots("10:46", "13:33"))); XCTAssertNil(hours(outing(), []))
        var made = outing(); made.fromPhotos = PhotoMadeOuting(personID: person, date: "2026-12-11", start: "11:46", end: "14:37", name: "", latitude: nil, longitude: nil, place: nil, region: nil); XCTAssertNil(hours(made, shots("10:46", "13:33")))
    }

    func testAPhoneAmongThemPointsToOneOfTheTwo() throws {
        let camera = shots("10:46", "13:33"), phone = "iPhone 18 Pro"
        func told(_ its: [OriginalPhoto]) throws -> String { let found = try XCTUnwrap(ClockMismatch.find(in: outing(), originals: camera + its)); return "\(found.suspect.map { "\($0)" } ?? "-") \(found.phone?.count ?? 0)" }
        XCTAssertEqual(try told(shots("12:30", "14:20", 3, camera: phone)), "camera 3"); XCTAssertEqual(try told(shots("10:50", "13:00", 3, camera: phone)), "checklist 3")
        XCTAssertEqual(try told(shots("12:30", "13:10", 3, camera: phone)), "- 0", "within both"); XCTAssertEqual(try told(shots("18:00", "18:10", 3, camera: phone)), "- 0", "within neither")
        XCTAssertEqual(try told(shots("12:30", "14:20", 3, camera: "NIKON Z 8")), "- 0", "another camera may be as wrong")
        // Only finished photos from the phone tell as much. One of the camera's own, put right before it was exported, is not in it.
        func works(_ from: String, _ camera: String) -> [OutingWork] { [OutingWork(photoID: UUID(), stem: "x", capturedAt: "2026-12-11T" + from + ":00", camera: camera)] }
        let told = try XCTUnwrap(ClockMismatch.find(in: outing(), originals: camera, works: works("14:20", phone) + works("14:30", "NIKON Z 9"))); XCTAssertEqual(told.suspect, .camera); XCTAssertEqual(told.phone?.count, 1); XCTAssertEqual(told.cameras.map(\.count), [60]); XCTAssertEqual(told.cameras[0].end, "2026-12-11T13:33:00")
        XCTAssertEqual(ClockMismatch.find(in: outing(), originals: camera, works: works("10:50", phone))?.suspect, .checklist)
        // Off by as much as the camera is: the list then. Another off by something else is a matter of its own.
        let both = try XCTUnwrap(ClockMismatch.find(in: outing(), originals: camera + shots("10:50", "13:20", 9, camera: phone))); XCTAssertEqual(both.suspect, .checklist); XCTAssertEqual(both.cameras.map(\.count), [60, 9]); XCTAssertEqual(CameraTimes.together(both.cameras)?.count, 69)
        XCTAssertEqual(ClockMismatch.find(in: outing(), originals: camera + shots("08:46", "11:33", 20, camera: "NIKON Z 8"))?.cameras.map(\.model), ["NIKON Z 9"])
    }

    func testPutRightItIsToldNoMore() throws {
        let photos = shots("10:46", "13:33"), right = photos.map { $0.corrected(to: CaptureClock.moved($0.capturedAt!, by: 3600)!) }
        XCTAssertNil(hours(outing(), right)); let camera = try XCTUnwrap(CameraTimes.of(right).first); XCTAssertEqual(camera.shift, 3600); XCTAssertEqual(camera.firstTime, "2026-12-11T10:46:00"); XCTAssertEqual(camera.start, "2026-12-11T11:46:00")
        XCTAssertNil(CameraTimes.of(right + photos.prefix(1).map { OriginalPhoto(path: "x/DSC_1.NEF", fileSize: 1, modified: 0, capturedAt: $0.capturedAt, camera: $0.camera) }).first?.shift, "not all of them")
        // Put right by the wrong amount it is told again, from where it is now.
        XCTAssertEqual(hours(outing(), photos.map { $0.corrected(to: CaptureClock.moved($0.capturedAt!, by: -3600)!) }), 2)
    }

    func testFinishedPhotosCountWithTheirCameraAndTheirTimeIsTakenBack() async throws {
        let work = OutingWork(photoID: UUID(), stem: "DSC_2000", capturedAt: "2026-12-11T10:30:00", camera: "NIKON Z 9 "), none = OutingWork(photoID: UUID(), stem: "DSC_2001", capturedAt: nil, camera: "NIKON Z 9")
        let camera = try XCTUnwrap(CameraTimes.of(shots("10:46", "13:33"), works: [work, none]).first); XCTAssertEqual(camera.count, 61); XCTAssertEqual(camera.first.work, work.photoID); XCTAssertEqual(camera.model, "NIKON Z 9")
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        try await f.store.setDismissedClockMismatches(["S2", "S1"], personID: f.helen); var kept = try await f.store.dismissedClockMismatches(personID: f.helen); XCTAssertEqual(kept, ["S1", "S2"]); kept = try await f.store.dismissedClockMismatches(personID: f.wendy); XCTAssertEqual(kept, [])
        try await f.store.setDismissedClockMismatches([], personID: f.helen); kept = try await f.store.dismissedClockMismatches(personID: f.helen); XCTAssertEqual(kept, [])
        try await f.store.close()
    }
}
