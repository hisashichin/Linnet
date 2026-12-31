import Foundation
@testable import LinnetCore
import XCTest

/// The photo viewer over a library of its own, and what is said of the photos it changes.
@MainActor final class PhotoViewerTests: XCTestCase {
    private var base: URL!, works: URL!, app: AppModel!, person: UUID!, key = ""

    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-Viewer-" + UUID().uuidString); works = base.appendingPathComponent("成片")
        app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library")); person = try XCTUnwrap(app.selectedPersonID)
        key = AppModel.worksKey(library: app.snapshot?.manifest.libraryID, person: person); PhotoCopyStatus.shared.notice = nil
    }
    override func tearDown() async throws {
        app.outingsModel.cancel(); UserDefaults.standard.removeObject(forKey: key); PhotoCopyStatus.shared.notice = nil
        try await app.workspace.close(); app = nil; try? FileManager.default.removeItem(at: base)
    }
    /// Finished photos of October 2026, a minute apart from eight on, on the wall.
    private func shoot(_ days: [(day: Int, count: Int)]) async throws {
        for (day, count) in days { for i in 0..<count { try writeTestPicture(works.appendingPathComponent("\(day)-\(i).jpg"), gray: 0.5, date: String(format: "2026:10:%02d %02d:%02d:00", day, 8 + i / 60, i % 60)) } }
        await app.setWorksFolder(works, for: person); app.selection = .photos; await app.reloadPhotoLibrary()
    }
    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 { if done() { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail(what)
    }

    /// The wall is read 200 photos at a time, and the viewer stopped at the last one read, with only a part of its day along the foot.
    func testTheViewerOverTheWallGoesOnPastWhatTheWallHasRead() async throws {
        try await shoot([(21, 195), (20, 50), (19, 5)])
        XCTAssertEqual(app.photoLibrary.count, 200); XCTAssertEqual(app.photoTotal, 250)
        app.openPhotoBrowser(app.photoLibrary[2].id, photos: Array(app.photoLibrary.prefix(3)))
        XCTAssertNil(app.photoBrowserContext?.wall, "a list handed over is whole"); app.moveViewer(1); XCTAssertEqual(app.photoBrowserID, app.photoLibrary[2].id); app.endPhotoViewer()
        app.openPhotoBrowser(app.photoLibrary[0].id); try await Task.sleep(for: .milliseconds(100)); XCTAssertEqual(app.photoLibrary.count, 200, "far from the end nothing is read")
        app.endPhotoViewer()

        app.openPhotoBrowser(app.photoLibrary[196].id)
        try await until("the rest of the day") { app.photoBrowserContext?.photoIDs.count == 250 }
        XCTAssertEqual(app.photoBrowserContext?.photoIDs, app.photoLibrary.map(\.id), "in the wall's order"); XCTAssertEqual(app.viewerDay, "2026-10-20"); XCTAssertEqual(app.viewerDayPhotos.count, 50)
        for _ in 196..<249 { XCTAssertTrue(app.viewerCanMove(1)); app.moveViewer(1) }
        XCTAssertEqual(app.viewerDay, "2026-10-19"); XCTAssertFalse(app.viewerCanMove(1))

        // One taken out, the library is read again from the wall's top: the viewer goes on as before, and closes onto the photo it shows.
        app.moveViewer(-20); let gone = try XCTUnwrap(app.photoBrowserID)
        await app.editSelectedPhotos(ids: [gone]); try await app.removePhotos(XCTUnwrap(app.photoEditorSelection), reason: "test"); app.photoEditorSelection = nil
        XCTAssertEqual(app.photoBrowserContext?.photoIDs.count, 249); app.moveViewer(1)
        try await until("the wall as far as the viewer") { app.photoLibrary.count == 249 }
        XCTAssertEqual(app.photoBrowserContext?.photoIDs, app.photoLibrary.map(\.id))
        let last = app.photoBrowserID; app.closePhotoViewer(); XCTAssertEqual(app.activeSelectedPhotoID, last); XCTAssertEqual(app.photoRevealRequest, last)
    }
    /// Another search is another wall: a viewer put aside before it goes on with none of it.
    func testAViewerDoesNotGoOnWithAnotherWall() async throws {
        try await shoot([(21, 3)])
        app.openPhotoBrowser(app.photoLibrary[0].id); let whole = try XCTUnwrap(app.photoBrowserContext)
        app.photoFilter.search = "2026-10-21"; app.photoBrowserContext = PhotoBrowserContext(photoIDs: [whole.photoIDs[0]], photos: app.photoLibrary, wall: whole.wall)
        app.readViewerOn(); XCTAssertEqual(app.photoBrowserContext?.photoIDs.count, 1)
        app.photoFilter.search = ""; app.readViewerOn(); XCTAssertEqual(app.photoBrowserContext?.photoIDs, whole.photoIDs)

        // Its last photo given another species, a search for the first one has it no more: on from the one before.
        let gone = UUID(); app.photoBrowserContext = PhotoBrowserContext(photoIDs: [whole.photoIDs[0], gone], photos: app.photoLibrary, wall: whole.wall)
        app.readViewerOn(); XCTAssertEqual(app.photoBrowserContext?.photoIDs, [whole.photoIDs[0], gone] + whole.photoIDs.dropFirst())
    }
    /// Photos gone since the wall was read leave it shorter than was said. Reading on finds its end, not that there is always more: the viewer asked again and again.
    func testReadingOnFindsTheEndOfAWallThatGrewShorter() async throws {
        try await shoot([(21, 3)]); app.photoTotal = 9; app.hasMorePhotos = true
        let read = await app.readPhotoWall(to: 4)
        XCTAssertTrue(read); XCTAssertFalse(app.hasMorePhotos); XCTAssertEqual(app.photoTotal, 3); XCTAssertEqual(app.photoLibrary.count, 3)
        // While it is read, the photo in the viewer can be edited all the same.
        app.isBrowsingPhotos = true; await app.editSelectedPhotos(ids: [app.photoLibrary[0].id]); XCTAssertNotNil(app.photoEditorSelection); app.photoEditorSelection = nil
    }

    /// 撤销 stands only beside what it takes back, and what was said goes with the choice of another photo once there is nothing more to do about it.
    func testWhatWasDoneOffersToBeUndoneOnlyWhenItCanBe() async throws {
        try await shoot([(21, 2)])
        let library = try await app.workspace.library(), named = app.photoLibrary[0].id, removed = app.photoLibrary[1].id, undo = UndoManager()
        let taxon = try await library.createTaxon({ var fields = TaxonFields(scientificName: "Ardea cinerea"); fields.status = .accepted; fields.rank = .species; return fields }())
        func name() async throws { try await app.associateSelectedPhotos(taxonID: taxon.id, status: .confirmed, undoManager: undo, ids: [named]) }
        try await name(); XCTAssertTrue(app.photoAssociationCanUndo)
        app.selectPhoto(removed, extending: false, range: false); XCTAssertNotNil(app.photoFeedback, "it can still be taken back")
        try await name(); XCTAssertNotNil(app.photoFeedback); XCTAssertFalse(app.photoAssociationCanUndo, "it was that species already")
        app.selectPhoto(named, extending: false, range: false); XCTAssertNil(app.photoFeedback)

        app.photoAssociationCanUndo = true
        await app.editSelectedPhotos(ids: [removed]); try await app.removePhotos(XCTUnwrap(app.photoEditorSelection), reason: "test"); app.photoEditorSelection = nil
        XCTAssertNotNil(app.photoFeedback, "said until it is read"); XCTAssertFalse(app.photoAssociationCanUndo); XCTAssertTrue(undo.canUndo, "⌘Z is still about the name")
        app.selectedPersonID = app.snapshot?.people.first { $0.id != person }?.id; XCTAssertNil(app.photoFeedback, "another member's wall")
    }

    /// Why a photo cannot be shown in Finder is said at the window's foot, which every page has, and not on the wall later.
    func testAPhotoThatCannotBeShownInFinderSaysWhy() async throws {
        try await shoot([(21, 1)]); try FileManager.default.moveItem(at: works, to: base.appendingPathComponent("away"))
        await app.revealPhoto(app.photoLibrary[0].id)
        XCTAssertEqual(PhotoCopyStatus.shared.notice, WorksFolderError.folderUnavailable.errorDescription); XCTAssertNil(app.photoError)
        // What the wall does say is about what was done there.
        app.photoError = "TEST"; app.photoFeedback = "TEST"; app.navigate(to: .species); XCTAssertNil(app.photoError); XCTAssertNil(app.photoFeedback)
    }
    /// A search that found nothing takes the wall away; the whole wall comes back from its top, not from where it was left.
    func testTheWallOfAnotherSearchBeginsAtItsTop() async throws {
        try await shoot([(21, 1)]); let place = SquarePlaces.Key(day: "2026-10-21", photo: app.photoLibrary[0].id)
        app.photoWallAnchor = place; app.navigate(to: .species); app.navigate(to: .photos); XCTAssertEqual(app.photoWallAnchor, place, "back from another page it is where it was")
        app.photoFilter.search = "zzzz"; XCTAssertNil(app.photoWallAnchor)
        app.photoWallAnchor = place; app.photoFilter.search = ""; XCTAssertNil(app.photoWallAnchor)
    }
}
