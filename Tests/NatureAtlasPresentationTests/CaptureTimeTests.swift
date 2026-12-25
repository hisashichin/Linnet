import Foundation
import NatureAtlasCore
import XCTest

/// A camera's clock put right: before its photos are copied, and later from one finished photo.
@MainActor final class CaptureTimeTests: XCTestCase {
    private var base: URL!, app: AppModel!, person: UUID!, keys: [String] = []
    private var raws: URL { base.appendingPathComponent("原片") }
    private var works: URL { base.appendingPathComponent("成片") }
    private var copy: PhotoCopyStatus { .shared }

    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-CaptureTimes-" + UUID().uuidString)
        for folder in [raws, works] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library")); person = try XCTUnwrap(app.selectedPersonID)
        let library = app.snapshot?.manifest.libraryID
        keys = [OutingsModel.originalsKey(library: library, person: person), AppModel.worksKey(library: library, person: person)]
        UserDefaults.standard.set(raws.path, forKey: keys[0]); await app.setWorksFolder(works, for: person)
        copy.pending = nil; copy.run = nil
    }
    override func tearDown() async throws {
        copy.pending = nil; copy.run = nil; for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        try await app.workspace.close(); app = nil; try? FileManager.default.removeItem(at: base)
    }
    private func written(_ path: String) -> String? { (try? String(contentsOf: raws.appendingPathComponent(path), encoding: .utf8)).flatMap(XMPRating.captureTime(in:)) }

    func testAClockIsPutRightBeforeTheCopy() async throws {
        let card = base.appendingPathComponent("card")
        for (index, name) in ["DSC_1.NEF", "DSC_2.NEF"].enumerated() { try writeTestPicture(card.appendingPathComponent(name), gray: 0.2 + 0.3 * CGFloat(index), date: "2026:12:01 2\(index + 1):30:00") }
        await app.offerPhotoCopy([card], kind: .originals); copy.choose(moving: false)
        var pending = try XCTUnwrap(copy.pending); let camera = try XCTUnwrap(pending.cameras.first); XCTAssertEqual(pending.cameras.count, 1); XCTAssertEqual(camera.count, 2); XCTAssertEqual(camera.shift, 0); XCTAssertEqual(camera.first.name, "DSC_1")
        XCTAssertEqual(Set(pending.originals.items.map(\.folder)), ["2026-12-01"]); XCTAssertEqual(CaptureClocks.span(camera.start, camera.end), "2026年12月1日 21:30 – 22:30")

        await app.correctPendingClock(camera.id, by: 2 * 3600); pending = try XCTUnwrap(copy.pending); XCTAssertFalse(copy.replans)
        XCTAssertEqual(pending.originals.items.map(\.folder).sorted(), ["2026-12-01", "2026-12-02"]); XCTAssertEqual(pending.cameras.first?.shift, 7200); XCTAssertEqual(pending.cameras.first.map { CaptureClocks.span($0.start, $0.end) }, "2026年12月1日 23:30 – 12月2日 00:30")
        // Chosen again (another folder in 设置) it is kept; taken back, and said once more.
        await app.refreshPendingCopy(); XCTAssertEqual(copy.pending?.cameras.first?.shift, 7200)
        await app.correctPendingClock(camera.id, by: 0); XCTAssertEqual(copy.pending?.cameras.first?.shift, 0); await app.correctPendingClock(camera.id, by: 7200)

        app.startPendingCopy()
        for _ in 0..<200 where copy.run?.finished != true { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(copy.run?.finished, true); XCTAssertEqual(copy.run?.failures.count, 0)
        XCTAssertEqual(written("2026-12-01/DSC_1.xmp"), "2026-12-01T23:30:00"); XCTAssertEqual(written("2026-12-02/DSC_2.xmp"), "2026-12-02T00:30:00")
        XCTAssertFalse(FileManager.default.fileExists(atPath: card.appendingPathComponent("DSC_1.xmp").path)); let left = try await app.workspace.library().pendingCaptureTimes(personID: person); XCTAssertTrue(left.isEmpty)
    }

    func testAFinishedPhotosTimeIsItsOriginals() async throws {
        try writeTestPicture(raws.appendingPathComponent("2026-12-02/DSC_1.NEF"), gray: 0.4, date: "2026:12:02 07:30:00"); try writeTestPicture(works.appendingPathComponent("DSC_1.jpg"), gray: 0.6, date: "2026:12:02 07:30:00"); try writeTestPicture(works.appendingPathComponent("lone.jpg"), gray: 0.8, date: "2026:12:02 09:00:00")
        _ = try await app.outingsModel.cache(raws).rescan(joining: true); await app.scanWorksFolders(people: [person]); await app.refresh()
        let library = try await app.workspace.library(), all = try await library.readyPhotos(personID: person), one = try XCTUnwrap(all.first { $0.fields.originalFilename == "DSC_1.jpg" }).id, lone = try XCTUnwrap(all.first { $0.fields.originalFilename == "lone.jpg" }).id
        func shown() async throws -> [String?] { try await [library.photoDetail(id: one).photo.fields.correctedCaptureLocal, library.photoDetail(id: lone).photo.fields.correctedCaptureLocal] }
        func save(_ ids: Set<UUID>, _ change: (inout PhotoEditDraft) -> Void) async throws {
            await app.editSelectedPhotos(ids: ids); let selection = try XCTUnwrap(app.photoEditorSelection); var draft = PhotoEditDraft(photos: selection.details.map(\.photo)); change(&draft)
            try await app.savePhotoEdit(selection, edit: draft.edit); app.photoEditorSelection = nil
        }
        await app.editSelectedPhotos(ids: [one, lone]); XCTAssertEqual(app.photoEditorSelection?.originals.mapValues(\.path), [one: "2026-12-02/DSC_1.NEF"]); app.photoEditorSelection = nil

        try await save([one]) { $0.setTime("08:30:00"); $0.title.value = "Kingfisher" }
        var now = try await shown(); XCTAssertEqual(now, ["2026-12-02T08:30:00", nil]); XCTAssertEqual(written("2026-12-02/DSC_1.xmp"), "2026-12-02T08:30:00"); let title = try await library.photoDetail(id: one).photo.fields.title; XCTAssertEqual(title, "Kingfisher")
        // Open in the viewer meanwhile, it says the new time there; taken out, the viewer goes on to the other, then closes.
        app.openPhotoBrowser(one, photos: try await library.readyPhotos(personID: person)); try await save([one]) { $0.setTime("08:45:00") }; XCTAssertEqual(app.viewerPhoto?.fields.correctedCaptureLocal, "2026-12-02T08:45:00")
        await app.editSelectedPhotos(ids: [one]); try await app.removePhotos(XCTUnwrap(app.photoEditorSelection), reason: "test"); XCTAssertEqual(app.photoBrowserID, lone); XCTAssertEqual(app.photoBrowserContext?.photoIDs, [lone])
        await app.editSelectedPhotos(ids: [lone]); try await app.removePhotos(XCTUnwrap(app.photoEditorSelection), reason: "test"); XCTAssertNil(app.photoBrowserID); try await app.restoreArchive(photos: [one, lone]); app.photoEditorSelection = nil
        // Both at once: the one without an original keeps its time to itself.
        try await save([one, lone]) { $0.setDay("2026-12-01"); $0.setTime("10:00") }
        now = try await shown(); XCTAssertEqual(now, ["2026-12-01T10:00:00", "2026-12-01T10:00:00"]); let notes = try await library.originalPlaces(personID: person); XCTAssertEqual(notes.values.map(\.capturedAt), ["2026-12-01T10:00:00"])
        try await save([one, lone]) { $0.restoreFileTime() }
        now = try await shown(); XCTAssertEqual(now, [nil, nil]); XCTAssertEqual(written("2026-12-02/DSC_1.xmp"), "2026-12-02T07:30:00"); let left = try await library.originalPlaces(personID: person); XCTAssertTrue(left.isEmpty)
    }

    func testATimeWaitsForItsDisk() async throws {
        let raw = raws.appendingPathComponent("a/DSC_1.NEF"), away = base.appendingPathComponent("away"); try writeTestPicture(raw, gray: 0.4, date: "2026:12:02 07:30:00")
        let photo = try await app.outingsModel.cache(raws).rescan(joining: true)[0], library = try await app.workspace.library()
        try FileManager.default.moveItem(at: raws, to: away)
        _ = try await library.setOriginalPlaces([(photo, OriginalPlaceNote(capturedAt: "2026-12-02T08:30:00"))], personID: person)
        var wrote = await app.outingsModel.writeCaptureTimes(person, in: app); XCTAssertFalse(wrote); var left = try await library.pendingCaptureTimes(personID: person); XCTAssertEqual(left.count, 1)
        try FileManager.default.moveItem(at: away, to: raws); wrote = await app.outingsModel.writeCaptureTimes(person, in: app); XCTAssertTrue(wrote); XCTAssertEqual(written("a/DSC_1.xmp"), "2026-12-02T08:30:00")
        left = try await library.pendingCaptureTimes(personID: person); XCTAssertTrue(left.isEmpty)
        // One that cannot be read is left as it is, said, and not tried for ever.
        try Data("not a sidecar".utf8).write(to: raws.appendingPathComponent("a/DSC_1.xmp")); _ = try await library.setOriginalPlaces([(photo, OriginalPlaceNote(capturedAt: "2026-12-02T09:30:00"))], personID: person); copy.notice = nil
        wrote = await app.outingsModel.writeCaptureTimes(person, in: app); XCTAssertFalse(wrote); XCTAssertEqual(copy.notice, "1 张 RAW 的拍摄时间未能写入 .xmp 文件，Lightroom 中仍显示修正前的时间。"); copy.notice = nil
        left = try await library.pendingCaptureTimes(personID: person); XCTAssertTrue(left.isEmpty); XCTAssertEqual(try String(contentsOf: raws.appendingPathComponent("a/DSC_1.xmp"), encoding: .utf8), "not a sidecar")
    }

    func testHowMuchAClockIsMovedReadsPlainly() {
        XCTAssertEqual([3600, -50_400, 93_784, -30].map(CaptureClocks.moved), ["已延后 1 小时", "已提前 14 小时", "已延后 1 天 2 小时 3 分 4 秒", "已提前 30 秒"])
        XCTAssertEqual(CaptureClocks.span("2026-12-31T23:00:00", "2027-01-01T01:00:00"), "2026年12月31日 23:00 – 2027年1月1日 01:00"); XCTAssertEqual(CaptureClocks.span("2026-12-02T07:30:05", "2026-12-02T07:30:50"), "2026年12月2日 07:30")
    }

    /// An outing's photos an hour before its checklist: said on its page, put right there with what is known of the checklist, for
    /// that camera only; taken back; left be; and gone once the checklist is changed on eBird instead.
    func testAnOutingsPhotosAnHourOffTheChecklist() async throws {
        let library = try await app.workspace.library(), account = try await library.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "synthetic")), outings = app.outingsModel
        func list(_ start: String) async throws {
            let csv = "Submission ID,Scientific Name,Count,Date,Time,Duration (Min),Location,Location ID,Latitude,Longitude,Protocol\nS1,Alcedo atthis,1,2026-12-11,\(start),120,TEST,L1,35,139,Test\n"
            _ = try await library.importObservations(library.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person], policy: .reconcileChecklists))
        }
        try await list("09:00 AM")
        for minute in 0..<12 { try writeTestPicture(raws.appendingPathComponent("2026-12-11/DSC_\(100 + minute).NEF"), gray: 0.05 * CGFloat(minute + 1), date: String(format: "2026:12:11 %02d:%02d:00", 8 + minute / 6, minute % 6 * 10)) }
        _ = try await outings.cache(raws).rescan(joining: true); await outings.load(app)
        for _ in 0..<500 where outings.clocks.mismatch == nil { try await Task.sleep(for: .milliseconds(20)) }
        let found = try XCTUnwrap(outings.clocks.mismatch); XCTAssertEqual(found.shift, 3600); XCTAssertEqual(outings.clocks.cameras.count, 1); XCTAssertEqual(outings.clocks.cameras.first?.first.name, "DSC_100")
        XCTAssertEqual(ClockMismatchNote.title(found), "照片与清单时间相差 1 小时"); XCTAssertTrue(ClockMismatchNote.detail(found) { _ in "TEST" }.hasPrefix("TEST 拍摄 08:00–09:50 · 清单 09:00–11:00"))

        let undo = UndoManager(), camera = Set(found.cameras.map(\.id)); copy.notice = nil
        await outings.correctClocks(["other"], by: 3600, undoManager: undo); XCTAssertFalse(undo.canUndo)
        await outings.correctClocks(camera, by: 3600, undoManager: undo)
        XCTAssertNil(outings.clocks.mismatch); XCTAssertEqual(outings.photos.first?.capturedAt, "2026-12-11T09:00:00"); XCTAssertEqual(outings.clocks.cameras.first?.shift, 3600); XCTAssertEqual(outings.placedByHand, []); XCTAssertEqual(written("2026-12-11/DSC_100.xmp"), "2026-12-11T09:00:00")
        XCTAssertEqual(copy.notice?.hasPrefix("已将 12 张的拍摄时间延后 1 小时"), true)
        // Taken back by what the camera recorded, and by ⌘Z.
        await outings.correctClocks(camera, by: 0, undoManager: nil); XCTAssertEqual(outings.photos.first?.capturedAt, "2026-12-11T08:00:00"); XCTAssertEqual(outings.clocks.mismatch, found); XCTAssertEqual(written("2026-12-11/DSC_100.xmp"), "2026-12-11T08:00:00")
        await outings.correctClocks(camera, by: 3600, undoManager: undo); undo.undo()
        for _ in 0..<500 where outings.clocks.mismatch == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(outings.clocks.mismatch, found)

        let outing = try XCTUnwrap(outings.selectedID); await outings.ignoreMismatch(of: outing, undoManager: nil); XCTAssertNil(outings.clocks.mismatch); XCTAssertEqual(outings.clocks.cameras.count, 1)
        await outings.loadDetail(); XCTAssertNil(outings.clocks.mismatch); await outings.ignoreMismatch(false, of: outing, undoManager: nil); XCTAssertEqual(outings.clocks.mismatch, found)
        try await list("08:00 AM"); await outings.load(app); for _ in 0..<500 where outings.clocks.mismatch != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(outings.clocks.mismatch); copy.notice = nil
    }

    /// Photos a day off their outing are in 整理; put right there they are in it.
    func testPhotosADayOffFindTheirOuting() async throws {
        let library = try await app.workspace.library(), account = try await library.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "synthetic")), outings = app.outingsModel
        let csv = "Submission ID,Scientific Name,Count,Date,Time,Duration (Min),Location,Location ID,Latitude,Longitude,Protocol\nS1,Alcedo atthis,1,2026-12-11,09:00 AM,120,TEST,L1,35,139,Test\n"
        _ = try await library.importObservations(library.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person]))
        for (index, name) in ["DSC_1.NEF", "DSC_2.NEF"].enumerated() { try writeTestPicture(raws.appendingPathComponent(name), gray: 0.3 + 0.3 * CGFloat(index), date: "2026:12:10 09:\(index + 1)0:00") }
        try writeTestPicture(works.appendingPathComponent("lone.jpg"), gray: 0.8, date: "2026:12:10 09:40:00")
        _ = try await outings.cache(raws).rescan(joining: true); await app.scanWorksFolders(people: [person]); await app.refresh(); await outings.load(app, detail: false); await outings.readUnplaced(app)
        let status = UnplacedStatus.shared, group = try XCTUnwrap(status.found.groups.first), cameras = CameraTimes.of(group.originals, works: group.works); XCTAssertEqual(group.count, 3); XCTAssertEqual(cameras.map(\.count).reduce(0, +), 3)
        let undo = UndoManager(); await outings.correctClocks(Set(cameras.map(\.id)), of: group, by: 86_400, person: person, undoManager: undo)
        XCTAssertEqual(status.found.count, 0); XCTAssertEqual(status.done?.outing?.date, "2026-12-11"); XCTAssertEqual(status.done?.text, "已将 3 张的拍摄时间延后 1 天"); XCTAssertEqual(written("DSC_1.xmp"), "2026-12-11T09:10:00")
        undo.undo(); for _ in 0..<500 where status.found.count != 3 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(status.found.count, 3); XCTAssertEqual(status.found.groups.first?.start, "09:10")
        // Taken back on the outing's page they are of no outing: nothing says to look there.
        await outings.correctClocks(Set(cameras.map(\.id)), of: try XCTUnwrap(status.found.groups.first), by: 86_400, person: person, undoManager: nil); for _ in 0..<500 where outings.photos.count != 2 { await outings.loadDetail(); try await Task.sleep(for: .milliseconds(20)) }
        await outings.correctClocks(Set(outings.clocks.cameras.map(\.id)), by: 0, undoManager: nil); XCTAssertEqual(status.found.groups.first?.originals.count, 2); XCTAssertEqual(status.done?.text, "已恢复 2 张的拍摄时间"); XCTAssertNil(status.done?.outing); status.done = nil; copy.notice = nil
    }
}
