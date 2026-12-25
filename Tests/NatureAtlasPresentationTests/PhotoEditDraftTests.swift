import Foundation
import XCTest
@testable import NatureAtlasCore


/// 编辑照片: a field starts at what the photos have and is saved only when it ends up different.
final class PhotoEditDraftTests: XCTestCase {
    private func photo(_ change: (inout PhotoFields) -> Void = { _ in }) -> Photo {
        var fields = PhotoFields(originalFilename: "A.jpg", storedFilename: "A.jpg", relativePath: "Photos/A.jpg", sha256: String(repeating: "a", count: 64))
        fields.captureLocal = "2026-03-05T07:08:09"; fields.utcOffsetMinutes = 540
        change(&fields)
        return Photo(id: UUID(), fields: fields, metadata: RecordMetadata(createdAt: Date(), updatedAt: Date(), revision: 1, originDeviceID: UUID(), deletedAt: nil))
    }

    func testNothingIsSavedUntilSomethingIsDifferent() {
        var draft = PhotoEditDraft(photos: [photo { $0.rating = 3; $0.title = "Dawn" }])
        XCTAssertFalse(draft.canSave); XCTAssertTrue(draft.edit.isEmpty)
        draft.rating.value = 4; XCTAssertEqual(draft.edit.rating, .set(4)); XCTAssertFalse(draft.edit.title.isChanged)
        draft.rating.value = 3; XCTAssertFalse(draft.canSave)
        draft.rating.value = .some(nil); XCTAssertEqual(draft.edit.rating, .set(nil))
        draft.rating.value = 3; draft.title.value = ""; XCTAssertEqual(draft.edit.title, .set(""))
    }

    func testPhotosThatDifferStayAsTheyAreUnlessGivenOneValue() {
        let member = UUID()
        var draft = PhotoEditDraft(photos: [photo { $0.rating = 3; $0.isFeatured = true; $0.photographerPersonID = member }, photo { $0.photographerPersonID = member; $0.captureLocal = "2026-03-06T07:08:09" }])
        XCTAssertTrue(draft.rating.differs); XCTAssertTrue(draft.featured.differs); XCTAssertFalse(draft.member.differs)
        XCTAssertNil(draft.day); XCTAssertEqual(draft.time, ""); XCTAssertEqual(draft.zone, 540)
        XCTAssertTrue(draft.edit.isEmpty)
        // "No stars" given to photos that differ is a change, unlike leaving them.
        draft.rating.value = .some(nil); XCTAssertFalse(draft.rating.differs); XCTAssertEqual(draft.edit.rating, .set(nil))
        draft.setDay("2026-03-07"); XCTAssertEqual(draft.capture, .incomplete); XCTAssertFalse(draft.canSave)
        draft.setTime("7:30"); XCTAssertEqual(draft.edit.correctedCaptureLocal, .set("2026-03-07T07:30:00")); XCTAssertEqual(draft.edit.correctedOffsetMinutes, .set(540))
    }

    func testACorrectedTimeGoesBackToTheFiles() {
        var draft = PhotoEditDraft(photos: [photo { $0.correctedCaptureLocal = "2026-03-05T08:08:09"; $0.correctedOffsetMinutes = 480 }])
        XCTAssertTrue(draft.isCorrected); XCTAssertEqual(draft.time, "08:08:09"); XCTAssertEqual(draft.zone, 480); XCTAssertEqual(draft.capture, .unchanged)
        draft.restoreFileTime()
        XCTAssertEqual(draft.time, "07:08:09"); XCTAssertEqual(draft.edit.correctedCaptureLocal, .set(nil)); XCTAssertEqual(draft.edit.correctedOffsetMinutes, .set(nil))
        draft.setTime("09:00"); XCTAssertEqual(draft.capture, .set("2026-03-05T09:00:00", 540))
        // Typed back to the file's own time, there is no correction left.
        draft.setTime("07:08:09"); XCTAssertEqual(draft.capture, .fromFile)
    }

    func testSettlingTheTimeConfirmsTheOneThereIs() {
        var draft = PhotoEditDraft(photos: [photo()], confirmsCapture: true)
        XCTAssertTrue(draft.canSave); XCTAssertEqual(draft.capture, .set("2026-03-05T07:08:09", 540))
        draft = PhotoEditDraft(photos: [photo { $0.captureLocal = nil; $0.utcOffsetMinutes = nil }], confirmsCapture: true, hereMinutes: 420)
        XCTAssertFalse(draft.canSave); XCTAssertEqual(draft.zone, 420)
        draft.setDay("2026-03-07"); XCTAssertFalse(draft.canSave)
        draft.setTime("07：30"); XCTAssertEqual(draft.capture, .set("2026-03-07T07:30:00", 420)); XCTAssertTrue(draft.canSave)
        // A zone alone is nothing to save without a time.
        draft = PhotoEditDraft(photos: [photo { $0.captureLocal = nil; $0.utcOffsetMinutes = nil }], hereMinutes: 420)
        draft.setZone(540); XCTAssertEqual(draft.capture, .unchanged)
    }

    func testTimesOfDay() {
        for (text, clock) in [("16:01", "16:01:00"), ("9:05:30", "09:05:30"), ("1601", "16:01:00"), ("160127", "16:01:27"), (" 7：30 ", "07:30:00")] { XCTAssertEqual(PhotoEditDraft.clock(text), clock, text) }
        for text in ["", "16", "24:00", "16:60", "16:1", "16:01:", "ab:cd", "16:01:02:03"] { XCTAssertNil(PhotoEditDraft.clock(text), text) }
    }

    func testTimeZonesNameAPlaceOnlyWhereItIsOneAllYear() {
        XCTAssertEqual(CaptureZone.title(540), "日本、韩国（UTC+9）"); XCTAssertEqual(CaptureZone.title(330), "印度（UTC+5:30）")
        XCTAssertEqual(CaptureZone.title(120), "UTC+2"); XCTAssertEqual(CaptureZone.title(-210), "UTC−3:30"); XCTAssertEqual(CaptureZone.title(nil), "未记录")
    }

    func testMonthsStartOnTheirWeekday() {
        // 1 March 2026 is a Sunday, the last column.
        XCTAssertEqual(CalendarMonth.cells("2026-03").prefix(7), [nil, nil, nil, nil, nil, nil, "2026-03-01"]); XCTAssertEqual(CalendarMonth.cells("2026-03").count, 37)
        XCTAssertEqual(CalendarMonth.shifted("2026-01", by: -1), "2025-12"); XCTAssertEqual(CalendarMonth.shifted("2025-12", by: 1), "2026-01")
    }
}
