import Foundation
import ImageIO
@testable import LinnetCore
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
    /// A picture a camera wrote on `day` ("2026:10:20"), or without a time.
    private func shoot(_ path: String, _ day: String?, at time: String = "09:20:00") throws {
        let url = shots.appendingPathComponent(path); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), [kCGImagePropertyExifDictionary: day.map { [kCGImagePropertyExifDateTimeOriginal: $0 + " " + time] } ?? [:],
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

    /// A box drawn around the bird on the desk is what its card and every day of its page are cut around, on a page that was open before too.
    func testABoxDrawnOnTheDeskCutsTheCardAndEveryDayOfThePage() async throws {
        try shoot("20261018/A.JPG", "2026:10:18"); try shoot("20261020/B.JPG", "2026:10:20")
        await outings.load(app); try await until("the folder is read") { outings.readDetailID != nil && !outings.isWorking }
        let library = try await app.workspace.library(), person = try XCTUnwrap(app.selectedPersonID)
        var kingfisher = TaxonFields(scientificName: "Alcedo atthis"); kingfisher.rank = .species; kingfisher.status = .accepted; kingfisher.lineage.className = "Aves"
        let taxon = try await library.createTaxon(kingfisher)
        for mapping in try await library.taxonMappings() { try await library.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: taxon.id) }
        let photos = try OriginalScanner.scan(shots).sorted { $0.path < $1.path }, cache = OriginalsCache.shared(root: shots); XCTAssertEqual(photos.count, 2)
        _ = try await library.decideOriginals(photos, personID: person, choice: .taxon(taxon.id)); _ = try await library.autoAdmitLifeDex(personIDs: [person])
        let area = CGRect(x: 100, y: 100, width: 200, height: 200), size = CGSize(width: 1000, height: 1000)
        func read(_ photo: OriginalPhoto, box: CGRect? = nil) async {
            await cache.record(BirdPhotoReading(imageSize: size, areas: [BirdAreaReading(region: area, evidence: BirdSubjectEvidence(birdConfidence: 0.9), scores: [BirdScore(index: 0, value: 0.9)])],
                                                pointed: box == nil ? nil : true, place: box), for: photo, model: "m")
        }
        for photo in photos { await read(photo); await cache.record(frame: area, area: area, path: photo.id) }
        let atlas = app.personalLifeDex, page = app.speciesPage, snapshot = try XCTUnwrap(app.snapshot)
        // The card shows the earlier one, which is surer: the page opens on its day at once, before the originals have been read.
        await cache.record(BirdPhotoReading(imageSize: size, areas: [BirdAreaReading(region: area, evidence: BirdSubjectEvidence(birdConfidence: 0.9), scores: [BirdScore(index: 0, value: 0.95)])]), for: photos[0], model: "m")
        await atlas.load(store: library, root: snapshot.root, people: snapshot.people); page.open(taxon.id, browser: atlas, photo: nil, model: app)
        XCTAssertEqual(page.days.count, 2); XCTAssertEqual(page.day?.visit.date, "2026-10-18"); XCTAssertNotNil(page.day?.cover, "with its picture"); await read(photos[0]); page.close()
        func show() async -> (card: CGRect?, days: [CGRect?]) {
            await atlas.load(store: library, root: snapshot.root, people: snapshot.people)
            page.open(taxon.id, browser: atlas, photo: nil, model: app); await page.read(app, browser: atlas)
            return (atlas.originalCovers[person]?[taxon.id]?.subject, page.days.map { if case .original(let cover)? = $0.cover { cover.subject } else { nil } })
        }
        func near(_ a: CGRect?, _ b: CGRect, _ what: String, line: UInt = #line) { XCTAssertEqual(a?.midX ?? 0, b.midX / size.width, accuracy: 0.001, what, line: line); XCTAssertEqual(a?.width ?? 0, b.width / size.width, accuracy: 0.001, what, line: line) }
        var shown = await show(); XCTAssertEqual(shown.days.count, 2); near(shown.card, area, "as the app found it"); for day in shown.days { near(day, area, "as the app found it") }
        // Both boxed anew: the day that is not on the card, and the one that is.
        let boxes = [CGRect(x: 500, y: 500, width: 100, height: 100), CGRect(x: 700, y: 300, width: 200, height: 200)]
        for (photo, box) in zip(photos, boxes) { await read(photo, box: box) }
        shown = await show(); near(shown.card, BirdPhotoReading.bird(in: boxes[1]), "the card"); XCTAssertEqual(shown.days.count, 2)
        for (day, box) in zip(shown.days, boxes) { near(day, BirdPhotoReading.bird(in: box), "the day of that photo") }
        // Sent from there to a page of 添加, the way back names the bird and leads to it; from the atlas itself it names the atlas.
        let card = try XCTUnwrap(atlas.cards.first { $0.id == taxon.id }), name = atlas.names(card.taxon, preference: .automatic).primary
        app.navigate(to: .species); atlas.update { $0.path = [taxon.id] }; app.openOrganize(.missingWorks); XCTAssertEqual(app.organizeBackTitle, name)
        app.leaveOrganizePage(); XCTAssertEqual(app.selection, .species); XCTAssertEqual(atlas.state.path, [taxon.id])
        atlas.update { $0.path = [] }; app.openOrganize(.missingWorks); XCTAssertEqual(app.organizeBackTitle, AtlasDestination.species.title)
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
        XCTAssertNil(HomeNextStep.earlier(than: newer, state: .identify(photos: 1), in: outings.outings, unfinished: outings.unfinished), "the latest comes first while it has something left")

        outings.checklistKind = .unfinished; defer { outings.checklistKind = .all }
        XCTAssertEqual(outings.shown.map(\.id), [older.id]); XCTAssertNotEqual(UserDefaults.standard.string(forKey: OutingChecklistKind.key), "unfinished", "not what the app opens on")
        outings.select(older.id)
        try await until("the older one is open") { outings.photos.count == 2 && !outings.isWorking }
        await outings.decide([outings.photos[0]], choice: .notBird, title: "非鸟类"); XCTAssertEqual(outings.unfinished, [older.id], "one of its two is still open")
        await outings.decide([outings.photos[1]], choice: .notBird, title: "非鸟类"); XCTAssertTrue(outings.unfinished.isEmpty)
        XCTAssertEqual(outings.shown.map(\.id), [older.id], "done under the filter, it stays while it is open")
        await outings.undoDecision(); XCTAssertEqual(outings.unfinished, [older.id])
    }

    /// Filtered by what is not identified yet, the outing at hand stays in the list once it is done, until another is opened or the filter
    /// changes. One that was done before is not in it.
    func testTheOutingJustIdentifiedStaysInTheFilteredListWhileItIsOpen() async throws {
        try shoot("20261020/B.JPG", "2026:10:20")
        await outings.load(app); defer { outings.checklistKind = .all }
        try await until("the folder is read") { outings.photos.count == 1 && !outings.isWorking && outings.unfinished.count == 1 }
        let newer = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-20" }), older = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        outings.checklistKind = .unfinished; XCTAssertEqual(outings.shown.map(\.id), [newer.id])
        await outings.decide(outings.photos, choice: .notBird, title: "非鸟类"); XCTAssertEqual(outings.unfinished, [], "neither the dot nor the menu's number has it")
        XCTAssertEqual(outings.shown.map(\.id), [newer.id])
        outings.checklistKind = .unfinished; XCTAssertEqual(outings.shown.map(\.id), [newer.id], "the same filter chosen again")
        outings.search = "2026-10-18"; XCTAssertEqual(outings.shown, [], "a search still leaves it out"); outings.search = ""
        // The filter chosen anew has only what is not done.
        outings.checklistKind = .all; outings.checklistKind = .unfinished; XCTAssertEqual(outings.shown, [])
        // Taken back and done again it stays, until another is opened; done when it is opened next, it is not there.
        await outings.undoDecision(); await outings.decide(outings.photos, choice: .notBird, title: "非鸟类"); XCTAssertEqual(outings.unfinished, []); XCTAssertEqual(outings.shown.map(\.id), [newer.id])
        outings.select(older.id); XCTAssertEqual(outings.shown, [])
        outings.select(newer.id); XCTAssertEqual(outings.shown, [])
        try await until("read again") { outings.readDetailID == newer.id && !outings.isWorking }
    }

    /// The desk's last page goes on with what is left of this outing, then with the next outing that has something left.
    func testTheDeskGoesOnWithWhatIsLeftAndThenWithTheNextOuting() async throws {
        try shoot("20261018/A.JPG", "2026:10:18"); try shoot("20261020/B.JPG", "2026:10:20"); try shoot("20261020/C.JPG", "2026:10:20", at: "09:40:00")
        await outings.load(app)
        try await until("the folder is read") { outings.photos.count == 2 && !outings.isWorking && outings.unfinished.count == 2 }
        let older = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }), photos = outings.photos
        func waiting() -> [String] { outings.waitingGroups.flatMap(\.photos).map(\.stem) }
        func queue() -> [String] { outings.desk?.groups.flatMap(\.photos).map(\.stem) ?? [] }
        outings.openDesk("待鉴定", groups: [OriginalGroup(photos: [photos[0]], cover: photos[0], coverRegion: nil, candidates: [], decision: nil)])
        // The page is on show before the outing has been read again: what was just confirmed no longer waits there.
        var atOnce: [String] = []
        await outings.decide([photos[0]], choice: .notBird, title: "非鸟类", group: outings.desk?.group) { atOnce = waiting() }
        XCTAssertEqual(atOnce, ["C"]); XCTAssertEqual(waiting(), ["C"]); XCTAssertNil(outings.desk?.group); XCTAssertFalse(outings.isIdentified)
        await outings.continueIdentifying(); XCTAssertEqual(queue(), ["C"]); XCTAssertNotNil(outings.desk?.group)
        await outings.decide([photos[1]], choice: .notBird, title: "非鸟类", group: outings.desk?.group) { atOnce = waiting() }
        XCTAssertEqual(atOnce, []); XCTAssertTrue(outings.isIdentified); XCTAssertNil(outings.desk?.group); XCTAssertEqual(outings.nextUnfinished?.id, older.id)
        // As the button does: the page follows the link, and the desk waits for the photos.
        app.outingRequest = .desk(older.id); XCTAssertEqual(outings.selectedID, older.id); XCTAssertNil(outings.desk)
        await outings.continueIdentifying(); XCTAssertEqual(queue(), ["A"]); XCTAssertNil(outings.nextUnfinished, "nothing is left elsewhere")
        app.outingRequest = nil
    }

    /// The home page's first steps: photos of no outing cannot be identified yet, one of an outing waits until it is settled.
    func testTheFirstStepsKnowWhatIsOfNoOutingAndWhatStillWaits() async throws {
        let person = try XCTUnwrap(app.selectedPersonID), library = try await app.workspace.library()
        try shoot("20261102/A.JPG", "2026:11:02"); await outings.load(app, detail: false)
        var held = await outings.held(by: person)
        XCTAssertEqual([held.originals, held.placed, held.identified, held.waiting], [1, 0, 0, 0]); XCTAssertNil(held.next)
        try shoot("20261020/B.JPG", "2026:10:20"); let photos = try await outings.cache(shots).rescan(joining: true)
        held = await outings.held(by: person)
        XCTAssertEqual([held.originals, held.placed, held.identified, held.waiting], [2, 1, 0, 1]); XCTAssertEqual(held.next?.date, "2026-10-20")
        _ = try await library.decideOriginals(photos.filter { $0.path.hasSuffix("B.JPG") }, personID: person, choice: .notBird); await app.refresh()
        held = await outings.held(by: person)
        XCTAssertEqual([held.originals, held.placed, held.identified, held.waiting], [2, 1, 1, 0]); XCTAssertNil(held.next)
    }

    /// One thing after another: the photos of a day without an outing, then those without a time. An answer goes on to the next, one
    /// can be left for later, and the one before can be answered otherwise, which takes back what it did.
    func testThingsAreAskedOneAfterAnotherAndTheOneBeforeCanBeAnsweredOtherwise() async throws {
        try shoot("20261019/B1.JPG", "2026:10:19"); try shoot("20261019/B2.JPG", "2026:10:19"); try shoot("20261023/D.JPG", "2026:10:23"); try shoot("later/E.JPG", "2041:01:01")
        await outings.load(app); try await until("the folder is read") { outings.readDetailID != nil && !outings.isWorking }
        let asking = AddAsking(), status = UnplacedStatus.shared; await asking.begin(.photos, in: app)
        func days() -> [String?] { status.found.groups.map(\.date) }
        XCTAssertEqual(asking.total, 4, "three of photos, and the name on the checklists"); XCTAssertEqual(asking.step?.ask.group?.date, "2026-10-23"); XCTAssertEqual(asking.makeable.count, 2)
        // Left for later, it is still there; the next is answered with an outing of its own.
        asking.next(); XCTAssertEqual(asking.step?.ask.group?.date, "2026-10-19"); XCTAssertEqual(asking.step?.ask.group?.count, 2)
        await asking.make("make", in: app)
        XCTAssertEqual(asking.index, 2); XCTAssertEqual(asking.settled, 1); XCTAssertNotNil(outings.outings.first { $0.date == "2026-10-19" && $0.fromPhotos != nil }); XCTAssertFalse(days().contains("2026-10-19")); XCTAssertNil(status.done)
        XCTAssertEqual(asking.step?.ask.asksDay, true, "a clock ahead of today: the day is asked")
        // Back to it: the answer stands, and the same one again changes nothing; another puts them elsewhere and takes the outing away.
        asking.previous(); XCTAssertEqual(asking.step?.answer, "make"); await asking.make("make", in: app); XCTAssertEqual(asking.index, 2); XCTAssertEqual(outings.outings.count, 3)
        asking.previous(); let listed = try XCTUnwrap(asking.outings.first { $0.date == "2026-10-18" }); await asking.put("other", into: listed, in: app)
        XCTAssertEqual(asking.settled, 1); XCTAssertNil(outings.outings.first { $0.fromPhotos != nil }, "taken back"); XCTAssertFalse(days().contains("2026-10-19"), "put into the other")
        XCTAssertEqual(asking.steps[1].said, "2026年10月18日 · TEST"); XCTAssertNil(asking.error)
        // Its day is given: there is an outing that day, and nothing more to ask of it.
        await asking.date("2026-10-20T09:15:00", in: app); XCTAssertEqual(asking.step?.ask.kind, .names); XCTAssertEqual(asking.settled, 2); XCTAssertEqual(asking.left, 2); XCTAssertEqual(days(), ["2026-10-23"])
        // Given another day, one without an outing, they are asked about again.
        asking.previous(); await asking.date("2026-10-25T09:15:00", in: app); XCTAssertEqual(asking.step?.ask.group?.date, "2026-10-25"); XCTAssertEqual(asking.step?.ask.asksDay, false, "asked right after"); XCTAssertEqual(asking.total, 5)
        // All the days without one at once, and all of them taken back again.
        await asking.makeAll(in: app); XCTAssertEqual(days(), []); XCTAssertEqual(asking.settled, 4, "both of the days counted"); XCTAssertEqual(outings.outings.filter { $0.fromPhotos != nil }.count, 2); XCTAssertEqual(asking.step?.ask.kind, .names)
        asking.previous(); XCTAssertEqual(asking.step?.answer, AddAsking.many); await asking.put("other", into: listed, in: app)
        XCTAssertEqual(days(), ["2026-10-23"]); XCTAssertTrue(outings.outings.allSatisfy { $0.fromPhotos == nil })
        // The name: a species of the library, then another in its place.
        let library = try await app.workspace.library()
        func species(_ name: String) async throws -> Taxon { var fields = TaxonFields(scientificName: name); fields.rank = .species; fields.status = .accepted; fields.lineage.className = "Aves"; return try await library.createTaxon(fields) }
        let kingfisher = try await species("Alcedo atthis"), other = try await species("Alcedo hercules"); await asking.resume(in: app); XCTAssertEqual(asking.step?.ask.kind, .names)
        await asking.name("a", as: .taxon(kingfisher), called: "", in: app); XCTAssertNil(asking.error); XCTAssertNil(asking.step, "through"); XCTAssertEqual(asking.left, 1)
        asking.previous(); await asking.name("b", as: .taxon(other), called: "", in: app); XCTAssertNil(asking.error)
        let mapping = try await library.taxonMappings().first; XCTAssertEqual(mapping?.fields.taxonID, other.id); XCTAssertEqual(asking.names, [])
    }

    /// Photos without a time are offered the outing their numbers continue.
    func testPhotosWithoutATimeAreOfferedTheOutingTheirNumbersContinue() async throws {
        try shoot("20261018/DSC_0100.JPG", "2026:10:18"); try shoot("20261020/DSC_0400.JPG", "2026:10:20"); try shoot("card/DSC_0102.JPG", nil); try shoot("card/DSC_0300.JPG", "2026:10:25")
        await outings.load(app); try await until("the folder is read") { outings.readDetailID != nil && !outings.isWorking }
        await outings.readUnplaced(app); XCTAssertEqual(UnplacedStatus.shared.likely?.date, "2026-10-18")
        // An outing being opened counts the photos again without looking for it.
        outings.select(try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }).id); try await until("the outing is read") { outings.photos.count == 1 && !outings.isWorking }; XCTAssertEqual(UnplacedStatus.shared.likely?.date, "2026-10-18")
        let asking = AddAsking(); await asking.begin(.photos, in: app); asking.next(); XCTAssertEqual(asking.step?.ask.asksDay, true); XCTAssertEqual(asking.step?.likely?.date, "2026-10-18")
    }

    /// The filter for eBird has the outings whose list lacks a bird confirmed in their photos and those made from photos, until
    /// they are said to be left alone; the outings read before have the birds just named.
    func testTheFilterForEBirdHasTheOutingsThatLackSomethingThere() async throws {
        try shoot("20261018/A.JPG", "2026:10:18"); try shoot("20261019/B.JPG", "2026:10:19")
        await outings.load(app); try await until("the folder is read") { outings.readDetailID != nil && !outings.isWorking }
        await outings.readUnplaced(app); XCTAssertEqual(outings.gaps.count, 0, "nothing is named yet")
        let library = try await app.workspace.library(), person = try XCTUnwrap(app.selectedPersonID)
        var fields = TaxonFields(scientificName: "Larus canus"); fields.rank = .species; fields.status = .accepted; fields.lineage.className = "Aves"; let gull = try await library.createTaxon(fields)
        await outings.makeOutings(of: UnplacedStatus.shared.found.groups, undoManager: nil)
        let made = try XCTUnwrap(outings.outings.first { $0.fromPhotos != nil }), listed = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }); XCTAssertEqual(made.species.count, 0)
        let photos = try OriginalScanner.scan(shots); _ = try await library.decideOriginals(photos, personID: person, choice: .taxon(gull.id))
        await outings.readUnplaced(app, writes: false)
        XCTAssertEqual(outings.gaps.item(listed.id)?.missing.map(\.taxonID), [gull.id]); XCTAssertEqual(outings.gaps.item(made.id)?.missing.count, 0)
        XCTAssertEqual(outings.outings.first { $0.id == made.id }?.species.count, 1, "its row counts the bird")
        outings.checklistKind = .gaps; defer { outings.checklistKind = .all }
        XCTAssertEqual(outings.shown.map(\.date), ["2026-10-19", "2026-10-18"]); XCTAssertNotEqual(UserDefaults.standard.string(forKey: OutingChecklistKind.key), "gaps", "not what the app opens on")
        await outings.dismissGaps(outings.gaps.item(made.id)?.keys, undoManager: nil)
        XCTAssertEqual(outings.shown.map(\.date), ["2026-10-18"]); XCTAssertEqual(outings.gaps.dismissed, 1)
        await outings.dismissGaps(nil, undoManager: nil); XCTAssertEqual(outings.gaps.count, 2)
        // The open one left alone leaves the list: the one under it opens, and taking that back opens it again.
        let undo = UndoManager(); outings.select(made.id)
        await outings.dismissGaps(outings.gaps.item(made.id)?.keys, undoManager: undo); XCTAssertEqual(outings.selectedID, listed.id)
        undo.undo(); try await until("taken back") { outings.gaps.count == 2 && outings.selectedID == made.id }
        // Another one is left alone: what is open stays.
        await outings.dismissGaps(outings.gaps.item(listed.id)?.keys, undoManager: nil); XCTAssertEqual(outings.selectedID, made.id)
        await outings.dismissGaps(outings.gaps.item(made.id)?.keys, undoManager: nil); XCTAssertEqual(outings.shown, []); XCTAssertEqual(outings.selectedID, made.id, "nothing is left to go to")
    }
    func testWhatLeavesTheListIsFollowedByTheOneUnderIt() {
        let person = UUID(), keys = (1...4).map { OutingKey(personID: person, date: "2026-10-0\($0)", place: "TEST") }
        func next(_ gone: Int, _ left: [Int], oldestFirst: Bool = false) -> OutingKey? { OutingsModel.next(after: keys[gone], in: keys, left: left.map { keys[$0] }, oldestFirst: oldestFirst) }
        XCTAssertEqual(next(1, [0, 2, 3]), keys[2]); XCTAssertEqual(next(3, [0, 1, 2]), keys[2], "the last goes to the one above"); XCTAssertEqual(next(1, [0, 3]), keys[3]); XCTAssertNil(next(0, []))
        XCTAssertEqual(next(1, [0, 2, 3], oldestFirst: true), keys[0], "under it as the list is shown")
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
        // From the home page too, and what 图鉴 was narrowed to stays.
        atlas.update { $0.year = "2026" }; app.navigate(to: .dashboard); app.openSpecies(id); XCTAssertEqual(app.speciesReturn, .dashboard)
        app.leaveSpeciesPage(); XCTAssertEqual(app.selection, .dashboard); XCTAssertEqual(atlas.state.year, "2026"); atlas.clearFilters()
        // 图鉴 of another member, chosen while the page is open, was not come to from there.
        app.openSpecies(id); app.selectedPersonID = app.perspectivePeople.first { $0.id != app.selectedPersonID }?.id
        XCTAssertEqual(app.selection, .species); XCTAssertNil(app.speciesReturn)
    }

    /// The other way: 出行 opened from a species' page leads back to it, and that page to where it was opened from.
    func testAPageOpenedFromASpeciesLeadsBackToIt() async throws {
        await outings.load(app)
        let id = UUID(), atlas = app.personalLifeDex, outing = try XCTUnwrap(outings.outings.first).id
        app.navigate(to: .dashboard); app.openSpecies(id); app.openOuting(outing)
        XCTAssertEqual(app.selection, .outings); XCTAssertEqual(app.speciesLeft, .init(id: id, origin: .dashboard))
        app.returnToSpecies()
        XCTAssertEqual(app.selection, .species); XCTAssertEqual(atlas.state.path, [id]); XCTAssertEqual(app.speciesReturn, .dashboard); XCTAssertNil(app.speciesLeft)
        // A photo open large on it is there again.
        let photo = UUID(); app.photoBrowserID = photo; app.openOuting(outing); app.returnToSpecies(); XCTAssertEqual(app.photoBrowserID, photo); app.endPhotoViewer()
        // Gone with the page, by whatever way; and a page opened from anywhere else has none.
        app.openOuting(outing); app.navigate(to: .statistics); XCTAssertNil(app.speciesLeft)
        app.openOuting(outing); XCTAssertNil(app.speciesLeft)
        app.navigate(to: .species); atlas.update { $0.path = [] }; app.openOuting(outing); XCTAssertNil(app.speciesLeft, "the atlas itself is one click away")
        // Nor does it lead to a species of the member before.
        app.navigate(to: .dashboard); app.openSpecies(id); app.openOuting(outing); XCTAssertNotNil(app.speciesLeft)
        app.selectedPersonID = app.perspectivePeople.first { $0.id != app.selectedPersonID }?.id; XCTAssertNil(app.speciesLeft)
    }

    /// What is found on an outing's page: birds of its checklist, and those only its photos show, named by a person or by the identifier.
    func testASearchFindsBirdsThatOnlyPhotosShow() throws {
        let person = try XCTUnwrap(app.perspectivePeople.first), king = UUID()
        var fisher = TaxonFields(scientificName: "Alcedo atthis"); fisher.chineseName = "普通翠鸟"; fisher.englishName = "Common Kingfisher"
        var tern = TaxonFields(scientificName: "Sterna hirundo"); tern.chineseName = "普通燕鸥"; tern.englishName = "Common Tern"
        func listed(_ id: UUID, _ taxon: TaxonFields) -> OutingSpecies { OutingSpecies(id: taxon.scientificName, taxonID: id, taxon: taxon, originalName: taxon.englishName ?? "", scientificName: taxon.scientificName, ebirdCode: nil, count: 1, hasUncounted: false) }
        func row(_ id: String, _ species: OutingSpecies? = nil, label: BirdSpeciesLabel? = nil, decided: TaxonFields? = nil) -> OutingSpeciesRow { OutingSpeciesRow(id: id, species: species, label: label, decidedTaxon: decided, groups: [], workIDs: [], loneWorkIDs: []) }
        func outing(_ species: [OutingSpecies], photos: PhotoMadeOuting? = nil) -> Outing {
            Outing(id: OutingKey(personID: person.id, date: "2026-10-18", place: "TEST pond"), person: person, placeName: "TEST pond", latitude: nil, longitude: nil, regionCode: nil, checklists: [], species: species, fromPhotos: photos)
        }
        let label = BirdSpeciesLabel(index: 1, ebirdCode: "comkin1", scientificName: "Alcedo atthis", englishName: "Common Kingfisher", category: "species")
        let list = outing([listed(king, fisher), listed(UUID(), tern)]), rows = [row("king", list.species[0]), row("tern", list.species[1]), row("guess", label: label), row("named", decided: fisher), row("other", decided: tern)]
        XCTAssertEqual(outings.searchedRows(rows, of: list), [], "nothing is searched for")
        outings.search = "Common Kingfisher"; XCTAssertEqual(outings.searchedRows(rows, of: list), ["king", "guess", "named"]); XCTAssertEqual(outings.searchedSpecies(list).map(\.taxonID), [king])
        outings.search = "普通"; XCTAssertEqual(outings.searchedRows(rows, of: list), ["king", "tern", "named", "other"])
        outings.search = "TEST"; XCTAssertEqual(outings.searchedRows(rows, of: list), [], "the place, not a bird")
        // From a species' page: that one alone; where no checklist has it, by its scientific name.
        outings.searchOnly(king, name: "普通翠鸟"); XCTAssertEqual(outings.searchedRows([rows[0], rows[1]], of: list), ["king"])
        let album = PhotoMadeOuting(personID: person.id, date: "2026-10-18", start: "08:52", end: "09:20", name: "TEST pond", latitude: nil, longitude: nil, place: nil, region: nil)
        XCTAssertEqual(outings.searchedRows([rows[3], rows[4]], of: outing([listed(king, fisher)], photos: album)), ["named"])
        outings.search = ""
    }

    /// Every bird that answers to the most of what was typed, not each that shares a word with it.
    func testASearchNamesTheBirdThatAnswersToMostOfIt() {
        func named(_ words: String...) -> [String] {
            OutingsModel.named(["Common Kingfisher", "Common Tern", "Little Tern", "Crested Kingfisher", "Mallard"], by: words) { $0.localizedCaseInsensitiveContains($1) }
        }
        XCTAssertEqual(named("common", "kingfisher"), ["Common Kingfisher"])
        XCTAssertEqual(named("kingfisher"), ["Common Kingfisher", "Crested Kingfisher"])
        XCTAssertEqual(named("mallard", "little"), ["Little Tern", "Mallard"], "two birds, a word each")
        XCTAssertEqual(named("kingfisher", "park"), ["Common Kingfisher", "Crested Kingfisher"], "a word for the place takes nothing away")
        XCTAssertEqual(named("park"), [])
    }

    /// A photo left open large on a species' page comes back with that page, not over the next species.
    func testAPhotoLeftOpenDoesNotLieOverTheNextSpecies() {
        let first = UUID(), next = UUID(), photo = UUID()
        app.navigate(to: .dashboard); app.openSpecies(first); app.photoBrowserID = photo
        app.navigate(to: .photos); app.navigate(to: .species); XCTAssertEqual(app.photoBrowserID, photo, "as it was left")
        app.navigate(to: .photos); app.openSpecies(next); XCTAssertFalse(app.isViewingPhoto); XCTAssertEqual(app.personalLifeDex.state.path, [next])
    }

    /// A link shows its outing in the list whatever was searched or filtered there before; a filter that has it stays.
    func testALinkIsNotHiddenByASearchOrAFilterLeftBehind() async throws {
        await outings.load(app); defer { outings.checklistKind = .all }
        let newer = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-20" }), older = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        outings.search = "2026-10-20"; outings.checklistKind = .complete; outings.follow(.outing(older.id))
        XCTAssertEqual(outings.selectedID, older.id); XCTAssertEqual(outings.search, ""); XCTAssertEqual(outings.shown.map(\.id), [newer.id, older.id])
        outings.checklistKind = .incomplete; outings.follow(.desk(newer.id)); XCTAssertEqual(outings.selectedID, newer.id); XCTAssertEqual(outings.checklistKind, .incomplete)
        outings.search = "nowhere"; outings.checklistKind = .complete; outings.follow(.place(older.id.place))
        XCTAssertEqual(outings.browsing, .map); XCTAssertEqual(outings.mapPlace, older.id.place); XCTAssertEqual(outings.shown.count, 2, "the place is on the map")
        // A species under the name its page showed, though the checklists have it in another language; every outing that has it.
        let bird = older.species.first?.taxonID ?? UUID(); outings.checklistKind = .complete
        outings.follow(.species(bird, name: "カワセミ")); XCTAssertEqual(outings.search, "カワセミ"); XCTAssertEqual(outings.onlySpecies, bird)
        XCTAssertEqual(outings.browsing, .list); XCTAssertEqual(outings.checklistKind, .all)
        // One that has just come in is not among those read before: its link waits until they are read again.
        XCTAssertTrue(outings.has(.outing(older.id))); XCTAssertTrue(outings.has(.day(older.date, place: older.placeName)))
        XCTAssertFalse(outings.has(.day(older.date, place: "TEST elsewhere"))); XCTAssertFalse(outings.has(.desk(OutingKey(personID: older.id.personID, date: "2026-10-21", place: older.id.place))))
    }

    /// The menu bar's 继续鉴定 and 继续选片 can be pressed only where the desk would open on something, and follow the outing by themselves.
    func testTheMenusFollowWhatIsLeftToDo() async throws {
        try shoot("20261020/C.JPG", "2026:10:20")
        let menus = app.outingMenus; outings.browsing = .list; XCTAssertFalse(menus.answers.identifies); XCTAssertFalse(menus.answers.picks)
        await outings.load(app)
        try await until("a photo to identify") { menus.answers.identifies && menus.answers.picks }
        outings.browsing = .map; try await until("nothing over the map") { !menus.answers.identifies && !menus.answers.picks }
        outings.browsing = .list; try await until("read") { outings.readDetailID != nil && !outings.isWorking }
        await outings.decide(outings.photos, choice: .notBird, title: "非鸟类")
        try await until("identified, and still to pick from") { !menus.answers.identifies && menus.answers.picks }
        // The day without photos has neither.
        outings.select(try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }).id)
        try await until("no photos") { !menus.answers.identifies && !menus.answers.picks }
    }

    func testTheHomeCardReadsAFolderNeverReadBefore() async throws {
        try shoot("20261018/A.JPG", "2026:10:18")
        await outings.load(app, detail: false)
        let outing = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        let read = await outings.progress(of: outing)
        XCTAssertEqual(read?.photos, 1)
    }

    /// Its card alone tells the home page which other outings wait, before 出行 was opened. An outing with folders chosen for it shows only
    /// what these hold: photos its day would have brought it wait for no one, there, on the list and in the first steps.
    func testTheHomeCardKnowsWhatWaitsInOtherOutings() async throws {
        try shoot("20261018/A.JPG", "2026:10:18")
        await outings.load(app, detail: false)
        let newer = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-20" }), older = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        XCTAssertEqual(outings.unfinished, [])
        let read = await outings.progress(of: newer); XCTAssertEqual(read?.photos, 0); XCTAssertEqual(outings.unfinished, [older.id])
        XCTAssertEqual(HomeNextStep.earlier(than: newer, state: .noOriginals, in: outings.outings, unfinished: outings.unfinished)?.id, older.id)
        let person = older.id.personID; var held = await outings.held(by: person); XCTAssertEqual(held.next, older.id); XCTAssertEqual(held.placed, 1)

        let folders = "outings.folders.\(try XCTUnwrap(app.snapshot).manifest.libraryID.uuidString).\(person.uuidString)|2026-10-18|\(older.id.place)|\(older.id.checklist)"
        UserDefaults.standard.set(try JSONEncoder().encode([OutingFolder(path: base.appendingPathComponent("另一处").path, onlyOutingDate: false)]), forKey: folders)
        defer { UserDefaults.standard.removeObject(forKey: folders) }
        _ = await outings.progress(of: newer); XCTAssertEqual(outings.unfinished, [])
        held = await outings.held(by: person); XCTAssertNil(held.next); XCTAssertEqual(held.placed, 0)
    }

    /// After a copy the page says which outings the photos went to, latest first, and how many went to none.
    func testCopiedPhotosAreFoundInTheirOutings() async throws {
        try shoot("20261018/A.JPG", "2026:10:18"); try shoot("20261018/B.JPG", "2026:10:18"); try shoot("20261020/C.JPG", "2026:10:20")
        try shoot("20261019/D.JPG", "2026:10:19"); try shoot("20261018/OLD.JPG", "2026:10:18")
        let person = try XCTUnwrap(app.selectedPersonID)
        await outings.load(app, detail: false)
        let record = PhotoCopyRecord(id: UUID(), date: Date(), personID: person, originalsRoot: shots.path, originals: ["20261018/A.JPG", "20261018/B.JPG", "20261020/C.JPG", "20261019/D.JPG"], works: [], bytes: 4)
        let found = await outings.whereabouts(of: AddedPhotos(record), in: app, fresh: true)
        XCTAssertEqual(found?.stops.map { "\($0.outing.date) \($0.count)" }, ["2026-10-20 1", "2026-10-18 2"]); XCTAssertEqual(found?.elsewhere, 1)
        XCTAssertEqual(found?.stops.first?.cover, .file(shots.appendingPathComponent("20261020/C.JPG")))
    }

    /// A day without a checklist: the photos just added make an outing of it, or go to the one said, or wait. Photos that were
    /// there before go nowhere by it.
    func testADayWithoutAChecklistBecomesAnOutingOfItsPhotos() async throws {
        try shoot("20261019/A.JPG", "2026:10:19"); try shoot("20261021/B.JPG", "2026:10:21"); try shoot("20261022/C.JPG", "2026:10:22"); try shoot("20261023/OLD.JPG", "2026:10:23")
        let person = try XCTUnwrap(app.selectedPersonID)
        await outings.load(app, detail: false)
        let other = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }), before = outings.outings.count
        await outings.settle(originals: ["20261019/A.JPG", "20261021/B.JPG", "20261022/C.JPG"], works: [], root: shots, person: person,
                             choices: ["2026-10-19": .create, "2026-10-21": .outing(other.id), "2026-10-22": .later, "2026-10-23": .create], in: app)
        XCTAssertEqual(outings.outings.count, before + 1); XCTAssertNotNil(outings.outings.first { $0.date == "2026-10-19" }?.fromPhotos)
        let record = PhotoCopyRecord(id: UUID(), date: Date(), personID: person, originalsRoot: shots.path, originals: ["20261019/A.JPG", "20261021/B.JPG", "20261022/C.JPG"], works: [], bytes: 3)
        let found = await outings.whereabouts(of: AddedPhotos(record), in: app, fresh: true)
        XCTAssertEqual(found?.stops.map { "\($0.outing.date) \($0.count)" }, ["2026-10-19 1", "2026-10-18 1"]); XCTAssertEqual(found?.elsewhere, 1)
        XCTAssertEqual(UnplacedStatus.shared.found.groups.compactMap(\.date), ["2026-10-23", "2026-10-22"]); XCTAssertNil(UnplacedStatus.shared.done, "said on the page of the copy")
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

    /// 继续选片 goes to what nobody marked, whatever the star filter shows. Once all was seen it is the picks, else what the filter shows:
    /// each burst cut to that, and knowing the rest of it. The filter and what can be undone stay behind with the outing.
    func testPickingGoesOnWithWhatNobodyMarked() async throws {
        try shoot("20261020/A.JPG", "2026:10:20"); try shoot("20261020/B.JPG", "2026:10:20"); try shoot("20261020/C.JPG", "2026:10:20", at: "09:30:00"); try shoot("20261020/D.JPG", "2026:10:20", at: "09:40:00")
        try shoot("20261018/E.JPG", "2026:10:18")
        await outings.load(app)
        try await until("read") { outings.photos.count == 4 && !outings.isWorking }
        let photos = outings.photos
        func queue() -> [String] { outings.desk?.groups.map { $0.photos.map(\.stem).joined() + "|" + $0.leftOut.map(\.stem).joined() } ?? [] }
        var done = await outings.rate(photos[0], 4); XCTAssertTrue(done)
        outings.minimumStars = 3; outings.startPicking()
        XCTAssertEqual(queue(), ["AB|", "C|", "D|"]); XCTAssertEqual(outings.desk?.index, 1); XCTAssertEqual(outings.desk?.reach, .outing); XCTAssertNil(outings.deskShowsOnly, "whole bursts, whatever the filter")
        for photo in photos[2...] { done = await outings.rate(photo, 1); XCTAssertTrue(done) }
        outings.startPicking(); XCTAssertEqual(queue(), ["A|B"]); XCTAssertEqual(outings.deskShowsOnly, "≥3★"); outings.setDeskMode(.identify); XCTAssertNil(outings.deskShowsOnly)
        outings.minimumStars = 5; outings.startPicking(); XCTAssertEqual(queue(), ["AB|", "C|", "D|"], "none has so many: all of them"); XCTAssertNil(outings.deskShowsOnly)
        done = await outings.setFlag(photos[1], .picked); XCTAssertTrue(done)
        outings.startPicking(); XCTAssertEqual(queue(), ["B|A"]); XCTAssertEqual(outings.desk?.reach, .picks); XCTAssertEqual(outings.deskShowsOnly, "留用")
        outings.minimumStars = 0; let last = outings.pickProgress(of: [outings.outingGroups[2]]); XCTAssertEqual(last.looked, 1); XCTAssertEqual(last.total, 1); XCTAssertEqual(last.picked, 0, "by itself, not the outing's")

        outings.onlyPicked = true; await outings.decide([photos[0]], choice: .notBird, title: "非鸟类"); XCTAssertEqual(outings.undoStack.count, 1); XCTAssertFalse(outings.ratingUndo.isEmpty)
        outings.select(try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" }).id)
        XCTAssertFalse(outings.filtering); XCTAssertTrue(outings.undoStack.isEmpty); XCTAssertTrue(outings.ratingUndo.isEmpty)
        await outings.undoDecision(); try await until("the other is open") { outings.photos.count == 1 && !outings.isWorking }
        outings.select(try XCTUnwrap(outings.outings.first { $0.date == "2026-10-20" }).id); try await until("back") { outings.photos.count == 4 && !outings.isWorking }
        XCTAssertEqual(outings.decisions(of: photos[0]).count, 1, "not taken back from elsewhere")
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
        // A bird named in it is one of its birds at once, confirmed: not off its list, nor still to be confirmed.
        var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.rank = .species; fields.status = .accepted; fields.lineage.className = "Aves"
        let kingfisher = try await app.workspace.library().createTaxon(fields).id
        await outings.decide([outings.photos[0]], choice: .taxon(kingfisher), title: "翠鸟"); XCTAssertNil(outings.deskError)
        func lists() throws -> DeskDayLists { DeskDayLists(species: try XCTUnwrap(outings.selected).species, rows: outings.review?.rows ?? []) }
        XCTAssertEqual(try lists().confirmed.map(\.taxonID), [kingfisher]); XCTAssertTrue(try lists().unlisted.isEmpty); XCTAssertTrue(try lists().open.isEmpty)
        await outings.undoDecision(); XCTAssertEqual(outings.selected?.species.count, 0); XCTAssertTrue(try lists().confirmed.isEmpty)
        await outings.setPlace(PhotoPlace(name: " 川辺公園 ", latitude: nil, longitude: nil), of: try XCTUnwrap(made.fromPhotos), undoManager: nil); XCTAssertEqual(outings.selected?.placeName, "川辺公園"); XCTAssertEqual(outings.selectedID, made.id, "the same outing under its name")
        // Removed on its own page, which goes on to another outing: the window's foot says where the photos went.
        let removed = UndoManager(), copy = PhotoCopyStatus.shared; copy.notice = nil
        await outings.removePhotoOutings([try XCTUnwrap(outings.selected?.fromPhotos)], undoManager: removed); XCTAssertEqual(outings.outings.count, 2); XCTAssertEqual(copy.notice, "已取消本次出行，照片移回“未归入的照片”")
        removed.undo(); try await until("back") { outings.outings.count == 3 && status.found.count == 0 }; XCTAssertNil(copy.notice, "no longer so")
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
        let progress = await outings.progress(of: try XCTUnwrap(outings.selected)); XCTAssertEqual(progress?.hasOriginalsSource, false); XCTAssertEqual(progress?.loneWorks, 1); XCTAssertEqual(progress?.open, 1, "it waits like an original")

        // It is named at the desk like an original, and every way back is there.
        let photo0 = try XCTUnwrap(outings.openWorks.first); XCTAssertEqual(outings.openGroups.flatMap(\.photos).map(\.workID), [works[1].photoID]); XCTAssertFalse(outings.isIdentified); XCTAssertEqual(outings.unfinished.count, 1)
        outings.openDesk("待鉴定", groups: outings.openGroups); XCTAssertNotNil(outings.url(photo0))
        await outings.decide([photo0], choice: .notBird, title: "非鸟类", group: outings.desk?.group)
        XCTAssertTrue(outings.isIdentified); XCTAssertEqual(outings.unfinished, []); XCTAssertNil(outings.desk?.group, "on past the last"); XCTAssertEqual(outings.decisions(of: photo0).map(\.isBird), [false]); XCTAssertNotNil(outings.url(photo0), "still on show when gone back to")
        await outings.undoDecision(); XCTAssertEqual(outings.openWorks.map(\.workID), [works[1].photoID]); XCTAssertEqual(outings.decisions(of: photo0), []); XCTAssertNotNil(outings.desk?.group)
        var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.rank = .species; fields.status = .accepted; fields.lineage.className = "Aves"
        let kingfisher = try await library.createTaxon(fields)
        await outings.decide([photo0], choice: .taxon(kingfisher.id), title: "翠鸟")
        let row = try XCTUnwrap(outings.review?.rows.first { $0.loneWorkIDs == [works[1].photoID] }); XCTAssertTrue(row.hasOnlyWorks); XCTAssertEqual(outings.decisions(of: photo0).compactMap(\.taxonID), [kingfisher.id])
        await outings.undoDecision(); XCTAssertEqual(outings.review?.unnamedWorkIDs, [works[1].photoID])
        // Its folder away for a while, it waits, and nothing is said of a photo that cannot be seen.
        let away = base.appendingPathComponent("成片 away"); try FileManager.default.moveItem(at: folder, to: away)
        await outings.loadDetail(); XCTAssertEqual(outings.openGroups.count, 1); XCTAssertFalse(outings.isIdentified); XCTAssertTrue(outings.isAway(photo0))
        try FileManager.default.moveItem(at: away, to: folder); await outings.loadDetail(); XCTAssertFalse(outings.isAway(photo0)); XCTAssertNotNil(outings.url(photo0))
        // Another comes in while 出行 is not on show: identifying from the home page has it too, though the outing was read before.
        await outings.decide([try XCTUnwrap(outings.openWorks.first)], choice: .notBird, title: "非鸟类"); XCTAssertTrue(outings.isIdentified); outings.closeDesk()
        try shoot("20261020/C.JPG", "2026:10:20")
        // Not the same picture as the first, byte for byte.
        try (Data(contentsOf: shots.appendingPathComponent("20261020/C.JPG")) + Data("C".utf8)).write(to: folder.appendingPathComponent("20261020/C.JPG"))
        await app.scanWorksFolders(people: [person]); await outings.continueIdentifying()
        XCTAssertEqual(outings.desk?.groups.flatMap(\.photos).map(\.stem), ["C"]); outings.closeDesk(); await outings.undoDecision()
        // Stars are for originals.
        outings.openDesk("待鉴定", groups: outings.openGroups); outings.setDeskMode(.pick); XCTAssertEqual(outings.desk?.groups, []); outings.closeDesk()

        await outings.readUnplaced(app)
        let status = UnplacedStatus.shared, undo = UndoManager(), other = try XCTUnwrap(outings.outings.first { $0.date == "2026-10-18" })
        XCTAssertEqual(status.found.groups.map { "\($0.date ?? "") \($0.works.count) \($0.originals.count)" }, ["2026-10-19 1 0"]); XCTAssertEqual(status.found.waitingCount, 1); XCTAssertEqual(status.found.tone, .attention, "it has no name, and is identified in an outing")
        await outings.assign(status.found.groups[0], to: other, undoManager: undo)
        XCTAssertEqual(status.found.count, 0); XCTAssertEqual(status.done?.outing, other.id)
        let photo = try await library.photoDetail(id: works[0].photoID).photo; XCTAssertEqual(outings.outing(of: photo).outing?.id, other.id, "said on every page")
        undo.undo(); try await until("taken back") { status.found.count == 1 }
        XCTAssertNil(outings.outing(of: photo).outing)
        // Later there is nothing left to undo: the outing's own page takes it back.
        await outings.assign(status.found.groups[0], to: other, undoManager: nil)
        outings.select(other.id); try await until("said on its page") { outings.worksByHand == [works[0].photoID] }
        let copy = PhotoCopyStatus.shared; copy.notice = nil
        await outings.forgetPlaces(undoManager: nil); XCTAssertEqual(outings.worksByHand, []); XCTAssertEqual(status.found.count, 1); XCTAssertEqual(copy.notice, "已恢复 1 张的自动归入"); copy.notice = nil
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
