@testable import LinnetCore
import XCTest

/// Finished photos without their originals: which outing they are of, and what the outing says of them.
final class OutingWorkTests: XCTestCase {
    private let person = Person(id: UUID(uuidString: "10000000-0000-4000-8000-000000000001")!, displayName: "TEST", photographerCode: "T", isActive: true,
                                metadata: RecordMetadata(createdAt: .distantPast, updatedAt: .distantPast, revision: 1, originDeviceID: UUID(), deletedAt: nil))
    private func outing(_ place: String, _ date: String, _ start: String, _ lat: Double, _ lon: Double) -> Outing {
        Outing(id: OutingKey(personID: person.id, date: date, place: place, checklist: "S" + place), person: person, placeName: place, latitude: lat, longitude: lon, regionCode: nil,
               checklists: [OutingChecklist(id: UUID(), submissionID: "S" + place, startTime: start, durationMinutes: 60, distanceKilometers: nil)], species: [])
    }
    private func work(_ name: String, _ time: String?, _ lat: Double? = nil, _ lon: Double? = nil, species: [OutingWork.Species] = [], nonBird: Bool = false) -> OutingWork {
        OutingWork(photoID: UUID(), stem: name, capturedAt: time, latitude: lat, longitude: lon, species: species, isNonBird: nonBird)
    }
    private func shot(_ name: String, _ time: String?, _ lat: Double? = nil, _ lon: Double? = nil) -> OriginalPhoto { OriginalPhoto(path: name + ".NEF", fileSize: 1, modified: 1, capturedAt: time, latitude: lat, longitude: lon) }

    /// A work goes with its original; without one, by what a person said, then by its own time and place.
    func testAWorkGoesWithItsOriginalThenByHandThenByTimeAndPlace() {
        let park = outing("park", "2026-12-20", "08:00", 35, 139), pier = outing("pier", "2026-12-20", "14:00", 35.5, 139.5)
        let works = [work("a", "2026-12-20T08:10:00"), work("b", "2026-12-20T08:20:00"), work("c", "2026-12-20T08:30:00"), work("d", "2026-12-20T20:00:00", 43, 141), work("e", "2026-12-22T09:00:00"), work("f", nil),
                     work("g", "2031-01-01T09:00:00"), work("h", "2026-12-22T09:05:00")]
        let sorter = WorksSorter(outings: [pier, park], links: [works[1].photoID: [pier.id], works[2].photoID: [OutingKey(personID: person.id, date: "2026-12-20", place: "gone")]])
        // a: its original was put into the pier's outing by hand. h: its original is of no outing either, and stands for it. g's
        // original had its clock put right, and still finds it by the time the camera wrote.
        let sorted = sorter.sort(works, originals: [(shot("a", "2026-12-20T08:10:00"), pier.id), (shot("h", "2026-12-22T09:05:00"), nil), (shot("g", "2031-01-01T09:00:00").corrected(to: "2026-12-20T08:15:00"), park.id)])
        XCTAssertEqual(sorted.placed[pier.id]?.map(\.stem), ["a", "b"]); XCTAssertEqual(sorted.placed[park.id]?.map(\.stem), ["c", "g"], "an outing that is gone gives way to the time")
        XCTAssertEqual(sorted.unplaced.map(\.work.stem), ["f", "d", "e"]); XCTAssertEqual(sorted.unplaced.map(\.placement), [.noDate, .undecided([pier.id, park.id]), .noOuting])
        XCTAssertTrue(OutingPlacer.isAway(latitude: 43, longitude: 141, from: [pier, park])); XCTAssertFalse(OutingPlacer.isAway(latitude: 35, longitude: 139, from: [pier, park])); XCTAssertFalse(OutingPlacer.isAway(latitude: nil, longitude: nil, from: [park]))
    }

    /// Both kinds of a day's photos of no outing are one group, by place; a landscape among the works asks for nothing.
    func testFinishedPhotosOfNoOutingJoinTheOriginalsOfTheirDay() {
        let works = [work("w1", "2026-12-22T06:50:00", 35.7, 139.6), work("w2", "2026-12-22T09:00:00", 36.9, 138), work("w3", "2026-12-21T09:00:00", nonBird: true), work("w4", nil)]
        let sorted = OriginalsSorter(outings: []).sort(shot("o1", "2026-12-22T07:00:00", 35.7, 139.6))
        let found = UnplacedPhotos([sorted], works: WorksSorter(outings: []).sort(works, originals: []).unplaced, outings: [], today: "2026-12-24")
        XCTAssertEqual(found.groups.map { $0.works.map(\.stem) + $0.originals.map(\.stem) }, [["w2"], ["w1", "o1"], ["w4"]]); XCTAssertEqual(found.groups.map(\.makesOuting), [true, true, false])
        XCTAssertEqual(found.groups[1].start, "06:50"); XCTAssertEqual(found.groups[1].end, "07:00"); XCTAssertEqual(found.groups[1].latitude, 35.7)
        XCTAssertEqual(found.count, 4); XCTAssertEqual(found.waitingCount, 4, "none of them has a name yet"); XCTAssertEqual(found.count(near: "2026-12-22"), 1, "only originals are missed on an outing's page")
    }

    /// Without originals the species named on finished photos count as photographed; what nobody named waits.
    func testFinishedPhotosAloneShowTheirSpecies() {
        let labels = ["egret", "robin", "kingfisher"].enumerated().map { BirdSpeciesLabel(index: $0.offset, ebirdCode: $0.element, scientificName: "Avis " + $0.element, englishName: $0.element, category: "species") }
        let egret = UUID()
        func listed(_ code: String, _ taxon: UUID? = nil) -> OutingSpecies { OutingSpecies(id: code, taxonID: taxon, taxon: nil, originalName: code, scientificName: "Avis " + code, ebirdCode: code, count: 1, hasUncounted: false) }
        func named(_ code: String, _ id: UUID = UUID()) -> OutingWork.Species { .init(taxonID: id, taxon: TaxonFields(scientificName: "Avis " + code), ebirdCode: code) }
        let works = [work("1", "2026-12-20T08:00:00", species: [named("egret", egret)]), work("2", "2026-12-20T08:01:00", species: [named("robin")]), work("3", "2026-12-20T08:02:00", species: [named("robin"), named("kingfisher")]),
                     work("4", "2026-12-20T08:03:00", species: [named("unknown")]), work("5", "2026-12-20T08:04:00"), work("6", "2026-12-20T08:05:00", nonBird: true)]
        var review = OutingReview.build(species: [listed("egret", egret), listed("robin"), listed("heron")], photos: [], readings: [:], labels: labels, works: works)
        XCTAssertEqual(review.rows(.both).map(\.species?.id), ["robin", "egret"], "most photos first"); XCTAssertEqual(review.rows(.both)[0].loneWorkIDs, [works[1].photoID, works[2].photoID]); XCTAssertTrue(review.rows(.both)[0].hasOnlyWorks)
        XCTAssertEqual(review.rows(.listOnly).map(\.species?.id), ["heron"]); XCTAssertEqual(Set(review.missingFromChecklist.compactMap { $0.decidedTaxon?.scientificName }), ["Avis kingfisher", "Avis unknown"])
        XCTAssertEqual(review.workCount, 6); XCTAssertEqual(review.unnamedWorkIDs, [works[4].photoID]); XCTAssertEqual(review.decidedCount, 5, "one that shows no bird is settled too"); XCTAssertEqual(review.notBirdCount, 1)
        // One original left: its work goes with it, and the others stand by themselves behind it.
        review = OutingReview.build(species: [listed("egret", egret), listed("robin"), listed("heron")], photos: [shot("1", "2026-12-20T08:00:00")], readings: [:], labels: labels, works: works, decisions: [
            OriginalIdentity(shot("1", "2026-12-20T08:00:00"))!: [OriginalDecision(taxonID: egret, taxon: TaxonFields(scientificName: "Avis egret"), ebirdCode: "egret", batchID: UUID(), decidedAt: "")]])
        XCTAssertEqual(review.rows(.both).map(\.species?.id), ["egret", "robin"]); XCTAssertEqual(review.rows(.both)[0].workIDs, [works[0].photoID]); XCTAssertEqual(review.rows(.both)[0].loneWorkIDs, [])
        XCTAssertEqual(review.workCount, 6); XCTAssertEqual(review.loneWorks.count, 5); XCTAssertEqual(review.decidedCount, 5)
    }

    /// One nobody named is looked at like an original, in the same cards: with what the model saw of it, in bursts of its own.
    func testAFinishedPhotoWithoutANameIsJudgedLikeAnOriginal() {
        let labels = ["egret", "robin", "kingfisher"].enumerated().map { BirdSpeciesLabel(index: $0.offset, ebirdCode: $0.element, scientificName: "Avis " + $0.element, englishName: $0.element, category: "species") }
        func listed(_ code: String) -> OutingSpecies { OutingSpecies(id: code, taxonID: nil, taxon: nil, originalName: code, scientificName: "Avis " + code, ebirdCode: code, count: 1, hasUncounted: false) }
        func reading(_ index: Int, _ value: Float) -> BirdPhotoReading {
            BirdPhotoReading(imageSize: CGSize(width: 100, height: 100), areas: [BirdAreaReading(region: CGRect(x: 0, y: 0, width: 50, height: 50),
                evidence: BirdSubjectEvidence(birdConfidence: 0.9, otherAnimal: nil, otherConfidence: 0), scores: [BirdScore(index: index, value: value)])])
        }
        let named = work("w0", "2026-12-20T08:00:00", species: [.init(taxonID: UUID(), taxon: TaxonFields(scientificName: "Avis robin"), ebirdCode: "robin")])
        let works = [named, work("w1", "2026-12-20T08:00:01"), work("w2", "2026-12-20T08:00:02"), work("w3", "2026-12-20T09:00:00"), work("w4", "2026-12-20T10:00:00"), work("o1", "2026-12-20T08:00:02")]
        let photos = Dictionary(uniqueKeysWithValues: works.map { ($0.photoID, OriginalPhoto(work: $0, file: URL(fileURLWithPath: "/works/\($0.stem).jpg"))) }), shots = [shot("o1", "2026-12-20T08:00:02")]
        func id(_ index: Int) -> String { photos[works[index].photoID]!.id }
        XCTAssertEqual(photos[works[1].photoID]?.stem, "w1"); XCTAssertEqual(photos[works[1].photoID]?.workID, works[1].photoID)
        let review = OutingReview.build(species: [listed("egret"), listed("robin")], photos: shots, readings: [shots[0].id: reading(0, 0.9), id(1): reading(1, 0.9), id(2): reading(1, 0.8), id(3): reading(2, 0.95)], labels: labels, works: works, workPhotos: photos)
        let robin = review.rows.first { $0.id == "list:robin" }, egret = review.rows.first { $0.id == "list:egret" }
        XCTAssertEqual(robin?.groups.map { $0.photos.map(\.stem) }, [["w1", "w2"]], "a burst of finished photos, and none of them with the original of that second"); XCTAssertEqual(robin?.openGroups.count, 1)
        XCTAssertEqual(robin?.pictureCount, 3); XCTAssertEqual(robin?.namedCount, 1); XCTAssertEqual(robin?.hasOnlyWorks, false); XCTAssertEqual(robin?.originalGroups, [])
        XCTAssertEqual(egret?.groups.map { $0.photos.map(\.stem) }, [["o1"]]); XCTAssertEqual(egret?.workIDs, [works[5].photoID], "one with its original here follows that")
        XCTAssertEqual(review.rows(.photoOnly).map(\.id), ["photo:kingfisher"]); XCTAssertEqual(review.undecided.map { $0.photos.map(\.stem) }, [["w4"]], "not looked at yet"); XCTAssertEqual(review.pending, 0)
        XCTAssertEqual(review.rows.map(\.id), ["list:egret", "list:robin", "photo:kingfisher"], "what originals show first, whatever the finished photos number")
        XCTAssertEqual(OutingPlacer.bursts([shots[0], photos[works[2].photoID]!]).count, 2)
    }

    /// What the photos show and eBird lacks: a bird named on an original or a finished photo and on no list of that day at
    /// that place, and an outing made from photos. A name eBird knows otherwise (its code) is the same bird.
    func testWhatIsStillToBeEnteredOnEBird() async throws {
        let ids = (0..<4).map { _ in UUID() }, names = ["Anas crecca", "Aythya fuligula", "Larus vegae", "Milvus migrans"]
        func taxon(_ index: Int) -> TaxonFields { TaxonFields(scientificName: names[index]) }
        func listed(_ index: Int, code: String? = nil) -> OutingSpecies { OutingSpecies(id: names[index], taxonID: ids[index], taxon: taxon(index), originalName: names[index], scientificName: names[index], ebirdCode: code, count: 1, hasUncounted: false) }
        func made(_ place: String, _ date: String, list: String?, _ species: [OutingSpecies], photos: PhotoMadeOuting? = nil) -> Outing {
            Outing(id: OutingKey(personID: person.id, date: date, place: place, checklist: list ?? ""), person: person, placeName: place, latitude: nil, longitude: nil, regionCode: nil,
                   checklists: list.map { [OutingChecklist(id: UUID(), submissionID: $0, startTime: "09:00", durationMinutes: 60, distanceKilometers: 1)] } ?? [], species: species, fromPhotos: photos)
        }
        let morning = made("pond", "2026-12-02", list: "S1", [listed(0)]), noon = made("pond", "2026-12-02", list: "S2", [listed(1)]), other = made("hill", "2026-12-02", list: "S3", [])
        let album = PhotoMadeOuting(personID: person.id, date: "2024-03-14", start: "08:52", end: "09:20", name: "pond", latitude: nil, longitude: nil, place: nil, region: nil), old = made("album", "2024-03-14", list: nil, [listed(3)], photos: album)
        let shots = (1...4).map { shot("DSC_\($0)", "2026-12-02T09:0\($0):00") }, past = shot("DSC_9", "2024-03-14T08:52:00")
        func decision(_ index: Int) -> [OriginalDecision] { [OriginalDecision(taxonID: ids[index], taxon: taxon(index), ebirdCode: nil, batchID: UUID(), decidedAt: "")] }
        let decisions = Dictionary(uniqueKeysWithValues: [(OriginalIdentity(shots[0])!, decision(0)), (OriginalIdentity(shots[1])!, decision(1)), (OriginalIdentity(shots[2])!, decision(2))])
        let finished = work("W_1", "2026-12-02T09:30:00", species: [.init(taxonID: ids[3], taxon: taxon(3), ebirdCode: "blakit1")])
        func find(_ dismissed: Set<String> = [], outings: [Outing]? = nil) -> EBirdGaps {
            EBirdGaps.find(outings: outings ?? [old, other, noon, morning], originals: shots.map { ($0, morning.id) } + [(past, old.id)], works: [morning.id: [finished]], decisions: decisions, dismissed: dismissed)
        }
        let found = find()
        XCTAssertEqual(found.incomplete.map(\.outing.id), [morning.id]); XCTAssertEqual(found.incomplete.first?.missing.map(\.taxonID), [ids[2], ids[3]], "the tufted duck is on the other list of the pond")
        XCTAssertEqual(found.incomplete.first?.unnamed, 1); XCTAssertEqual(found.unlisted.map(\.outing.id), [old.id]); XCTAssertEqual(found.unlisted.first?.unnamed, 1); XCTAssertEqual(found.count, 2)
        // Only the days with something to find are read photo by photo.
        func days(_ decided: [String: Set<UUID>], works: [OutingKey: [OutingWork]] = [:]) -> Set<String> { EBirdGaps.days(outings: [old, other, noon, morning], originals: shots.map { ($0, morning.id) } + [(past, old.id)], works: works, decided: decided) }
        XCTAssertEqual(days(["2026-12-02": [ids[0], ids[1]]]), ["2024-03-14"], "all on a list of the day; the one made from photos always"); XCTAssertEqual(days(["2026-12-02": [ids[0], ids[2]]]), ["2024-03-14", "2026-12-02"])
        XCTAssertEqual(days([:], works: [morning.id: [finished]]), ["2024-03-14", "2026-12-02"], "a finished photo's bird is on none")
        // Entered on eBird and imported again, under a name of eBird's own: settled.
        let entered = made("pond", "2026-12-02", list: "S1", [listed(0), listed(2), OutingSpecies(id: "kite", taxonID: nil, taxon: nil, originalName: "Black Kite", scientificName: "Milvus lineatus", ebirdCode: "blakit1", count: 1, hasUncounted: false)])
        XCTAssertEqual(find(outings: [noon, entered]).count, 0)
        // Left alone: one bird of the two, then all; another found later would be asked about.
        let keys = try XCTUnwrap(found.incomplete.first?.keys); XCTAssertEqual(find([keys[0]]).incomplete.first?.missing.map(\.taxonID), [ids[3]])
        let none = find(Set(keys + (found.unlisted.first?.keys ?? []))); XCTAssertEqual(none.count, 0); XCTAssertEqual(none.dismissed, 2)

        let f = try await withLibrary(); defer { f.temp.remove() }
        try await f.store.setDismissedEBirdGaps(Set(keys), personID: person.id); let kept = try await f.store.dismissedEBirdGaps(personID: person.id), others = try await f.store.dismissedEBirdGaps(personID: UUID())
        XCTAssertEqual(kept, Set(keys)); XCTAssertEqual(others, [])
        try await f.store.setDismissedEBirdGaps([], personID: person.id); let cleared = try await f.store.dismissedEBirdGaps(personID: person.id); XCTAssertEqual(cleared, []); try await f.store.close()
    }
    /// A part chosen by hand is what a box of its shape shows; other shapes show it whole where the picture has room.
    func testAChosenPartIsShownInBoxesOfAnyShape() async throws {
        let size = CGSize(width: 3000, height: 2000), chosen = CoverCrop.framed(size, box: 1, zoom: 2, center: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(chosen.cut(size, aspect: 1), CGRect(x: 1000, y: 500, width: 1000, height: 1000)); XCTAssertEqual(chosen.cut(size, aspect: 1.25), CGRect(x: 875, y: 500, width: 1250, height: 1000))
        let strip = chosen.cut(size, aspect: 4); XCTAssertEqual(strip.width, 3000); XCTAssertEqual(strip.height, 750); XCTAssertEqual(strip.midY, 1000)
        // Held inside the picture at its edges and at the least zoom.
        XCTAssertEqual(CoverCrop.framed(size, box: 1, zoom: 4, center: CGPoint(x: 0, y: 1)).cut(size, aspect: 1), CGRect(x: 0, y: 1500, width: 500, height: 500))
        XCTAssertEqual(CoverCrop.framed(size, box: 1, zoom: 0.2, center: CGPoint(x: 0.9, y: 0.5)).rect.width, 2.0 / 3, accuracy: 0.0001)
        XCTAssertTrue(chosen.fits(CGSize(width: 1500, height: 1000))); XCTAssertFalse(chosen.fits(CGSize(width: 1000, height: 1000)), "cropped otherwise since")

        let f = try await withLibrary(); defer { f.temp.remove() }
        let taxon = UUID(), id = UUID(), key = OutingKey(personID: person.id, date: "2026-12-02", place: "pond", checklist: "S1"), other = OutingKey(personID: person.id, date: "2026-12-02", place: "pond", checklist: "S2")
        let work = CoverChoice(picture: .work(id), crop: chosen), shot = CoverChoice(picture: .original("dsc_1|2026-12-02T09:00:00"), crop: nil)
        try await f.store.setSpeciesCoverChoice(work, personID: person.id, taxonID: taxon); try await f.store.setOutingCoverChoice(shot, outing: [other], slot: "banner"); try await f.store.setOutingCoverChoice(work, outing: [key], slot: "gadwal")
        let species = try await f.store.speciesCoverChoices(personIDs: [person.id, UUID()]), alone = try await f.store.outingCoverChoices([key]), both = try await f.store.outingCoverChoices([key, other])
        XCTAssertEqual(species, [person.id: [taxon: work]]); XCTAssertEqual(alone, ["gadwal": work]); XCTAssertEqual(both, ["gadwal": work, "banner": shot], "the lists shown together share theirs")
        // Changed while they are together it is kept under the first alone; taken back, nothing is left.
        try await f.store.setOutingCoverChoice(work, outing: [key, other], slot: "banner"); let second = try await f.store.outingCoverChoices([other]); XCTAssertEqual(second, [:])
        for slot in ["banner", "gadwal"] { try await f.store.setOutingCoverChoice(nil, outing: [key, other], slot: slot) }
        try await f.store.setSpeciesCoverChoice(nil, personID: person.id, taxonID: taxon)
        let left = try await f.store.outingCoverChoices([key, other]), none = try await f.store.speciesCoverChoices(personIDs: [person.id]); XCTAssertEqual(left, [:]); XCTAssertEqual(none, [:]); try await f.store.close()
    }
    private func withLibrary() async throws -> (temp: TemporaryDirectory, store: LibraryStore) { let temp = try TemporaryDirectory(); return (temp, try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))) }

    /// Read from the library with their place and species; an outing or a time given by hand is kept, and taken back.
    func testWhatIsSaidOfAFinishedPhotoIsKeptAndTakenBack() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        func add(_ name: String, _ date: String?, _ color: UInt8) async throws -> UUID {
            let url = f.temp.url.appendingPathComponent("Out/" + name + ".jpg"); try JPEGFixture.write(url, color: color, date: date, subsecond: nil)
            var draft = JPEGImportDraft(source: try JPEGInspector.inspect(url)); draft.photographerID = f.helen
            let before = try await Set(f.store.readyPhotos().map(\.id)); _ = try await f.store.importJPEGs([draft])
            return try await f.store.readyPhotos().first { !before.contains($0.id) }!.id
        }
        let taxon = try await f.store.createTaxon({ var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.status = .accepted; fields.rank = .species; return fields }())
        let first = try await add("A", "2026:12:22 07:10:00", 20), undated = try await add("B", nil, 90)
        _ = try await f.store.identifyPhotos([f.store.photoDetail(id: first).editToken], as: taxon.id, keepingOthers: false)
        var works = try await f.store.outingWorks(personID: f.helen); XCTAssertEqual(works.map(\.photoID), [undated, first]); XCTAssertEqual(works[1].species.map(\.taxonID), [taxon.id]); XCTAssertFalse(works[0].isNamed)
        XCTAssertEqual(works[1].latitude, 35); XCTAssertEqual(works[1].longitude, 139); XCTAssertEqual(works[1].capturedAt, "2026-12-22T07:10:00"); XCTAssertNil(works[0].date)
        let theirs = try await f.store.outingWorks(personID: f.wendy); XCTAssertEqual(theirs, [])

        // An outing made of that day has the species its finished photos were named as.
        let made = PhotoMadeOuting(personID: f.helen, date: "2026-12-22", start: "07:10", end: "07:10", name: "川辺公園", latitude: 35, longitude: 139, place: nil), other = PhotoMadeOuting(personID: f.helen, date: "2026-12-25", start: "09:00", end: "09:30", name: "", latitude: nil, longitude: nil, place: nil)
        try await f.store.savePhotoOutings([made, other])
        var outings = try await f.store.outings(personID: f.helen); XCTAssertEqual(outings.map { "\($0.date) \($0.speciesCount)" }, ["2026-12-25 0", "2026-12-22 1"])
        let undo = try await f.store.setWorkOuting([first], outings[0].id); XCTAssertEqual(undo.count, 1)
        var links = try await f.store.photoOutingLinks(); XCTAssertEqual(links, [first: [outings[0].id]])
        outings = try await f.store.outings(personID: f.helen); XCTAssertEqual(outings.map { "\($0.date) \($0.speciesCount)" }, ["2026-12-25 1", "2026-12-22 0"], "its species went with it")
        try await f.store.undoWorkPlaces(undo); links = try await f.store.photoOutingLinks(); XCTAssertEqual(links, [:])

        let timed = try await f.store.setWorkTimes([(id: undated, time: "2026-12-22T07:12:00")])
        works = try await f.store.outingWorks(personID: f.helen, date: "2026-12-22"); XCTAssertEqual(works.map(\.photoID), [first, undated])
        do { _ = try await f.store.setWorkTimes([(id: undated, time: "2026-13-40T07:12:00")]); XCTFail("no such day") } catch {}
        try await f.store.undoWorkPlaces(timed); let fields = try await f.store.photoDetail(id: undated).photo.fields; XCTAssertNil(fields.correctedCaptureLocal)
        try await f.store.close()
    }
}
