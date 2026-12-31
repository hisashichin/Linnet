import Combine
import Foundation
import LinnetCore
import XCTest

/// Stars and flags live in a file Lightroom writes too: undoing here takes back only what was written here.
@MainActor final class SidecarUndoTests: XCTestCase {
    private var base: URL!, app: AppModel!, key = ""
    private var outings: OutingsModel { app.outingsModel }

    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-Sidecars-" + UUID().uuidString)
        let shots = base.appendingPathComponent("原片"); try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try XCTUnwrap(app.selectedPersonID), library = try await app.workspace.library()
        key = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: person)
        UserDefaults.standard.set(shots.path, forKey: key)
        let account = try await library.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "synthetic"))
        let csv = "Submission ID,Scientific Name,Count,Date,Time,Location,Location ID,Latitude,Longitude,Protocol\nS1,Alcedo atthis,1,2026-10-18,09:10 AM,TEST,L1,35,139,Test\n"
        let plan = try await library.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person])
        _ = try await library.importObservations(plan)
        await outings.load(app, detail: false)
    }
    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: key); try await app.workspace.close(); app = nil
        try? FileManager.default.removeItem(at: base)
    }
    /// A RAW stand-in (never decoded here) and its place.
    private func shot(_ stem: String) throws -> (photo: OriginalPhoto, file: URL) {
        let photo = OriginalPhoto(path: stem + ".NEF", fileSize: 3, modified: 1, capturedAt: "2026-10-18T09:10:00", subsecond: nil, camera: "X")
        let file = try XCTUnwrap(outings.url(photo)); try Data("raw".utf8).write(to: file)
        return (photo, file)
    }
    private func marks(_ file: URL) -> XMPMarks { XMPRating.marks(for: [file])[file] ?? XMPMarks() }

    func testUndoLeavesStarsGivenSinceInAnotherProgram() async throws {
        let one = try shot("DSC_1")
        await outings.rate(one.photo, 3)
        try XMPRating.write(5, for: one.file)
        await outings.undoRating()
        XCTAssertEqual(marks(one.file).rating, 5); XCTAssertEqual(outings.rating(of: one.photo), 5, "shown as it now is")
        XCTAssertEqual(outings.deskMessage, "DSC_1 已在其他软件中修改，未撤销"); XCTAssertNil(outings.deskError); XCTAssertTrue(outings.ratingUndo.isEmpty)
    }

    /// The suggestion fills in a photo without stars only: not one rated in Lightroom a moment ago, not on pressing again
    /// once that was read here, not one rated here. The number keys still write whatever they say.
    func testASuggestionNeverReplacesStarsAlreadyGiven() async throws {
        let one = try shot("DSC_1"), two = try shot("DSC_2"), three = try shot("DSC_3")
        var feed = outings.$autoStars; Just([one.photo.id: 2, two.photo.id: 2, three.photo.id: 2]).assign(to: &feed)
        try XMPRating.write(4, for: one.file)
        var took = await outings.adopt(one.photo); XCTAssertFalse(took); XCTAssertEqual(outings.deskMessage, "DSC_1 已在其他软件中修改，未采纳")
        for _ in 0..<2 { took = await outings.adopt(one.photo); XCTAssertFalse(took); XCTAssertEqual(marks(one.file).rating, 4); XCTAssertEqual(outings.deskMessage, "DSC_1 已有星级，未采纳") }
        XCTAssertTrue(outings.ratingUndo.isEmpty)
        await outings.rate(two.photo, 5); took = await outings.adopt(two.photo); XCTAssertFalse(took); XCTAssertEqual(marks(two.file).rating, 5)
        took = await outings.adopt(three.photo); XCTAssertTrue(took); XCTAssertEqual(marks(three.file).rating, 2)
        await outings.rate(one.photo, 1); XCTAssertEqual(marks(one.file).rating, 1)
        // Its stars taken away in Lightroom since: the file has none, so it may be filled in again.
        await outings.rate(one.photo, 0); took = await outings.adopt(one.photo); XCTAssertTrue(took); XCTAssertEqual(marks(one.file).rating, 2)
    }

    func testAFlagGivenElsewhereDoesNotKeepTheStarsFromBeingUndone() async throws {
        let one = try shot("DSC_1")
        await outings.rate(one.photo, 3); await outings.rate(one.photo, 4)
        try XMPRating.write(flag: .picked, for: one.file)
        await outings.undoRating()
        XCTAssertEqual(marks(one.file), XMPMarks(rating: 3, flag: .picked)); XCTAssertEqual(outings.deskMessage, "已撤销：DSC_1")
        // And the flag's own undo, after the stars changed elsewhere.
        await outings.setFlag(one.photo, .rejected); try XMPRating.write(1, for: one.file)
        await outings.undoRating()
        XCTAssertEqual(marks(one.file), XMPMarks(rating: 1, flag: .picked))
        await outings.setFlag(one.photo, .rejected); try XMPRating.write(flag: nil, for: one.file)
        await outings.undoRating()
        XCTAssertNil(marks(one.file).flag); XCTAssertNil(outings.flag(of: one.photo))
    }

    /// What a press replaces is what the file held then, so undoing it gives Lightroom's stars back, not older ones.
    func testUndoGivesBackWhatTheFileHeldNotWhatWasLastRead() async throws {
        let one = try shot("DSC_1")
        await outings.rate(one.photo, 2); try XMPRating.write(5, for: one.file)
        await outings.rate(one.photo, 1); await outings.undoRating()
        XCTAssertEqual(marks(one.file).rating, 5); XCTAssertEqual(outings.rating(of: one.photo), 5)
        await outings.undoRating()
        XCTAssertEqual(marks(one.file).rating, 5, "the first press was replaced elsewhere before that")
    }
}

/// 添加原片 from start to finish: what the check page says before, and what is said after.
@MainActor final class AddingOriginalsTests: XCTestCase {
    func testAddingTheSameOriginalsAgainBringsOnlyWhatIsMissing() async throws {
        let manager = FileManager.default, base = TestFolder.url.appendingPathComponent("Atlas-Adding-" + UUID().uuidString)
        let card = base.appendingPathComponent("card"), root = base.appendingPathComponent("原片"); try manager.createDirectory(at: card, withIntermediateDirectories: true)
        let app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try XCTUnwrap(app.addingPersonID), key = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: person), copy = PhotoCopyStatus.shared
        UserDefaults.standard.set(root.path, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key); copy.pending = nil; copy.run = nil; try? manager.removeItem(at: base) }
        func write(_ text: String, _ name: String) throws { try Data(text.utf8).write(to: card.appendingPathComponent(name)) }
        func run() async throws -> PhotoCopyStatus.Run {
            app.startPendingCopy()
            for _ in 0..<1000 { if let run = copy.run, run.finished { copy.pending = nil; copy.run = nil; return run }; try await Task.sleep(for: .milliseconds(10)) }
            throw CocoaError(.userCancelled)
        }
        try write("one", "DSC_1.NEF"); try write("two", "DSC_2.NEF"); try write("stars", "DSC_1.xmp")
        await app.offerPhotoCopy([card], kind: .originals)
        XCTAssertEqual(copy.pending?.amount, "2 张")
        // The sidecar goes while the page is open.
        let away = base.appendingPathComponent("away"); try manager.moveItem(at: card.appendingPathComponent("DSC_1.xmp"), to: away)
        var done = try await run()
        XCTAssertEqual(done.summary, "已复制原片 2 张 · 1 个 .xmp 未能复制，重新添加这些原片即可补全"); XCTAssertEqual(done.record?.originals.count, 2)
        try manager.moveItem(at: away, to: card.appendingPathComponent("DSC_1.xmp"))
        await app.offerPhotoCopy([card], kind: .originals)
        XCTAssertEqual(copy.pending?.onlySidecars, true); XCTAssertEqual(copy.pending?.amount, "1 个 .xmp"); XCTAssertEqual(copy.pending?.alreadyIn, 2)
        done = try await run()
        XCTAssertEqual(done.summary, "已补全 1 个 .xmp"); XCTAssertNil(done.record)
        let day = try XCTUnwrap(try manager.contentsOfDirectory(atPath: root.path).first)
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: root.appendingPathComponent(day).path)), ["DSC_1.NEF", "DSC_2.NEF", "DSC_1.xmp"])
        // A third time there is nothing to do, and that is all that is said.
        await app.offerPhotoCopy([card], kind: .originals)
        XCTAssertNil(copy.pending); XCTAssertEqual(copy.notice, "此 2 张照片均已添加过，无需再次添加。")
        try await app.workspace.close()
    }

    /// 移动: said on the page and remembered, done on the same disk without the Trash, and kept in the record.
    func testMovingOriginalsLeavesNothingBehindAndSaysSo() async throws {
        let manager = FileManager.default, base = TestFolder.url.appendingPathComponent("Atlas-Moving-" + UUID().uuidString)
        let from = base.appendingPathComponent("下载"), root = base.appendingPathComponent("原片"); try manager.createDirectory(at: from, withIntermediateDirectories: true)
        let app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try XCTUnwrap(app.addingPersonID), key = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: person), copy = PhotoCopyStatus.shared, choice = PhotoCopyStatus.movesKey(true)
        UserDefaults.standard.set(root.path, forKey: key); UserDefaults.standard.removeObject(forKey: choice)
        defer { for key in [key, choice] { UserDefaults.standard.removeObject(forKey: key) }; copy.pending = nil; copy.run = nil; try? manager.removeItem(at: base) }
        for name in ["DSC_1.NEF", "DSC_2.NEF", "DSC_2.xmp"] { try Data(name.utf8).write(to: from.appendingPathComponent(name)) }
        await app.offerPhotoCopy([from], kind: .originals)
        XCTAssertEqual(copy.pending?.moves, false, "copying until told otherwise"); XCTAssertEqual(copy.pending?.places, [.sameDisk])
        copy.choose(moving: true); XCTAssertEqual(copy.pending?.moves, true)
        app.startPendingCopy(); XCTAssertEqual(copy.run?.moving, true)
        for _ in 0..<1000 { if copy.run?.finished == true { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(copy.run?.summary, "已移动原片 2 张"); XCTAssertEqual(copy.run?.record?.moved, true); XCTAssertEqual(copy.run?.record?.originals.count, 2)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: from.path), [])
        // The next time it is chosen already; photos in a photo folder are only copied, whatever was chosen.
        try Data("three".utf8).write(to: from.appendingPathComponent("DSC_3.NEF")); await app.offerPhotoCopy([from], kind: .originals); XCTAssertEqual(copy.pending?.moves, true)
        let other = try XCTUnwrap(app.snapshot?.people.first { $0.id != person }).id, theirKey = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: other), theirs = base.appendingPathComponent("别人的原片")
        UserDefaults.standard.set(theirs.path, forKey: theirKey); defer { UserDefaults.standard.removeObject(forKey: theirKey) }
        try manager.createDirectory(at: theirs, withIntermediateDirectories: true); try Data("four".utf8).write(to: theirs.appendingPathComponent("DSC_4.NEF"))
        await app.offerPhotoCopy([theirs], kind: .originals); XCTAssertEqual(copy.pending?.moves, false); XCTAssertEqual(copy.pending?.canMove, false)
        // In a folder of one's own among the originals, a photo is there already.
        copy.pending = nil; let own = root.appendingPathComponent("20261207 公园"); try manager.createDirectory(at: own, withIntermediateDirectories: true); try Data("five".utf8).write(to: own.appendingPathComponent("DSC_5.NEF"))
        try Data("five".utf8).write(to: from.appendingPathComponent("DSC_5.NEF")); await app.offerPhotoCopy([from.appendingPathComponent("DSC_5.NEF")], kind: .originals)
        XCTAssertNil(copy.pending); XCTAssertEqual(copy.notice, "此照片已添加过，无需再次添加。")
        try await app.workspace.close()
    }
}
