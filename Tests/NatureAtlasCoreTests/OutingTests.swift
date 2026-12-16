import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NatureAtlasCore

final class OutingTests: XCTestCase, @unchecked Sendable {
    private static func row(_ name: String, id: String, date: String = "2026-11-19", place: String = "L1", lat: String = "35.64", lon: String = "139.76", count: String = "3", time: String = "01:00 PM") -> [String: String] {
        var row = CSVFixture.row(name: name, id: id)
        row["Date"] = date; row["Location ID"] = place; row["Location"] = "[TEST] " + place; row["Latitude"] = lat; row["Longitude"] = lon; row["Count"] = count; row["Time"] = time
        return row
    }

    /// One outing is one eBird checklist of one person: a morning and an afternoon list at one place are two outings.
    func testOutingIsOneEBirdChecklist() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([
            Self.row("Alcedo atthis", id: "S1"), Self.row("Ardea cinerea", id: "S1", count: "X"), Self.row("Alcedo atthis", id: "S2", count: "2", time: "03:00 PM"),
            Self.row("Alcedo atthis", id: "S3", place: "L2", lat: "35.641"), Self.row("Alcedo atthis", id: "S4", date: "2026-11-18"), Self.row("Corvus corone", id: "S1", count: "0")]))))
        let outings = try await f.store.outings()
        XCTAssertEqual(outings.count, 4, "one per checklist"); XCTAssertEqual(outings.last?.date, "2026-11-18")
        XCTAssertEqual(Set(outings.map(\.id.checklist)), ["S1", "S2", "S3", "S4"])
        let morning = try XCTUnwrap(outings.first { $0.id.checklist == "S1" }), afternoon = try XCTUnwrap(outings.first { $0.id.checklist == "S2" })
        XCTAssertEqual(morning.id.place, afternoon.id.place, "the same eBird place, two outings")
        XCTAssertEqual(morning.checklists.map(\.submissionID), ["S1"])
        XCTAssertEqual(morning.species.map(\.scientificName), ["Alcedo atthis", "Ardea cinerea"], "a zero count is not a sighting")
        XCTAssertEqual(morning.species.map(\.countText), ["3", "X"])
        XCTAssertEqual(afternoon.species.map(\.countText), ["2"])
        let person = try await f.store.outings(personID: morning.id.personID); XCTAssertEqual(person.count, 4)
        let none = try await f.store.outings(personID: UUID()); XCTAssertTrue(none.isEmpty)
        try await f.store.close()
    }

    /// A library imported before the limits may already hold such values. It must still open: the sum stops at
    /// Int64.max and a duration counts as at most a day.
    func testOutOfRangeValuesAlreadyInALibraryDoNotTrap() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([
            Self.row("Alcedo atthis", id: "S1", count: "1", time: "08:00 AM"), Self.row("Alcedo atthis", id: "S2", count: "1", time: "09:00 AM")]))))
        let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite")); defer { try? db.close() }
        try db.execute("UPDATE observations SET count_value=?", [.integer(.max)])
        try db.execute("UPDATE checklists SET duration_minutes=?", [.real(1e30)])
        let outings = try await f.store.outings().sorted { $0.id.checklist < $1.id.checklist }
        XCTAssertEqual(outings.map { $0.species.map(\.count) }, [[Int64.max], [Int64.max]])
        XCTAssertEqual(outings.map(\.timeWindows), [[480...1920], [540...1980]])
        try await f.store.close()
    }

    /// NA-06: "份完整清单" counts complete checklists. Each outing is one checklist now, complete or not.
    func testEachChecklistIsCompleteOrNotOnItsOwn() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var morning = Self.row("Alcedo atthis", id: "S1", time: "08:00 AM"), afternoon = Self.row("Ardea cinerea", id: "S2", time: "03:00 PM")
        var partial = Self.row("Corvus corone", id: "S3", time: "05:00 PM"), elsewhere = Self.row("Alcedo atthis", id: "S4", place: "L2", lat: "35.7")
        morning["All Obs Reported"] = "1"; afternoon["All Obs Reported"] = "1"; partial["All Obs Reported"] = "0"; elsewhere["All Obs Reported"] = "0"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([morning, afternoon, partial, elsewhere]))))
        let outings = try await f.store.outings()
        XCTAssertEqual(outings.count, 4)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: outings.map { ($0.id.checklist, $0.isComplete) }), ["S1": true, "S2": true, "S3": false, "S4": false])
        XCTAssertEqual(outings.reduce(0) { $0 + $1.completeChecklistCount }, 2)
        XCTAssertTrue(outings.allSatisfy { $0.checklists.count == 1 })
        try await f.store.close()
    }

    func testAnObservationLeadsToTheOutingItBelongsTo() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([
            Self.row("Alcedo atthis", id: "S1"), Self.row("Ardea cinerea", id: "S3", place: "L2", lat: "35.641"), Self.row("Alcedo atthis", id: "S4", date: "2026-11-18")]))))
        let outings = try await f.store.outings(), entries = try await f.store.observationJournal().entries
        XCTAssertEqual(entries.count, 3)
        for entry in entries {
            let keys = try await f.store.outingKeys(observationID: entry.id)
            XCTAssertEqual(keys.count, 1)
            let outing = try XCTUnwrap(outings.first { $0.id == keys[0] }, "every observation's key is an outing's key")
            XCTAssertEqual(outing.date, entry.observation.fields.observedOn)
            XCTAssertTrue(outing.species.contains { $0.scientificName == entry.observation.fields.originalScientificName })
        }
        let missing = try await f.store.outingKeys(observationID: UUID()); XCTAssertTrue(missing.isEmpty)
        try await f.store.close()
    }

    func testPeopleKeepTheirOwnOutings() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let other = try await f.store.snapshot().people.first { $0.id != f.helen }!
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([Self.row("Alcedo atthis", id: "S1"), Self.row("Corvus corone", id: "S9", place: "FAR", lat: "43.0", lon: "141.3")]))))
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: other.id, source: .ebird, username: "other"))
        let file = try ObservationCSVImporter.parse(CSVFixture.data([Self.row("Ardea cinerea", id: "S5", place: "L9", lat: "35.645")]))
        let plan = try await f.store.previewObservationImport(file, accountID: account.id, observerIDs: [other.id], policy: .keepExisting)
        _ = try await f.store.importObservations(plan)
        let outings = try await f.store.outings()
        XCTAssertEqual(outings.count, 3)
        let hers = try XCTUnwrap(outings.first { $0.id.personID == other.id })
        let near = try XCTUnwrap(outings.first { $0.id.personID != other.id && $0.placeName.contains("L1") }), far = try XCTUnwrap(outings.first { $0.placeName.contains("FAR") })
        XCTAssertNotEqual(hers.id, near.id); XCTAssertNotEqual(near.id, far.id)
        XCTAssertEqual(near.species.map(\.scientificName), ["Alcedo atthis"]); XCTAssertEqual(hers.species.map(\.scientificName), ["Ardea cinerea"])
        try await f.store.close()
    }

    private func outing(_ place: String, lat: Double?, lon: Double?, start: String? = nil, minutes: Double = 60, date: String = "2026-11-19", checklist: String? = nil, complete: Bool = false) -> Outing {
        let stamp = RecordMetadata(createdAt: .distantPast, updatedAt: .distantPast, revision: 1, originDeviceID: UUID(), deletedAt: nil)
        let person = Person(id: UUID(uuidString: "10000000-0000-4000-8000-000000000001")!, displayName: "TEST", photographerCode: "T", isActive: true, metadata: stamp)
        let submission = checklist ?? "S" + place
        return Outing(id: OutingKey(personID: person.id, date: date, place: place, checklist: submission), person: person, placeName: place, latitude: lat, longitude: lon, regionCode: nil,
                      checklists: [OutingChecklist(id: UUID(), submissionID: submission, startTime: start, durationMinutes: minutes, distanceKilometers: nil, isComplete: complete)], species: [])
    }

    /// The home page's card follows the latest complete checklist, not the outing last opened on the outings page; an
    /// incomplete one (a species or two noted in passing) is passed over, and with no complete one the latest is used.
    func testTheLatestCompleteChecklistPassesOverIncompleteOnes() {
        // Newest first, as the outings are read.
        let list = [outing("A", lat: nil, lon: nil, date: "2026-11-07"), outing("B", lat: nil, lon: nil, date: "2026-11-02", complete: true),
                    outing("C", lat: nil, lon: nil, date: "2026-10-29", complete: true)]
        XCTAssertEqual(Outing.latestComplete(list)?.date, "2026-11-02")
        XCTAssertEqual(Outing.latestComplete([outing("A", lat: nil, lon: nil, date: "2026-11-07"), outing("C", lat: nil, lon: nil, date: "2026-10-29")])?.date, "2026-11-07")
        XCTAssertNil(Outing.latestComplete([]))
    }
    private func photo(_ time: String?, lat: Double? = nil, lon: Double? = nil, name: String = "A/DSC_1.NEF", sub: String? = nil) -> OriginalPhoto {
        OriginalPhoto(path: name, fileSize: 1, modified: 1, capturedAt: time, subsecond: sub, latitude: lat, longitude: lon)
    }

    func testOriginalIsPlacedByDateThenTimeThenDistanceAndDoubtIsReturned() {
        let park = outing("park", lat: 35.64, lon: 139.76, start: "13:00:00", minutes: 120), pond = outing("pond", lat: 35.645, lon: 139.77, start: "08:00:00", minutes: 30)
        let far = outing("far", lat: 43, lon: 141)
        XCTAssertEqual(OutingPlacer.place(photo(nil), in: [park]), .noDate)
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-20T13:30:00"), in: [park]), .noOuting)
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T20:00:00"), in: [park]), .placed(park.id), "the day alone is enough when there is only one outing")
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T13:30:00", lat: 34, lon: 135), in: [park]), .undecided([park.id]), "GPS that contradicts the only outing is a doubt")
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T13:30:00"), in: [park, pond]), .placed(park.id))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T08:10:00", lat: 35.6449, lon: 139.7699), in: [park, pond]), .placed(pond.id))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T18:00:00", lat: 35.6401, lon: 139.7601), in: [park, pond]), .placed(park.id))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T18:00:00"), in: [park, pond]), .undecided([park.id, pond.id]))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T18:00:00", lat: 35.6425, lon: 139.765), in: [park, pond]), .undecided([park.id, pond.id]))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T18:00:00", lat: 43.001, lon: 141), in: [park, pond, far]), .placed(far.id))
    }

    /// Two checklists at one place on one day: a shot goes to the checklist it falls in, or the one nearer in time,
    /// also between and after them; back-to-back lists no longer leave a doubt where their margins overlap.
    func testShotsBetweenTwoChecklistsAtOnePlaceGoToTheNearerInTime() {
        let first = outing("park", lat: 35.64, lon: 139.76, start: "08:00:00", minutes: 120, checklist: "S1")
        let second = outing("park", lat: 35.64, lon: 139.76, start: "10:05:00", minutes: 115, checklist: "S2")
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T09:00:00"), in: [first, second]), .placed(first.id))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T10:02:00"), in: [first, second]), .placed(first.id), "2 minutes after the first, 3 before the second")
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T10:30:00"), in: [first, second]), .placed(second.id))
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T13:30:00"), in: [first, second]), .placed(second.id), "after both, an hour and a half on: still the nearer")
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T06:00:00"), in: [first, second]), .placed(first.id))
        let untimedA = outing("pond", lat: 35.64, lon: 139.76, checklist: "S8"), untimedB = outing("pond", lat: 35.64, lon: 139.76, checklist: "S9")
        XCTAssertEqual(OutingPlacer.place(photo("2026-11-19T09:00:00"), in: [untimedA, untimedB]), .undecided([untimedA.id, untimedB.id]), "no start times: a doubt")
    }

    /// Finished JPEGs go through the same rule, from their shooting time and GPS. Same day, 08:00 at one place and
    /// 16:00 at another: a photo at 08:20 is the morning's, not whichever outing is listed first.
    func testAnyShotIsPlacedByTheSameRuleFromItsTimeAndPosition() {
        let morning = outing("morning", lat: 35.64, lon: 139.76, start: "08:00:00", minutes: 60)
        let afternoon = outing("afternoon", lat: 35.645, lon: 139.77, start: "16:00:00", minutes: 60)
        func place(_ time: String?, lat: Double? = nil, lon: Double? = nil) -> OriginalPlacement {
            OutingPlacer.place(date: time.map { String($0.prefix(10)) }, seconds: OutingPlacer.seconds(time), latitude: lat, longitude: lon, in: [afternoon, morning])
        }
        XCTAssertEqual(place("2026-11-19T08:20:00"), .placed(morning.id))
        XCTAssertEqual(place("2026-11-19T16:10:00+09:00"), .placed(afternoon.id), "a time with its offset reads the same")
        XCTAssertEqual(place("2026-11-19T12:00:00"), .undecided([afternoon.id, morning.id]), "between the two, with no position: a doubt")
        XCTAssertEqual(place("2026-11-19T12:00:00", lat: 35.6449, lon: 139.7699), .placed(afternoon.id), "a clearly nearest place decides")
        XCTAssertEqual(place(nil), .noDate)
        XCTAssertEqual(OutingPlacer.seconds("2026-11-19T08:20:30.250", subsecond: "5"), 8 * 3600 + 20 * 60 + 30.5)
        XCTAssertNil(OutingPlacer.seconds("2026-11-19"))
    }

    func testBurstsFollowTheCameraClock() {
        let shots = [photo("2026-11-19T13:00:00", name: "A/1.NEF", sub: "10"), photo("2026-11-19T13:00:01", name: "A/2.NEF", sub: "90"), photo("2026-11-19T13:00:04", name: "A/3.NEF", sub: "00"),
                     photo("2026-11-20T13:00:04", name: "A/4.NEF"), photo(nil, name: "A/5.NEF")]
        XCTAssertEqual(OutingPlacer.bursts(shots).map(\.count), [2, 1, 1, 1])
    }

    private let labels = ["egret", "reefegret", "kingfisher", "robin"].enumerated().map { BirdSpeciesLabel(index: $0.offset, ebirdCode: $0.element, scientificName: "Avis " + $0.element, englishName: $0.element, category: "species") }
    private func species(_ code: String) -> OutingSpecies {
        OutingSpecies(id: code, taxonID: nil, taxon: nil, originalName: code, scientificName: "Avis " + code, ebirdCode: code, count: 1, hasUncounted: false)
    }
    private func reading(_ values: [(Int, Float)], bird: Double = 0.9, other: (String, Double)? = nil) -> BirdPhotoReading {
        BirdPhotoReading(imageSize: CGSize(width: 100, height: 100), areas: [BirdAreaReading(region: CGRect(x: 0, y: 0, width: 50, height: 50),
            evidence: BirdSubjectEvidence(birdConfidence: bird, otherAnimal: other?.0, otherConfidence: other?.1 ?? 0), scores: values.map { BirdScore(index: $0.0, value: $0.1) })])
    }

    func testReviewSeparatesAgreementMissingRecordsUnphotographedAndOtherAnimals() {
        let photos = (0..<6).map { photo("2026-11-19T13:0\($0):00", name: "A/\($0).NEF") }
        let review = OutingReview.build(species: [species("egret"), species("robin")], photos: photos, readings: [
            photos[0].id: reading([(1, 0.6), (0, 0.3)]), // backlit: the recorded species explains it
            photos[1].id: reading([(2, 0.99)]), // confident and not on the list
            photos[2].id: reading([(2, 0.6)]), // unrecorded needs more than this
            photos[3].id: reading([(3, 0.97)], bird: 0, other: ("reptile", 0.7)), // a snake scored as a robin
            photos[4].id: reading([(2, 0.95)], bird: 0), // confident, but nothing says it is a bird
        ], labels: labels, works: [OutingWork(photoID: UUID(uuidString: "20000000-0000-4000-8000-000000000001")!, stem: "0", capturedAt: "2026-11-19T13:00:00"), OutingWork(photoID: UUID(), stem: "0", capturedAt: "2026-11-19T13:00:59")])
        XCTAssertEqual(review.rows(.both).map(\.label?.ebirdCode), ["egret"]); XCTAssertEqual(review.rows(.both)[0].workIDs.count, 1)
        XCTAssertEqual(review.rows(.photoOnly).map(\.label?.ebirdCode), ["kingfisher"]); XCTAssertEqual(review.rows(.photoOnly)[0].photoCount, 1)
        XCTAssertEqual(review.rows(.listOnly).map(\.species?.id), ["robin"])
        XCTAssertEqual(review.notBirds.map(\.id), ["A/3.NEF"]); XCTAssertEqual(review.undecided.map(\.id), ["A/2.NEF", "A/4.NEF", "A/5.NEF"]); XCTAssertEqual(review.pending, 1); XCTAssertEqual(review.workIDs.count, 1)
    }

    /// The outing counts every export of its originals, renamed ones too, each under the species of its own frame.
    func testAnOutingCountsRenamedAndRepeatedExportsOfItsOriginals() {
        func shot(_ name: String, _ part: String) -> OriginalPhoto { OriginalPhoto(path: "A/" + name + ".NEF", fileSize: 1, modified: 1, capturedAt: "2026-11-19T13:00:00", subsecond: part) }
        func work(_ name: String, _ part: String?) -> OutingWork { OutingWork(photoID: UUID(), stem: name, capturedAt: "2026-11-19T13:00:00", subsecond: part) }
        let one = shot("DSC_1001", "10"), two = shot("DSC_1002", "60")
        let works = [work("DSC_1001", "10"), work("DSC_1001-2", "10"), work("20261119_DSC_1002", "60"), work("DSC_1002-Enhanced-NR", "10"), work("DSC_1001-3", nil), work("翠鸟", "10")]
        let review = OutingReview.build(species: [species("egret"), species("robin")], photos: [one, two], readings: [:], labels: labels, works: works, decisions: [
            OriginalIdentity(one)!: [OriginalDecision(taxonID: UUID(), taxon: TaxonFields(scientificName: "Avis egret"), ebirdCode: "egret", batchID: UUID(), decidedAt: "")],
            OriginalIdentity(two)!: [OriginalDecision(taxonID: UUID(), taxon: TaxonFields(scientificName: "Avis robin"), ebirdCode: "robin", batchID: UUID(), decidedAt: "")]])
        XCTAssertEqual(review.workIDs, Set(works.prefix(3).map(\.photoID)))
        XCTAssertEqual(review.rows.first { $0.species?.id == "egret" }?.workIDs, works.prefix(2).map(\.photoID)); XCTAssertEqual(review.rows.first { $0.species?.id == "robin" }?.workIDs, [works[2].photoID])
    }

    func testThePlaceShownIsThePlaceTheSpeciesWasJudgedBy() {
        let shot = photo("2026-11-19T13:00:00", name: "A/1.NEF"), reeds = CGRect(x: 0, y: 0, width: 50, height: 50), bird = CGRect(x: 50, y: 50, width: 50, height: 50)
        func area(_ region: CGRect, _ index: Int, _ value: Float) -> BirdAreaReading { BirdAreaReading(region: region, evidence: BirdSubjectEvidence(birdConfidence: 0.5), scores: [BirdScore(index: index, value: value)]) }
        let reading = BirdPhotoReading(imageSize: CGSize(width: 100, height: 100), areas: [area(reeds, 2, 0.7), area(bird, 0, 0.5)])
        XCTAssertEqual(reading.resolve(labels: labels)?.region, reeds)
        let review = OutingReview.build(species: [species("egret")], photos: [shot], readings: [shot.id: reading], labels: labels)
        XCTAssertEqual(review.identifications[shot.id]?.region, bird); XCTAssertEqual(review.rows(.both).first?.groups.first?.coverRegion, bird)
    }

    func testWhereAPersonPointsDecidesTheBurst() throws {
        let shots = (0..<3).map { photo("2026-11-19T13:00:0\($0)", name: "A/\($0).NEF") }
        func reading(_ index: Int, _ value: Float, bird: Double, pointed: Bool? = nil) -> BirdPhotoReading {
            BirdPhotoReading(imageSize: CGSize(width: 100, height: 100), areas: [BirdAreaReading(region: CGRect(x: 0, y: 0, width: 50, height: 50),
                evidence: BirdSubjectEvidence(birdConfidence: bird, otherAnimal: bird == 0 ? "reptile" : nil, otherConfidence: bird == 0 ? 0.6 : 0), scores: [BirdScore(index: index, value: value)])], pointed: pointed)
        }
        // Two searches found reeds that look like a reptile; the person pointed at a kingfisher in the third frame.
        var readings = [shots[0].id: reading(3, 0.9, bird: 0), shots[1].id: reading(3, 0.9, bird: 0), shots[2].id: reading(2, 0.6, bird: 0, pointed: true)]
        var review = OutingReview.build(species: [species("kingfisher")], photos: shots, readings: readings, labels: labels)
        XCTAssertTrue(review.notBirds.isEmpty); XCTAssertEqual(review.rows(.both).first?.groups.first?.suggestion?.label.ebirdCode, "kingfisher")
        XCTAssertEqual(review.rows(.both).first?.groups.first?.cover.id, shots[2].id); XCTAssertEqual(review.rows(.both).first?.photoCount, 3)
        readings[shots[2].id] = reading(3, 0.9, bird: 0)
        review = OutingReview.build(species: [species("kingfisher")], photos: shots, readings: readings, labels: labels)
        XCTAssertEqual(review.notBirds.first?.photos.count, 3, "without a pointed reading the old rule stands")
    }

    func testPointedAreasStayInsideTheViewAndStartAtTheMiddleSubject() throws {
        let view = CGRect(x: 1000, y: 800, width: 900, height: 600)
        let areas = BirdIdentifier.pointedAreas(view: view, subjects: [CGRect(x: 1020, y: 820, width: 40, height: 40), CGRect(x: 1400, y: 1050, width: 120, height: 80)])
        XCTAssertTrue(areas.allSatisfy { view.contains($0) }); XCTAssertTrue(areas[0].contains(CGRect(x: 1400, y: 1050, width: 120, height: 80)))
        XCTAssertEqual(areas.last, view); XCTAssertEqual(BirdIdentifier.pointedAreas(view: view, subjects: []).count, 2)
        // Readings saved before people could point still load.
        let old = Data(#"{"imageSize":[10,10],"areas":[]}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(BirdPhotoReading.self, from: old).isPointed)
    }

    func testCompleteChecklistsComeFromAllObsReported() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var full = CSVFixture.row(name: "Alcedo atthis"); full["Submission ID"] = "S9001"; full["All Obs Reported"] = "1"
        var partial = CSVFixture.row(name: "Ardea cinerea"); partial["Submission ID"] = "S9002"; partial["All Obs Reported"] = "0"; partial["Location ID"] = "L2"; partial["Location"] = "Other"
        _ = try await f.store.importObservations(f.plan(try ObservationCSVImporter.parse(CSVFixture.data([full, partial]))))
        let outings = try await f.store.outings()
        XCTAssertEqual(outings.filter(\.isComplete).flatMap(\.checklists).map(\.submissionID), ["S9001"])
    }

    func testRecordedSpeciesNeverReplacesAConfidentDifferentOneInABurst() {
        let photos = (0..<2).map { photo("2026-11-19T13:00:0\($0)", name: "A/\($0).NEF") }
        let review = OutingReview.build(species: [species("egret")], photos: photos, readings: [photos[0].id: reading([(2, 0.995), (0, 0.001)]), photos[1].id: reading([(2, 0.99), (0, 0.002)])], labels: labels)
        XCTAssertEqual(review.rows(.photoOnly).map(\.photoCount), [2]); XCTAssertEqual(review.rows(.listOnly).count, 1)
    }

    func testRegionListPrefersLocalKeepsNationalAndDropsImpossibleSpecies() throws {
        let region = BirdRegion(code: "JP-12", local: ["egret", "robin"], national: ["egret", "robin", "kingfisher"])
        // The impossible species scores highest, the local one explains the picture.
        var ranked = try BirdCandidateRanker.rank(probabilities: [0.2, 0.7, 0.1, 0], labels: labels, region: region)
        XCTAssertEqual(ranked.map(\.label.ebirdCode), ["egret", "kingfisher", "robin"]); XCTAssertEqual(ranked[0].score, 0.2, accuracy: 0.0001)
        ranked = try BirdCandidateRanker.rank(probabilities: [0.005, 0, 0.99, 0.005], labels: labels, region: region)
        XCTAssertEqual(ranked[0].label.ebirdCode, "kingfisher", "a clear rarity is not hidden"); XCTAssertEqual(ranked[0].regionWeight, BirdRegion.nationalWeight)
        ranked = try BirdCandidateRanker.rank(probabilities: [0.3, 0, 0.7, 0], labels: labels, region: region, outing: ["kingfisher"])
        XCTAssertEqual(ranked[0].label.ebirdCode, "kingfisher", "what was recorded that day is never held back by the list")
        // reefegret is a class the newer taxonomy no longer lists as a species.
        ranked = try BirdCandidateRanker.rank(probabilities: [0.2, 0.7, 0.1, 0], labels: labels, region: region.including(labels: labels, currentSpecies: ["egret", "robin", "kingfisher"]))
        XCTAssertEqual(ranked[0].label.ebirdCode, "reefegret")
        XCTAssertEqual(region.including(labels: labels, currentSpecies: []), region)
    }

    private actor FakeTransport: EBirdRegionTransport {
        var calls: [(String, String)] = []
        var answers: [String: (Int, String)]
        init(_ answers: [String: (Int, String)]) { self.answers = answers }
        func set(_ code: String, _ value: (Int, String)) { answers[code] = value }
        func get(_ url: URL, key: String) async throws -> (status: Int, data: Data) {
            calls.append((url.absoluteString, key)); let answer = answers[url.lastPathComponent] ?? (404, "")
            return (answer.0, Data(answer.1.utf8))
        }
    }

    func testRegionListsAreCachedRefreshedMonthlyAndSurviveFailures() async throws {
        let directory = TestFolder.url.appendingPathComponent("Regions-" + UUID().uuidString); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = FakeTransport(["JP-12": (200, #"["litegr","comkin1"]"#), "JP": (200, #"["litegr","comkin1","steeag"]"#), "SG": (200, #"["olbsun4"]"#), "XX": (403, "")])
        final class Clock: @unchecked Sendable { var date = Date(timeIntervalSince1970: 1_000_000) }
        let clock = Clock(), store = EBirdRegionStore(directory: directory, transport: transport, now: { clock.date })
        var missing = await store.cached("JP-12"); XCTAssertNil(missing)
        let first = try await store.region("JP-12", key: " secret ")
        XCTAssertEqual(first.local, ["litegr", "comkin1"]); XCTAssertEqual(first.national.count, 3)
        _ = try await store.region("jp-12", key: "secret")
        var fresh = await store.isFresh("JP-12"); XCTAssertTrue(fresh); fresh = await store.isFresh("TH-83"); XCTAssertFalse(fresh)
        var calls = await transport.calls
        XCTAssertEqual(Set(calls.map(\.0)), ["https://api.ebird.org/v2/product/spplist/JP-12", "https://api.ebird.org/v2/product/spplist/JP"]); XCTAssertEqual(calls.count, 2); XCTAssertTrue(calls.allSatisfy { $0.1 == "secret" })
        let singapore = try await store.region("SG-", key: "secret"); XCTAssertEqual(singapore.code, "SG"); XCTAssertEqual(singapore.local, singapore.national)
        // 设置 lists what is kept: each code once, in order, with its species count and when it was fetched.
        let saved = await store.saved()
        XCTAssertEqual(saved.map(\.code), ["JP", "JP-12", "SG"]); XCTAssertEqual(saved.map(\.speciesCount), [3, 2, 1])
        XCTAssertTrue(saved.allSatisfy { $0.fetchedAt == clock.date })
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) { XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("secret")) }
        // A month later the list is asked for again; a failure keeps the older one.
        clock.date += EBirdRegionStore.lifetime + 1; fresh = await store.isFresh("JP-12"); XCTAssertFalse(fresh)
        await transport.set("JP-12", (500, "")); await transport.set("JP", (200, #"["litegr"]"#))
        let later = try await EBirdRegionStore(directory: directory, transport: transport, now: { clock.date }).region("JP-12", key: "secret")
        XCTAssertEqual(later.local, ["litegr", "comkin1"]); XCTAssertEqual(later.national, ["litegr"])
        let offline = try await store.region("JP-12", key: nil); XCTAssertEqual(offline.local.count, 2)
        missing = await store.cached("TH-83"); XCTAssertNil(missing)
        calls = await transport.calls; let before = calls.count
        for (code, expected) in [("TH-83", EBirdRegionError.noKey)] { do { _ = try await store.region(code, key: nil); XCTFail() } catch { XCTAssertEqual(error as? EBirdRegionError, expected) } }
        do { _ = try await store.region("XX", key: "bad"); XCTFail() } catch { XCTAssertEqual(error as? EBirdRegionError, .rejectedKey) }
        do { _ = try await store.region("TH-83", key: "k"); XCTFail() } catch { if case .unknownRegion = error as? EBirdRegionError {} else { XCTFail() } }
        for text in ["", "Chiba", "JP-12/../x", "35.6,139.7", "J"] { do { _ = try await store.region(text, key: "k"); XCTFail(text) } catch { if case .unknownRegion = error as? EBirdRegionError {} else { XCTFail() } } }
        await transport.set("JP", (200, #"{"error":"x"}"#)); do { try await store.verify(key: "k"); XCTFail() } catch { XCTAssertEqual(error as? EBirdRegionError, .invalidResponse) }
        calls = await transport.calls; XCTAssertLessThanOrEqual(calls.count - before, 4, "malformed places are never sent")
        do { _ = try await URLSessionEBirdTransport().get(URL(string: "https://example.com/v2/product/spplist/JP")!, key: "secret"); XCTFail() } catch { XCTAssertEqual(error as? EBirdRegionError, .invalidResponse) }
    }

    func testCommonNamesAreFetchedWholeWithoutAKeyAndKeptOnFailure() async throws {
        let directory = TestFolder.url.appendingPathComponent("Names-" + UUID().uuidString); defer { try? FileManager.default.removeItem(at: directory) }
        let transport = FakeTransport(["ebird": (200, "SCIENTIFIC_NAME,COMMON_NAME,SPECIES_CODE,CATEGORY\nMareca strepera,赤膀鸭,gadwal,species\nBad,,empty,species\n")])
        final class Clock: @unchecked Sendable { var date = Date(timeIntervalSince1970: 1_000_000) }
        let clock = Clock(), store = EBirdCommonNames(directory: directory, transport: transport, now: { clock.date })
        var names = await store.cached(.chinese); XCTAssertTrue(names.isEmpty)
        names = try await store.names(.chinese); XCTAssertEqual(names, ["gadwal": "赤膀鸭"])
        _ = try await store.names(.chinese)
        var calls = await transport.calls
        XCTAssertEqual(calls.map(\.0), ["https://api.ebird.org/v2/ref/taxonomy/ebird?fmt=csv&cat=species&locale=zh_SIM"], "the whole list, never single species"); XCTAssertEqual(calls[0].1, "")
        let sequence = EBirdCommonNames.parseTaxonomy(Data("SCIENTIFIC_NAME,COMMON_NAME,SPECIES_CODE,CATEGORY,TAXON_ORDER,ORDER,FAMILY_COM_NAME,FAMILY_SCI_NAME\nMareca strepera,赤膀鸭,gadwal,species,500,Anseriformes,\"Ducks, Geese, and Waterfowl\",Anatidae\n".utf8))
        XCTAssertEqual(sequence["gadwal"], EBirdTaxonomyEntry(sequence: 500, orderScientific: "Anseriformes", familyScientific: "Anatidae", familyName: "Ducks, Geese, and Waterfowl", scientific: "Mareca strepera"))
        clock.date += EBirdRegionStore.lifetime + 1; await transport.set("ebird", (503, ""))
        let reopened = EBirdCommonNames(directory: directory, transport: transport, now: { clock.date })
        names = try await reopened.names(.chinese); XCTAssertEqual(names["gadwal"], "赤膀鸭")
        do { _ = try await reopened.names(.japanese); XCTFail() } catch { XCTAssertEqual(error as? EBirdRegionError, .unavailable(503)) }
        await transport.set("ebird", (200, "<html>")); do { _ = try await reopened.names(.japanese); XCTFail() } catch { }
        calls = await transport.calls; XCTAssertTrue(calls.allSatisfy { $0.1.isEmpty })
    }

    /// A species filled in by name after an import has no code in its mapping. The newest local eBird reference gives it
    /// one, so a genus the new version moved (the model still says Emberiza personata) meets the model's class by code.
    func testASpeciesMatchedByNameTakesItsCodeFromTheNewestLocalReference() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([Self.row("Schoeniclus personatus", id: "S1")]))))
        let taxon = try await f.store.createTaxon(TaxonFields(scientificName: "Schoeniclus personatus"))
        let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite")); defer { try? db.close() }
        try db.execute("UPDATE observations SET taxon_id=?", [.text(taxon.id.uuidString)])
        func install(_ version: String, _ rows: String) throws {
            let folder = f.root.appendingPathComponent("ImportLogs/TaxonomyReferences/ebird-" + version + "-test", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = Data((TaxonomyMatchingTests.header + rows).utf8)
            try data.write(to: folder.appendingPathComponent("reference.csv"))
            try JSONEncoder().encode(TaxonomyReferenceManifest(version: version, sha256: ImportCanonical.hash(data), sourceURL: URL(string: "https://example.invalid/TEST-taxonomy.csv")!,
                citation: "Explicit synthetic test fixture")).write(to: folder.appendingPathComponent("manifest.json"))
        }
        try install("2025", "1,species,bkfbun2,avibase-test-mask,Masked Bunting,Emberiza personata,Passeriformes,Emberizidae,Buntings,\n")
        try install("2026", "1,species,bkfbun2,avibase-test-mask,Masked Bunting,Schoeniclus personatus,Passeriformes,Emberizidae,Buntings,\n" +
                            "2,slash,blfbun1,avibase-test-slash,Black-faced/Masked Bunting,Schoeniclus spodocephalus/personatus,Passeriformes,Emberizidae,Buntings,\n")
        let outings = try await f.store.outings()
        XCTAssertEqual(outings.first?.species.map(\.ebirdCode), ["bkfbun2"])
        try await f.store.close()
    }

    func testOutingKnowsOnlyItsProvince() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var a = Self.row("Alcedo atthis", id: "S1"), b = Self.row("Alcedo atthis", id: "S2", date: "2026-05-27"); a["State/Province"] = "JP-13"; b["State/Province"] = "SG-"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.encode([a, b], headers: CSVFixture.headers.contains("State/Province") ? CSVFixture.headers : CSVFixture.headers + ["State/Province"]))))
        let outings = try await f.store.outings(); XCTAssertEqual(outings.map(\.regionCode), ["JP-13", "SG"])
        try await f.store.close()
    }

    func testScannerReadsWithoutChangingFilesAndCacheForgetsChangedOnes() async throws {
        let root = TestFolder.url.appendingPathComponent("Outing-" + UUID().uuidString), cache = root.appendingPathComponent("cache"), originals = root.appendingPathComponent("originals")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a", "Photos Library.photoslibrary", ".hidden"] { try FileManager.default.createDirectory(at: originals.appendingPathComponent(name), withIntermediateDirectories: true) }
        func write(_ path: String, software: String) throws {
            let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let url = originals.appendingPathComponent(path), target = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(target, context.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:19 13:00:00", kCGImagePropertyExifSubsecTimeOriginal: "25"],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM", kCGImagePropertyTIFFSoftware: software],
                kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.5, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 139.5, kCGImagePropertyGPSLongitudeRef: "E"]] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        try write("a/one.JPG", software: "Ver.1"); try write("a/export.jpg", software: "Adobe Lightroom 9.6"); try write("Photos Library.photoslibrary/in.jpg", software: ""); try write(".hidden/h.jpg", software: "")
        try FileManager.default.createSymbolicLink(at: originals.appendingPathComponent("a/link.jpg"), withDestinationURL: originals.appendingPathComponent("a/one.JPG"))
        let before = try Data(contentsOf: originals.appendingPathComponent("a/one.JPG"))
        let store = OriginalsCache(root: originals, directory: cache)
        let found = try await store.rescan()
        XCTAssertEqual(found.map(\.path), ["a/one.JPG"]); XCTAssertEqual(found[0].capturedAt, "2026-11-19T13:00:00"); XCTAssertEqual(found[0].subsecond, "25")
        XCTAssertEqual(try XCTUnwrap(found[0].latitude), -35.5, accuracy: 0.001); XCTAssertEqual(found[0].camera, "CAM")
        await store.record(reading([(0, 1)]), for: found[0], model: "m1"); try await store.save()
        let reopened = OriginalsCache(root: originals, directory: cache)
        var readings = await reopened.readings(found, model: "m1"); XCTAssertEqual(readings.count, 1)
        readings = await reopened.readings(found, model: "m2"); XCTAssertTrue(readings.isEmpty)
        XCTAssertEqual(try Data(contentsOf: originals.appendingPathComponent("a/one.JPG")), before)
        try write("a/one.JPG", software: "Ver.2 changed content")
        let again = try await reopened.rescan(); readings = await reopened.readings(again, model: "m1"); XCTAssertTrue(readings.isEmpty)
        try FileManager.default.removeItem(at: originals.appendingPathComponent("a/one.JPG"))
        let gone = try await reopened.rescan(); XCTAssertTrue(gone.isEmpty)
    }

    func testCameraHEIFIsAnOriginalAndEveryListedRAWKindIsKnown() throws {
        let root = TestFolder.url.appendingPathComponent("HEIF-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func write(_ name: String, software: String) throws {
            let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let target = try XCTUnwrap(CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL, UTType.heic.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(target, context.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:19 13:00:00"],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM", kCGImagePropertyTIFFSoftware: software]] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        // A camera's own HEIF counts as an original; one edited in Lightroom is a work, not an original.
        try write("R5_0001.HIF", software: "Firmware 1.0"); try write("edited.heic", software: "Adobe Lightroom 9.6")
        let found = try OriginalScanner.scan(root)
        XCTAssertEqual(found.map(\.path), ["R5_0001.HIF"]); XCTAssertEqual(found.first?.capturedAt, "2026-11-19T13:00:00")
        for kind in ["nef", "raf", "cr3", "arw", "orf", "rw2", "dng", "pef", "3fr", "rwl", "iiq", "srw"] { XCTAssertTrue(OriginalScanner.rawExtensions.contains(kind), kind) }
        XCTAssertFalse(OriginalScanner.rawExtensions.contains("hif"), "HEIF is not RAW: no star rating goes to an .xmp for it")
    }

    func testChosenFoldersCountWhateverTheirDateAndKeepEachOthersPhotos() async throws {
        let base = TestFolder.url.appendingPathComponent("Folders-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let one = base.appendingPathComponent("card one"), two = base.appendingPathComponent("card two")
        for folder in [one, two] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func write(_ url: URL, at time: String) throws {
            let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(target, context.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: time],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM"]] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        // The same file name on two cards, and a camera clock a day off on the second.
        try write(one.appendingPathComponent("DSC_0001.JPG"), at: "2026:11:19 09:00:00")
        try write(one.appendingPathComponent("DSC_0002.JPG"), at: "2026:11:20 09:00:00")
        try write(two.appendingPathComponent("DSC_0001.JPG"), at: "2026:11:18 21:00:00")
        let cache = OriginalsCache.chosenFolders(directory: base.appendingPathComponent("cache"))
        try await cache.rescan(folders: [one])
        try await cache.rescan(folders: [two])
        let all = await cache.photos()
        XCTAssertEqual(all.count, 3, "reading a second folder keeps the first one's photos")
        XCTAssertEqual(Set(all.map(\.id)).count, 3, "the same name on two cards stays two photos")
        let root = URL(fileURLWithPath: "/")
        let wholeOne = OutingFolders.photos(all, root: root, folders: [OutingFolder(path: one.path, onlyOutingDate: false)], date: "2026-11-19")
        XCTAssertEqual(wholeOne.map(\.stem).sorted(), ["DSC_0001", "DSC_0002"])
        let dayOnly = OutingFolders.photos(all, root: root, folders: [OutingFolder(path: one.path, onlyOutingDate: true)], date: "2026-11-19")
        XCTAssertEqual(dayOnly.map(\.date), ["2026-11-19"])
        let both = OutingFolders.photos(all, root: root, folders: [OutingFolder(path: one.path, onlyOutingDate: false), OutingFolder(path: two.path, onlyOutingDate: false)], date: "2026-11-19")
        XCTAssertEqual(both.count, 3)
        XCTAssertEqual(OutingFolders.file(both[0], root: root).deletingLastPathComponent().lastPathComponent.hasPrefix("card"), true)
        // A folder whose name starts like another is not inside it.
        XCTAssertFalse(OutingFolders.contains(all[0], root: root, folders: [base.appendingPathComponent("card").path]))
        // Removing a file and reading its folder again drops only that file.
        try FileManager.default.removeItem(at: one.appendingPathComponent("DSC_0002.JPG"))
        try await cache.rescan(folders: [one])
        let after = await cache.photos()
        XCTAssertEqual(after.count, 2)
    }

    /// The originals folder moved (another disk, a new name): what was read is found again by folder name, each reading
    /// checked against its file, so the photos are not identified again. Identifying one day rewrites that day's part only.
    func testReadingsFollowAMovedOriginalsFolderAndOnlyChangedPartsAreWritten() async throws {
        let temp = TestFolder.url.appendingPathComponent("Move-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let cache = temp.appendingPathComponent("cache"), old = temp.appendingPathComponent("old"), new = temp.appendingPathComponent("disk/new")
        func write(_ path: String, in root: URL) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(target, context.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:19 13:00:00"],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM", kCGImagePropertyTIFFSoftware: "Ver.1 " + path]] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        try write("2026-11-18/a.JPG", in: old); try write("2026-11-19/b.JPG", in: old)
        // An earlier copy of the same folders that read only one photo.
        let partial = temp.appendingPathComponent("partial")
        try FileManager.default.copyItem(at: old, to: partial)
        let little = OriginalsCache(root: partial, directory: cache)
        let some = try await little.rescan()
        await little.record(reading([(0, 1)]), for: some.first { $0.path.hasPrefix("2026-11-19") }!, model: "m"); try await little.save()
        let first = OriginalsCache(root: old, directory: cache)
        let found = try await first.rescan()
        for photo in found { await first.record(reading([(0, 1)]), for: photo, model: "m") }
        try await first.save()

        // Identifying one more photo of 11-19 rewrites that part only.
        let parts = cache.appendingPathComponent(String(ImportCanonical.hash(old.standardizedFileURL.path).prefix(24)), isDirectory: true)
        func stamps() throws -> [String: Date] {
            Dictionary(uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(at: parts, includingPropertiesForKeys: [.contentModificationDateKey])
                .map { ($0.lastPathComponent, try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!) })
        }
        let before = try stamps()
        XCTAssertEqual(before.count, 3, "two day parts and the index")
        try await Task.sleep(for: .milliseconds(1100))
        await first.record(reading([(1, 1)]), for: found.first { $0.path.hasPrefix("2026-11-19") }!, model: "m")
        try await first.save()
        let after = try stamps()
        XCTAssertEqual(after.filter { before[$0.key] != $0.value }.count, 2, "the 11-19 part and the index")

        // The whole folder moves to another disk: the copies keep their sizes and modification times.
        try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: old, to: new)
        let moved = OriginalsCache(root: new, directory: cache)
        let none = await moved.photos()
        XCTAssertTrue(none.isEmpty, "the photos are read afresh")
        let rescanned = try await moved.rescan()
        let kept = await moved.readings(rescanned, model: "m")
        XCTAssertEqual(kept.count, 2, "no photo needs identifying again")
        // Read under two old names, the folder takes the cache that read more of it.
        let third = temp.appendingPathComponent("third")
        try FileManager.default.copyItem(at: old, to: third)
        let best = OriginalsCache(root: third, directory: cache)
        let seen = try await best.rescan()
        let carried = await best.readings(seen, model: "m")
        XCTAssertEqual(carried.count, 2)
        // A file that changed meanwhile is not taken over.
        try write("2026-11-18/a.JPG", in: new)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: new.appendingPathComponent("2026-11-18/a.JPG").path)
        let changed = try await moved.rescan()
        let left = await moved.readings(changed, model: "m")
        XCTAssertEqual(left.count, 1)
    }
    func testTheBirdItselfIsFoundNearWhereItWasReadAndKeptForThatPlaceAndFile() async throws {
        // A dark bird on a pale shore, beside the square the model searched (as when the focus point lagged behind it).
        let size = 1200
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.78, green: 0.76, blue: 0.72, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(CGColor(red: 0.15, green: 0.12, blue: 0.1, alpha: 1)); context.fillEllipse(in: CGRect(x: 640, y: 560, width: 120, height: 80))
        let image = context.makeImage()!
        // In top-left pixels the bird spans x 640–760, y 560–640; the searched square only reaches its left half.
        let area = CGRect(x: 420, y: 420, width: 300, height: 300)
        let frame = try XCTUnwrap(BirdIdentifier.frameCandidates(in: image, around: area).first)
        XCTAssertTrue(frame.contains(CGPoint(x: 700, y: 600)), "\(frame)")
        XCTAssertLessThan(frame.width * frame.height, area.width * area.height, "tighter than the square searched")
        // Not a bird: mostly outside the place read (a crane beside it), or a thin strip (a mast, a train).
        XCTAssertFalse(BirdIdentifier.mayBeBird(CGRect(x: 700, y: 400, width: 200, height: 200), in: area))
        XCTAssertFalse(BirdIdentifier.mayBeBird(CGRect(x: 500, y: 420, width: 60, height: 290), in: area))
        XCTAssertTrue(BirdIdentifier.mayBeBird(CGRect(x: 640, y: 560, width: 120, height: 80), in: area))
        // Of several finds the first counts, but an upright post gives way to something apart from it that is not one.
        let crane = CGRect(x: 3100, y: 1429, width: 228, height: 576), duck = CGRect(x: 3363, y: 1827, width: 119, height: 164)
        XCTAssertEqual(BirdIdentifier.preferred([crane, duck]), duck)
        XCTAssertEqual(BirdIdentifier.preferred([crane]), crane, "a tall bird alone stays")
        XCTAssertEqual(BirdIdentifier.preferred([crane, CGRect(x: 3110, y: 1500, width: 260, height: 300)]), crane, "overlapping: the same thing")
        let head = CGRect(x: 3128, y: 1828, width: 159, height: 200), body = CGRect(x: 3333, y: 2001, width: 218, height: 89)
        XCTAssertEqual(BirdIdentifier.preferred([head, body]), head, "a grebe's head before its body")
        XCTAssertNil(BirdIdentifier.preferred([]))

        let temp = TestFolder.url.appendingPathComponent("Frame-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let root = temp.appendingPathComponent("originals"), file = root.appendingPathComponent("2026-11-19/a.JPG")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, image, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:19 13:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        // A plain dark shape is found but is not taken for a bird.
        let looked = try XCTUnwrap(BirdIdentifier.birdFrame(at: file, around: area))
        XCTAssertEqual(looked.size, CGSize(width: size, height: size))
        XCTAssertNil(looked.frame)

        let directory = temp.appendingPathComponent("cache")
        let cache = OriginalsCache(root: root, directory: directory)
        let scanned = try await cache.rescan()
        let photo = try XCTUnwrap(scanned.first)
        let missing = await cache.frame(path: photo.id, area: area)
        XCTAssertTrue(missing == nil, "not looked for yet")
        await cache.record(frame: frame, area: area, path: photo.id)
        await cache.record(frame: nil, area: area, path: "2026-11-19/unknown.JPG")
        try await cache.save()
        let reopened = OriginalsCache(root: root, directory: directory)
        let kept = await reopened.frame(path: photo.id, area: area)
        XCTAssertEqual(kept, .some(frame))
        let elsewhere = await reopened.frame(path: photo.id, area: area.offsetBy(dx: 10, dy: 0))
        XCTAssertTrue(elsewhere == nil, "found for another place: look again")
        await reopened.record(frame: nil, area: area, path: photo.id)
        let notFound = await reopened.frame(path: photo.id, area: area)
        XCTAssertEqual(notFound, .some(nil), "looked for and not found is remembered")
        // The atlas gets it as fractions of the picture, beside the place it was read in.
        await reopened.record(BirdPhotoReading(imageSize: CGSize(width: size, height: size), areas: [BirdAreaReading(region: area,
            evidence: BirdSubjectEvidence(birdConfidence: 0.9), scores: [BirdScore(index: 0, value: 0.8)])]), for: photo, model: "m")
        await reopened.record(frame: frame, area: area, path: photo.id)
        let hints = await reopened.coverHints(paths: [photo.id])
        let hint = try XCTUnwrap(hints[photo.id])
        XCTAssertEqual(hint.area, area)
        XCTAssertEqual(hint.frame??.minX ?? 0, frame.minX / CGFloat(size), accuracy: 0.0001)
        // The file changed: what was found no longer counts.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: file.path)
        _ = try await reopened.rescan()
        let stale = await reopened.frame(path: photo.id, area: area)
        XCTAssertTrue(stale == nil)
    }
}
