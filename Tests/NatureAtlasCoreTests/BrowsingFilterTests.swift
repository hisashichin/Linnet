import XCTest
@testable import NatureAtlasCore

final class BrowsingFilterTests: XCTestCase, @unchecked Sendable {
    func testPhotoDimensionsCombineWithANDAndSelectionsWithOR() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; edit.featured = .set(true); edit.rating = .set(5)
            try await f.apply(edit, to: [f.h, f.reference])
            var candidate = PhotoEdit(); candidate.taxa = [.identify(f.b.id, .candidate)]; candidate.rating = .set(2)
            try await f.apply(candidate, to: [f.w])
            var filter = PhotoBrowseFilter()
            filter.identificationStatuses = [.candidate, .confirmed]; filter.taxonIDs = [f.a.id, f.b.id]
            var page = try await f.store.browsePhotos(filter)
            XCTAssertEqual(page.total, 3)
            filter.featuredOnly = true; filter.minimumRating = 4
            page = try await f.store.browsePhotos(filter)
            XCTAssertEqual(Set(page.photos.map(\.id)), [f.h.id, f.reference.id])
            filter.personID = f.h.fields.photographerPersonID
            page = try await f.store.browsePhotos(filter)
            XCTAssertEqual(page.photos.map(\.id), [f.h.id], "External reference is never personal photographer evidence")
            filter.taxonIDs = [f.b.id]
            page = try await f.store.browsePhotos(filter)
            XCTAssertEqual(page.total, 0)
        }
    }

    /// The home page counted a year's finished photos among the 500 cover candidates (best first, any year), so a
    /// large library showed 0 for a year with 219. The count now comes from the library with the wall's own predicate.
    func testPhotoCountsByCaptureYearUseTheWallsPredicateAndTheCorrectedTime() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.correctedCaptureLocal = .set("2025-06-01T08:00:00")
            try await f.apply(edit, to: [f.w])
            let all = try await f.store.photoCountsByCaptureYear()
            XCTAssertEqual(all, ["2026": 1, "2025": 1], "a photo with no capture time is not counted in any year")
            var filter = PhotoBrowseFilter(); filter.personID = f.w.fields.photographerPersonID
            let mine = try await f.store.photoCountsByCaptureYear(filter)
            XCTAssertEqual(mine, ["2025": 1])
            let wall = try await f.store.browsePhotos(filter).total
            XCTAssertEqual(mine["2025"], wall, "what the wall shows")
            edit.correctedCaptureLocal = .set("2024-12-31T23:00:00"); try await f.apply(edit, to: [f.h])
            let corrected = try await f.store.photoCountsByCaptureYear()
            XCTAssertEqual(corrected, ["2025": 1, "2024": 1], "the corrected time wins over the camera's")
        }
    }

    func testPhotoSearchWordsMatchByTextSpeciesOrDayAndEveryWordMustMatch() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.b.id, .confirmed)]; try await f.apply(edit, to: [f.w])
            func found(_ words: [PhotoSearchWord]) async throws -> Set<UUID> {
                var filter = PhotoBrowseFilter(); filter.searchWords = words
                return Set(try await f.store.browsePhotos(filter).photos.map(\.id))
            }
            var result = try await found([PhotoSearchWord(text: "鸥")])
            XCTAssertEqual(result, [], "a name the library does not store finds nothing as text")
            result = try await found([PhotoSearchWord(text: "鸥", taxonIDs: [f.b.id])])
            XCTAssertEqual(result, [f.w.id], "the app's own name lookup supplies the species")
            result = try await found([PhotoSearchWord(text: "上野", dayPatterns: ["2026-01-02%"])])
            XCTAssertEqual(result, [f.h.id], "a place arrives as the days of its outings")
            result = try await found([PhotoSearchWord(text: "1月", dayPatterns: ["____-01-%"]), PhotoSearchWord(text: "HC")])
            XCTAssertEqual(result, [f.h.id], "every word must match")
            result = try await found([PhotoSearchWord(text: "1月", dayPatterns: ["____-01-%"]), PhotoSearchWord(text: "WC")])
            XCTAssertEqual(result, [])
            result = try await found([PhotoSearchWord(text: "external author")])
            XCTAssertEqual(result, [f.reference.id], "plain text still searches the photo's own words")
        }
    }

    func testPhotoSortHappensBeforePaginationWithStableTiesAndMissingDatesLast() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.rating = .set(5); try await f.apply(edit, to: [f.h])
            edit.rating = .set(2); try await f.apply(edit, to: [f.w])
            var filter = PhotoBrowseFilter(); filter.sort = .rating; filter.direction = .ascending
            let ascending = try await f.store.browsePhotos(filter)
            XCTAssertEqual(ascending.photos.map(\.id), [f.w.id, f.h.id, f.reference.id])
            filter.direction = .descending
            let descending = try await f.store.browsePhotos(filter)
            XCTAssertEqual(descending.photos.map(\.id), [f.h.id, f.w.id, f.reference.id])
            var ids: [UUID] = []
            for offset in 0..<3 {
                let page = try await f.store.browsePhotos(filter, limit: 1, offset: offset)
                XCTAssertEqual(page.total, 3); ids += page.photos.map(\.id)
            }
            XCTAssertEqual(ids, descending.photos.map(\.id))
            filter.sort = .captured
            for direction in BrowseSortDirection.allCases {
                filter.direction = direction
                let page = try await f.store.browsePhotos(filter)
                XCTAssertEqual(page.photos.first?.id, f.h.id)
                XCTAssertEqual(Array(page.photos.dropFirst().map(\.id)), [f.w.id, f.reference.id].sorted { $0.uuidString < $1.uuidString })
            }
        }
    }

    func testJournalGroupsUseConfirmedAncestorsOrPlatformGroupAndRespectAllDimensions() async throws {
        try await withEditingFixture { f in
            let owner = f.h.fields.photographerPersonID!
            var bird = TaxonFields(scientificName: "TEST bird"); bird.lineage.className = "Aves"; bird.lineage.family = "Anatidae"; bird.lineage.genus = "Anas"
            let birdTaxon = try await f.store.createTaxon(bird)
            var insect = TaxonFields(scientificName: "TEST insect"); insect.lineage.className = "Insecta"; insect.lineage.family = "Papilionidae"
            let insectTaxon = try await f.store.createTaxon(insect)
            var known = ObservationFields(observedOn: "2026-03-01"); known.taxonID = birdTaxon.id; known.identificationStatus = .confirmed
            let first = try await f.store.createObservation(known, observerIDs: [owner])
            known.taxonID = insectTaxon.id
            _ = try await f.store.createObservation(known, observerIDs: [owner])
            let ebirdAccount = try await f.store.createSourceAccount(SourceAccountFields(personID: owner, source: .ebird, username: "TEST ebird filters"))
            let inatAccount = try await f.store.createSourceAccount(SourceAccountFields(personID: owner, source: .inaturalist, username: "TEST inat filters"))
            let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: ebirdAccount.id, submissionID: "S_FILTER", observedOn: "2026-03-02"))
            var pending = ObservationFields(observedOn: "2026-03-02"); pending.source = .ebird; pending.sourceAccountID = ebirdAccount.id; pending.sourceRecordID = "S_FILTER"; pending.checklistID = checklist.id; pending.sourceItemKey = "1"
            let ebird = try await f.store.createObservation(pending, observerIDs: [owner])
            pending.source = .inaturalist; pending.sourceAccountID = inatAccount.id; pending.sourceRecordID = "1234"; pending.checklistID = nil; pending.sourceItemKey = ""; pending.rawPayload = "{\"iconic_taxon_name\":\" Insecta \"}"
            let inat = try await f.store.createObservation(pending, observerIDs: [owner])
            var filter = ObservationJournalFilter(); filter.personID = owner; filter.groups = [.birds, .insects]
            var page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.total, 4)
            filter.sources = [.ebird, .inaturalist]
            page = try await f.store.observationJournal(filter)
            XCTAssertEqual(Set(page.entries.map(\.id)), [ebird.id, inat.id])
            filter.groups = [.birds]
            page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.entries.map(\.id), [ebird.id])
            filter.sources = []; filter.taxonomy.names = [.family: ["Anatidae", "Other"], .genus: ["Anas"]]
            page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.entries.map(\.id), [first.id])
            filter.taxonomy.search = "Insecta"
            page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.total, 0)
        }
    }

    func testMapReadExcludesWithheldAndMissingCoordinatesAndUsesDateOnlyBounds() async throws {
        try await withEditingFixture { f in
            let owner = f.h.fields.photographerPersonID!
            var location = LocationFields(name: "TEST public location"); location.latitude = 35; location.longitude = 135; location.coordinatePrecision = .precise
            let publicPlace = try await f.store.createLocation(location)
            location.name = "TEST withheld"; location.coordinatePrecision = .withheld; location.latitude = nil; location.longitude = nil
            let privatePlace = try await f.store.createLocation(location)
            let missing = try await f.store.createLocation(LocationFields(name: "TEST no coordinates"))
            var visible: UUID?
            for place in [publicPlace, privatePlace, missing] {
                var o = ObservationFields(observedOn: "2026-01-01"); o.observedTime = "23:59"; o.locationID = place.id
                let saved = try await f.store.createObservation(o, observerIDs: [owner]); if place.id == publicPlace.id { visible = saved.id }
            }
            var filter = ObservationJournalFilter(); filter.personID = owner; filter.mappableOnly = true
            filter.fromDate = "2026-01-01"; filter.throughDate = "2026-01-01"
            let page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.entries.map(\.id), [visible!])
            filter.fromDate = "2026-01-02"
            do { _ = try await f.store.observationJournal(filter); XCTFail("Reversed dates must fail") } catch { }
            filter.fromDate = "2026-02-30"; filter.throughDate = ""
            do { _ = try await f.store.observationJournal(filter); XCTFail("Invalid calendar date must fail") } catch { }
        }
    }

    func testClearOnlyResetsConditionsAndDateValidationIsStrict() throws {
        var photo = PhotoBrowseFilter(); photo.search = "duck"; photo.sort = .imported; photo.direction = .ascending
        photo.featuredOnly = true; photo.taxonIDs = [UUID()]; photo.clearFilters()
        XCTAssertFalse(photo.hasFilters); XCTAssertEqual(photo.search, "duck"); XCTAssertEqual(photo.sort, .imported); XCTAssertEqual(photo.direction, .ascending)
        var journal = ObservationJournalFilter(); journal.search = "Japan"; journal.sort = .imported; journal.direction = .ascending
        journal.sources = [.ebird]; journal.groups = [.birds]; journal.fromDate = "2026-01-01"; journal.clearFilters()
        XCTAssertFalse(journal.hasFilters); XCTAssertEqual(journal.search, "Japan"); XCTAssertEqual(journal.sort, .imported); XCTAssertEqual(journal.direction, .ascending)
        XCTAssertThrowsError(try BrowseDateRange(from: "2026-02-30").validate())
        XCTAssertThrowsError(try BrowseDateRange(from: "2026-03-01", through: "2026-02-28").validate())
        XCTAssertNoThrow(try BrowseDateRange(from: "2024-02-29", through: "2024-02-29").validate())
    }

    func testJournalObservationAndImportOrdersAreIndependentAndPaginationIsStable() async throws {
        try await withEditingFixture { f in
            let owner = f.h.fields.photographerPersonID!
            var observations: [Observation] = []
            for day in ["2025-01-01", "2023-01-01", "2024-01-01"] {
                var fields = ObservationFields(observedOn: day); fields.originalCommonName = "TEST sorting"
                observations.append(try await f.store.createObservation(fields, observerIDs: [owner]))
            }
            // Controlled import timestamps belong only to this disposable, generated fixture.
            let db = try SQLiteConnection(url: LibraryLayout(root: f.root).database)
            for (index, observation) in observations.enumerated() {
                try db.execute("UPDATE observations SET created_at=? WHERE id=?", [.text("2026-01-0\(index + 1)T00:00:00Z"), .text(observation.id.uuidString)])
            }
            try db.close()
            var filter = ObservationJournalFilter(); filter.personID = owner; filter.direction = .ascending
            var page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.entries.map { $0.observation.fields.observedOn }, ["2023-01-01", "2024-01-01", "2025-01-01"])
            filter.sort = .imported
            page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.entries.map(\.id), observations.map(\.id))
            filter.direction = .descending
            page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.entries.map(\.id), observations.reversed().map(\.id))
            var paged: [UUID] = []
            for offset in 0..<3 {
                let part = try await f.store.observationJournal(filter, limit: 1, offset: offset)
                XCTAssertEqual(part.total, 3); paged += part.entries.map(\.id)
            }
            XCTAssertEqual(paged, page.entries.map(\.id))
        }
    }
}
