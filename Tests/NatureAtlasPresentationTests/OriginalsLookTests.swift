import Foundation
import ImageIO
import NatureAtlasCore
import XCTest

/// Photos put into the originals folder in Finder show up by themselves, not only those added in the app.
@MainActor final class OriginalsLookTests: XCTestCase {
    private var base: URL!, shots: URL!, app: AppModel!, key = ""
    private var outings: OutingsModel { app.outingsModel }

    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-Look-" + UUID().uuidString)
        shots = base.appendingPathComponent("原片"); try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try XCTUnwrap(app.selectedPersonID), library = try await app.workspace.library()
        key = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: person)
        UserDefaults.standard.set(shots.path, forKey: key)
        let account = try await library.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "synthetic"))
        let csv = "Submission ID,Scientific Name,Count,Date,Time,Location,Location ID,Latitude,Longitude,Protocol\n"
            + "S1,Alcedo atthis,1,2026-10-18,09:10 AM,TEST,L1,35,139,Test\nS2,Alcedo atthis,1,2026-10-20,09:10 AM,TEST,L1,35,139,Test\n"
        let plan = try await library.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person])
        _ = try await library.importObservations(plan)
    }
    override func tearDown() async throws {
        outings.cancel()
        UserDefaults.standard.removeObject(forKey: key); try await app.workspace.close(); app = nil
        try? FileManager.default.removeItem(at: base)
    }
    /// A picture a camera wrote on `day` ("2026:10:20").
    private func shoot(_ path: String, _ day: String) throws {
        let url = shots.appendingPathComponent(path); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: day + " 09:20:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
    }
    private func look() async throws {
        let snapshot = try XCTUnwrap(app.snapshot)
        await outings.lookForOriginals(library: snapshot.manifest.libraryID, people: snapshot.people.map(\.id))
    }
    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 { if done() { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail(what)
    }

    /// What was read of the originals is kept in the open library, and a bird confirmed in one counts as photographed though
    /// nothing was read of it on this Mac.
    func testAConfirmedOriginalNeverReadHereStillShowsItsSpecies() async throws {
        try shoot("20261020/C.JPG", "2026:10:20")
        await outings.load(app)
        try await until("the folder is read") { outings.photos.count == 1 && !outings.isWorking }
        let library = try await app.workspace.library(), person = try XCTUnwrap(app.selectedPersonID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.appendingPathComponent("Library/Readings").path))
        var kingfisher = TaxonFields(scientificName: "Alcedo atthis"); kingfisher.rank = .species; kingfisher.status = .accepted; kingfisher.lineage.className = "Aves"
        let taxon = try await library.createTaxon(kingfisher)
        for mapping in try await library.taxonMappings() { try await library.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: taxon.id) }
        _ = try await library.decideOriginals(outings.photos, personID: person, choice: .taxon(taxon.id))
        _ = try await library.autoAdmitLifeDex(personIDs: [person])
        let atlas = app.personalLifeDex, snapshot = try XCTUnwrap(app.snapshot)
        await atlas.load(store: library, root: snapshot.root, people: snapshot.people)
        let cover = try XCTUnwrap(atlas.originalCovers[person]?.values.first)
        XCTAssertEqual(cover.url.lastPathComponent, "C.JPG"); XCTAssertNil(cover.subject, "shown whole")
    }

    /// The list's dot, its filter and the home page's card all go by what is left to identify.
    func testOutingsWithSomethingLeftToIdentifyAreMarkedUntilItIsDone() async throws {
        try shoot("20261018/A.JPG", "2026:10:18"); try shoot("20261018/B.JPG", "2026:10:18"); try shoot("20261020/C.JPG", "2026:10:20")
        await outings.load(app)
        try await until("the folder is read") { outings.readDetailID != nil && !outings.isWorking && outings.unfinished.count == 2 }
        let newer = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-20" }), older = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        await outings.decide(outings.photos, choice: .notBird, title: "非鸟类")
        XCTAssertEqual(outings.unfinished, [older.id], "done here, still open there")
        XCTAssertEqual(HomeNextStep.earlier(than: newer, state: .done, in: outings.outings, unfinished: outings.unfinished)?.id, older.id)
        XCTAssertNil(HomeNextStep.earlier(than: newer, state: .pick(bursts: 1), in: outings.outings, unfinished: outings.unfinished), "the latest comes first while it has something left")

        outings.checklistKind = .unfinished; defer { outings.checklistKind = .all }
        XCTAssertEqual(outings.shown.map(\.id), [older.id]); XCTAssertNotEqual(UserDefaults.standard.string(forKey: OutingChecklistKind.key), "unfinished", "not what the app opens on")
        outings.select(older.id)
        try await until("the older one is open") { outings.photos.count == 2 && !outings.isWorking }
        await outings.decide([outings.photos[0]], choice: .notBird, title: "非鸟类"); XCTAssertEqual(outings.unfinished, [older.id], "one of its two is still open")
        await outings.decide([outings.photos[1]], choice: .notBird, title: "非鸟类"); XCTAssertTrue(outings.unfinished.isEmpty)
        await outings.undoDecision(); XCTAssertEqual(outings.unfinished, [older.id])
    }

    func testPhotosPutInTheFolderLaterReachTheOpenOutingAndTheOthers() async throws {
        try shoot("20261018/A.JPG", "2026:10:18")
        await outings.load(app)
        try await until("the folder is read the first time") { outings.readDetailID != nil && !outings.isWorking }
        XCTAssertEqual(outings.selected?.date, "2026-10-20"); XCTAssertTrue(outings.photos.isEmpty)

        try shoot("20261020/B.JPG", "2026:10:20"); try shoot("20261018/C.JPG", "2026:10:18")
        try await look()
        try await until("the open outing has its photo") { outings.photos.map(\.path) == ["20261020/B.JPG"] }
        let other = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        XCTAssertEqual(outings.originalCounts[other.id], 2, "the list counts the other day's too"); XCTAssertEqual(outings.originalsSeen, 1)

        // Nothing new says nothing.
        try await look(); XCTAssertEqual(outings.originalsSeen, 1)
    }

    /// The first look through a folder takes seconds: an outing opened meanwhile waits for it instead of saying it has no
    /// originals, and so does the home page's card.
    func testAnOutingOpenedDuringTheFirstReadWaitsForIt() async throws {
        for index in 0..<40 { try shoot("20261018/\(index).JPG", "2026:10:18") }
        await outings.load(app)
        XCTAssertEqual(outings.selected?.date, "2026-10-20")
        let other = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        outings.select(other.id)
        XCTAssertTrue(outings.awaitsPhotos, "being read from the moment it is opened")
        try await until("read") { outings.readDetailID == other.id }
        XCTAssertEqual(outings.photos.count, 40, "never read as empty first")
        XCTAssertFalse(outings.awaitsPhotos)
        // Back to the day without photos: nothing is awaited there, now that the counts are known.
        try await until("idle") { !outings.isWorking }
        outings.select(try XCTUnwrap(outings.outings.first { $0.date == "2026-10-20" }).id)
        XCTAssertFalse(outings.awaitsPhotos)
    }

    /// A link opens its outing before the page comes up: the one opened last does not show first, and it is read once.
    func testALinkOpensItsOutingAtOnce() async throws {
        try shoot("20261018/A.JPG", "2026:10:18")
        await outings.load(app)
        try await until("read") { outings.readDetailID != nil && !outings.isWorking }
        let other = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }); XCTAssertNotEqual(outings.selectedID, other.id)
        app.outingRequest = .outing(other.id)
        XCTAssertEqual(outings.selectedID, other.id); XCTAssertTrue(outings.awaitsPhotos)
        await outings.load(app)
        XCTAssertEqual(outings.readDetailID, other.id); XCTAssertEqual(outings.photos.count, 1)
        app.outingRequest = nil
    }

    /// A first reading somebody stopped is not begun again by opening another outing; 继续读取 goes on with it.
    func testAStoppedReadingWaitsToBeAskedFor() async throws {
        for index in 0..<40 { try shoot("20261018/\(index).JPG", "2026:10:18") }
        await OriginalsCache.shared(root: shots).stopReading()
        await outings.load(app)
        XCTAssertTrue(outings.readingStopped); XCTAssertFalse(outings.isWorking); XCTAssertFalse(outings.awaitsPhotos)
        outings.select(try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }).id)
        try await until("opened") { !outings.readingDetail }
        XCTAssertTrue(outings.readingStopped); XCTAssertTrue(outings.photos.isEmpty)
        outings.rescan()
        try await until("read") { outings.photos.count == 40 && !outings.isWorking }
        XCTAssertFalse(outings.readingStopped)
    }

    /// The name in a photo's inspector opens the species' page, whose back button leads to the photos again.
    func testASpeciesOpenedFromAPhotoLeadsBackToIt() {
        let id = UUID(), atlas = app.personalLifeDex
        app.navigate(to: .photos); app.openSpecies(id)
        XCTAssertEqual(app.selection, .species); XCTAssertEqual(atlas.state.path, [id]); XCTAssertEqual(app.speciesReturn, .photos)
        app.leaveSpeciesPage()
        XCTAssertEqual(app.selection, .photos); XCTAssertTrue(atlas.state.path.isEmpty); XCTAssertNil(app.speciesReturn)
        // Left by the rail instead: 图鉴 is then where its page goes back to.
        app.openSpecies(id); app.navigate(to: .statistics); app.navigate(to: .species)
        XCTAssertNil(app.speciesReturn); app.leaveSpeciesPage(); XCTAssertEqual(app.selection, .species); XCTAssertTrue(atlas.state.path.isEmpty)
    }

    func testTheHomeCardReadsAFolderNeverReadBefore() async throws {
        try shoot("20261018/A.JPG", "2026:10:18")
        await outings.load(app, detail: false)
        let outing = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        let read = await outings.progress(of: outing)
        XCTAssertEqual(read?.photos, 1)
    }

    /// After a copy the page says which outings the photos went to, latest first, and how many went to none.
    func testCopiedPhotosAreFoundInTheirOutings() async throws {
        try shoot("20261018/A.JPG", "2026:10:18"); try shoot("20261018/B.JPG", "2026:10:18"); try shoot("20261020/C.JPG", "2026:10:20")
        try shoot("20261019/D.JPG", "2026:10:19"); try shoot("20261018/OLD.JPG", "2026:10:18")
        let person = try XCTUnwrap(app.selectedPersonID)
        await outings.load(app, detail: false)
        let found = await outings.whereabouts(of: ["20261018/A.JPG", "20261018/B.JPG", "20261020/C.JPG", "20261019/D.JPG"], in: shots, person: person)
        XCTAssertEqual(found?.stops.map { "\($0.outing.date) \($0.count)" }, ["2026-10-20 1", "2026-10-18 2"]); XCTAssertEqual(found?.elsewhere, 1)
    }

    /// A JPEG is picked like a RAW: its stars and flag are kept in the library, nothing is written beside or into it, and they
    /// are there again when the outing is read afresh.
    func testAJPEGsStarsAreKeptInTheLibrary() async throws {
        try shoot("20261020/B.JPG", "2026:10:20"); try shoot("20261020/C.JPG", "2026:10:20")
        await outings.load(app)
        try await until("read") { outings.photos.count == 2 && !outings.isWorking }
        let photo = try XCTUnwrap(outings.photos.first { $0.path == "20261020/B.JPG" }), file = shots.appendingPathComponent(photo.path), before = try Data(contentsOf: file)
        XCTAssertEqual(outings.pickProgress.looked, 0); XCTAssertEqual(outings.pickProgress.total, 1, "one burst to pick from")
        let burst = try XCTUnwrap(outings.outingGroups.first { $0.photos.contains { $0.id == photo.id } }); XCTAssertFalse(outings.isPicked(burst))
        var done = await outings.rate(photo, 4); XCTAssertTrue(done); XCTAssertTrue(outings.isPicked(burst), "one photo is enough, as in the outing's own count")
        done = await outings.setFlag(photo, .picked); XCTAssertTrue(done); XCTAssertEqual(outings.pickProgress.looked, 1); XCTAssertEqual(outings.pickProgress.picked, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).sorted(), ["B.JPG", "C.JPG"]); XCTAssertEqual(try Data(contentsOf: file), before)
        await outings.loadDetail(); XCTAssertEqual(outings.rating(of: photo), 4); XCTAssertEqual(outings.flag(of: photo), .picked)
        await outings.undoRating(); XCTAssertNil(outings.flag(of: photo)); await outings.undoRating(); XCTAssertNil(outings.rating(of: photo))
        await outings.loadDetail(); XCTAssertNil(outings.rating(of: photo)); XCTAssertEqual(outings.pickProgress.looked, 0)
    }

    /// Taken back with ⌘Z, a mark is on screen again: the desk goes back to that photo, though it had moved on.
    func testUndoingAMarkGoesBackToItsPhoto() async throws {
        try shoot("20261020/B.JPG", "2026:10:20"); try shoot("20261020/C.JPG", "2026:10:20")
        await outings.load(app)
        try await until("read") { outings.photos.count == 2 && !outings.isWorking }
        let photos = outings.photos, groups = photos.map { OriginalGroup(photos: [$0], cover: $0, coverRegion: nil, candidates: [], decision: nil) }
        outings.openDesk("本次出行", groups: groups, mode: .pick)
        let done = await outings.rate(photos[0], 5); XCTAssertTrue(done)
        outings.deskMove(1); XCTAssertEqual(outings.desk?.index, 1); XCTAssertNil(outings.deskReturn)
        await outings.undoRating()
        XCTAssertEqual(outings.desk?.index, 0); XCTAssertEqual(outings.deskReturn, photos[0].id); XCTAssertNil(outings.rating(of: photos[0]))
        outings.deskMove(1); XCTAssertNil(outings.deskReturn, "moving on by hand is left alone")
    }

    /// A photo of a day without an outing waits in 整理; put into an outing it is there with the others, and ⌘Z takes it back.
    func testAPhotoOfNoOutingIsPutIntoOneByHand() async throws {
        try shoot("20261019/D.JPG", "2026:10:19"); try shoot("20261020/B.JPG", "2026:10:20")
        await outings.load(app)
        try await until("read") { outings.photos.count == 1 && !outings.isWorking }
        await outings.readUnplaced(app)
        let status = UnplacedStatus.shared, group = try XCTUnwrap(status.found.groups.first); XCTAssertEqual(status.found.count, 1); XCTAssertEqual(group.reason, .noOuting); XCTAssertEqual(group.date, "2026-10-19")
        let undo = UndoManager(), outing = try XCTUnwrap(outings.selected)
        await outings.assign(group, to: outing, undoManager: undo)
        XCTAssertEqual(outings.photos.map(\.path), ["20261019/D.JPG", "20261020/B.JPG"]); XCTAssertEqual(outings.placedByHand, ["20261019/D.JPG"]); XCTAssertEqual(outings.originalCounts[outing.id], 2)
        XCTAssertEqual(status.found.count, 0); XCTAssertEqual(status.done?.outing, outing.id)
        undo.undo(); try await until("taken back") { outings.photos.count == 1 }
        XCTAssertEqual(status.found.count, 1)
        // A wrong clock put right: the photo finds its outing by itself.
        await outings.correct(status.found.groups[0], first: "2026-10-18T09:20:00", person: outing.id.personID, undoManager: undo)
        XCTAssertEqual(status.found.count, 0); XCTAssertEqual(status.done?.outing?.date, "2026-10-18")
        status.done = nil
    }

    /// One click makes an outing of a day's photos: they are in it, it can be named, and undone.
    func testADaysPhotosBecomeAnOuting() async throws {
        try shoot("20261019/D.JPG", "2026:10:19"); try shoot("20261019/E.JPG", "2026:10:19")
        await outings.load(app, detail: false); await outings.readUnplaced(app)
        let status = UnplacedStatus.shared, undo = UndoManager(); XCTAssertEqual(status.found.groups.map(\.makesOuting), [true])
        await outings.makeOutings(of: status.found.groups, undoManager: undo)
        let made = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-19" }); XCTAssertNotNil(made.fromPhotos); XCTAssertEqual(status.found.count, 0); XCTAssertEqual(status.done?.outing, made.id)
        XCTAssertEqual(outings.outings.count, 3); XCTAssertFalse(OutingChecklistKind.incomplete.admits(made)); XCTAssertFalse(OutingChecklistKind.complete.admits(made)); XCTAssertTrue(OutingChecklistKind.all.admits(made))
        outings.select(made.id); try await until("its photos") { outings.photos.count == 2 && !outings.isWorking }
        await outings.rename(try XCTUnwrap(made.fromPhotos), to: " 川辺公園 "); XCTAssertEqual(outings.selected?.placeName, "川辺公園"); XCTAssertEqual(outings.selectedID, made.id, "the same outing under its name")
        undo.undo(); try await until("undone") { outings.outings.count == 2 && status.found.count == 2 }
        status.done = nil
    }

    /// Finished photos alone are enough for an outing: with no originals they are its species' photos, a day without a checklist is
    /// made an outing of them, and one put into an outing by hand is there on every page.
    func testFinishedPhotosAloneMakeAnOuting() async throws {
        UserDefaults.standard.removeObject(forKey: key)
        let person = try XCTUnwrap(app.selectedPersonID), library = try await app.workspace.library(), folder = base.appendingPathComponent("成片")
        for (name, day) in [("20261020/A.JPG", "2026:10:20"), ("20261019/B.JPG", "2026:10:19")] {
            try shoot(name, day)
            let to = folder.appendingPathComponent(name); try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: shots.appendingPathComponent(name), to: to)
        }
        await app.setWorksFolder(folder, for: person)
        await outings.load(app)
        try await until("read") { outings.readDetailID != nil && !outings.readingDetail }
        let works = try await library.outingWorks(personID: person); XCTAssertEqual(works.map(\.date), ["2026-10-19", "2026-10-20"])
        XCTAssertEqual(outings.selected?.date, "2026-10-20"); XCTAssertEqual(outings.loneWorks.map(\.stem), ["A"]); XCTAssertEqual(outings.review?.unnamedWorkIDs, [works[1].photoID]); XCTAssertFalse(outings.hasNoPhotos)
        XCTAssertEqual(outings.workCounts.map { "\($0.key.date) \($0.value)" }, ["2026-10-20 1"])
        let progress = await outings.progress(of: try XCTUnwrap(outings.selected)); XCTAssertEqual(progress?.hasOriginalsSource, false); XCTAssertEqual(progress?.loneWorks, 1); XCTAssertEqual(progress?.unnamedWorks, 1)

        await outings.readUnplaced(app)
        let status = UnplacedStatus.shared, undo = UndoManager(), other = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        XCTAssertEqual(status.found.groups.map { "\($0.date ?? "") \($0.works.count) \($0.originals.count)" }, ["2026-10-19 1 0"]); XCTAssertEqual(status.found.originalCount, 0); XCTAssertEqual(status.found.tone, .neutral)
        await outings.assign(status.found.groups[0], to: other, undoManager: undo)
        XCTAssertEqual(status.found.count, 0); XCTAssertEqual(status.done?.outing, other.id)
        let photo = try await library.photoDetail(id: works[0].photoID).photo; XCTAssertEqual(outings.outing(of: photo).outing?.id, other.id, "said on every page")
        undo.undo(); try await until("taken back") { status.found.count == 1 }
        XCTAssertNil(outings.outing(of: photo).outing)
        // Later there is nothing left to undo: the outing's own page takes it back.
        await outings.assign(status.found.groups[0], to: other, undoManager: nil)
        outings.select(other.id); try await until("said on its page") { outings.worksByHand == [works[0].photoID] }
        await outings.forgetPlaces(undoManager: nil); XCTAssertEqual(outings.worksByHand, []); XCTAssertEqual(status.found.count, 1)
        await outings.makeOutings(of: status.found.groups, undoManager: undo)
        let made = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-19" }); XCTAssertNotNil(made.fromPhotos); XCTAssertEqual(made.startTime, "09:20"); XCTAssertEqual(status.found.count, 0)
        outings.select(made.id); try await until("its photo") { outings.loneWorks.map(\.stem) == ["B"] }
        // What to enter on eBird for it; an outing with a checklist has nothing to add.
        let names = OutingNames(preference: .chinese, common: [:]), note = try XCTUnwrap(EBirdNote(made, names: names))
        XCTAssertEqual(note.date, "2026年10月19日"); XCTAssertEqual(note.start, "09:20"); XCTAssertEqual(note.place, "未命名地点", "no name, and no position either"); XCTAssertTrue(note.unplaced); XCTAssertEqual(note.species, []); XCTAssertNil(EBirdNote(other, names: names))
        // Its clock was wrong: said here, it goes to that day's outing and the one made of it stays without photos.
        await outings.removePhotoOutings([try XCTUnwrap(made.fromPhotos)], undoManager: nil)
        await outings.correct(status.found.groups[0], first: "2026-10-18T09:15:00", person: person, undoManager: undo)
        XCTAssertEqual(status.done?.outing?.date, "2026-10-18")
        var corrected = try await library.photoDetail(id: works[0].photoID).photo.fields.correctedCaptureLocal; XCTAssertEqual(corrected, "2026-10-18T09:15:00")
        undo.undo(); try await until("its own time again") { status.found.count == 1 }
        corrected = try await library.photoDetail(id: works[0].photoID).photo.fields.correctedCaptureLocal; XCTAssertNil(corrected)
        status.done = nil
    }

    /// Moved on to another photo in the viewer, 更改物种 is about the one shown, not the one still chosen on the wall behind it.
    func testNamingInTheViewerNamesThePhotoShown() async throws {
        let person = try XCTUnwrap(app.selectedPersonID), library = try await app.workspace.library()
        try shoot("20261020/A.JPG", "2026:10:20"); try shoot("20261020/B.JPG", "2026:10:19")
        await app.setWorksFolder(shots, for: person)
        app.selection = .photos; await app.reloadPhotoLibrary()
        XCTAssertEqual(app.photoLibrary.count, 2)
        let chosen = app.photoLibrary[0], next = app.photoLibrary[1]
        app.selectPhotoIDs([chosen.id], focused: chosen.id); app.openPhotoBrowser(chosen.id); app.moveViewer(1)
        let shown = try XCTUnwrap(app.viewerPhoto); XCTAssertEqual(shown.id, next.id); XCTAssertEqual(app.activeSelectedPhotoIDs, [chosen.id])
        let targets = PhotoAssociationPicker.targets(viewed: shown, chosen: app.activeSelectedPhotoIDs); XCTAssertEqual(targets, [next.id]); XCTAssertEqual(PhotoAssociationPicker.targets(viewed: nil, chosen: [chosen.id]), [chosen.id])
        let taxon = try await library.createTaxon({ var fields = TaxonFields(scientificName: "Ardea cinerea"); fields.status = .accepted; fields.rank = .species; return fields }())
        try await app.associateSelectedPhotos(taxonID: taxon.id, status: .confirmed, undoManager: nil, ids: targets)
        let named = try await library.photoDetail(id: next.id).taxa.count, other = try await library.photoDetail(id: chosen.id).taxa.count; XCTAssertEqual(named, 1); XCTAssertEqual(other, 0)
        XCTAssertGreaterThan(try XCTUnwrap(app.viewerPhoto).metadata.revision, shown.metadata.revision, "the inspector beside it says so at once")
        app.closePhotoViewer()
    }

    /// Birds noted in passing are one row and one page; a link to any of their checklists opens it, and a bird a neighbouring
    /// checklist has is not to be added on eBird.
    func testAnyOfTheChecklistsShownTogetherOpensThem() async throws {
        let person = try XCTUnwrap(app.selectedPersonID), library = try await app.workspace.library(), account = try await library.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "merlin"))
        let csv = "Submission ID,Scientific Name,Count,Date,Time,Location,Location ID,Latitude,Longitude,Protocol,Duration (Min),All Obs Reported\n"
            + "M1,Cygnus olor,1,2026-10-25,08:46 AM,LAKE,L9,35,139,Incidental,,0\nM2,Mareca penelope,1,2026-10-25,08:51 AM,LAKE,L9,35,139,Incidental,,0\nW1,Ardea cinerea,1,2026-10-25,10:00 AM,LAKE,L9,35,139,Stationary,60,1\n"
        _ = try await library.importObservations(library.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person]))
        await outings.load(app, detail: false)
        XCTAssertEqual(outings.outings.count, 4); XCTAssertEqual(outings.outings.listCount, 5)
        let lake = outings.outings.filter { $0.date == "2026-10-25" }, together = try XCTUnwrap(lake.first { $0.checklists.count == 2 }), walk = try XCTUnwrap(lake.first { $0.checklists.count == 1 })
        outings.select(walk.id); XCTAssertEqual(outings.selectedID, walk.id)
        outings.select(OutingKey(personID: person, date: "2026-10-25", place: together.id.place, checklist: "M2")); XCTAssertEqual(outings.selectedID, together.id)
        outings.select(OutingKey(personID: person, date: "2026-10-25", place: together.id.place, checklist: "gone")); XCTAssertEqual(outings.selectedID, together.id, "nothing to open")
        func row(_ name: String) -> OutingSpeciesRow? {
            OutingReview.build(species: walk.species, photos: [], readings: [:], labels: [], works: [OutingWork(photoID: UUID(), stem: "P", capturedAt: "2026-10-25T10:10:00", species: [.init(taxonID: UUID(), taxon: TaxonFields(scientificName: name), ebirdCode: nil)])]).missingFromChecklist.first
        }
        XCTAssertTrue(outings.isListedNearby(try XCTUnwrap(row("Cygnus olor")), walk)); XCTAssertFalse(outings.isListedNearby(try XCTUnwrap(row("Larus canus")), walk))
        XCTAssertEqual(OutingText.times(["08:46", "08:46"], of: 2), "08:46"); XCTAssertEqual(OutingText.times(["08:51", "09:31"], of: 2), "08:51、09:31"); XCTAssertEqual(OutingText.times(["08:51", "09:31", "10:00"], of: 4), "08:51 等 4 份"); XCTAssertNil(OutingText.times([], of: 1))
    }

    func testChinasProvincesAreNamedAsEBirdDoes() {
        XCTAssertEqual(OutingRegions.eBirdCode(shape: "CN-AH"), "CN-34"); XCTAssertEqual(OutingRegions.eBirdCode(shape: "JP-12"), "JP-12"); XCTAssertEqual(OutingRegions.shapeCode(OutingRegions.eBirdCode(shape: "CN-SH")), "CN-SH")
    }

    func testAFolderThatIsAwayLeavesTheOutingAsItWas() async throws {
        try shoot("20261020/B.JPG", "2026:10:20")
        await outings.load(app)
        try await until("read") { outings.photos.count == 1 && !outings.isWorking }
        try FileManager.default.moveItem(at: shots, to: base.appendingPathComponent("away"))
        try await look()
        XCTAssertEqual(outings.photos.count, 1); XCTAssertEqual(outings.originalsSeen, 0)
        // Asked for by hand, it says the folder is not there, and the photos stay.
        outings.rescan()
        try await until("says so") { !outings.missing.isEmpty && !outings.isWorking }
        XCTAssertEqual(outings.missing.map(\.kinds), [[.originals]]); XCTAssertNil(outings.error, "said once, by the note")
        XCTAssertEqual(outings.photos.count, 1); XCTAssertTrue(outings.isAway(outings.photos[0]))
        // Back in its place it is found by itself, and pictures that were missing are read again.
        let tries = PhotoContents.shared.disks
        try FileManager.default.moveItem(at: base.appendingPathComponent("away"), to: shots)
        await outings.foldersMayHaveChanged()
        XCTAssertTrue(outings.missing.isEmpty); XCTAssertFalse(outings.isAway(outings.photos[0])); XCTAssertEqual(PhotoContents.shared.disks, tries + 1)
    }
}
