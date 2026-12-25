import XCTest
@testable import NatureAtlasCore

/// A shot has one time, put right on its original; its exports are known whichever time they say.
final class ShotTimesTests: XCTestCase {
    func testTheCamerasClockIsCountedAndMoved() throws {
        for text in ["1970-01-01T00:00:00", "2000-02-29T23:59:59", "2026-12-25T07:10:00", "1969-12-31T00:00:01", "2100-03-01T12:00:00"] { XCTAssertEqual(CaptureClock.text(try XCTUnwrap(CaptureClock.seconds(text))), text) }
        XCTAssertEqual(CaptureClock.moved("2026-12-31T23:30:00", by: 3600), "2027-01-01T00:30:00"); XCTAssertEqual(CaptureClock.moved("2028-03-01T00:10:00", by: -900), "2028-02-29T23:55:00")
        XCTAssertEqual(CaptureClock.seconds("2026-12-02T00:00:00")! - CaptureClock.seconds("2026-12-01T00:00:00")!, 86_400)
        for text in ["", "2026-13-01T00:00:00", "2026-12-01 00:00:00", "2026-12-01T24:00:00", "2026-1x-01T00:00:00"] { XCTAssertNil(CaptureClock.seconds(text), text) }
    }

    private let taken = "2026-12-22T07:10:00", right = "2026-12-22T08:10:00", inFile = "2026:12:22 07:10:00", rightInFile = "2026:12:22 08:10:00"
    private struct Case { var fixture: CSVImportFixture; var store: LibraryStore; var person: UUID; var taxon: UUID; var raw: OriginalPhoto }
    private func start(part: String? = "75", camera: String? = "TEST Z") async throws -> Case {
        let f = try await CSVImportFixture()
        let taxon = try await f.store.createTaxon({ var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.status = .accepted; fields.rank = .species; return fields }())
        let raw = OriginalPhoto(path: "2026/DSC_0182.NEF", fileSize: 100, modified: 0, capturedAt: taken, subsecond: part, camera: camera)
        _ = try await f.store.decideOriginals([raw], personID: f.helen, choice: .taxon(taxon.id))
        return Case(fixture: f, store: f.store, person: f.helen, taxon: taxon.id, raw: raw)
    }
    private func export(_ c: Case, _ name: String, _ date: String?, part: String? = "75", model: String? = "TEST Z", color: UInt8 = 20) async throws -> UUID {
        let url = c.fixture.temp.url.appendingPathComponent("Out/\(color)/" + name + ".jpg"); try JPEGFixture.write(url, color: color, model: model, date: date, subsecond: part, offset: "+09:00")
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(url)); draft.photographerID = c.person
        let before = try await Set(c.store.readyPhotos().map(\.id)); _ = try await c.store.importJPEGs([draft])
        let all = try await c.store.readyPhotos(); return try XCTUnwrap(all.first { !before.contains($0.id) }).id
    }
    private func work(_ c: Case, _ id: UUID) async throws -> OutingWork { let all = try await c.store.outingWorks(personID: c.person); return try XCTUnwrap(all.first { $0.photoID == id }) }
    /// Whether it is told to be the original's, has its species, and the time it shows.
    private func state(_ c: Case, _ id: UUID, original: OriginalPhoto? = nil) async throws -> String {
        let work = try await work(c, id), notes = try await c.store.originalPlaces(personID: c.person)
        let raw = original ?? notes[OriginalNoteKey(c.raw)]?.capturedAt.map(c.raw.corrected) ?? c.raw
        return "\(WorkOriginals([raw], of: [work]).original(of: work) != nil) \(work.species.map(\.taxonID) == [c.taxon]) \(work.capturedAt ?? "-")"
    }

    func testAnExportIsItsOriginalsWhicheverTimeItSays() async throws {
        for (name, corrects, file, first) in [("neither changed", false, inFile, false), ("corrected here, exported since with the old time", true, inFile, false), ("exported first, corrected here since", true, inFile, true),
                                              ("corrected here, and exported with that time", true, rightInFile, false), ("put right in Lightroom only", false, rightInFile, false), ("put right in Lightroom, then here", true, rightInFile, true),
                                              ("put right in Lightroom otherwise, imported before", true, "2026:12:22 09:10:00", true), ("and imported since", true, "2026:12:22 09:10:00", false)] {
            let c = try await start(); defer { c.fixture.temp.remove() }
            var id: UUID?
            if first { id = try await export(c, "DSC_0182", file) }
            if corrects { try await c.store.setOriginalPlaces([(c.raw, OriginalPlaceNote(capturedAt: right))], personID: c.person) }
            if id == nil { id = try await export(c, "DSC_0182", file) }
            let found = try await state(c, id!), shown = corrects || file == rightInFile ? right : taken, follows = corrects && file != rightInFile
            XCTAssertEqual(found, "true true \(shown)", name)
            // The zone is the file's still.
            let photo = try await c.store.photoDetail(id: id!).photo.fields; XCTAssertEqual(photo.correctedCaptureLocal, follows ? right : nil, name); XCTAssertEqual(photo.correctedOffsetMinutes, follows ? 540 : nil, name)
            try await c.store.close()
        }
    }

    func testTakenBackItIsAsBefore() async throws {
        let c = try await start(); defer { c.fixture.temp.remove() }
        let id = try await export(c, "DSC_0182", inFile), renamed = try await export(c, "20261222_DSC_0182-2", inFile, color: 40)
        // One given a time by hand before shows the original's, and its own again after.
        _ = try await c.store.setWorkTimes([(renamed, "2026-12-22T09:00:00")])
        let undo = try await c.store.setOriginalPlaces([(c.raw, OriginalPlaceNote(capturedAt: right))], personID: c.person)
        var shown = try await [work(c, id).capturedAt, work(c, renamed).capturedAt]; XCTAssertEqual(shown, [right, right])
        // Put right once more, it is still the first time that comes back.
        let more = try await c.store.setOriginalPlaces([(c.raw, OriginalPlaceNote(capturedAt: "2026-12-23T08:10:00"))], personID: c.person)
        shown = try await [work(c, id).capturedAt, work(c, renamed).capturedAt]; XCTAssertEqual(shown, ["2026-12-23T08:10:00", "2026-12-23T08:10:00"])
        try await c.store.undoOriginalPlaces(more); try await c.store.undoOriginalPlaces(undo)
        shown = try await [work(c, id).capturedAt, work(c, renamed).capturedAt]; XCTAssertEqual(shown, [taken, "2026-12-22T09:00:00"])
        let fields = try await c.store.photoDetail(id: id).photo.fields; XCTAssertNil(fields.correctedCaptureLocal); XCTAssertNil(fields.correctedOffsetMinutes)
        let found = try await state(c, id); XCTAssertEqual(found, "true true \(taken)")
        // Changed by hand while it followed: that stands when the original goes back.
        try await c.store.setOriginalPlaces([(c.raw, OriginalPlaceNote(capturedAt: right))], personID: c.person); _ = try await c.store.setWorkTimes([(id, "2026-12-24T08:00:00")])
        try await c.store.setOriginalPlaces([(c.raw, nil)], personID: c.person); let kept = try await work(c, id).capturedAt; XCTAssertEqual(kept, "2026-12-24T08:00:00")
        try await c.store.close()
    }

    /// Without the same time, only a name, a camera and a part of a second that a single original has.
    func testWhatIsNotSureIsLeftAlone() async throws {
        for (name, part, model, date) in [("no part of a second", nil, "TEST Z", rightInFile), ("another part", "31", "TEST Z", rightInFile), ("another camera", "75", "TEST A", rightInFile), ("no camera", "75", nil, rightInFile), ("days away", "75", "TEST Z", "2026:12:25 08:10:00")] as [(String, String?, String?, String)] {
            let c = try await start(); defer { c.fixture.temp.remove() }
            let id = try await export(c, "DSC_0182", date, part: part, model: model), found = try await state(c, id); XCTAssertTrue(found.hasPrefix("false false"), name + ": " + found); try await c.store.close()
        }
        // Two originals fit: the camera's numbers began again within the day.
        let c = try await start(); defer { c.fixture.temp.remove() }
        let other = OriginalPhoto(path: "2026/b/DSC_0182.NEF", fileSize: 100, modified: 0, capturedAt: "2026-12-22T15:00:00", subsecond: "75", camera: "TEST Z")
        let robin = try await c.store.createTaxon({ var fields = TaxonFields(scientificName: "Avis robin"); fields.status = .accepted; fields.rank = .species; return fields }())
        _ = try await c.store.decideOriginals([other], personID: c.person, choice: .taxon(robin.id))
        let id = try await export(c, "DSC_0182", rightInFile), work = try await work(c, id)
        XCTAssertNil(WorkOriginals([c.raw, other], of: [work]).original(of: work)); XCTAssertEqual(work.species.count, 0)
        // A copy of one of them in another folder is the same original.
        let copy = OriginalPhoto(path: "copy/DSC_0182.NEF", fileSize: 100, modified: 0, capturedAt: taken, subsecond: "750", camera: "test z ")
        XCTAssertNotNil(WorkOriginals([c.raw, copy], of: [work]).original(of: work)); try await c.store.close()
    }

    /// A finished photo is told by its file's time where a person gave it another; it is of the outing its own time puts it in.
    func testAPhotoGivenATimeOfItsOwnKeepsItsOriginal() async throws {
        let c = try await start(); defer { c.fixture.temp.remove() }
        let id = try await export(c, "DSC_0182", inFile); _ = try await c.store.setWorkTimes([(id, "2026-12-25T08:00:00")])
        let found = try await state(c, id); XCTAssertEqual(found, "true true 2026-12-25T08:00:00")
        let there = OutingKey(personID: c.person, date: "2026-12-22", place: "pond", checklist: "S1"), own = try await work(c, id), sorted = WorksSorter(outings: []).sort([own], originals: [(c.raw, there)])
        XCTAssertTrue(sorted.placed.isEmpty); XCTAssertEqual(sorted.unplaced.map(\.work.photoID), [id])
        let asked = try await c.store.originals(of: [id], among: [c.raw], personID: c.person); XCTAssertEqual(asked[id]?.path, c.raw.path)
        try await c.store.close()
    }

    func testCorrectedTimesWaitToBeWritten() async throws {
        let c = try await start(); defer { c.fixture.temp.remove() }
        let jpeg = OriginalPhoto(path: "2026/P1.JPG", fileSize: 5, modified: 0, capturedAt: taken), key = OriginalNoteKey(c.raw)
        let undo = try await c.store.setOriginalPlaces([(c.raw, OriginalPlaceNote(capturedAt: right, offset: 600)), (jpeg, OriginalPlaceNote(capturedAt: right))], personID: c.person)
        var waiting = try await c.store.pendingCaptureTimes(personID: c.person); XCTAssertEqual(waiting, [key: PendingCaptureTime(path: c.raw.path, time: right, offset: 600, restores: false)], "a JPEG has no .xmp")
        let old = waiting; try await c.store.undoOriginalPlaces(undo)
        waiting = try await c.store.pendingCaptureTimes(personID: c.person); XCTAssertEqual(waiting[key], PendingCaptureTime(path: c.raw.path, time: taken, offset: nil, restores: true, forgetsZone: true))
        try await c.store.settleCaptureTimes(old, personID: c.person); var left = try await c.store.pendingCaptureTimes(personID: c.person); XCTAssertEqual(left, waiting, "changed since it was written")
        try await c.store.settleCaptureTimes(waiting, personID: c.person); left = try await c.store.pendingCaptureTimes(personID: c.person); XCTAssertTrue(left.isEmpty)
        // Only its outing said: no time to write.
        try await c.store.setOriginalPlaces([(c.raw, OriginalPlaceNote(outing: OutingKey(personID: c.person, date: "2026-12-22", place: "pond", checklist: "S1")))], personID: c.person)
        left = try await c.store.pendingCaptureTimes(personID: c.person); XCTAssertTrue(left.isEmpty); try await c.store.close()
    }

    // MARK: a card put right before it is copied

    func testOneCamerasPhotosGoToTheDayTheyWereReallyTaken() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let card = f.temp.url.appendingPathComponent("card"), root = f.temp.url.appendingPathComponent("RAW")
        func shoot(_ name: String, _ date: String?, _ model: String?, _ color: UInt8) throws -> URL { let url = card.appendingPathComponent(name); try JPEGFixture.write(url, color: color, make: "TEST", model: model, date: date, subsecond: "75", offset: "+09:00"); return url }
        // Read as RAW by their names; two cameras, one of them an hour behind, and its JPEG beside one of them.
        let files = [try shoot("DSC_0001.NEF", "2026:12:01 23:20:00", "TEST Z", 10), try shoot("DSC_0001.JPG", "2026:12:01 23:20:00", "TEST Z", 10), try shoot("DSC_0002.NEF", "2026:12:01 21:00:00", "TEST Z", 20),
                     try shoot("P1.NEF", "2026:12:01 23:50:00", "TEST A", 30), try shoot("P2.NEF", nil, "TEST A", 40)]
        try Data(sidecar.utf8).write(to: card.appendingPathComponent("DSC_0002.xmp"))
        var plan = OriginalsCopier.plan(files, into: root), cameras = CameraTimes.of(plan)
        XCTAssertEqual(cameras.map(\.id), ["test z", "test a"]); XCTAssertEqual(cameras.map(\.count), [2, 1], "a RAW and its JPEG are one, one without a time none"); XCTAssertEqual(cameras.map(\.shift), [0, 0])
        XCTAssertEqual(cameras[0].first.name, "DSC_0002"); XCTAssertEqual([cameras[0].start, cameras[0].end], ["2026-12-01T21:00:00", "2026-12-01T23:20:00"])

        var corrections = try await f.store.captureCorrections(personID: f.helen); corrections.shifts = ["test z": 3600]
        plan = OriginalsCopier.plan(files, into: root, corrections: corrections, known: plan.facts); cameras = CameraTimes.of(plan)
        func placed(_ plan: OriginalsCopyPlan) -> [String] { plan.items.map { $0.folder + "/" + $0.name }.filter { !$0.hasSuffix("P2.NEF") }.sorted() }
        XCTAssertEqual(placed(plan), ["2026-12-01/DSC_0002.NEF", "2026-12-01/P1.NEF", "2026-12-02/DSC_0001.JPG", "2026-12-02/DSC_0001.NEF"]); XCTAssertEqual(cameras.map(\.shift), [3600, 0]); XCTAssertEqual(cameras[0].firstTime, "2026-12-01T21:00:00"); XCTAssertEqual(cameras[0].end, "2026-12-02T00:20:00")
        let kept = try await f.store.keepCaptureTimes(of: plan, personID: f.helen); XCTAssertEqual(kept, 3)
        // Stopped after one photo, and begun again without a word about the clock: it goes on as it was.
        let left = Counter(); _ = OriginalsCopier.copy(plan, into: root, isCancelled: { left.next() > 1 })
        corrections = try await f.store.captureCorrections(personID: f.helen); let rest = OriginalsCopier.plan(files, into: root, corrections: corrections)
        XCTAssertEqual(Set(placed(rest)).union(rest.present.map { $0.folder + "/" + $0.name }).subtracting(placed(plan)), []); XCTAssertLessThan(rest.items.count, plan.items.count); XCTAssertEqual(CameraTimes.of(rest).first { $0.id == "test z" }?.shift, 3600)
        _ = OriginalsCopier.copy(rest, into: root)
        let photos = try OriginalScanner.scan(root), notes = try await f.store.originalPlaces(personID: f.helen)
        XCTAssertEqual(photos.count, 4); XCTAssertEqual(photos.first { $0.stem == "DSC_0001" }.flatMap { notes[OriginalNoteKey($0)]?.capturedAt }, "2026-12-02T00:20:00")
        // Their times are written beside them, into the copy of the sidecar too; the card is as it was.
        let waiting = try await f.store.pendingCaptureTimes(personID: f.helen); XCTAssertEqual(Set(waiting.values.map(\.path)), ["2026-12-02/DSC_0001.NEF", "2026-12-01/DSC_0002.NEF"])
        for item in waiting.values { XCTAssertTrue(try XMPRating.write(captureTime: item.time, offset: item.offset, restores: item.restores, for: root.appendingPathComponent(item.path))) }
        func time(_ url: URL) -> String? { (try? String(contentsOf: url, encoding: .utf8)).flatMap(XMPRating.captureTime(in:)) }
        XCTAssertEqual(time(root.appendingPathComponent("2026-12-02/DSC_0001.xmp")), "2026-12-02T00:20:00.75+09:00"); XCTAssertEqual(time(root.appendingPathComponent("2026-12-01/DSC_0002.xmp")), "2026-12-01T22:00:00.75+09:00"); XCTAssertEqual(XMPRating.read(for: root.appendingPathComponent("2026-12-01/DSC_0002.NEF")), 4)
        XCTAssertEqual(try String(contentsOf: card.appendingPathComponent("DSC_0002.xmp"), encoding: .utf8), sidecar)
        // Added once more: every one is there already.
        let again = OriginalsCopier.plan(files, into: root, corrections: corrections); XCTAssertTrue(again.isEmpty); XCTAssertEqual(again.alreadyIn, 5)
        try await f.store.close()
    }

    /// One added before its clock was put right is in the folder of the camera's day: it is there, whatever is said now.
    func testAPhotoThereAlreadyIsNotBroughtTwice() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let file = f.temp.url.appendingPathComponent("card/DSC_0001.NEF"), root = f.temp.url.appendingPathComponent("RAW"); try JPEGFixture.write(file, model: "TEST Z", date: "2026:12:01 23:20:00", subsecond: "75")
        _ = OriginalsCopier.copy(OriginalsCopier.plan([file], into: root), into: root)
        let photo = try OriginalScanner.scan(root)[0]; try await f.store.setOriginalPlaces([(photo, OriginalPlaceNote(capturedAt: "2026-12-02T00:20:00"))], personID: f.helen)
        var corrections = try await f.store.captureCorrections(personID: f.helen), plan = OriginalsCopier.plan([file], into: root, corrections: corrections); XCTAssertTrue(plan.isEmpty); XCTAssertEqual(plan.present.map(\.folder), ["2026-12-01"])
        // Given another name in the folder because its own was taken, it is known again too; 0 takes back what was said.
        let other = f.temp.url.appendingPathComponent("other/DSC_0001.NEF"); try JPEGFixture.write(other, color: 200, model: "TEST Z", date: "2026:12:01 10:00:00", subsecond: "31")
        plan = OriginalsCopier.plan([other], into: root); XCTAssertEqual(plan.items.map(\.name), ["DSC_0001 2.NEF"]); corrections.shifts = ["test z": -86_400]
        plan = OriginalsCopier.plan([other], into: root, corrections: corrections, known: plan.facts); XCTAssertEqual(plan.items.map { $0.folder + "/" + $0.name }, ["2026-11-30/DSC_0001.NEF"])
        let named = CaptureCorrections(known: CorrectedOriginals([.init(stem: "dsc_0001 2", camera: "2026-12-01T10:00:00", time: "2026-12-01T11:00:00", fraction: "", offset: nil)]))
        XCTAssertEqual(named.time(of: "DSC_0001", ShotFacts(time: "2026-12-01T10:00:00")), "2026-12-01T11:00:00"); XCTAssertNil(named.time(of: "DSC_000", ShotFacts(time: "2026-12-01T10:00:00"))); XCTAssertNil(named.time(of: "DSC_0001", ShotFacts(time: "2026-12-01T10:00:01")))
        corrections.shifts = ["test z": 0]; XCTAssertNil(corrections.time(of: "DSC_0001", ShotFacts(time: "2026-12-01T23:20:00", model: "TEST Z"))); try await f.store.close()
    }
    private final class Counter: @unchecked Sendable { private let lock = NSLock(); private var n = 0; func next() -> Int { lock.withLock { n += 1; return n } } }

    // MARK: .xmp

    private let sidecar = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:xmp="http://ns.adobe.com/xap/1.0/"
        xmlns:exif="http://ns.adobe.com/exif/1.0/"
        xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
       xmp:CreateDate="2026-12-22T07:10:00.75+09:00"
       xmp:Rating="4"
       xmp:MetadataDate="2026-12-22T20:00:00+09:00"
       exif:DateTimeOriginal="2026-12-22T07:10:00.75+09:00"
       photoshop:DateCreated="2026-12-22T07:10:00.75+09:00">
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """
    func testOnlyTheOneTimeInASidecarChanges() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-25T01:02:03Z")!, changed = try XMPRating.updated(sidecar, captureTime: "2026-12-22T08:10:00.75+09:00", now: now)
        let lines = zip(sidecar.components(separatedBy: "\n"), changed.components(separatedBy: "\n")).filter { $0 != $1 }.map { $0.0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(lines, ["xmp:MetadataDate=\"2026-12-22T20:00:00+09:00\"", "exif:DateTimeOriginal=\"2026-12-22T07:10:00.75+09:00\""]); XCTAssertEqual(XMPRating.rating(in: changed), 4)
        XCTAssertEqual(try XMPRating.updated(sidecar, captureTime: "2026-12-22T07:10:00.75+09:00", now: now), sidecar)
        let elements = sidecar.replacingOccurrences(of: "\n   exif:DateTimeOriginal=\"2026-12-22T07:10:00.75+09:00\"", with: "").replacingOccurrences(of: "\n  </rdf:Description>", with: "\n   <exif:DateTimeOriginal>2026-12-22T07:10:00</exif:DateTimeOriginal>\n  </rdf:Description>")
        XCTAssertEqual(XMPRating.captureTime(in: elements), "2026-12-22T07:10:00"); XCTAssertTrue(try XMPRating.updated(elements, captureTime: right).contains("<exif:DateTimeOriginal>\(right)</exif:DateTimeOriginal>"))
        for text in [XMPRating.minimal(rating: 3), elements.replacingOccurrences(of: "\n   <exif:DateTimeOriginal>2026-12-22T07:10:00</exif:DateTimeOriginal>", with: "")] {
            let with = try XMPRating.updated(text, captureTime: right); XCTAssertEqual(XMPRating.captureTime(in: with), right); XCTAssertEqual(XMPRating.rating(in: with), XMPRating.rating(in: text)); XCTAssertNil(XMPRating.captureTime(in: try XMPRating.updated(with, captureTime: nil)))
        }
        XCTAssertThrowsError(try XMPRating.updated("no sidecar", captureTime: right))
    }
    func testATimeIsWrittenBesideARawAndPutBack() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        // Read as the camera's file where there is no sidecar yet: here a picture under a RAW's name.
        let raw = temp.url.appendingPathComponent("DSC_0182.NEF"), beside = temp.url.appendingPathComponent("DSC_0182.xmp")
        try JPEGFixture.write(raw, date: inFile, subsecond: "75", offset: "+09:00"); let bytes = try Data(contentsOf: raw)
        func time() -> String? { (try? String(contentsOf: beside, encoding: .utf8)).flatMap(XMPRating.captureTime(in:)) }
        XCTAssertFalse(try XMPRating.write(captureTime: taken, restores: true, for: raw)); XCTAssertFalse(FileManager.default.fileExists(atPath: beside.path), "nothing to put back")
        XCTAssertTrue(try XMPRating.write(captureTime: right, for: raw)); XCTAssertEqual(time(), right + ".75+09:00"); XCTAssertFalse(try XMPRating.write(captureTime: right, for: raw))
        // Stars set since stay, and another zone takes the old one's place.
        try XMPRating.write(5, for: raw); XCTAssertTrue(try XMPRating.write(captureTime: right, offset: -210, for: raw)); XCTAssertEqual(time(), right + ".75-03:30"); XCTAssertEqual(XMPRating.read(for: raw), 5)
        XCTAssertTrue(try XMPRating.write(captureTime: taken, restores: true, forgetsZone: true, for: raw)); XCTAssertEqual(time(), taken + ".75+09:00")
        try Data(sidecar.utf8).write(to: beside); XCTAssertTrue(try XMPRating.write(captureTime: right, for: raw)); XCTAssertTrue(try XMPRating.write(captureTime: taken, restores: true, for: raw)); XCTAssertEqual(time(), taken + ".75+09:00")
        XCTAssertThrowsError(try XMPRating.write(captureTime: right, for: temp.url.appendingPathComponent("P.JPG"))); XCTAssertEqual(try Data(contentsOf: raw), bytes)
    }

    /// A NEF's zone, which macOS does not say: found by the file's own tables, whichever way its numbers run; nothing is made of
    /// a file that is no such table or ends early.
    func testTheZoneACameraWroteIsFoundInARaw() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        func raw(_ little: Bool, _ zone: String, tag: UInt32 = 0x9011) -> Data {
            func n(_ value: UInt32, _ size: Int) -> [UInt8] { let big = (0..<size).map { UInt8(value >> UInt32((size - 1 - $0) * 8) & 0xFF) }; return little ? big.reversed() : big }
            func entry(_ tag: UInt32, _ type: UInt32, _ count: UInt32, _ value: UInt32) -> [UInt8] { n(tag, 2) + n(type, 2) + n(count, 4) + n(value, 4) }
            let head: [UInt8] = (little ? [0x49, 0x49] : [0x4D, 0x4D]) + n(42, 2) + n(8, 4)
            return Data(head + n(2, 2) + entry(0x0110, 2, 4, 0) + entry(0x8769, 4, 1, 40) + n(0, 4) + [0, 0] + n(2, 2) + entry(0x9003, 2, 20, 0) + entry(tag, 2, 7, 70) + n(0, 4) + Array(zone.utf8) + [0])
        }
        let file = temp.url.appendingPathComponent("A.NEF")
        for (data, zone) in [(raw(true, "+09:00"), "+09:00"), (raw(false, "-03:30"), "-03:30"), (raw(true, "+09:00", tag: 0x9010), "+09:00"), (raw(true, "abcdef"), nil), (raw(true, "+09:00", tag: 0x9999), nil), (raw(true, "+09:00").prefix(60), nil), (Data("FUJIFILMCCD-RAW ".utf8), nil), (Data(), nil)] as [(Data, String?)] {
            try data.write(to: file); XCTAssertEqual(RawTimeZone.read(file), zone)
        }
    }
}
